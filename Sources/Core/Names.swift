import Foundation

/// A user-facing error. Every failure in the app is surfaced with one of these messages.
struct TriageError: Error, LocalizedError, Equatable, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
    var description: String { message }
}

func describe(_ error: Error) -> String {
    if let e = error as? TriageError { return e.message }
    return (error as NSError).localizedDescription
}

/// All naming rules live here so they can be tested without any UI.
enum NameRules {
    /// Longest file name (one path component) accepted by APFS / HFS+ / exFAT, in UTF-8 bytes.
    static let maxFileNameBytes = 255
    static let maxProjectNameBytes = 80
    static let maxTagBytes = 48
    /// Bytes kept free in a generated name so a collision suffix such as " (12345)" always fits.
    static let collisionReserveBytes = 12
    /// The original file's stem is never shortened below this many bytes (or its own length).
    static let minOriginalStemBytes = 24
    static let separator = " -- "
    static let defaultBinFolderName = "Bin"
    static let maxCollisionAttempts = 100_000

    private static let forbiddenInNames: Set<Character> = ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]
    private static let tagSeparators: Set<Character> = ["-", "_", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2212}"]

    /// True for control characters, line/paragraph separators and stand-alone invisible
    /// formatting characters (such as bidirectional overrides, which can disguise a name).
    /// Only the first scalar is examined: joiners and tag characters *inside* an emoji or
    /// a letter cluster are legitimate and are kept.
    private static func isControl(_ ch: Character) -> Bool {
        guard let first = ch.unicodeScalars.first else { return false }
        switch first.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned:
            return true
        default:
            return false
        }
    }

    // MARK: Path components (project names)

    /// Turns arbitrary text into a safe single path component:
    /// no path separators, no characters that other file systems reject, no control
    /// characters, no leading dot (hidden file) and no leading/trailing spaces or dots.
    static func sanitizeComponent(_ raw: String) -> String {
        var out = ""
        var lastWasSpace = false
        for ch in raw.precomposedStringWithCanonicalMapping {
            var c = ch
            if isControl(ch) || ch.isNewline || ch.isWhitespace { c = " " }
            else if forbiddenInNames.contains(ch) { c = "-" }
            if c == " " {
                if lastWasSpace { continue }
                lastWasSpace = true
            } else {
                lastWasSpace = false
            }
            out.append(c)
        }
        return trim(out, [" ", "."])
    }

    private static func trim(_ s: String, _ chars: Set<Character>) -> String {
        var sub = Substring(s)
        while let f = sub.first, chars.contains(f) { sub.removeFirst() }
        while let l = sub.last, chars.contains(l) { sub.removeLast() }
        return String(sub)
    }

    /// Key used to decide whether two names would be the same folder on a
    /// case-insensitive, normalization-insensitive volume (the macOS default).
    static func comparisonKey(_ name: String) -> String {
        name.decomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive], locale: nil)
            .decomposedStringWithCanonicalMapping
    }

    /// Validates a project name typed by the user. Returns the sanitized name to store.
    /// `others` are the names of all *other* projects.
    static func validateProjectName(_ raw: String, others: [String]) throws -> String {
        let name = sanitizeComponent(raw)
        if name.isEmpty {
            throw TriageError("A project name can't be empty (or consist only of spaces, dots or symbols).")
        }
        if name.utf8.count > maxProjectNameBytes {
            throw TriageError("The project name “\(name)” is too long. Keep it under \(maxProjectNameBytes) bytes so file names stay valid.")
        }
        let key = comparisonKey(name)
        if key == comparisonKey(defaultBinFolderName) {
            throw TriageError("“\(name)” can't be used as a project name because it would share a folder with the default bin folder (“\(defaultBinFolderName)”).")
        }
        if let clash = others.first(where: { comparisonKey($0) == key }) {
            throw TriageError("A project named “\(clash)” already exists. Project names must differ by more than upper/lower case because each one is a folder.")
        }
        return name
    }

    // MARK: Tags

    /// Canonical tag form: lowercase; any run of whitespace, hyphens, underscores or
    /// characters that are unsafe in file names becomes a single hyphen; no leading or
    /// trailing hyphens or dots. Returns "" when nothing usable is left.
    static func normalizeTag(_ raw: String) -> String {
        var out = ""
        var pendingHyphen = false
        for ch in raw.precomposedStringWithCanonicalMapping.lowercased() {
            let isSep = ch.isWhitespace || ch.isNewline || isControl(ch)
                || tagSeparators.contains(ch) || forbiddenInNames.contains(ch) || ch == ","
            if isSep {
                pendingHyphen = !out.isEmpty
                continue
            }
            if pendingHyphen { out.append("-"); pendingHyphen = false }
            out.append(ch)
        }
        return trim(out, ["-", "."])
    }

    /// Validates a tag typed by the user. Returns the normalized tag.
    /// `others` are the other tags already in the same catalogue.
    static func validateTag(_ raw: String, others: [String]) throws -> String {
        let tag = try validateTagShape(raw)
        if others.contains(where: { normalizeTag($0) == tag }) {
            throw TriageError("The tag “\(tag)” already exists for this project (tags are compared after normalizing to lowercase-with-hyphens).")
        }
        return tag
    }

    /// Normalizes and checks length/emptiness only (no uniqueness check).
    static func validateTagShape(_ raw: String) throws -> String {
        let tag = normalizeTag(raw)
        if tag.isEmpty {
            throw TriageError("A tag needs at least one letter or digit.")
        }
        if tag.utf8.count > maxTagBytes {
            throw TriageError("The tag “\(tag)” is too long. Keep tags under \(maxTagBytes) bytes.")
        }
        return tag
    }

    // MARK: File names

    /// Splits "name.ext" into ("name", ".ext"). The extension is preserved exactly.
    /// Anything that doesn't look like a real extension is treated as part of the stem.
    static func splitExtension(_ fileName: String) -> (stem: String, ext: String) {
        guard let dot = fileName.lastIndex(of: "."), dot != fileName.startIndex else {
            return (fileName, "")
        }
        let ext = String(fileName[dot...])
        let body = ext.dropFirst()
        if body.isEmpty || ext.utf8.count > 17 || body.contains(where: { $0.isWhitespace }) {
            return (fileName, "")
        }
        return (String(fileName[..<dot]), ext)
    }

    /// Conservative size of a name on disk: the larger of its UTF-8 length as written and
    /// in decomposed (NFD) form. APFS counts the bytes as written; HFS+ stores names
    /// decomposed. Staying within the limit by this measure fits both.
    static func byteLength(_ s: String) -> Int {
        max(s.utf8.count, s.decomposedStringWithCanonicalMapping.utf8.count)
    }

    /// Longest prefix of `s` (cut on whole characters, never inside one) whose
    /// `byteLength` fits in `maxBytes`.
    static func truncateUTF8(_ s: String, maxBytes: Int) -> String {
        if byteLength(s) <= maxBytes { return s }
        var out = ""
        var used = 0
        for ch in s {
            let n = byteLength(String(ch))
            if used + n > maxBytes { break }
            out.append(ch)
            used += n
        }
        while let l = out.last, l == " " || l == "." { out.removeLast() }
        return out
    }

    /// The original name as it will appear inside a generated name. A name read from disk
    /// is already valid, so this only guards against separators and control characters.
    static func sanitizeOriginalStem(_ stem: String) -> String {
        var out = ""
        for ch in stem {
            out.append((ch == "/" || isControl(ch) || ch.isNewline) ? "_" : ch)
        }
        return out
    }

    /// Builds `Project -- tag1 -- tag2 -- original.ext`.
    /// The extension is preserved exactly; only the original stem may be shortened, and
    /// never below `minOriginalStemBytes`. If the name still can't fit this throws
    /// instead of silently dropping tags.
    static func keptFileName(project: String, tags: [String], originalName: String) throws -> String {
        let (rawStem, ext) = splitExtension(originalName)
        let stem = sanitizeOriginalStem(rawStem)
        let prefix = ([project] + tags).joined(separator: separator) + separator
        let budget = maxFileNameBytes - collisionReserveBytes - byteLength(ext) - byteLength(prefix)
        let needed = min(byteLength(stem), minOriginalStemBytes)
        if budget < needed || budget < 1 {
            throw TriageError("The file name would be too long with these tags. Remove a tag or two and try again.")
        }
        let fitted = truncateUTF8(stem, maxBytes: budget)
        if fitted.isEmpty {
            throw TriageError("The file name would be too long with these tags. Remove a tag or two and try again.")
        }
        return prefix + fitted + ext
    }

    /// Candidate destination name for the given attempt. Attempt 1 is the preferred name;
    /// attempt n adds " (n)" before the extension. Always fits in `maxFileNameBytes`.
    static func collisionCandidate(_ preferred: String, attempt: Int) -> String {
        // A name that already exists on disk (a binned or restored photo) is used as is.
        if attempt <= 1 && preferred.utf8.count <= maxFileNameBytes { return preferred }
        let (stem, ext) = splitExtension(preferred)
        let suffix = attempt <= 1 ? "" : " (\(attempt))"
        let budget = maxFileNameBytes - byteLength(ext) - suffix.utf8.count
        var fitted = truncateUTF8(stem, maxBytes: max(budget, 1))
        if fitted.isEmpty { fitted = "_" }
        return fitted + suffix + ext
    }
}
