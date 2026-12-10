import Foundation

/// Everything needed to put a moved file back.
struct MoveRecord: Equatable {
    let sourceDir: String
    let originalName: String
    let destDir: String
    let destName: String
    /// True when this move created `destDir`; undo then removes it again if it is empty.
    let createdDestDir: Bool
}

private func posixMessage(_ code: Int32) -> String {
    String(cString: strerror(code))
}

/// An open directory. All file operations go through directory descriptors so a path
/// component can't be swapped for a symbolic link between a check and the move.
final class DirHandle {
    let fd: Int32
    let path: String

    private init(fd: Int32, path: String) {
        self.fd = fd
        self.path = path
    }

    deinit { close(fd) }

    /// Opens a directory by absolute path. The final component must be a real directory,
    /// not a symbolic link.
    static func open(path: String, what: String) throws -> DirHandle {
        let fd = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            let code = errno
            var st = stat()
            let isLink = lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
            if isLink || code == ELOOP {
                throw TriageError("\(what) is a symbolic link, which Photo Triage will not follow:\n\(path)")
            }
            switch code {
            case ENOENT:
                throw TriageError("\(what) was not found:\n\(path)")
            case ENOTDIR:
                throw TriageError("\(what) is not a folder:\n\(path)")
            default:
                throw TriageError("\(what) can't be opened (\(posixMessage(code))):\n\(path)")
            }
        }
        return DirHandle(fd: fd, path: path)
    }

    /// Opens (optionally creating) an immediate child folder. Refuses symbolic links and
    /// non-folders, so the result is guaranteed to be physically inside this directory.
    func child(named name: String, create: Bool, what: String) throws -> (dir: DirHandle, created: Bool) {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
            throw TriageError("“\(name)” is not a valid folder name.")
        }
        var created = false
        if create {
            if mkdirat(fd, name, 0o755) == 0 {
                created = true
            } else if errno != EEXIST {
                let code = errno
                throw TriageError("\(what) “\(name)” couldn't be created in\n\(path)\n(\(posixMessage(code)))")
            }
        }
        let childPath = (path as NSString).appendingPathComponent(name)
        let cfd = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if cfd < 0 {
            let code = errno
            let isLink = entry(name).map { ($0.st_mode & S_IFMT) == S_IFLNK } ?? false
            if isLink || code == ELOOP {
                throw TriageError("\(what) “\(name)” is a symbolic link. Photo Triage will not move photos through a link that could lead outside the photo folder:\n\(childPath)")
            }
            switch code {
            case ENOTDIR:
                throw TriageError("\(what) “\(name)” can't be used because something that is not a folder already has that name:\n\(childPath)")
            case ENOENT:
                throw TriageError("\(what) “\(name)” was not found:\n\(childPath)")
            default:
                throw TriageError("\(what) “\(name)” can't be opened (\(posixMessage(code))):\n\(childPath)")
            }
        }
        return (DirHandle(fd: cfd, path: childPath), created)
    }

    func identity() throws -> (dev: dev_t, ino: ino_t) {
        var st = stat()
        if fstat(fd, &st) != 0 {
            throw TriageError("Couldn't inspect folder (\(posixMessage(errno))):\n\(path)")
        }
        return (st.st_dev, st.st_ino)
    }

    func isSameDirectory(as other: DirHandle) throws -> Bool {
        let a = try identity()
        let b = try other.identity()
        return a.dev == b.dev && a.ino == b.ino
    }

    /// lstat-style lookup of an entry; nil if it doesn't exist.
    func entry(_ name: String) -> stat? {
        var st = stat()
        if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 { return nil }
        return st
    }
}

enum SafeMove {
    struct SourceMissing: Error {}
    private struct CrossDevice: Error {}

    /// Test hook: behave as if the volume had no exclusive rename (as on exFAT or FAT).
    static var simulateNoExclusiveRename = false

