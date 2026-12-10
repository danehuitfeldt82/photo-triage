import Foundation
import CoreGraphics
import ImageIO

/// Test fixtures. Everything is generated; no real photos are ever read.
enum Fixtures {
    static func writePNG(to path: String, width: Int = 320, height: Int = 220, hue: CGFloat = 0.5) -> Bool {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        func rgb(_ h: CGFloat, _ v: CGFloat) -> CGColor {
            let i = Int(h * 6) % 6
            let f = h * 6 - CGFloat(Int(h * 6))
            let q = v * (1 - 0.65 * f), t = v * (1 - 0.65 * (1 - f)), p = v * 0.35
            let c: (CGFloat, CGFloat, CGFloat)
            switch i {
            case 0: c = (v, t, p)
            case 1: c = (q, v, p)
            case 2: c = (p, v, t)
            case 3: c = (p, q, v)
            case 4: c = (t, p, v)
            default: c = (v, p, q)
            }
            return CGColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        }
        let colors = [rgb(hue, 0.95), rgb(hue + 0.08 > 1 ? hue : hue + 0.08, 0.45)] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
        ctx.fillEllipse(in: CGRect(x: Double(width) * 0.62, y: Double(height) * 0.55, width: Double(height) * 0.28, height: Double(height) * 0.28))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
        ctx.move(to: CGPoint(x: 0, y: 0))
        ctx.addLine(to: CGPoint(x: Double(width) * 0.35, y: Double(height) * 0.5))
        ctx.addLine(to: CGPoint(x: Double(width) * 0.6, y: Double(height) * 0.2))
        ctx.addLine(to: CGPoint(x: Double(width) * 0.8, y: Double(height) * 0.4))
        ctx.addLine(to: CGPoint(x: Double(width), y: 0))
        ctx.closePath()
        ctx.fillPath()
        guard let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }

    static func write(_ text: String, to path: String) {
        FileManager.default.createFile(atPath: path, contents: text.data(using: .utf8))
    }

