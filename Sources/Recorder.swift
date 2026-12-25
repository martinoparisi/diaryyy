import AppKit
import ScreenCaptureKit
import Vision
import ServiceManagement

/// Every 5 s: OCR of the frontmost window, grouped into blocks (same window, max 5 min) appended to ~/diaryyy/<day>.md.
@Observable
final class Recorder {
    static let defaultExcluded = [
        // Familiar's blacklist + games seen in its data (no OCR, time still tracked)
        "Geometry Dash", "Lunar Client", "Minecraft Launcher", "Roblox", "Steam", "PS Remote Play", "java",
        // password managers
        "Password", "Passwords", "1Password", "Bitwarden", "Accesso Portachiavi", "Keychain Access",
    ]

    var paused = UserDefaults.standard.bool(forKey: "paused") {
        didSet { UserDefaults.standard.set(paused, forKey: "paused"); if paused { close(at: .now) } }
    }
    var excluded = UserDefaults.standard.stringArray(forKey: "excluded") ?? Recorder.defaultExcluded {
        didSet { UserDefaults.standard.set(excluded, forKey: "excluded") }
    }
    var launchAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            do { try launchAtLogin ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
            catch { lastError = error.localizedDescription }
        }
    }
    private(set) var current = ""
    private(set) var frontApp = ""
    private(set) var lastError: String?
    var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    private var block: Block?
    private var lastThumb: [UInt8] = []
    private var clips: [(Date, String)] = []
    private var clipCount = NSPasteboard.general.changeCount
    private var busy = false
    private var timers: [Timer] = []
    // Launch arg `-blockSeconds 20` shortens blocks for manual testing.
    private let blockMax = UserDefaults.standard.double(forKey: "blockSeconds") > 0
        ? UserDefaults.standard.double(forKey: "blockSeconds") : 300

    init() {
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        try? FileManager.default.createDirectory(at: Journal.root, withIntermediateDirectories: true)
        // Register the login item once, only from the installed copy (never from a build folder).
        if Bundle.main.bundlePath.hasPrefix("/Applications/"), !UserDefaults.standard.bool(forKey: "loginSet") {
            UserDefaults.standard.set(true, forKey: "loginSet")
            launchAtLogin = true
        }
        timers = [
            Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in Task { @MainActor in await self.tick() } },
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { self.pollClipboard() } },
        ]
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { self.close(at: .now) } }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { self.close(at: .now) }
        }
    }

    func tick() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let now = Date()
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        guard !paused, !locked, idle < 300, let app = NSWorkspace.shared.frontmostApplication else {
            close(at: idle >= 300 ? now.addingTimeInterval(-idle) : now)
            clips.removeAll()
            current = ""
            return
        }
        let name = Self.clean(app.localizedName ?? app.bundleIdentifier ?? "?")
        frontApp = name
        let isExcluded = excluded.contains(name)
        let win = isExcluded ? nil : Self.frontWindow(pid: app.processIdentifier)
        let next = Block(app: name, window: win?.id ?? 0, title: win?.title ?? "", start: now, excluded: isExcluded)
        if let b = block, b.key == next.key, now.timeIntervalSince(b.start) < blockMax, Journal.day(b.start) == Journal.day(now) {
            block?.add(title: win?.title ?? "")
        } else {
            close(at: now)
            block = next
            lastThumb = []
        }
        current = name
        if isExcluded { clips.removeAll(); return }
        for (date, text) in clips { block?.add(clip: text, at: date) }
        clips.removeAll()
        guard let win else { return }
        do {
            guard let image = try await Self.capture(windowID: win.id) else { return }
            let thumb = Journal.thumbnail(image)
            guard !Journal.same(thumb, lastThumb) else { return }
            lastThumb = thumb
            block?.add(ocr: await Self.recognize(image))
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func close(at end: Date) {
        guard let b = block else { return }
        block = nil
        do { try Journal.append(b.render(end: end), day: b.start) } catch { lastError = error.localizedDescription }
    }

    private func pollClipboard() {
        let pb = NSPasteboard.general
        guard pb.changeCount != clipCount else { return }
        clipCount = pb.changeCount
        let types = pb.types ?? []
        // Password managers mark their copies as concealed/transient (nspasteboard.org convention).
        guard !paused,
              !types.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")),
              !types.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType")),
              !excluded.contains(Self.clean(NSWorkspace.shared.frontmostApplication?.localizedName ?? "")),
              let text = pb.string(forType: .string), !text.isEmpty, !Journal.containsCardNumber(text)
        else { return }
        clips.append((.now, text))
    }

    /// Frontmost normal window of the app (CGWindowList is ordered front to back).
    private static func frontWindow(pid: pid_t) -> (id: CGWindowID, title: String)? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let b = w[kCGWindowBounds as String], let rect = CGRect(dictionaryRepresentation: b as! CFDictionary),
                  rect.height >= 50, rect.width >= 50 else { continue }
            return (id, w[kCGWindowName as String] as? String ?? "")
        }
        return nil
    }

    @concurrent nonisolated private static func capture(windowID: CGWindowID) async throws -> CGImage? {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let w = content.windows.first(where: { $0.windowID == windowID }) else { return nil }
        let cfg = SCStreamConfiguration()
        cfg.width = Int(w.frame.width * 2)
        cfg.height = Int(w.frame.height * 2)
        cfg.showsCursor = false
        cfg.ignoreShadowsSingleWindow = true
        return try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: cfg)
    }

    // Vision leaks one IOSurface per OCR when given a CGImage (measured: +1 per frame, no cap); with one reused
    // IOSurface-backed pixel buffer it stays flat. Fixed size, so big windows are scaled down to fit.
    // Safe without a lock: tick() is serialized by `busy`, so only one recognize runs at a time.
    nonisolated(unsafe) private static let canvas: CVPixelBuffer = {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, 2880, 1800, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        return pb!
    }()

    @concurrent nonisolated private static func recognize(_ image: CGImage) async -> [String] {
        autoreleasepool {
            let (cw, ch) = (CVPixelBufferGetWidth(canvas), CVPixelBufferGetHeight(canvas))
            CVPixelBufferLockBaseAddress(canvas, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(canvas), width: cw, height: ch, bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(canvas), space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                let s = min(1, Double(cw) / Double(image.width), Double(ch) / Double(image.height))
                let (w, h) = (Double(image.width) * s, Double(image.height) * s)
                ctx.setFillColor(gray: 1, alpha: 1)
                ctx.fill(CGRect(x: 0, y: 0, width: cw, height: ch))
                ctx.draw(image, in: CGRect(x: 0, y: Double(ch) - h, width: w, height: h))
            }
            CVPixelBufferUnlockBaseAddress(canvas, [])
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.recognitionLanguages = ["it-IT", "en-US"]
            req.usesLanguageCorrection = true
            try? VNImageRequestHandler(cvPixelBuffer: canvas).perform([req])
            return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        }
    }

    /// Some apps report names with invisible direction marks (e.g. "\u{200E}WhatsApp").
    private static func clean(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{200E}\u{200F}")))
    }
}
