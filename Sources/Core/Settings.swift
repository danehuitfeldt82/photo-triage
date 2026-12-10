import Foundation

struct Project: Codable, Equatable {
    var id: String
    var name: String
    var tags: [String]

    init(id: String = UUID().uuidString, name: String, tags: [String] = []) {
        self.id = id
        self.name = name
        self.tags = tags
    }

    enum CodingKeys: String, CodingKey { case id, name, tags }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawID = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        id = rawID.isEmpty ? UUID().uuidString : rawID
        name = try c.decode(String.self, forKey: .name)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    }
}

enum BinMode: String, Codable {
    case insideSource
    case custom
}

struct AppSettings: Codable, Equatable {
    static let currentVersion = 1
    static let seedProjectNames = ["Remys", "King Tea", "Hai Hai"]

    var version: Int = AppSettings.currentVersion
    var setupDone: Bool = false
    var projects: [Project] = []
    var binMode: BinMode = .insideSource
    /// Absolute path, only used when `binMode == .custom`. Machine specific.
    var customBinPath: String?
    /// Machine specific convenience; never exported.
    var lastSourceFolder: String?
    var lastProjectID: String?

    static func seeded() -> AppSettings {
        var s = AppSettings()
        s.projects = seedProjectNames.map { Project(name: $0) }
        return s
    }

    enum CodingKeys: String, CodingKey {
        case version, setupDone, projects, binMode, customBinPath, lastSourceFolder, lastProjectID
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        setupDone = try c.decodeIfPresent(Bool.self, forKey: .setupDone) ?? false
        projects = try c.decode([Project].self, forKey: .projects)
        binMode = try c.decodeIfPresent(BinMode.self, forKey: .binMode) ?? .insideSource
        customBinPath = try c.decodeIfPresent(String.self, forKey: .customBinPath)
        lastSourceFolder = try c.decodeIfPresent(String.self, forKey: .lastSourceFolder)
        lastProjectID = try c.decodeIfPresent(String.self, forKey: .lastProjectID)
    }

    /// Throws a readable error if the settings are not internally consistent.
    /// Nothing is "repaired" silently: a file that fails this check is reported as invalid.
    func validate() throws {
        if version < 1 {
            throw TriageError("The settings have an invalid version number (\(version)).")
        }
        if version > AppSettings.currentVersion {
            throw TriageError("The settings were written by a newer version of Photo Triage (format \(version); this app understands format \(AppSettings.currentVersion)).")
        }
        var seenNames: [String] = []
        var seenIDs = Set<String>()
        for project in projects {
            let clean: String
            do {
                clean = try NameRules.validateProjectName(project.name, others: seenNames)
            } catch {
                throw TriageError("Project “\(project.name)” is not valid: \(describe(error))")
            }
            if clean != project.name {
                throw TriageError("Project name “\(project.name)” contains characters that can't be used in a folder name (it would have to be “\(clean)”).")
            }
            seenNames.append(project.name)
            if !seenIDs.insert(project.id).inserted {
                throw TriageError("Two projects share the same id (“\(project.id)”).")
            }
            var seenTags = Set<String>()
            for tag in project.tags {
                let norm: String
                do {
                    norm = try NameRules.validateTagShape(tag)
                } catch {
                    throw TriageError("Tag “\(tag)” in project “\(project.name)” is not valid: \(describe(error))")
                }
                if norm != tag {
                    throw TriageError("Tag “\(tag)” in project “\(project.name)” is not in normalized form (expected “\(norm)”).")
                }
                if !seenTags.insert(tag).inserted {
                    throw TriageError("Tag “\(tag)” appears twice in project “\(project.name)”.")
                }
            }
        }
        if binMode == .custom {
            guard let path = customBinPath, path.hasPrefix("/") else {
                throw TriageError("The bin is set to a custom folder but no absolute folder path is stored.")
            }
        }
    }

    // MARK: JSON

    static func decode(_ data: Data) throws -> AppSettings {
        let settings: AppSettings
        do {
            settings = try JSONDecoder().decode(AppSettings.self, from: data)
        } catch let error as DecodingError {
            throw TriageError("Not a valid Photo Triage settings file: \(AppSettings.explain(error))")
        } catch {
            throw TriageError("Not a valid Photo Triage settings file: \(describe(error))")
        }
        try settings.validate()
        return settings
    }