    static func read(_ path: String) -> String? {
        FileManager.default.contents(atPath: path).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func exists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    static func mkdir(_ path: String) {
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    static func list(_ path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { $0 != ".DS_Store" }.sorted()
    }
}

final class SelfTest {
    private var checks = 0
    private var failures: [String] = []
    private var section = ""
    private let root: String
    private var counter = 0

    private init(root: String) { self.root = root }

    // MARK: Harness

    private func begin(_ name: String) {
        section = name
        print("• \(name)")
    }

    private func check(_ condition: @autoclosure () -> Bool, _ what: String, line: Int = #line) {
        checks += 1
        if !condition() {
            failures.append("[\(section)] \(what) (SelfTest.swift:\(line))")
            print("    FAIL: \(what) (line \(line))")
        }
    }

    private func equal<T: Equatable>(_ a: T, _ b: T, _ what: String, line: Int = #line) {
        checks += 1
        if a != b {
            failures.append("[\(section)] \(what): got \(a), expected \(b) (SelfTest.swift:\(line))")
            print("    FAIL: \(what): got \(a), expected \(b) (line \(line))")
        }
    }

    /// Runs `body`, expecting it to throw. Returns the error message ("" if it didn't throw).
    @discardableResult
    private func throwsError(_ what: String, line: Int = #line, _ body: () throws -> Void) -> String {
        checks += 1
        do {
            try body()
            failures.append("[\(section)] expected an error: \(what) (SelfTest.swift:\(line))")
            print("    FAIL: expected an error: \(what) (line \(line))")
            return ""
        } catch {
            return describe(error)
        }
    }

    private func noThrow<T>(_ what: String, line: Int = #line, _ body: () throws -> T) -> T? {
        checks += 1
        do {
            return try body()
        } catch {
            failures.append("[\(section)] unexpected error in \(what): \(describe(error)) (SelfTest.swift:\(line))")
            print("    FAIL: unexpected error in \(what): \(describe(error)) (line \(line))")
            return nil
        }
    }

    /// A fresh, empty directory under the test root.
    private func freshDir(_ label: String) -> String {
        counter += 1
        let path = (root as NSString).appendingPathComponent(String(format: "%02d-%@", counter, label))
        Fixtures.mkdir(path)
        return TriageEngine.realPath(path) ?? path
    }

    private func path(_ parts: String...) -> String {
        parts.dropFirst().reduce(parts[0]) { ($0 as NSString).appendingPathComponent($1) }
    }

    // MARK: Entry

    static func run(workDirectory: String?) -> Int32 {
        let base = workDirectory ?? NSTemporaryDirectory()
        let root = (base as NSString).appendingPathComponent("PhotoTriageSelfTest-\(UUID().uuidString.prefix(8))")
        Fixtures.mkdir(root)
        guard let real = TriageEngine.realPath(root) else {
            print("Couldn't create test directory at \(root)")
            return 2
        }
        print("Photo Triage self-test")
        print("Fixtures: \(real)")
        let test = SelfTest(root: real)
        test.testNames()
        test.testTags()
        test.testFileNames()
        test.testScanOrdering()
        test.testBinAndUndo()
        test.testKeepAndCollisions()
        test.testDestinationFailuresLeaveSource()
        test.testSymlinks()
        test.testCustomBin()
        test.testCopyFallback()
        test.testSession()
        test.testSettingsRoundTrip()
        test.testCorruptAndInvalidSettings()
        test.testSettingsLocation()
        test.testImageDecoding()

        // Only ever remove the directory this run created.
        if real.contains("PhotoTriageSelfTest-") {
            chmodTreeWritable(real)
            try? FileManager.default.removeItem(atPath: real)
        }
        print("")
        if test.failures.isEmpty {
            print("SELF-TEST PASSED: \(test.checks) checks")
            return 0
        }
        print("SELF-TEST FAILED: \(test.failures.count) of \(test.checks) checks")
        for f in test.failures { print("  - \(f)") }
        return 1
    }

    private static func chmodTreeWritable(_ root: String) {
        guard let e = FileManager.default.enumerator(atPath: root) else { return }
        for case let rel as String in e {
            let p = (root as NSString).appendingPathComponent(rel)
            var st = stat()
            if lstat(p, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR { chmod(p, 0o755) }
        }
    }

    // MARK: Names

    private func testNames() {
        begin("Project names: sanitizing and validation")
        equal(NameRules.sanitizeComponent("  King   Tea  "), "King Tea", "collapses and trims spaces")
        equal(NameRules.sanitizeComponent("a/b:c\\d"), "a-b-c-d", "path separators replaced")
        equal(NameRules.sanitizeComponent("..hidden"), "hidden", "leading dots removed")
        equal(NameRules.sanitizeComponent("name. "), "name", "trailing dot/space removed")
        equal(NameRules.sanitizeComponent("line\nbreak\ttab"), "line break tab", "control characters become spaces")
        equal(NameRules.sanitizeComponent("what?*\"<>|"), "what------", "characters other file systems reject are replaced")
        equal(NameRules.sanitizeComponent(".."), "", "dot-dot is emptied")
        equal(NameRules.sanitizeComponent("Hai Hai"), "Hai Hai", "ordinary name unchanged")
        equal(NameRules.sanitizeComponent("evil\u{202E}gpj.exe"), "evil gpj.exe", "bidirectional override characters are removed")
        equal(NameRules.sanitizeComponent("Family 👨‍👩‍👧‍👦"), "Family 👨‍👩‍👧‍👦", "emoji joined with zero-width joiners are kept")

        equal(noThrow("valid name") { try NameRules.validateProjectName(" Remys ", others: []) }, "Remys", "valid name is trimmed")
        throwsError("empty") { _ = try NameRules.validateProjectName("", others: []) }
        throwsError("spaces only") { _ = try NameRules.validateProjectName("    ", others: []) }
        throwsError("dots only") { _ = try NameRules.validateProjectName("...", others: []) }
        throwsError("dot-dot") { _ = try NameRules.validateProjectName("..", others: []) }
        let binMsg = throwsError("bin clash") { _ = try NameRules.validateProjectName("Bin", others: []) }
        check(binMsg.contains("bin"), "bin clash message mentions the bin")
        throwsError("bin clash, other case") { _ = try NameRules.validateProjectName("bIN", others: []) }
        throwsError("bin clash after sanitizing") { _ = try NameRules.validateProjectName(" .Bin. ", others: []) }
        throwsError("case-insensitive duplicate") { _ = try NameRules.validateProjectName("remys", others: ["Remys", "King Tea"]) }
        throwsError("duplicate after sanitizing") { _ = try NameRules.validateProjectName("King  Tea ", others: ["Remys", "King Tea"]) }
        // Same text in composed and decomposed Unicode forms is the same folder on macOS.
        throwsError("Unicode-equivalent duplicate") { _ = try NameRules.validateProjectName("Cafe\u{301}", others: ["Caf\u{e9}"]) }
        throwsError("case + Unicode duplicate") { _ = try NameRules.validateProjectName("CAFÉ", others: ["cafe\u{301}"]) }
        throwsError("too long") { _ = try NameRules.validateProjectName(String(repeating: "x", count: 81), others: []) }
        check(noThrow("80 bytes ok") { try NameRules.validateProjectName(String(repeating: "x", count: 80), others: []) } != nil, "80-byte name accepted")
        check(noThrow("distinct name") { try NameRules.validateProjectName("Remys 2", others: ["Remys"]) } != nil, "distinct name accepted")
        equal(noThrow("slash name") { try NameRules.validateProjectName("Food/Drink", others: []) }, "Food-Drink", "slash can't create a nested path")
    }

    private func testTags() {
        begin("Tags: normalizing and validation")
        equal(NameRules.normalizeTag("Golden Hour"), "golden-hour", "spaces become hyphens, lowercase")
        equal(NameRules.normalizeTag("  wide__angle--shot  "), "wide-angle-shot", "runs of separators collapse")
        equal(NameRules.normalizeTag("wide_angle"), "wide-angle", "underscore becomes hyphen")
        equal(NameRules.normalizeTag("Wide - Angle"), "wide-angle", "mixed separators collapse")
        equal(NameRules.normalizeTag("A/B:C"), "a-b-c", "unsafe characters become separators")
        equal(NameRules.normalizeTag("---"), "", "separators only is empty")
        equal(NameRules.normalizeTag("---foo__bar---"), "foo-bar", "leading/trailing separators dropped")
        for raw in ["  Hero_Shot  ", "hero-shot", "HERO  SHOT"] {
            equal(NameRules.normalizeTag(raw), "hero-shot", "“\(raw)” normalizes to hero-shot")
        }
        equal(NameRules.normalizeTag("Été  Soir"), "été-soir", "non-ASCII letters kept and lowercased")
        equal(NameRules.normalizeTag("en\u{2013}dash"), "en-dash", "typographic dashes become hyphens")
        equal(NameRules.normalizeTag("tab\tnew\nline"), "tab-new-line", "whitespace control characters")
        equal(NameRules.normalizeTag("-.lead.-"), "lead", "leading/trailing hyphens and dots trimmed")
        equal(NameRules.normalizeTag("2024"), "2024", "digits kept")
        for raw in ["Golden Hour", " A_b - C ", "été", "x--y__z"] {
            let once = NameRules.normalizeTag(raw)
            equal(NameRules.normalizeTag(once), once, "normalizing “\(raw)” is idempotent")
        }
        check(!NameRules.normalizeTag("a -- b").contains(" -- "), "a tag can never contain the name separator")
        equal(noThrow("valid tag") { try NameRules.validateTag("Golden Hour", others: ["wide"]) }, "golden-hour", "valid tag normalized")
        throwsError("duplicate after normalization") { _ = try NameRules.validateTag("GOLDEN_hour", others: ["golden-hour"]) }
        throwsError("empty tag") { _ = try NameRules.validateTag(" - _ ", others: []) }
        throwsError("too long tag") { _ = try NameRules.validateTag(String(repeating: "t", count: 49), others: []) }
    }

    private func testFileNames() {
        begin("File names: format, extension, byte-length safety, collisions")
        equal(noThrow("basic") { try NameRules.keptFileName(project: "Remys", tags: ["wide", "food"], originalName: "IMG_1234.JPG") },
              "Remys -- wide -- food -- IMG_1234.JPG", "Project -- tag1 -- tag2 -- original.ext")
        equal(noThrow("no tags") { try NameRules.keptFileName(project: "King Tea", tags: [], originalName: "photo.heic") },
              "King Tea -- photo.heic", "no tags")
        equal(noThrow("multi-dot") { try NameRules.keptFileName(project: "P", tags: ["t"], originalName: "a.b.c.jpeg") },
              "P -- t -- a.b.c.jpeg", "only the last extension is the extension")
        equal(noThrow("no extension") { try NameRules.keptFileName(project: "P", tags: [], originalName: "README") },
              "P -- README", "file without extension")

        let (stem, ext) = NameRules.splitExtension("archive.tar.gz")
        equal(stem, "archive.tar", "stem"); equal(ext, ".gz", "extension keeps its dot")
        equal(NameRules.splitExtension(".hidden").ext, "", "leading-dot name has no extension")
        equal(NameRules.splitExtension("odd.name with space").ext, "", "something with a space is not an extension")

        // Longest possible original name (255 bytes) made of 3-byte characters.
        let longStem = String(repeating: "写", count: 83) // 249 bytes
        let longName = longStem + ".jpeg"                 // 254 bytes
        equal(longName.utf8.count, 254, "fixture is 254 bytes")
        if let kept = noThrow("long original", { try NameRules.keptFileName(project: "Remys", tags: ["wide", "golden-hour"], originalName: longName) }) {
            check(kept.utf8.count <= NameRules.maxFileNameBytes - NameRules.collisionReserveBytes, "long name fits with room for a collision suffix (\(kept.utf8.count) bytes)")
            check(kept.hasPrefix("Remys -- wide -- golden-hour -- 写写"), "project, tags and start of original preserved")
            check(kept.hasSuffix("写.jpeg"), "extension preserved and no character cut in half")
            for attempt in [2, 15, 99999] {
                let c = NameRules.collisionCandidate(kept, attempt: attempt)
                check(c.utf8.count <= NameRules.maxFileNameBytes, "collision \(attempt) still fits")
                check(c.hasSuffix(" (\(attempt)).jpeg"), "collision \(attempt) keeps suffix and extension")
                check(c.hasPrefix("Remys -- wide -- golden-hour -- 写"), "collision \(attempt) keeps the prefix")
            }
        }
        // Emoji (multi-scalar grapheme clusters) are never split.
        let family = "👨‍👩‍👧‍👦"
        let emojiName = String(repeating: family, count: 12) + ".png"
        if let kept = noThrow("emoji original", { try NameRules.keptFileName(project: "Remys", tags: ["a"], originalName: emojiName) }) {
            let keptStem = NameRules.splitExtension(kept).stem
            let tail = keptStem.replacingOccurrences(of: "Remys -- a -- ", with: "")
            check(tail.allSatisfy { String($0) == family }, "emoji clusters kept whole")
            check(kept.utf8.count <= 243, "emoji name fits")
        }
        // Too many long tags: refuse rather than silently dropping tags.
        let manyTags = (0..<6).map { String(repeating: "t", count: 40) + "\($0)" }
        let msg = throwsError("too many tags") { _ = try NameRules.keptFileName(project: "Remys", tags: manyTags, originalName: "IMG_1.jpg") }
        check(msg.contains("too long"), "explains the name is too long")

        equal(noThrow("multi-dot upper") { try NameRules.keptFileName(project: "P", tags: [], originalName: "photo.edit.JPG") },
              "P -- photo.edit.JPG", "multi-dot name keeps its exact extension")
        equal(NameRules.collisionCandidate("P -- photo.edit.JPG", attempt: 2), "P -- photo.edit (2).JPG", "collision suffix goes before the final extension")
        equal(noThrow("double hyphen original") { try NameRules.keptFileName(project: "P", tags: ["t"], originalName: "a -- b.jpg") },
              "P -- t -- a -- b.jpg", "an original containing the separator is kept recognizable")
        // Names are measured in decomposed form too (HFS+ stores names decomposed).
        let accented = String(repeating: "\u{0390}", count: 120) + ".jpg" // 2 bytes composed, 6 decomposed
        if let kept = noThrow("accented original", { try NameRules.keptFileName(project: "Remys", tags: [], originalName: accented) }) {
            check(kept.decomposedStringWithCanonicalMapping.utf8.count <= 243, "name fits even when the file system decomposes it (\(kept.decomposedStringWithCanonicalMapping.utf8.count) bytes)")
            check(kept.hasPrefix("Remys -- \u{0390}") && kept.hasSuffix(".jpg"), "prefix and extension preserved")
        }
        equal(NameRules.byteLength("e\u{301}"), 3, "byte length of a decomposed character")
        equal(NameRules.byteLength("\u{e9}"), 3, "byte length is conservative for a composed character")

        equal(NameRules.collisionCandidate("IMG_1.jpg", attempt: 1), "IMG_1.jpg", "first attempt is the preferred name")
        equal(NameRules.collisionCandidate("IMG_1.jpg", attempt: 2), "IMG_1 (2).jpg", "second attempt")
        equal(NameRules.collisionCandidate("IMG_1.jpg", attempt: 11), "IMG_1 (11).jpg", "suffix increments")
        equal(NameRules.collisionCandidate("noext", attempt: 3), "noext (3)", "no extension")
        let full = String(repeating: "a", count: 251) + ".jpg" // exactly 255 bytes
        let c2 = NameRules.collisionCandidate(full, attempt: 2)
        equal(c2.utf8.count, 255, "255-byte name stays 255 bytes with a suffix")
        check(c2.hasSuffix(" (2).jpg"), "suffix and extension survive truncation")
        equal(NameRules.truncateUTF8("héllo", maxBytes: 2), "h", "truncation never splits a multi-byte character")
    }

    // MARK: Scan

    private func testScanOrdering() {
        begin("Scan: immediate regular image files, deterministic order")
        let src = freshDir("scan")
        let outside = freshDir("scan-outside")
        for name in ["IMG_10.jpg", "IMG_2.jpg", "img_1.JPG", "b.png", "a.heic", "notes.txt", ".hidden.jpg", "._IMG_2.jpg", ".DS_Store", "clip.mov", "data.json", "noext"] {
            Fixtures.write("x", to: path(src, name))
        }
        Fixtures.mkdir(path(src, "Remys"))
        Fixtures.write("x", to: path(src, "Remys", "inner.jpg"))
        Fixtures.mkdir(path(src, "Bin"))
        Fixtures.write("x", to: path(src, "Bin", "binned.jpg"))
        Fixtures.mkdir(path(src, "folder.jpg"))
        Fixtures.write("x", to: path(outside, "target.jpg"))
        symlink(path(outside, "target.jpg"), path(src, "link.jpg"))
        symlink(outside, path(src, "linked-folder.jpg"))
        symlink(path(outside, "nothing-here.jpg"), path(src, "broken-link.jpg"))

        guard let engine = noThrow("engine", { try TriageEngine(sourceFolder: src) }),
              let first = noThrow("scan", { try engine.scan() }) else { return }
        equal(first, ["a.heic", "b.png", "img_1.JPG", "IMG_2.jpg", "IMG_10.jpg"],
              "natural order; no subfolder contents, hidden files, non-images, folders or symlinks")
        for _ in 0..<5 {
            equal((try? engine.scan()) ?? [], first, "repeat scan gives identical order")
        }
        check(TriageEngine.orderedBefore("IMG_2.jpg", "IMG_10.jpg"), "numbers compare numerically")
        check(TriageEngine.orderedBefore("B.png", "b.png") != TriageEngine.orderedBefore("b.png", "B.png"), "case-only difference has a fixed order")
        throwsError("missing folder") { _ = try TriageEngine(sourceFolder: self.path(src, "does-not-exist")) }
        throwsError("file instead of folder") { _ = try TriageEngine(sourceFolder: self.path(src, "notes.txt")) }
    }

    // MARK: Moves

    private func testBinAndUndo() {
        begin("Bin: move, never delete, undo, collisions")
        let src = freshDir("bin")
        Fixtures.write("one", to: path(src, "IMG_1.jpg"))
        Fixtures.write("two", to: path(src, "IMG_2.jpg"))
        let settings = AppSettings.seeded()
        guard let engine = noThrow("engine", { try TriageEngine(sourceFolder: src) }) else { return }
        check(!Fixtures.exists(path(src, "Bin")), "bin folder not created up front")

        guard let r1 = noThrow("bin", { try engine.moveToBin("IMG_1.jpg", settings: settings) }) else { return }
        equal(r1.destDir, path(src, "Bin"), "default bin is inside the photo folder")
        equal(r1.destName, "IMG_1.jpg", "bin keeps the original name")
        check(r1.createdDestDir, "bin folder created lazily")
        equal(Fixtures.read(path(src, "Bin", "IMG_1.jpg")), "one", "content intact in bin")
        check(!Fixtures.exists(path(src, "IMG_1.jpg")), "source gone after move")

        equal(noThrow("undo") { try engine.undo(r1) }, "IMG_1.jpg", "undo restores the original name")
        equal(Fixtures.read(path(src, "IMG_1.jpg")), "one", "content intact after undo")
        check(!Fixtures.exists(path(src, "Bin")), "empty bin folder created by the move is removed on undo")

        // Bin already holds a different file with the same name.
        Fixtures.mkdir(path(src, "Bin"))
        Fixtures.write("EXISTING", to: path(src, "Bin", "IMG_2.jpg"))
        Fixtures.write("EXISTING-2", to: path(src, "Bin", "IMG_2 (2).jpg"))
        guard let r2 = noThrow("bin with collision", { try engine.moveToBin("IMG_2.jpg", settings: settings) }) else { return }
        equal(r2.destName, "IMG_2 (3).jpg", "collision suffix increments past taken names")
        equal(Fixtures.read(path(src, "Bin", "IMG_2.jpg")), "EXISTING", "existing bin file not overwritten")
        equal(Fixtures.read(path(src, "Bin", "IMG_2 (2).jpg")), "EXISTING-2", "second existing bin file not overwritten")
        equal(Fixtures.read(path(src, "Bin", "IMG_2 (3).jpg")), "two", "moved content intact")
        check(!r2.createdDestDir, "existing bin folder is not reported as created")

        // Undo when the original name has been taken in the meantime.
        Fixtures.write("NEWCOMER", to: path(src, "IMG_2.jpg"))
        equal(noThrow("undo onto occupied name") { try engine.undo(r2) }, "IMG_2 (2).jpg", "undo restores under a suffixed name")
        equal(Fixtures.read(path(src, "IMG_2.jpg")), "NEWCOMER", "file occupying the original name is untouched")
        equal(Fixtures.read(path(src, "IMG_2 (2).jpg")), "two", "restored content intact")
        check(Fixtures.exists(path(src, "Bin")), "pre-existing bin folder is kept on undo")

        // Undo when the moved file has disappeared.
        guard let r3 = noThrow("bin again", { try engine.moveToBin("IMG_1.jpg", settings: settings) }) else { return }
        try? FileManager.default.moveItem(atPath: path(r3.destDir, r3.destName), toPath: path(src, "Bin", "elsewhere.jpg"))
        let msg = throwsError("undo of vanished file") { _ = try engine.undo(r3) }
        check(msg.contains("no longer"), "undo failure is explained")
        check(!Fixtures.exists(path(src, "IMG_1.jpg")), "failed undo creates nothing")

        // A file that vanished before the move.
        throwsError("missing source") { _ = try engine.moveToBin("ghost.jpg", settings: settings) }
    }

    private func testKeepAndCollisions() {
        begin("Keep: lazy project folder, naming, collisions, undo")
        let src = freshDir("keep")
        for (name, body) in [("IMG_1.jpg", "one"), ("IMG_2.jpg", "two"), ("IMG_3.jpg", "three")] {
            Fixtures.write(body, to: path(src, name))
        }
        var settings = AppSettings.seeded()
        settings.projects[0].tags = ["wide"]
        let remys = settings.projects[0]
        guard let engine = noThrow("engine", { try TriageEngine(sourceFolder: src) }) else { return }
        equal(Fixtures.list(src), ["IMG_1.jpg", "IMG_2.jpg", "IMG_3.jpg"], "no project folders before first keep")

        guard let r1 = noThrow("keep", { try engine.keep("IMG_1.jpg", project: remys, tags: ["wide", "golden-hour"], settings: settings) }) else { return }
        equal(r1.destDir, path(src, "Remys"), "project folder is inside the photo folder")
        equal(r1.destName, "Remys -- wide -- golden-hour -- IMG_1.jpg", "kept file name")
        check(r1.createdDestDir, "project folder created lazily")
        equal(Fixtures.read(path(r1.destDir, r1.destName)), "one", "kept content intact")
        check(!Fixtures.exists(path(src, "King Tea")) && !Fixtures.exists(path(src, "Hai Hai")), "other project folders not created")

        // Same resulting name twice → suffixes, nothing overwritten.
        Fixtures.write("one-again", to: path(src, "IMG_1.jpg"))
        guard let r2 = noThrow("keep collision", { try engine.keep("IMG_1.jpg", project: remys, tags: ["wide", "golden-hour"], settings: settings) }) else { return }
        equal(r2.destName, "Remys -- wide -- golden-hour -- IMG_1 (2).jpg", "collision gets (2)")
        Fixtures.write("one-third", to: path(src, "IMG_1.jpg"))
        guard let r3 = noThrow("keep collision 2", { try engine.keep("IMG_1.jpg", project: remys, tags: ["wide", "golden-hour"], settings: settings) }) else { return }
        equal(r3.destName, "Remys -- wide -- golden-hour -- IMG_1 (3).jpg", "collision gets (3)")
        equal(Fixtures.read(path(r1.destDir, r1.destName)), "one", "first kept file not overwritten")
        equal(Fixtures.read(path(r2.destDir, r2.destName)), "one-again", "second kept file intact")
        equal(Fixtures.read(path(r3.destDir, r3.destName)), "one-third", "third kept file intact")

        // A folder that happens to have the target file name is not replaced either.
        Fixtures.write("dir-case", to: path(src, "IMG_9.jpg"))
        Fixtures.mkdir(path(src, "Remys", "Remys -- IMG_9.jpg"))
        Fixtures.write("inside", to: path(src, "Remys", "Remys -- IMG_9.jpg", "child.txt"))
        if let rd = noThrow("keep onto a folder name", { try engine.keep("IMG_9.jpg", project: remys, tags: [], settings: settings) }) {
            equal(rd.destName, "Remys -- IMG_9 (2).jpg", "a folder with the target name causes a suffix")
            equal(Fixtures.read(path(src, "Remys", "Remys -- IMG_9.jpg", "child.txt")), "inside", "that folder is untouched")
        }

        // Case-insensitive collision (default macOS volumes ignore case).
        Fixtures.write("lower", to: path(src, "img_2.JPG.tmp"))
        try? FileManager.default.moveItem(atPath: path(src, "img_2.JPG.tmp"), toPath: path(src, "Remys", "remys -- img_2.jpg"))
        guard let r4 = noThrow("keep IMG_2", { try engine.keep("IMG_2.jpg", project: remys, tags: [], settings: settings) }) else { return }
        equal(Fixtures.read(path(src, "Remys", "remys -- img_2.jpg")), "lower", "differently-cased existing file not overwritten")
        equal(Fixtures.read(path(r4.destDir, r4.destName)), "two", "kept content intact beside it")

        // Undo keep; folder that pre-existed this move stays.
        equal(noThrow("undo keep") { try engine.undo(r4) }, "IMG_2.jpg", "undo keep restores original name")
        equal(Fixtures.read(path(src, "IMG_2.jpg")), "two", "content back in the photo folder")
        check(Fixtures.exists(path(src, "Remys")), "non-empty project folder stays")

        // Renaming a project does not touch existing files; new keeps go to the new folder.
        var renamed = remys
        renamed.name = "Remys Bistro"
        let before = Fixtures.list(path(src, "Remys"))
        guard let r5 = noThrow("keep after rename", { try engine.keep("IMG_3.jpg", project: renamed, tags: [], settings: settings) }) else { return }
        equal(r5.destDir, path(src, "Remys Bistro"), "renamed project uses a new folder")
        equal(r5.destName, "Remys Bistro -- IMG_3.jpg", "renamed project uses the new prefix")
        equal(Fixtures.list(path(src, "Remys")), before, "old folder and its files are untouched by a rename")

        // Invalid project/tag values are refused at the last line of defence.
        var evil = remys
        evil.name = "../escape"
        throwsError("path traversal project") { _ = try engine.keep("IMG_2.jpg", project: evil, tags: [], settings: settings) }
        evil.name = ""
        throwsError("empty project") { _ = try engine.keep("IMG_2.jpg", project: evil, tags: [], settings: settings) }
        throwsError("empty tag") { _ = try engine.keep("IMG_2.jpg", project: remys, tags: ["--"], settings: settings) }
        equal(Fixtures.read(path(src, "IMG_2.jpg")), "two", "source untouched by refused keeps")
        check(!Fixtures.exists(path((src as NSString).deletingLastPathComponent, "escape")), "nothing created outside the photo folder")
    }

    private func testDestinationFailuresLeaveSource() {
        begin("Destination can't be written: source stays put")
        let src = freshDir("readonly")
        Fixtures.write("precious", to: path(src, "IMG_1.jpg"))
        let settings = AppSettings.seeded()
        let remys = settings.projects[0]
        guard let engine = noThrow("engine", { try TriageEngine(sourceFolder: src) }) else { return }

        // Read-only project folder and bin folder.
        Fixtures.mkdir(path(src, "Remys"))
        Fixtures.mkdir(path(src, "Bin"))
        chmod(path(src, "Remys"), 0o555)
        chmod(path(src, "Bin"), 0o555)
        if getuid() != 0 {
            let m1 = throwsError("keep into read-only folder") { _ = try engine.keep("IMG_1.jpg", project: remys, tags: [], settings: settings) }
            check(m1.contains("left where it was"), "error says the photo was left in place")
            throwsError("bin into read-only folder") { _ = try engine.moveToBin("IMG_1.jpg", settings: settings) }
            throwsError("copy-mode keep into read-only folder") { _ = try engine.keep("IMG_1.jpg", project: remys, tags: [], settings: settings, forceCopy: true) }
        }
        chmod(path(src, "Remys"), 0o755)
        chmod(path(src, "Bin"), 0o755)
        equal(Fixtures.read(path(src, "IMG_1.jpg")), "precious", "source intact after failed moves")
        equal(Fixtures.list(path(src, "Remys")), [], "nothing left behind in the project folder")
        equal(Fixtures.list(path(src, "Bin")), [], "nothing left behind in the bin")

        // A plain file is squatting on the project folder name.
        Fixtures.write("i am a file", to: path(src, "King Tea"))
        let m2 = throwsError("project name occupied by a file") { _ = try engine.keep("IMG_1.jpg", project: settings.projects[1], tags: [], settings: settings) }
        check(m2.contains("not a folder"), "explains that the name is taken by a non-folder")
        equal(Fixtures.read(path(src, "King Tea")), "i am a file", "squatting file untouched")
        equal(Fixtures.read(path(src, "IMG_1.jpg")), "precious", "source intact")

        // Read-only photo folder: project folder can't be created.
        let locked = freshDir("locked")
        Fixtures.write("precious", to: path(locked, "IMG_1.jpg"))
        if let lockedEngine = noThrow("engine", { try TriageEngine(sourceFolder: locked) }), getuid() != 0 {
            chmod(locked, 0o555)
            throwsError("keep in read-only photo folder") { _ = try lockedEngine.keep("IMG_1.jpg", project: remys, tags: [], settings: settings) }
            throwsError("bin in read-only photo folder") { _ = try lockedEngine.moveToBin("IMG_1.jpg", settings: settings) }
            chmod(locked, 0o755)
            equal(Fixtures.list(locked), ["IMG_1.jpg"], "nothing changed in a read-only photo folder")
        }
    }

    private func testSymlinks() {
        begin("Symbolic links can't redirect moves outside the photo folder")
        let src = freshDir("symlink")
        let outside = freshDir("symlink-outside")
        Fixtures.write("precious", to: path(src, "IMG_1.jpg"))
        Fixtures.write("target", to: path(outside, "real.jpg"))
        let settings = AppSettings.seeded()
        guard let engine = noThrow("engine", { try TriageEngine(sourceFolder: src) }) else { return }

        symlink(outside, path(src, "Remys"))
        let m1 = throwsError("project folder is a symlink") { _ = try engine.keep("IMG_1.jpg", project: settings.projects[0], tags: [], settings: settings) }
        check(m1.contains("symbolic link"), "error names the symbolic link")
        symlink(outside, path(src, "Bin"))
        let m2 = throwsError("bin folder is a symlink") { _ = try engine.moveToBin("IMG_1.jpg", settings: settings) }
        check(m2.contains("symbolic link"), "error names the symbolic link")
        // Dangling link in place of the project folder.
        symlink(path(outside, "nowhere"), path(src, "King Tea"))
        throwsError("dangling symlink project") { _ = try engine.keep("IMG_1.jpg", project: settings.projects[1], tags: [], settings: settings) }

        equal(Fixtures.list(outside), ["real.jpg"], "nothing was written outside the photo folder")
        equal(Fixtures.read(path(src, "IMG_1.jpg")), "precious", "source intact")

        // A symlinked "photo" is never treated as a photo and never moved.
        symlink(path(outside, "real.jpg"), path(src, "linked.jpg"))
        equal((try? engine.scan()) ?? [], ["IMG_1.jpg"], "symlinked image not listed")
        unlink(path(src, "Bin"))
        let m3 = throwsError("moving a symlink") { _ = try engine.moveToBin("linked.jpg", settings: settings) }
        check(m3.contains("not a regular file"), "symlink refused as a source")
        check(Fixtures.exists(path(src, "linked.jpg")), "symlink left in place")
        equal(Fixtures.read(path(outside, "real.jpg")), "target", "link target untouched")

        // Photo folder reached through a symlink is resolved to its real location.
        let alias = path((src as NSString).deletingLastPathComponent, "alias-to-symlink-src")
        symlink(src, alias)
        if let viaLink = noThrow("engine via link", { try TriageEngine(sourceFolder: alias) }) {
            equal(viaLink.sourcePath, src, "photo folder path is canonical")
        }
        unlink(alias)
    }

    private func testCustomBin() {
        begin("Custom bin folder")
        let src = freshDir("custombin-src")
        let bin = freshDir("custombin-bin")
        Fixtures.write("one", to: path(src, "IMG_1.jpg"))
        Fixtures.write("two", to: path(src, "IMG_2.jpg"))
        var settings = AppSettings.seeded()
        settings.binMode = .custom
        settings.customBinPath = bin
        guard let engine = noThrow("engine", { try TriageEngine(sourceFolder: src) }) else { return }
        check(noThrow("checkBin", { try engine.checkBin(settings: settings) }) != nil, "valid custom bin accepted")

        guard let r = noThrow("bin to custom", { try engine.moveToBin("IMG_1.jpg", settings: settings) }) else { return }
        equal(r.destDir, bin, "moved to the custom bin")
        equal(Fixtures.read(path(bin, "IMG_1.jpg")), "one", "content intact")
        check(!Fixtures.exists(path(src, "Bin")), "default bin not created when a custom bin is set")
        equal(noThrow("undo") { try engine.undo(r) }, "IMG_1.jpg", "undo from custom bin")
        check(Fixtures.exists(bin), "custom bin folder is never removed by undo")

        // Missing (e.g. settings from another Mac).
        settings.customBinPath = path(bin, "missing")
        let m1 = throwsError("missing custom bin") { _ = try engine.moveToBin("IMG_1.jpg", settings: settings) }
        check(m1.contains("Preferences"), "tells the user to choose the bin again")
        check(!Fixtures.exists(path(bin, "missing")), "missing custom bin is not auto-created")
        // Bin is the photo folder itself.
        settings.customBinPath = src
        throwsError("bin equals photo folder") { _ = try engine.moveToBin("IMG_1.jpg", settings: settings) }
        // Bin path that passes through a symlink.
        let link = path((bin as NSString).deletingLastPathComponent, "custombin-link")
        symlink(bin, link)
        settings.customBinPath = link
        let m2 = throwsError("bin through symlink") { _ = try engine.moveToBin("IMG_1.jpg", settings: settings) }
        check(m2.contains("symbolic link"), "symlinked bin path refused")
        unlink(link)
        // Bin is a project folder.
        Fixtures.mkdir(path(src, "Remys"))
        settings.customBinPath = path(src, "Remys")
        throwsError("bin equals project folder (check)") { try engine.checkBin(settings: settings) }
        throwsError("bin equals project folder (keep)") { _ = try engine.keep("IMG_2.jpg", project: settings.projects[0], tags: [], settings: settings) }
        // No path at all.
        settings.customBinPath = nil
        throwsError("custom bin without a path") { _ = try engine.moveToBin("IMG_1.jpg", settings: settings) }

        equal(Fixtures.read(path(src, "IMG_1.jpg")), "one", "source 1 intact after refused moves")
        equal(Fixtures.read(path(src, "IMG_2.jpg")), "two", "source 2 intact after refused moves")
        equal(Fixtures.list(bin), [], "custom bin is empty again")
    }

    private func testCopyFallback() {
        begin("Copy-then-remove fallback (used across volumes)")
        let src = freshDir("copy")
        let body = String(repeating: "photo-bytes-", count: 20_000)
        Fixtures.write(body, to: path(src, "IMG_1.jpg"))
        let oldDate = Date(timeIntervalSince1970: 1_500_000_000)
        try? FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: path(src, "IMG_1.jpg"))
        let settings = AppSettings.seeded()
        guard let engine = noThrow("engine", { try TriageEngine(sourceFolder: src) }) else { return }

        Fixtures.mkdir(path(src, "Bin"))
        Fixtures.write("EXISTING", to: path(src, "Bin", "IMG_1.jpg"))
        guard let r = noThrow("copy-mode bin", { try engine.moveToBin("IMG_1.jpg", settings: settings, forceCopy: true) }) else { return }
        equal(r.destName, "IMG_1 (2).jpg", "copy mode also avoids collisions")
        equal(Fixtures.read(path(src, "Bin", "IMG_1.jpg")), "EXISTING", "existing file not overwritten in copy mode")
        equal(Fixtures.read(path(src, "Bin", "IMG_1 (2).jpg")), body, "copied content identical")
        check(!Fixtures.exists(path(src, "IMG_1.jpg")), "source removed only after a complete copy")
        let attrs = try? FileManager.default.attributesOfItem(atPath: path(src, "Bin", "IMG_1 (2).jpg"))
        if let date = attrs?[.modificationDate] as? Date {
            check(abs(date.timeIntervalSince(oldDate)) < 2, "modification date preserved by copy")
        } else {
            check(false, "modification date readable")
        }
        equal(noThrow("copy-mode undo") { try engine.undo(r, forceCopy: true) }, "IMG_1.jpg", "undo works in copy mode")
        equal(Fixtures.read(path(src, "IMG_1.jpg")), body, "content identical after copy-mode round trip")
        equal(Fixtures.list(path(src, "Bin")), ["IMG_1.jpg"], "only the pre-existing file remains in the bin")
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: path(src, "Bin")))?.filter { $0.hasPrefix(".phototriage") } ?? []
        equal(leftovers, [], "no temporary files are left behind")

        // Copy into a read-only folder fails cleanly: no temporary file, source intact.
        if getuid() != 0 {
            chmod(path(src, "Bin"), 0o555)
            throwsError("copy-mode bin into read-only folder") { _ = try engine.moveToBin("IMG_1.jpg", settings: settings, forceCopy: true) }
            chmod(path(src, "Bin"), 0o755)
            equal(Fixtures.read(path(src, "IMG_1.jpg")), body, "source intact after failed copy")
            equal((try? FileManager.default.contentsOfDirectory(atPath: path(src, "Bin")))?.sorted() ?? [], ["IMG_1.jpg"], "failed copy leaves nothing behind")
        }

        begin("Volumes without exclusive rename (exFAT-style): reserve the name, then rename")
        SafeMove.simulateNoExclusiveRename = true
        defer { SafeMove.simulateNoExclusiveRename = false }
        let src2 = freshDir("noexcl")
        Fixtures.write("alpha", to: path(src2, "IMG_1.jpg"))
        Fixtures.mkdir(path(src2, "Bin"))
        Fixtures.write("EXISTING", to: path(src2, "Bin", "IMG_1.jpg"))
        Fixtures.mkdir(path(src2, "Bin", "IMG_1 (2).jpg"))
        guard let engine2 = noThrow("engine", { try TriageEngine(sourceFolder: src2) }) else { return }
        guard let r2 = noThrow("reserved-name bin", { try engine2.moveToBin("IMG_1.jpg", settings: settings) }) else { return }
        equal(r2.destName, "IMG_1 (3).jpg", "taken names (a file and a folder) are skipped")
        equal(Fixtures.read(path(src2, "Bin", "IMG_1.jpg")), "EXISTING", "existing file not overwritten")
        equal(Fixtures.read(path(src2, "Bin", "IMG_1 (3).jpg")), "alpha", "moved content intact")
        check(!Fixtures.exists(path(src2, "IMG_1.jpg")), "source moved")
        Fixtures.write("intruder", to: path(src2, "IMG_1.jpg"))
        equal(noThrow("reserved-name undo") { try engine2.undo(r2) }, "IMG_1 (2).jpg", "undo also avoids the occupied name")
        equal(Fixtures.read(path(src2, "IMG_1.jpg")), "intruder", "intruder untouched")
        equal(Fixtures.read(path(src2, "IMG_1 (2).jpg")), "alpha", "restored content intact")
        // Copy mode on such a volume.
        guard let r3 = noThrow("reserved-name copy", { try engine2.moveToBin("IMG_1 (2).jpg", settings: settings, forceCopy: true) }) else { return }
        equal(Fixtures.read(path(src2, "Bin", r3.destName)), "alpha", "copy + reservation keeps content")
        equal(Fixtures.read(path(src2, "Bin", "IMG_1.jpg")), "EXISTING", "existing file still not overwritten")
        if getuid() != 0 {
            Fixtures.write("beta", to: path(src2, "IMG_5.jpg"))
            chmod(path(src2, "Bin"), 0o555)
            throwsError("reserved-name move into read-only folder") { _ = try engine2.moveToBin("IMG_5.jpg", settings: settings) }
            chmod(path(src2, "Bin"), 0o755)
            equal(Fixtures.read(path(src2, "IMG_5.jpg")), "beta", "source intact")
            check(!Fixtures.exists(path(src2, "Bin", "IMG_5.jpg")), "no empty placeholder left behind")
        }
    }

