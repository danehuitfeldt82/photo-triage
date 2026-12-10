import Foundation

/// Queue state for one photo folder: what is left, where we are, and what can be undone.
final class TriageSession {
    enum ActionKind: Equatable {
        case bin
        case keep(projectName: String, tags: [String])
    }

    enum UndoEntry {
        case move(record: MoveRecord, kind: ActionKind, queueIndex: Int)
        case skip(name: String)
    }

    struct UndoResult {
        let message: String
        /// Set when the photo could not get its original name back.
        let renamedNote: String?
    }

    let engine: TriageEngine
    /// Photos still in the photo folder, in display order.
    private(set) var queue: [String]
    /// Index of the photo being shown; equals `queue.count` at the end.
    private(set) var index = 0
    private(set) var keptCount = 0
    private(set) var binnedCount = 0
    private(set) var undoStack: [UndoEntry] = []

    init(engine: TriageEngine) throws {
        self.engine = engine
        queue = try engine.scan()
    }

    var current: String? { index < queue.count ? queue[index] : nil }
    var next: String? { index + 1 < queue.count ? queue[index + 1] : nil }
    var total: Int { queue.count + keptCount + binnedCount }
    /// 1-based position of the current photo among all photos seen this session.
    var position: Int { keptCount + binnedCount + index + 1 }
    /// Photos left behind (skipped) so far.
    var skippedCount: Int { min(index, queue.count) }
    var isAtEnd: Bool { index >= queue.count }
    var currentPath: String? { current.map { (engine.sourcePath as NSString).appendingPathComponent($0) } }

    var undoTitle: String? {
        guard let last = undoStack.last else { return nil }
        switch last {
        case .move(let record, let kind, _):
            switch kind {
            case .bin: return "Undo Bin “\(record.originalName)”"
            case .keep: return "Undo Keep “\(record.originalName)”"
            }
        case .skip(let name):
            return "Undo Skip “\(name)”"
        }
    }

    // MARK: Actions

    @discardableResult
    func binCurrent(settings: AppSettings) throws -> MoveRecord {
        try moveCurrent(kind: .bin) { name in
            try engine.moveToBin(name, settings: settings)
        }
    }

    @discardableResult
    func keepCurrent(project: Project, tags: [String], settings: AppSettings) throws -> MoveRecord {
        try moveCurrent(kind: .keep(projectName: project.name, tags: tags)) { name in
            try engine.keep(name, project: project, tags: tags, settings: settings)
        }
    }

    private func moveCurrent(kind: ActionKind, _ perform: (String) throws -> MoveRecord) throws -> MoveRecord {
        guard let name = current else {
            throw TriageError("There is no photo to act on.")
        }
        let at = index
        do {
            let record = try perform(name)
            queue.remove(at: at)
            switch kind {
            case .bin: binnedCount += 1
            case .keep: keptCount += 1
            }
            undoStack.append(.move(record: record, kind: kind, queueIndex: at))
            return record
        } catch is SafeMove.SourceMissing {
            queue.remove(at: at)
            throw TriageError("“\(name)” is no longer in the photo folder (it was moved, renamed or deleted outside Photo Triage). It has been taken off the list; nothing was moved.")
        }
    }

    func skip() {
        guard let name = current else { return }
        undoStack.append(.skip(name: name))
        index += 1
    }

    func goBack() {
        if index > 0 { index -= 1 }
    }

    func restart() {
        index = 0
    }

    /// Undoes the most recent action. The entry is consumed even if undoing fails, so an
    /// unrecoverable entry can't block older ones; the failure is reported to the caller.
    func undo() throws -> UndoResult {
        guard let entry = undoStack.popLast() else {
            throw TriageError("Nothing to undo.")
        }
        switch entry {
        case .skip(let name):
            if let i = queue.firstIndex(of: name) { index = i }
            return UndoResult(message: "Back to “\(name)”", renamedNote: nil)
        case .move(let record, let kind, let queueIndex):
            let restored = try engine.undo(record)
            let at = min(queueIndex, queue.count)
            queue.insert(restored, at: at)
            index = at
            switch kind {
            case .bin: binnedCount = max(0, binnedCount - 1)
            case .keep: keptCount = max(0, keptCount - 1)
            }
            var note: String?
            if restored != record.originalName {
                note = "“\(record.originalName)” was put back as “\(restored)” because a file named “\(record.originalName)” now exists in the photo folder. Nothing was overwritten."
            }
            return UndoResult(message: "Put back “\(restored)”", renamedNote: note)
        }
    }
}
