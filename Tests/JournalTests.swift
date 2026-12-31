import Testing
import Foundation
import CoreGraphics

@Test func blockDedupsRedactsAndRenders() {
    let t0 = Date(timeIntervalSince1970: 1_000_000), t1 = t0.addingTimeInterval(2), t2 = t0.addingTimeInterval(65)
    var b = Block(app: "Code", window: 7, title: "a\nb", start: t0, excluded: false)
    b.add(ocr: ["ciao mondo", "ciao mondo", "ok", "  riga due  "])
    b.add(title: "✳ a b")
    b.add(title: "⠙ altro")
    b.add(title: "altro")
    b.add(clip: "x\ny", at: t1)
    b.add(ocr: ["riga due", "carta 4111 1111 1111 1111", "nuova"])
    #expect(b.render(end: t2) == """
        ## \(Journal.time(t0))–\(Journal.time(t2)) · Code · a b
        - ciao mondo
        - riga due
        ### altro
        > appunti \(Journal.time(t1))
        > x
        > y

        - nuova


        """)
    #expect(Block(app: "T", window: 1, title: "git", start: t0, excluded: false).key
        == Block(app: "T", window: 1, title: "claude", start: t1, excluded: false).key)
    #expect(Block(app: "T", window: 1, title: "", start: t0, excluded: false).key
        != Block(app: "T", window: 2, title: "", start: t0, excluded: false).key)
    #expect(Block.clean("zsh — ✳ Task\n— 120×30") == "zsh — Task — 120×30")
    let ex = Block(app: "Roblox", window: 0, title: "", start: t0, excluded: true)
    #expect(ex.render(end: t0.addingTimeInterval(-5)) == "## \(Journal.time(t0))–\(Journal.time(t0)) · Roblox · (esclusa)\n\n")
}

@Test func cardNumbers() {
    #expect(Journal.containsCardNumber("4111 1111 1111 1111"))
    #expect(Journal.containsCardNumber("pay 5555-5555-5555-4444 now"))
    #expect(!Journal.containsCardNumber("4111 1111 1111 1112"))
    #expect(!Journal.containsCardNumber("tel 333 123 4567"))
    #expect(!Journal.containsCardNumber("2026-12-25 19:43:48"))
}

@Test func thumbnailComparison() {
    func image(_ draw: (CGContext) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        draw(ctx)
        return ctx.makeImage()!
    }
    let blank = Journal.thumbnail(image { _ in })
    let cursor = Journal.thumbnail(image { $0.setFillColor(gray: 0, alpha: 1); $0.fill(CGRect(x: 100, y: 100, width: 1, height: 14)) })
    let text = Journal.thumbnail(image { $0.setFillColor(gray: 0, alpha: 1); $0.fill(CGRect(x: 100, y: 100, width: 300, height: 14)) })
    #expect(Journal.same(blank, blank))
    #expect(Journal.same(blank, cursor))
    #expect(!Journal.same(blank, text))
    #expect(!Journal.same(blank, []))
}

@Test func appendWritesFrontmatterOnce() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let day = Date(timeIntervalSince1970: 1_000_000)
    try Journal.append("a\n", day: day, root: dir)
    try Journal.append("b\n", day: day, root: dir)
    let s = try String(contentsOf: dir.appendingPathComponent(Journal.day(day) + ".md"), encoding: .utf8)
    #expect(s == "---\ndate: \(Journal.day(day))\nformat: diaryyy-v1\n---\n\na\nb\n")
}

@Test func claudeSkillFollowsTheChosenFolders() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("skills/diaryyy/SKILL.md")
    let alone = ClaudeSkill.text(diary: "/d", notes: ""), linked = ClaudeSkill.text(diary: "/d", notes: "/my notes")
    #expect(alone.hasPrefix("---\nname: diaryyy\ndescription: "))
    #expect(alone.contains("`/d`") && !alone.contains("Second brain"))
    #expect(linked.hasPrefix(alone) && linked.contains("\n## Second brain\n") && linked.contains("`/my notes`"))

    #expect(ClaudeSkill.status(alone, at: file) == .missing)
    try ClaudeSkill.install(alone, at: file)
    #expect(ClaudeSkill.status(alone, at: file) == .installed)
    #expect(ClaudeSkill.status(linked, at: file) == .outdated)
    try ClaudeSkill.install(linked, at: file)
    #expect(ClaudeSkill.status(linked, at: file) == .installed)
    try ClaudeSkill.remove(at: file)
    #expect(ClaudeSkill.status(linked, at: file) == .missing)
}

@Test func obsidianVaultsLastOpenedFirst() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    #expect(Obsidian.vaults(in: file) == [])
    try #"{"vaults":{"a":{"path":"/old","ts":1},"b":{"path":"/new","ts":2,"open":true}},"cli":true}"#
        .write(to: file, atomically: true, encoding: .utf8)
    #expect(Obsidian.vaults(in: file) == ["/new", "/old"])
}