    // MARK: Session

    private func testSession() {
        begin("Session: queue, counters, skip, undo")
        let src = freshDir("session")
        for name in ["a.jpg", "b.jpg", "c.jpg", "d.jpg", "e.jpg"] {
            Fixtures.write("content-\(name)", to: path(src, name))
        }
        let settings = AppSettings.seeded()
        guard let engine = noThrow("engine", { try TriageEngine(sourceFolder: src) }),
              let s = noThrow("session", { try TriageSession(engine: engine) }) else { return }
        equal(s.queue, ["a.jpg", "b.jpg", "c.jpg", "d.jpg", "e.jpg"], "initial queue")
        equal(s.total, 5, "total"); equal(s.position, 1, "position starts at 1")
        check(s.undoTitle == nil, "nothing to undo at start")
        throwsError("undo with empty history") { _ = try s.undo() }

        _ = noThrow("bin a") { try s.binCurrent(settings: settings) }
        equal(s.current, "b.jpg", "advances after bin"); equal(s.binnedCount, 1, "binned count")
        s.skip()
        equal(s.current, "c.jpg", "advances after skip"); equal(s.skippedCount, 1, "skipped count")
        _ = noThrow("keep c") { try s.keepCurrent(project: settings.projects[1], tags: ["tea"], settings: settings) }
        equal(s.current, "d.jpg", "advances after keep"); equal(s.keptCount, 1, "kept count")
        equal(s.total, 5, "total is stable"); equal(s.position, 4, "position counts everything seen")
        check(Fixtures.exists(path(src, "King Tea", "King Tea -- tea -- c.jpg")), "kept file in project folder")
        check(Fixtures.exists(path(src, "b.jpg")), "skipped file stays in the photo folder")

        // Undo keep → c is current again, in its old place.
        _ = noThrow("undo keep") { try s.undo() }
        equal(s.current, "c.jpg", "undo keep returns to that photo")
        equal(s.queue, ["b.jpg", "c.jpg", "d.jpg", "e.jpg"], "queue order restored")
        equal(s.keptCount, 0, "kept count restored")
        equal(Fixtures.read(path(src, "c.jpg")), "content-c.jpg", "file restored")
        // Undo skip → back on b.
        _ = noThrow("undo skip") { try s.undo() }
        equal(s.current, "b.jpg", "undo skip returns to the skipped photo")
        // Undo bin → a back at the front.
        _ = noThrow("undo bin") { try s.undo() }
        equal(s.current, "a.jpg", "undo bin returns to that photo")
        equal(s.queue, ["a.jpg", "b.jpg", "c.jpg", "d.jpg", "e.jpg"], "queue fully restored")
        equal(s.binnedCount, 0, "binned count restored"); equal(s.position, 1, "position restored")
        check(s.undoTitle == nil, "history empty again")

        // Undo with the original name occupied: restored under a new name, reported.
        _ = noThrow("bin a") { try s.binCurrent(settings: settings) }
        Fixtures.write("intruder", to: path(src, "a.jpg"))
        if let result = noThrow("undo with collision", { try s.undo() }) {
            equal(s.current, "a (2).jpg", "restored photo is current under its new name")
            check(result.renamedNote != nil, "the rename is reported to the user")
            equal(Fixtures.read(path(src, "a.jpg")), "intruder", "intruder untouched")
            equal(Fixtures.read(path(src, "a (2).jpg")), "content-a.jpg", "restored content intact")
        }

        // File removed behind the app's back: error, dropped from queue, nothing else moves.
        s.skip() // past "a (2).jpg"
        equal(s.current, "b.jpg", "on b")
        unlink(path(src, "b.jpg"))
        let msg = throwsError("bin of vanished file") { _ = try s.binCurrent(settings: settings) }
        check(msg.contains("no longer"), "vanished file is explained")
        equal(s.current, "c.jpg", "queue moves on to the next photo")
        equal(s.binnedCount, 0, "failed bin isn't counted")

        // Failed undo is reported and consumed; older entries remain undoable.
        _ = noThrow("bin c") { try s.binCurrent(settings: settings) }
        _ = noThrow("bin d") { try s.binCurrent(settings: settings) }
        unlink(path(src, "Bin", "d.jpg"))
        throwsError("undo of vanished binned file") { _ = try s.undo() }
        equal(noThrow("older undo still works") { try s.undo().message } ?? "", "Put back “c.jpg”", "older entry still undoable")

        // go back / end of queue
        s.goBack()
        equal(s.current, "a (2).jpg", "left arrow returns to a skipped photo")
        while s.current != nil { s.skip() }
        check(s.isAtEnd, "end reached by skipping")
        check(!s.queue.isEmpty, "skipped photos remain in the queue")
        s.restart()
        equal(s.index, 0, "review skipped restarts at the first remaining photo")

        // New folder → new session with fresh counters and no undo history.
        if let s2 = noThrow("second session", { try TriageSession(engine: engine) }) {
            equal(s2.keptCount + s2.binnedCount + s2.skippedCount, 0, "counters start at zero for a new session")
            check(s2.undoTitle == nil, "undo history starts empty for a new session")
            check(!s2.queue.contains("Bin"), "bin folder is never queued")
        }
    }