    /// Moves the regular file `name` from `src` into `dst`, never replacing anything.
    /// If `preferredName` is taken, " (2)", " (3)" … is added before the extension.
    /// The source is only removed once the destination is completely in place; on any
    /// failure the source is left exactly where it was. Returns the final name.
    static func move(name: String, from src: DirHandle, to dst: DirHandle,
                     preferredName: String, forceCopy: Bool = false) throws -> String {
        guard let st = src.entry(name) else { throw SourceMissing() }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw TriageError("“\(name)” is not a regular file (it may be a folder or a symbolic link), so it was not moved.")
        }
        guard !preferredName.isEmpty, !preferredName.contains("/") else {
            throw TriageError("“\(preferredName)” is not a valid file name.")
        }
        if !forceCopy {
            do {
                return try place(name: name, from: src, to: dst, preferredName: preferredName)
            } catch is CrossDevice {
                // Different volume: fall through to copy, verify, then remove the original.
            }
        }
        return try copyAcross(name: name, from: src, to: dst, preferredName: preferredName)
    }

    /// Renames an entry to the first free candidate name in `dst` without ever replacing
    /// an existing item. Throws `CrossDevice` if the two folders are on different volumes.
    private static func place(name: String, from src: DirHandle, to dst: DirHandle,
                              preferredName: String) throws -> String {
        var exclusiveRename = !simulateNoExclusiveRename
        for attempt in 1...NameRules.maxCollisionAttempts {
            let candidate = NameRules.collisionCandidate(preferredName, attempt: attempt)
            if exclusiveRename {
                if renameatx_np(src.fd, name, dst.fd, candidate, UInt32(RENAME_EXCL)) == 0 {
                    return candidate
                }
                let code = errno
                switch code {
                case EEXIST:
                    continue
                case EXDEV:
                    throw CrossDevice()
                case ENOENT:
                    if src.entry(name) == nil { throw SourceMissing() }
                    throw moveError(name, dst, code)
                case ENOTSUP, EINVAL:
                    exclusiveRename = false // this volume can't do it; use the reservation below
                default:
                    throw moveError(name, dst, code)
                }
            }
            // No exclusive rename on this volume: reserve the name by creating an empty
            // file exclusively (fails if anything is already there), then rename onto
            // that reservation. Only our own empty placeholder can ever be replaced.
            let reserved = openat(dst.fd, candidate, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            if reserved < 0 {
                let code = errno
                if code == EEXIST { continue }
                throw moveError(name, dst, code)
            }
            var placeholder = stat()
            fstat(reserved, &placeholder)
            close(reserved)
            if renameat(src.fd, name, dst.fd, candidate) == 0 {
                return candidate
            }
            let code = errno
            // Remove the reservation again, but only if it is still our empty placeholder.
            if let now = dst.entry(candidate), now.st_ino == placeholder.st_ino, now.st_dev == placeholder.st_dev, now.st_size == 0 {
                unlinkat(dst.fd, candidate, 0)
            }
            if code == EXDEV { throw CrossDevice() }
            if code == ENOENT, src.entry(name) == nil { throw SourceMissing() }
            throw moveError(name, dst, code)
        }
        throw TriageError("Couldn't find a free file name for “\(preferredName)” in\n\(dst.path)\nThe photo was left where it was.")
    }

    private static func moveError(_ name: String, _ dst: DirHandle, _ code: Int32) -> TriageError {
        TriageError("“\(name)” could not be moved to\n\(dst.path)\n(\(posixMessage(code)))\nThe photo was left where it was.")
    }

    /// Cross-volume move: copy into a hidden temporary file in the destination folder,
    /// flush and verify it, give it its final name without replacing anything, and only
    /// then remove the original. A half-written copy never carries a real file name.
    private static func copyAcross(name: String, from src: DirHandle, to dst: DirHandle,
                                   preferredName: String) throws -> String {
        let inFD = openat(src.fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if inFD < 0 {
            let code = errno
            if code == ENOENT { throw SourceMissing() }
            throw TriageError("“\(name)” couldn't be read (\(posixMessage(code))). The photo was left where it was.")
        }
        defer { close(inFD) }
        var inStat = stat()
        guard fstat(inFD, &inStat) == 0, (inStat.st_mode & S_IFMT) == S_IFREG else {
            throw TriageError("“\(name)” is not a regular file, so it was not moved.")
        }

        var temp = ""
        var outFD: Int32 = -1
        for _ in 0..<20 {
            temp = ".phototriage-incoming-" + String(UInt32.random(in: 0...UInt32.max), radix: 16)
            outFD = openat(dst.fd, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            if outFD >= 0 || errno != EEXIST { break }
        }
        if outFD < 0 {
            throw TriageError("Couldn't write to\n\(dst.path)\n(\(posixMessage(errno)))\nThe photo was left where it was.")
        }
        // From here on the temporary file is ours (created exclusively), so it is safe
        // to remove it again if anything goes wrong.
        var failure: String?
        if fcopyfile(inFD, outFD, nil, copyfile_flags_t(COPYFILE_ALL)) != 0 {
            failure = "copying failed (\(posixMessage(errno)))"
        } else if fsync(outFD) != 0 {
            failure = "the copy couldn't be flushed to disk (\(posixMessage(errno)))"
        } else {
            var outStat = stat()
            if fstat(outFD, &outStat) != 0 || outStat.st_size != inStat.st_size {
                failure = "the copy is incomplete"
            }
        }
        close(outFD)
        if let failure = failure {
            unlinkat(dst.fd, temp, 0)
            throw TriageError("“\(name)” could not be moved to\n\(dst.path)\nbecause \(failure). The photo was left where it was.")
        }

        let finalName: String
        do {
            finalName = try place(name: temp, from: dst, to: dst, preferredName: preferredName)
        } catch {
            unlinkat(dst.fd, temp, 0)
            if error is TriageError { throw error }
            throw TriageError("“\(name)” could not be moved to\n\(dst.path)\nThe photo was left where it was.")
        }

        // The copy is complete and named. Remove the original, but only if it is still
        // the very file that was copied.
        var removeFailure: String?
        if let now = src.entry(name), now.st_ino == inStat.st_ino, now.st_dev == inStat.st_dev {
            if unlinkat(src.fd, name, 0) != 0 {
                removeFailure = "the original couldn't be removed after copying (\(posixMessage(errno)))"
            }
        } else {
            removeFailure = "the original changed while it was being copied"
        }
        if let removeFailure = removeFailure {
            unlinkat(dst.fd, finalName, 0) // our own fresh copy; the original is still in place
            throw TriageError("“\(name)” could not be moved to\n\(dst.path)\nbecause \(removeFailure). The photo was left where it was.")
        }
        return finalName
    }
}

/// File-system side of a triage session for one photo folder. No UI, fully testable.
final class TriageEngine {
    /// Canonical (symlink-free) absolute path of the photo folder.
    let sourcePath: String

    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "jpe", "png", "heic", "heif", "gif", "tif", "tiff", "bmp", "webp", "avif",
        "jp2", "psd", "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf",
        "rw2", "pef", "srw", "3fr", "erf", "mos", "iiq", "x3f"
    ]

    init(sourceFolder: String) throws {
        guard let real = TriageEngine.realPath(sourceFolder) else {
            throw TriageError("The photo folder was not found:\n\(sourceFolder)")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: real, isDirectory: &isDir), isDir.boolValue else {
            throw TriageError("The photo folder is not a folder:\n\(real)")
        }
        sourcePath = real
    }

    static func realPath(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    static func isImageFileName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return !ext.isEmpty && imageExtensions.contains(ext)
    }

    /// Deterministic, locale-independent "natural" order: case-insensitive with embedded
    /// numbers compared numerically, ties broken by exact code-point order.
    static func orderedBefore(_ a: String, _ b: String) -> Bool {
        let r = a.compare(b, options: [.caseInsensitive, .numeric], range: nil, locale: nil)
        if r != .orderedSame { return r == .orderedAscending }
        return a.unicodeScalars.lexicographicallyPrecedes(b.unicodeScalars)
    }

    /// Immediate, visible, regular image files in the photo folder. Never recursive, so
    /// project folders and the bin are never picked up again. Symbolic links are ignored.
    func scan() throws -> [String] {
        let dir = try DirHandle.open(path: sourcePath, what: "The photo folder")
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: sourcePath)
        } catch {
            throw TriageError("The photo folder couldn't be read:\n\(sourcePath)\n\(describe(error))")
        }
        var result: [String] = []
        for name in names {
            if name.hasPrefix(".") { continue }
            guard TriageEngine.isImageFileName(name) else { continue }
            guard let st = dir.entry(name), (st.st_mode & S_IFMT) == S_IFREG else { continue }
            result.append(name)
        }
        return result.sorted(by: TriageEngine.orderedBefore)
    }

    // MARK: Destinations

    private func openSource() throws -> DirHandle {
        try DirHandle.open(path: sourcePath, what: "The photo folder")
    }

    /// Path where binned photos go for the given settings (for display).
    func binPath(settings: AppSettings) -> String {
        if settings.binMode == .custom, let p = settings.customBinPath { return p }
        return (sourcePath as NSString).appendingPathComponent(NameRules.defaultBinFolderName)
    }

    private func openBin(source: DirHandle, settings: AppSettings) throws -> (dir: DirHandle, created: Bool) {
        let result: (dir: DirHandle, created: Bool)
        if settings.binMode == .custom {
            guard let stored = settings.customBinPath, stored.hasPrefix("/") else {
                throw TriageError("No bin folder is selected. Choose one in Preferences.")
            }
            guard let real = TriageEngine.realPath(stored) else {
                throw TriageError("The bin folder was not found:\n\(stored)\nIt may be on a disk that isn't connected, or the settings came from another Mac. Choose the bin folder again in Preferences. Nothing was moved.")
            }
            guard real == stored else {
                throw TriageError("The bin folder path now leads somewhere else through a symbolic link:\n\(stored)\n→ \(real)\nChoose the bin folder again in Preferences. Nothing was moved.")
            }
            result = (try DirHandle.open(path: real, what: "The bin folder"), false)
        } else {
            result = try source.child(named: NameRules.defaultBinFolderName, create: true, what: "The bin folder")
        }
        if try result.dir.isSameDirectory(as: source) {
            throw TriageError("The bin folder is the photo folder itself. Choose a different bin folder in Preferences. Nothing was moved.")
        }
        return result
    }

    /// Checks that a custom bin choice is usable with this photo folder and these projects.
    func checkBin(settings: AppSettings) throws {
        guard settings.binMode == .custom else { return }
        let source = try openSource()
        let bin = try openBin(source: source, settings: settings).dir
        for project in settings.projects {
            guard let st = source.entry(project.name), (st.st_mode & S_IFMT) == S_IFDIR else { continue }
            let id = try bin.identity()
            if st.st_dev == id.dev && st.st_ino == id.ino {
                throw TriageError("The bin folder is the same folder as project “\(project.name)”. Choose a different bin folder in Preferences.")
            }
        }
    }

    // MARK: Actions

    func moveToBin(_ name: String, settings: AppSettings, forceCopy: Bool = false) throws -> MoveRecord {
        let source = try openSource()
        let (bin, created) = try openBin(source: source, settings: settings)
        do {
            let finalName = try SafeMove.move(name: name, from: source, to: bin, preferredName: name, forceCopy: forceCopy)
            return MoveRecord(sourceDir: sourcePath, originalName: name, destDir: bin.path,
                              destName: finalName, createdDestDir: created)
        } catch {
            if created { rmdir(bin.path) }
            throw error
        }
    }

    func keep(_ name: String, project: Project, tags: [String], settings: AppSettings,
              forceCopy: Bool = false) throws -> MoveRecord {
        // Defence in depth: re-check the names even though the settings were validated.
        let folder = NameRules.sanitizeComponent(project.name)
        guard !folder.isEmpty, folder == project.name else {
            throw TriageError("Project “\(project.name)” doesn't have a valid folder name. Rename it in Preferences. Nothing was moved.")
        }
        let cleanTags = try tags.map { try NameRules.validateTagShape($0) }
        let preferred = try NameRules.keptFileName(project: folder, tags: cleanTags, originalName: name)

        let source = try openSource()
        guard let st = source.entry(name) else { throw SafeMove.SourceMissing() }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw TriageError("“\(name)” is not a regular file, so it was not moved.")
        }
        let (dest, created) = try source.child(named: folder, create: true, what: "The project folder")
        do {
            if settings.binMode == .custom {
                let bin = try openBin(source: source, settings: settings).dir
                if try bin.isSameDirectory(as: dest) {
                    throw TriageError("Project “\(folder)” uses the same folder as the bin. Choose a different bin folder in Preferences. Nothing was moved.")
                }
            }
            let finalName = try SafeMove.move(name: name, from: source, to: dest, preferredName: preferred, forceCopy: forceCopy)
            return MoveRecord(sourceDir: sourcePath, originalName: name, destDir: dest.path,
                              destName: finalName, createdDestDir: created)
        } catch {
            if created { rmdir(dest.path) }
            throw error
        }
    }

    /// Puts a moved photo back in the photo folder. If its original name has been taken
    /// in the meantime, it is restored under a suffixed name instead of replacing anything.
    /// Returns the name it now has in the photo folder.
    func undo(_ record: MoveRecord, forceCopy: Bool = false) throws -> String {
        let source = try DirHandle.open(path: record.sourceDir, what: "The photo folder")
        let dest: DirHandle
        do {
            dest = try DirHandle.open(path: record.destDir, what: "The folder the photo was moved to")
        } catch {
            throw TriageError("Can't undo: \(describe(error))")
        }
        let restored: String
        do {
            restored = try SafeMove.move(name: record.destName, from: dest, to: source,
                                         preferredName: record.originalName, forceCopy: forceCopy)
        } catch is SafeMove.SourceMissing {
            throw TriageError("Can't undo: “\(record.destName)” is no longer in\n\(record.destDir)\nIt may have been moved or renamed outside Photo Triage.")
        }
        if record.createdDestDir { rmdir(record.destDir) }
        return restored
    }
}