    func encode(forExport: Bool = false) throws -> Data {
        var copy = self
        if forExport { copy.lastSourceFolder = nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(copy)
        data.append(0x0A)
        return data
    }

    private static func explain(_ error: DecodingError) -> String {
        func path(_ ctx: DecodingError.Context) -> String {
            let p = ctx.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
            return p.isEmpty ? "" : " at “\(p)”"
        }
        switch error {
        case .dataCorrupted(let ctx):
            let underlying = (ctx.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            return "the file is not valid JSON\(path(ctx)). \(underlying ?? ctx.debugDescription)"
        case .keyNotFound(let key, let ctx):
            return "required value “\(key.stringValue)” is missing\(path(ctx))."
        case .typeMismatch(_, let ctx), .valueNotFound(_, let ctx):
            return "a value has the wrong type\(path(ctx)). \(ctx.debugDescription)"
        @unknown default:
            return "\(error)"
        }
    }
}

// MARK: - Where the settings file lives

enum SettingsLocationKind: Equatable {
    case besideApp
    case applicationSupport
}

struct SettingsLocator {
    static let fileName = "Photo Triage Settings.json"

    /// Folder that contains the .app, or nil when settings can't live there.
    let besideAppDir: URL?
    /// Human readable reason when `besideAppDir` is nil.
    let besideAppProblem: String?
    let appSupportDir: URL

    func url(for kind: SettingsLocationKind) -> URL? {
        switch kind {
        case .besideApp: return besideAppDir?.appendingPathComponent(SettingsLocator.fileName)
        case .applicationSupport: return appSupportDir.appendingPathComponent(SettingsLocator.fileName)
        }
    }

    /// An existing file beside the app wins (portable copy), then an existing file in
    /// Application Support, otherwise a new file goes beside the app when that is writable.
    func resolve() -> (url: URL, kind: SettingsLocationKind) {
        let fm = FileManager.default
        let support = url(for: .applicationSupport)!
        if let beside = url(for: .besideApp), fm.fileExists(atPath: beside.path) {
            return (beside, .besideApp)
        }
        if fm.fileExists(atPath: support.path) {
            return (support, .applicationSupport)
        }
        if let beside = url(for: .besideApp) {
            return (beside, .besideApp)
        }
        return (support, .applicationSupport)
    }

    static func isInsideBundle(_ path: String) -> Bool {
        let comps = (path as NSString).pathComponents
        let bundleSuffixes = [".app", ".bundle", ".framework", ".appex"]
        return comps.contains { c in bundleSuffixes.contains { c.lowercased().hasSuffix($0) } }
    }

    /// Works out the candidate folder beside a bundle at `bundlePath`.
    static func make(bundlePath: String, appSupportDir: URL) -> SettingsLocator {
        let bundleURL = URL(fileURLWithPath: bundlePath)
        let dir = bundleURL.deletingLastPathComponent()
        var problem: String?
        if bundlePath.contains("/AppTranslocation/") {
            problem = "macOS is running the app from a temporary read-only location (App Translocation). Move Photo Triage to another folder with Finder, then reopen it, to keep settings beside the app."
        } else if isInsideBundle(dir.path) {
            problem = "the app is nested inside another bundle, and settings are never written inside an app bundle."
        } else if access(dir.path, W_OK) != 0 {
            problem = "the folder containing the app (\(dir.path)) is not writable."
        }
        return SettingsLocator(besideAppDir: problem == nil ? dir : nil,
                               besideAppProblem: problem,
                               appSupportDir: appSupportDir)
    }

    static func forRunningApp() -> SettingsLocator {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let support = base.appendingPathComponent("Photo Triage", isDirectory: true)
        var bundlePath = Bundle.main.bundlePath
        if !bundlePath.lowercased().hasSuffix(".app") {
            // Running the bare executable (development): treat the executable as "the app".
            bundlePath = Bundle.main.executablePath ?? bundlePath
        }
        return make(bundlePath: bundlePath, appSupportDir: support)
    }
}

// MARK: - Store

/// Loads and saves the single JSON settings file. Never overwrites a file it could not read.
final class SettingsStore {
    struct LoadProblem {
        let url: URL
        let reason: String
    }

    let locator: SettingsLocator
    private(set) var fileURL: URL
    private(set) var kind: SettingsLocationKind
    private(set) var settings: AppSettings
    /// Non-nil when a settings file exists but could not be used. Saving is refused
    /// until the problem is resolved explicitly.
    private(set) var loadProblem: LoadProblem?
    /// True once a settings file is known to exist on disk.
    private(set) var fileExists = false

    init(locator: SettingsLocator) {
        self.locator = locator
        let resolved = locator.resolve()
        fileURL = resolved.url
        kind = resolved.kind
        settings = AppSettings.seeded()
        load()
    }

    func load() {
        let resolved = locator.resolve()
        fileURL = resolved.url
        kind = resolved.kind
        loadProblem = nil
        fileExists = FileManager.default.fileExists(atPath: fileURL.path)
        guard fileExists else {
            settings = AppSettings.seeded()
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            settings = try AppSettings.decode(data)
        } catch {
            settings = AppSettings.seeded()
            loadProblem = LoadProblem(url: fileURL, reason: describe(error))
        }
    }

    /// Applies a change: validates, writes to disk, and only then adopts it in memory.
    func update(_ mutate: (inout AppSettings) throws -> Void) throws {
        var copy = settings
        try mutate(&copy)
        if copy == settings && fileExists { return }
        try copy.validate()
        try write(copy, to: fileURL)
        settings = copy
        fileExists = true
    }

    private func write(_ value: AppSettings, to url: URL) throws {
        if let problem = loadProblem {
            throw TriageError("Settings were not saved because the existing settings file could not be read and has been left untouched:\n\(problem.url.path)")
        }
        if SettingsLocator.isInsideBundle(url.path) {
            throw TriageError("Refusing to write settings inside an app bundle:\n\(url.path)")
        }
        let data = try value.encode()
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic])
        } catch {
            throw TriageError("Couldn't save settings to\n\(url.path)\n\(describe(error))")
        }
    }

    /// Moves the unreadable file aside (never deleting it) and continues with fresh settings.
    /// Returns the URL of the preserved copy.
    @discardableResult
    func startFreshPreservingUnreadableFile() throws -> URL {
        guard let problem = loadProblem else { return fileURL }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmmss"
        let stamp = formatter.string(from: Date())
        let dir = problem.url.deletingLastPathComponent()
        let preferred = "Photo Triage Settings (unreadable \(stamp)).json"
        var lastError = "unknown error"
        for attempt in 1...1000 {
            let candidate = dir.appendingPathComponent(NameRules.collisionCandidate(preferred, attempt: attempt))
            if renamex_np(problem.url.path, candidate.path, UInt32(RENAME_EXCL)) == 0 {
                loadProblem = nil
                fileExists = false
                settings = AppSettings.seeded()
                return candidate
            }
            if errno != EEXIST {
                lastError = String(cString: strerror(errno))
                break
            }
        }
        throw TriageError("Couldn't set the unreadable settings file aside (\(lastError)). It has been left untouched:\n\(problem.url.path)")
    }

    // MARK: Import / export / relocate

    /// Writes a copy for carrying to another Mac. Exports `value` (default: what is saved).
    func exportSettings(_ value: AppSettings? = nil, to url: URL) throws {
        if SettingsLocator.isInsideBundle(url.path) {
            throw TriageError("Settings can't be exported into an app bundle.")
        }
        let exported = value ?? settings
        try exported.validate()
        do {
            try exported.encode(forExport: true).write(to: url, options: [.atomic])
        } catch {
            throw TriageError("Couldn't export settings to\n\(url.path)\n\(describe(error))")
        }
    }

    /// Reads and validates a settings file without applying it.
    static func readImport(from url: URL) throws -> AppSettings {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw TriageError("Couldn't read\n\(url.path)\n\(describe(error))")
        }
        return try AppSettings.decode(data)
    }

    /// Replaces projects, tags and bin choice with imported ones. Machine-specific state
    /// (last photo folder) and the completed-setup flag of this Mac are kept.
    func applyImport(_ imported: AppSettings) throws {
        try update { current in
            let keepFolder = current.lastSourceFolder
            let wasDone = current.setupDone
            current = imported
            current.version = AppSettings.currentVersion
            current.lastSourceFolder = keepFolder
            current.setupDone = wasDone || imported.setupDone
            if let last = current.lastProjectID, !current.projects.contains(where: { $0.id == last }) {
                current.lastProjectID = nil
            }
        }
    }

    func canRelocate(to target: SettingsLocationKind) -> Bool {
        target != kind && locator.url(for: target) != nil
    }

    /// Moves the settings file between "beside the app" and Application Support.
    /// Never overwrites an existing file at the target.
    func relocate(to target: SettingsLocationKind) throws {
        guard target != kind else { return }
        guard let targetURL = locator.url(for: target) else {
            throw TriageError("Settings can't be stored beside the app because \(locator.besideAppProblem ?? "that folder is not available.")")
        }
        if let problem = loadProblem {
            throw TriageError("The existing settings file could not be read and has been left untouched:\n\(problem.url.path)")
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: targetURL.path) {
            throw TriageError("A settings file already exists at\n\(targetURL.path)\nMove or rename that file first; it will not be overwritten.")
        }
        let oldURL = fileURL
        let hadFile = fileExists
        try write(settings, to: targetURL)
        // Confirm the new copy is readable before removing the old one.
        let check = try SettingsStore.readImport(from: targetURL)
        var expected = settings
        expected.version = check.version
        guard check == expected else {
            throw TriageError("The relocated settings file did not read back correctly; the original was kept at\n\(oldURL.path)")
        }
        fileURL = targetURL
        kind = target
        fileExists = true
        if hadFile {
            do {
                try fm.removeItem(at: oldURL)
            } catch {
                throw TriageError("Settings now live at\n\(targetURL.path)\nbut the old file couldn't be removed:\n\(oldURL.path)\n\(describe(error))")
            }
        }
    }

    var locationDescription: String {
        switch kind {
        case .besideApp:
            return "Stored beside the app, so copying the app together with this file carries your projects and tags to another Mac."
        case .applicationSupport:
            if let problem = locator.besideAppProblem {
                return "Stored in Application Support because \(problem)"
            }
            return "Stored in Application Support on this Mac."
        }
    }
}
