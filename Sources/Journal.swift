import Foundation
import CoreGraphics

/// One stretch of time on the same app + window, written to the day file as a markdown section when it closes.
struct Block {
    let app: String
    let window: UInt32
    let title: String
    let start: Date
    let excluded: Bool
    private(set) var items: [String] = []
    private var seen: Set<String> = []
    private var titles: Set<String> = []

    init(app: String, window: UInt32, title: String, start: Date, excluded: Bool) {
        self.app = app
        self.window = window
        self.title = Self.clean(title)
        self.start = start
        self.excluded = excluded
        titles = [self.title]
    }

    /// Same window = same block even when its title changes (Terminal shows the running command, browsers the tab).
    var key: String { "\(app)\u{1}\(window)" }

    /// A title not yet seen in this block becomes a `### ` subheading.
    mutating func add(title raw: String) {
        let t = Self.clean(raw)
        guard !t.isEmpty, titles.insert(t).inserted else { return }
        items.append("### " + t)
    }

    /// Drops symbol glyphs (title spinners like Claude Code's ✳✶✻ or braille ⠋⠙) and newlines.
    static func clean(_ title: String) -> String {
        let kept = title.unicodeScalars.filter { $0.properties.generalCategory != .otherSymbol }
        return String(String.UnicodeScalarView(kept)).replacingOccurrences(of: "\n", with: " ")
            .split(separator: " ").joined(separator: " ")
    }

    /// Adds OCR lines not already seen in this block, in first-seen order.
    mutating func add(ocr lines: [String]) {
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.count >= 3, !Journal.containsCardNumber(line), seen.insert(line).inserted else { continue }
            items.append("- " + line)
        }
    }

    mutating func add(clip text: String, at date: Date) {
        items.append("> appunti \(Journal.time(date))")
        for line in text.prefix(10_000).split(separator: "\n", omittingEmptySubsequences: false) {
            items.append("> " + line)
        }
        items.append("") // closes the quote
    }

    func render(end: Date) -> String {
        var head = "## \(Journal.time(start))–\(Journal.time(max(end, start))) · \(app)"
        if !title.isEmpty { head += " · \(title)" }
        if excluded { head += " · (esclusa)" }
        return ([head] + items).joined(separator: "\n") + "\n\n"
    }
}

enum Journal {
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("diaryyy")

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
    private static let timeFormat: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm:ss"; return f
    }()

    static func day(_ d: Date) -> String { dayFormat.string(from: d) }
    static func time(_ d: Date) -> String { timeFormat.string(from: d) }

    /// Appends to `<root>/<yyyy-MM-dd>.md`, creating it with frontmatter on first write of the day.
    static func append(_ text: String, day d: Date, root: URL = root) throws {
        let url = root.appendingPathComponent(day(d) + ".md")
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try "---\ndate: \(day(d))\nformat: diaryyy-v1\n---\n\n".write(to: url, atomically: true, encoding: .utf8)
        }
        let h = try FileHandle(forWritingTo: url)
        defer { try? h.close() }
        try h.seekToEnd()
        try h.write(contentsOf: Data(text.utf8))
    }

    /// True if the text holds a Luhn-valid 13–19 digit run (spaces/dashes allowed): likely a payment card.
    static func containsCardNumber(_ s: String) -> Bool {
        var digits: [Int] = []
        func isCard() -> Bool {
            guard (13...19).contains(digits.count) else { return false }
            var sum = 0
            for (i, d) in digits.reversed().enumerated() { sum += i % 2 == 1 ? (d * 2 > 9 ? d * 2 - 9 : d * 2) : d }
            return sum % 10 == 0
        }
        for ch in s {
            if ch.isASCII, let d = ch.wholeNumberValue { digits.append(d) }
            else if ch == " " || ch == "-" { continue }
            else { if isCard() { return true }; digits = [] }
        }
        return isCard()
    }

    /// 64×64 grayscale thumbnail, used to skip OCR when the window did not change.
    static func thumbnail(_ image: CGImage) -> [UInt8] {
        let n = 64
        var px = [UInt8](repeating: 0, count: n * n)
        px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        return px
    }

    /// Ignores tiny changes (blinking cursor, ticking clock); a typed word is enough to count as changed.
    static func same(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return false }
        var diff = 0
        for i in a.indices { diff += abs(Int(a[i]) - Int(b[i])) }
        return diff < 48
    }
}