    // MARK: Settings

    private func locator(_ dir: String, beside: Bool = true) -> SettingsLocator {
        SettingsLocator(besideAppDir: beside ? URL(fileURLWithPath: path(dir, "beside")) : nil,
                        besideAppProblem: beside ? nil : "test: not writable.",
                        appSupportDir: URL(fileURLWithPath: path(dir, "support")))
    }

    private func testSettingsRoundTrip() {
        begin("Settings: defaults, save/load round trip, export/import")
        let dir = freshDir("settings")
        Fixtures.mkdir(path(dir, "beside"))
        let store = SettingsStore(locator: locator(dir))
        equal(store.settings.projects.map { $0.name }, ["Remys", "King Tea", "Hai Hai"], "first run is seeded")
        check(!store.settings.setupDone, "setup is not done on first run")
        check(store.loadProblem == nil, "no problem on first run")
        equal(store.fileURL.path, path(dir, "beside", "Photo Triage Settings.json"), "default location is beside the app")
        check(!Fixtures.exists(store.fileURL.path), "nothing is written until something changes")
        check(noThrow("seed validates", { try AppSettings.seeded().validate() }) != nil, "seed settings are valid")

        _ = noThrow("update") {
            try store.update { s in
                s.setupDone = true
                s.projects[0].tags = ["golden-hour", "wide"]
                s.projects.append(Project(name: "Été Café", tags: ["été"]))
                s.binMode = .custom
                s.customBinPath = "/Volumes/Photos/Bin"
                s.lastSourceFolder = "/Users/someone/Pictures"
                s.lastProjectID = s.projects[1].id
            }
        }
        check(Fixtures.exists(store.fileURL.path), "settings file written")
        let text = Fixtures.read(store.fileURL.path) ?? ""
        check(text.contains("\"Été Café\""), "file is readable JSON text with names as typed")
        check((try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil, "file parses as JSON")

        let reloaded = SettingsStore(locator: locator(dir))
        check(reloaded.loadProblem == nil, "reload has no problem")
        check(reloaded.settings == store.settings, "round trip preserves every field")
        check(reloaded.settings.setupDone, "explicit Done persists")

        // Encode/decode symmetry at the model level.
        if let data = noThrow("encode", { try store.settings.encode() }),
           let back = noThrow("decode", { try AppSettings.decode(data) }) {
            check(back == store.settings, "encode → decode is lossless")
        }
        // Invalid updates are rejected and neither memory nor disk changes.
        let beforeText = Fixtures.read(store.fileURL.path)
        throwsError("update to duplicate project") { try store.update { $0.projects.append(Project(name: "remys")) } }
        throwsError("update to bin-clashing project") { try store.update { $0.projects[0].name = "Bin" } }
        throwsError("update to non-normalized tag") { try store.update { $0.projects[0].tags.append("Not Normal") } }
        equal(store.settings.projects.count, 4, "rejected update not applied in memory")
        check(Fixtures.read(store.fileURL.path) == beforeText, "rejected update not written")

        // Export drops machine-specific state; import validates first.
        let exportPath = path(dir, "export.json")
        _ = noThrow("export") { try store.exportSettings(to: URL(fileURLWithPath: exportPath)) }
        if let imported = noThrow("read export", { try SettingsStore.readImport(from: URL(fileURLWithPath: exportPath)) }) {
            check(imported.lastSourceFolder == nil, "export leaves out the last photo folder")
            equal(imported.projects.map { $0.name }, store.settings.projects.map { $0.name }, "export carries projects")
            equal(imported.projects[0].tags, ["golden-hour", "wide"], "export carries tags")

            let dir2 = freshDir("settings-import")
            Fixtures.mkdir(path(dir2, "beside"))
            let other = SettingsStore(locator: locator(dir2))
            _ = noThrow("set local folder") { try other.update { $0.lastSourceFolder = "/local/photos" } }
            _ = noThrow("apply import") { try other.applyImport(imported) }
            equal(other.settings.projects.map { $0.name }, store.settings.projects.map { $0.name }, "import replaces projects")
            equal(other.settings.lastSourceFolder, "/local/photos", "import keeps this Mac's last folder")
            equal(other.settings.customBinPath, "/Volumes/Photos/Bin", "custom bin path travels (may need re-choosing)")
        }
        let badImport = path(dir, "bad-import.json")
        Fixtures.write("{\"version\":1,\"projects\":[{\"name\":\"A\"},{\"name\":\"a\"}]}", to: badImport)
        throwsError("import with duplicate projects") { _ = try SettingsStore.readImport(from: URL(fileURLWithPath: badImport)) }
        Fixtures.write("not json", to: badImport)
        throwsError("import of non-JSON") { _ = try SettingsStore.readImport(from: URL(fileURLWithPath: badImport)) }
        // Hand-written minimal file without ids is accepted and given ids.
        Fixtures.write("{\"version\":1,\"projects\":[{\"name\":\"Solo\",\"tags\":[\"x\"]}]}", to: badImport)
        if let minimal = noThrow("minimal import", { try SettingsStore.readImport(from: URL(fileURLWithPath: badImport)) }) {
            check(!minimal.projects[0].id.isEmpty, "missing project id is generated")
            check(!minimal.setupDone, "missing setupDone defaults to false")
        }
    }

    private func testCorruptAndInvalidSettings() {
        begin("Settings: corrupt or invalid files are surfaced and preserved")
        let cases: [(label: String, body: String, expect: String)] = [
            ("truncated JSON", "{\"version\": 1, \"projects\": [", "not valid JSON"),
            ("garbage bytes", "\u{1}\u{2}hello", "not valid JSON"),
            ("empty file", "", "not valid JSON"),
            ("wrong top-level type", "[1,2,3]", "wrong type"),
            ("missing projects", "{\"version\":1}", "projects"),
            ("missing version", "{\"projects\":[]}", "version"),
            ("wrong value type", "{\"version\":\"one\",\"projects\":[]}", "wrong type"),
            ("newer format", "{\"version\":99,\"projects\":[]}", "newer version"),
            ("zero version", "{\"version\":0,\"projects\":[]}", "version"),
            ("duplicate projects by case", "{\"version\":1,\"projects\":[{\"id\":\"1\",\"name\":\"Remys\"},{\"id\":\"2\",\"name\":\"REMYS\"}]}", "already exists"),
            ("project named like the bin", "{\"version\":1,\"projects\":[{\"id\":\"1\",\"name\":\"bin\"}]}", "bin"),
            ("empty project name", "{\"version\":1,\"projects\":[{\"id\":\"1\",\"name\":\"  \"}]}", "empty"),
            ("project with a path separator", "{\"version\":1,\"projects\":[{\"id\":\"1\",\"name\":\"a/b\"}]}", "folder name"),
            ("project path traversal", "{\"version\":1,\"projects\":[{\"id\":\"1\",\"name\":\"..\"}]}", "empty"),
            ("non-normalized tag", "{\"version\":1,\"projects\":[{\"id\":\"1\",\"name\":\"A\",\"tags\":[\"Golden Hour\"]}]}", "normalized"),
            ("duplicate tag", "{\"version\":1,\"projects\":[{\"id\":\"1\",\"name\":\"A\",\"tags\":[\"x\",\"x\"]}]}", "twice"),
            ("duplicate ids", "{\"version\":1,\"projects\":[{\"id\":\"1\",\"name\":\"A\"},{\"id\":\"1\",\"name\":\"B\"}]}", "same id"),
            ("custom bin without path", "{\"version\":1,\"projects\":[],\"binMode\":\"custom\"}", "custom folder"),
            ("relative custom bin", "{\"version\":1,\"projects\":[],\"binMode\":\"custom\",\"customBinPath\":\"relative/bin\"}", "custom folder"),
            ("unknown bin mode", "{\"version\":1,\"projects\":[],\"binMode\":\"shredder\"}", "Not a valid")
        ]
        for c in cases {
            let dir = freshDir("corrupt")
            Fixtures.mkdir(path(dir, "beside"))
            let file = path(dir, "beside", SettingsLocator.fileName)
            Fixtures.write(c.body, to: file)
            let store = SettingsStore(locator: locator(dir))
            guard let problem = store.loadProblem else {
                check(false, "\(c.label): should be reported as a problem")
                continue
            }
            check(problem.reason.localizedCaseInsensitiveContains(c.expect), "\(c.label): reason mentions “\(c.expect)” (got: \(problem.reason))")
            equal(problem.url.path, file, "\(c.label): problem names the file")
            equal(store.settings.projects.count, 3, "\(c.label): app can still run on defaults in memory")
            // Saving must be refused while the unreadable file is in place.
            throwsError("\(c.label): save refused") { try store.update { $0.setupDone = true } }
            throwsError("\(c.label): relocate refused") { try store.relocate(to: .applicationSupport) }
            check(Fixtures.read(file) == c.body, "\(c.label): file left byte-for-byte unchanged")
            check(!store.settings.setupDone, "\(c.label): refused change not applied")
        }

        // Explicit "set aside and start fresh" keeps the old bytes under a new name.
        let dir = freshDir("corrupt-fresh")
        Fixtures.mkdir(path(dir, "beside"))
        let file = path(dir, "beside", SettingsLocator.fileName)
        let original = "{ this is not json at all"
        Fixtures.write(original, to: file)
        let store = SettingsStore(locator: locator(dir))
        check(store.loadProblem != nil, "corrupt file detected")
        if let kept = noThrow("set aside", { try store.startFreshPreservingUnreadableFile() }) {
            check(kept.lastPathComponent.contains("unreadable"), "preserved copy is clearly named")
            equal(Fixtures.read(kept.path), original, "preserved copy has the original bytes")
            check(!Fixtures.exists(file), "original name is free again")
            check(store.loadProblem == nil, "problem cleared")
            _ = noThrow("save after reset") { try store.update { $0.setupDone = true } }
            check((Fixtures.read(file) ?? "").contains("\"setupDone\" : true"), "fresh settings saved afterwards")
            equal(Fixtures.read(kept.path), original, "preserved copy still intact after saving")
            equal(Fixtures.list(path(dir, "beside")).count, 2, "exactly two files: new settings and preserved copy")
        }
    }

    private func testSettingsLocation() {
        begin("Settings location: beside the app, fallback, relocation, never inside a bundle")
        // No file anywhere + writable folder beside app → beside app.
        let dir = freshDir("location")
        Fixtures.mkdir(path(dir, "beside"))
        equal(locator(dir).resolve().kind, .besideApp, "new settings go beside the app when possible")
        equal(locator(dir, beside: false).resolve().kind, .applicationSupport, "fallback to Application Support")
        // Existing file in Application Support is used rather than starting over.
        Fixtures.mkdir(path(dir, "support"))
        let seeded = (try? AppSettings.seeded().encode()) ?? Data()
        FileManager.default.createFile(atPath: path(dir, "support", SettingsLocator.fileName), contents: seeded)
        equal(locator(dir).resolve().kind, .applicationSupport, "existing Application Support file is found")
        // A file beside the app wins (portable copy).
        FileManager.default.createFile(atPath: path(dir, "beside", SettingsLocator.fileName), contents: seeded)
        equal(locator(dir).resolve().kind, .besideApp, "file beside the app wins")

        // Locator built from a bundle path.
        let appDir = freshDir("location-app")
        Fixtures.mkdir(path(appDir, "Photo Triage.app"))
        let made = SettingsLocator.make(bundlePath: path(appDir, "Photo Triage.app"), appSupportDir: URL(fileURLWithPath: path(appDir, "support")))
        equal(made.besideAppDir?.path, appDir, "beside-app folder is the folder containing the .app")
        equal(made.resolve().url.path, path(appDir, "Photo Triage Settings.json"), "settings file name and place")
        check(!made.resolve().url.path.contains(".app/"), "settings path is outside the bundle")
        let translocated = SettingsLocator.make(bundlePath: "/private/var/folders/xx/T/AppTranslocation/ABCD/d/Photo Triage.app",
                                                appSupportDir: URL(fileURLWithPath: path(appDir, "support")))
        check(translocated.besideAppDir == nil, "translocated app doesn't store settings beside itself")
        check((translocated.besideAppProblem ?? "").contains("Translocation"), "translocation is explained")
        let nested = SettingsLocator.make(bundlePath: path(appDir, "Outer.app/Contents/Resources/Photo Triage.app"),
                                          appSupportDir: URL(fileURLWithPath: path(appDir, "support")))
        check(nested.besideAppDir == nil, "never beside the app when that is inside another bundle")
        if getuid() != 0 {
            let ro = freshDir("location-readonly")
            Fixtures.mkdir(path(ro, "Photo Triage.app"))
            chmod(ro, 0o555)
            let roLocator = SettingsLocator.make(bundlePath: path(ro, "Photo Triage.app"), appSupportDir: URL(fileURLWithPath: path(appDir, "support2")))
            check(roLocator.besideAppDir == nil, "read-only folder beside the app → fallback")
            check((roLocator.besideAppProblem ?? "").contains("not writable"), "fallback reason is explained")
            let roStore = SettingsStore(locator: roLocator)
            equal(roStore.kind, .applicationSupport, "store uses Application Support fallback")
            check(roStore.locationDescription.contains("not writable"), "location text shown in the UI explains why")
            _ = noThrow("save in fallback") { try roStore.update { $0.setupDone = true } }
            check(Fixtures.exists(path(appDir, "support2", SettingsLocator.fileName)), "fallback file written")
            equal(Fixtures.list(ro), ["Photo Triage.app"], "nothing written beside a read-only app")
            chmod(ro, 0o755)
        }
        check(SettingsLocator.isInsideBundle("/Applications/Photo Triage.app/Contents/Resources/x.json"), "bundle paths are recognised")
        check(!SettingsLocator.isInsideBundle("/Applications/Photo Triage Settings.json"), "path beside the app is not inside it")

        // Writing inside a bundle is refused outright.
        let bundleDir = freshDir("location-bundle")
        Fixtures.mkdir(path(bundleDir, "Fake.app/Contents"))
        let inBundle = SettingsStore(locator: SettingsLocator(besideAppDir: URL(fileURLWithPath: path(bundleDir, "Fake.app/Contents")),
                                                              besideAppProblem: nil,
                                                              appSupportDir: URL(fileURLWithPath: path(bundleDir, "support"))))
        let m = throwsError("write inside bundle") { try inBundle.update { $0.setupDone = true } }
        check(m.contains("bundle"), "refusal mentions the bundle")
        equal(Fixtures.list(path(bundleDir, "Fake.app/Contents")), [], "nothing written inside the bundle")
        throwsError("export into bundle") { try inBundle.exportSettings(to: URL(fileURLWithPath: self.path(bundleDir, "Fake.app/Contents/e.json"))) }

        // Relocation in both directions, never overwriting.
        let rel = freshDir("relocate")
        Fixtures.mkdir(path(rel, "beside"))
        let store = SettingsStore(locator: locator(rel))
        _ = noThrow("initial save") { try store.update { $0.projects[0].tags = ["moved"] } }
        _ = noThrow("relocate to support") { try store.relocate(to: .applicationSupport) }
        equal(store.kind, .applicationSupport, "now in Application Support")
        check(!Fixtures.exists(path(rel, "beside", SettingsLocator.fileName)), "old file removed after a verified move")
        check(Fixtures.exists(path(rel, "support", SettingsLocator.fileName)), "new file present")
        equal(SettingsStore(locator: locator(rel)).settings.projects[0].tags, ["moved"], "relocated settings load on next launch")
        Fixtures.write("someone else's file", to: path(rel, "beside", SettingsLocator.fileName))
        let rm = throwsError("relocate onto existing file") { try store.relocate(to: .besideApp) }
        check(rm.contains("already exists"), "existing target is not overwritten")
        equal(Fixtures.read(path(rel, "beside", SettingsLocator.fileName)), "someone else's file", "existing target untouched")
        unlink(path(rel, "beside", SettingsLocator.fileName))
        _ = noThrow("relocate back") { try store.relocate(to: .besideApp) }
        equal(store.kind, .besideApp, "back beside the app")
        check(!Fixtures.exists(path(rel, "support", SettingsLocator.fileName)), "support copy removed")
        let noBeside = SettingsStore(locator: locator(freshDir("relocate-nobeside"), beside: false))
        throwsError("relocate beside app when unavailable") { try noBeside.relocate(to: .besideApp) }
    }

    // MARK: Images

    private func testImageDecoding() {
        begin("Image decoding: failures don't block triage")
        let src = freshDir("images")
        check(Fixtures.writePNG(to: path(src, "good.png"), width: 300, height: 200), "fixture PNG written")
        Fixtures.write("this is not a jpeg", to: path(src, "broken.jpg"))
        FileManager.default.createFile(atPath: path(src, "empty.png"), contents: Data())
        if let good = ImageLoader.load(path: path(src, "good.png"), maxPixel: 2000) {
            equal(good.pixelWidth, 300, "decoded width"); equal(good.pixelHeight, 200, "decoded height")
        } else {
            check(false, "valid PNG decodes")
        }
        if let small = ImageLoader.load(path: path(src, "good.png"), maxPixel: 100) {
            check(max(small.image.width, small.image.height) <= 100, "preview is downsampled")
            equal(small.pixelWidth, 300, "reported size is the original size")
        }
        check(ImageLoader.load(path: path(src, "broken.jpg"), maxPixel: 2000) == nil, "corrupt image reports failure instead of crashing")
        check(ImageLoader.load(path: path(src, "empty.png"), maxPixel: 2000) == nil, "empty image reports failure")
        check(ImageLoader.load(path: path(src, "missing.png"), maxPixel: 2000) == nil, "missing image reports failure")

        let settings = AppSettings.seeded()
        guard let engine = noThrow("engine", { try TriageEngine(sourceFolder: src) }),
              let s = noThrow("session", { try TriageSession(engine: engine) }) else { return }
        equal(s.queue, ["broken.jpg", "empty.png", "good.png"], "undecodable images are still queued")
        _ = noThrow("bin broken") { try s.binCurrent(settings: settings) }
        check(Fixtures.exists(path(src, "Bin", "broken.jpg")), "undecodable image can be binned")
        _ = noThrow("keep empty") { try s.keepCurrent(project: settings.projects[2], tags: [], settings: settings) }
        check(Fixtures.exists(path(src, "Hai Hai", "Hai Hai -- empty.png")), "undecodable image can be kept")
        s.skip()
        check(s.isAtEnd, "undecodable images can be skipped past")
    }
}
