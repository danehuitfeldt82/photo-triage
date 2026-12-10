import AppKit

/// Root view of the triage window. It is the first responder while triaging, so plain
/// letter keys only reach it when no text field (in any window or sheet) is being edited.
final class TriageRootView: NSView {
    weak var controller: MainWindowController?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if controller?.handleKey(event) == true { return }
        super.keyDown(with: event)
    }

    /// Edit ▸ Undo. Text fields live in other windows/sheets and handle their own undo
    /// before this view is ever consulted.
    @objc func undo(_ sender: Any?) {
        controller?.undoAction(sender)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }
}

extension TriageRootView: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(undo(_:)) {
            let title = controller?.session?.undoTitle
            menuItem.title = title ?? "Undo"
            // Only while the triage window itself is in front: Undo pressed in another
            // window or panel must never reach the photo history.
            return title != nil && controller?.canAct == true && window?.isKeyWindow == true
        }
        return true
    }
}

final class MainWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let store: SettingsStore
    weak var appDelegate: AppDelegate?
    private(set) var session: TriageSession?

    private let rootView = TriageRootView()
    private let fileLabel = makeLabel("", size: 18, weight: .semibold, color: NSColor(calibratedWhite: 0.96, alpha: 1))
    private let detailLabel = makeLabel("", size: 12, color: NSColor(calibratedWhite: 0.62, alpha: 1))
    private let progressLabel = makeLabel("", size: 18, weight: .semibold, color: NSColor(calibratedWhite: 0.96, alpha: 1))
    private let countsLabel = makeLabel("", size: 12, color: NSColor(calibratedWhite: 0.62, alpha: 1))
    private let progressStrip = ProgressStrip()
    private let preview = PreviewView()
    private let messageView = MessageView()
    private let statusLabel = makeLabel("", size: 13, color: NSColor(calibratedWhite: 0.72, alpha: 1))
    private var binButton: ActionButton!
    private var skipButton: ActionButton!
    private var keepButton: ActionButton!
    private var undoButton: NSButton!
    private var revealButton: NSButton!
    private var helpButton: NSButton!

    private var keepPanel: KeepPanelController?
    private let decodeQueue = DispatchQueue(label: "phototriage.decode", qos: .userInitiated)
    private var imageCache: [String: LoadedImage] = [:]
    private var cacheOrder: [String] = []
    private var loadToken = 0
    private var shownPath: String?

    private static let binColor = NSColor(calibratedRed: 0.76, green: 0.23, blue: 0.21, alpha: 1)
    private static let keepColor = NSColor(calibratedRed: 0.16, green: 0.58, blue: 0.33, alpha: 1)
    private static let skipColor = NSColor(calibratedWhite: 0.30, alpha: 1)

    init(store: SettingsStore) {
        self.store = store
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Photo Triage"
        window.minSize = NSSize(width: 860, height: 560)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 1)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.tabbingMode = .disallowed
        buildUI()
        window.center()
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Layout

    private func buildUI() {
        guard let window = window else { return }
        rootView.controller = self
        window.contentView = rootView

        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        let footer = NSView()
        footer.translatesAutoresizingMaskIntoConstraints = false
        preview.translatesAutoresizingMaskIntoConstraints = false
        progressStrip.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(header)
        rootView.addSubview(progressStrip)
        rootView.addSubview(preview)
        rootView.addSubview(messageView)
        rootView.addSubview(footer)

        // Header: file name + details on the left, progress on the right.
        progressLabel.alignment = .right
        countsLabel.alignment = .right
        progressLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        countsLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        progressLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 18, weight: .semibold)
        for v in [fileLabel, detailLabel, progressLabel, countsLabel] { header.addSubview(v) }

        // Footer: status line, then the big controls.
        statusLabel.alignment = .center
        binButton = ActionButton(title: "Bin", keyHint: "B", symbol: "trash", fill: MainWindowController.binColor,
                                 target: self, action: #selector(binAction(_:)))
        skipButton = ActionButton(title: "Skip", keyHint: "S", symbol: "arrow.right", fill: MainWindowController.skipColor,
                                  target: self, action: #selector(skipAction(_:)))
        skipButton.minWidth = 150
        keepButton = ActionButton(title: "Keep", keyHint: "K", symbol: "checkmark", fill: MainWindowController.keepColor,
                                  target: self, action: #selector(keepAction(_:)))
        binButton.toolTip = "Move this photo to the bin folder. Nothing is ever deleted."
        skipButton.toolTip = "Leave this photo where it is and show the next one (S, → or Space)."
        keepButton.toolTip = "Choose a project and optional tags, then move the photo into the project folder."

        undoButton = makeButton("Undo  ⌘Z", target: self, action: #selector(undoAction(_:)))
        revealButton = makeButton("Reveal in Finder", target: self, action: #selector(revealAction(_:)))
        helpButton = makeButton("Keys  ?", target: self, action: #selector(helpAction(_:)))
        for b in [undoButton!, revealButton!, helpButton!] {
            b.refusesFirstResponder = true
            b.controlSize = .large
        }
        let big = NSStackView(views: [binButton, skipButton, keepButton])
        big.orientation = .horizontal
        big.spacing = 22
        big.translatesAutoresizingMaskIntoConstraints = false
        let rightButtons = NSStackView(views: [revealButton, helpButton])
        rightButtons.orientation = .horizontal
        rightButtons.spacing = 10
        rightButtons.translatesAutoresizingMaskIntoConstraints = false
        for v in [statusLabel, big, undoButton!, rightButtons] as [NSView] { footer.addSubview(v) }

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: rootView.topAnchor),
            header.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 66),

            fileLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 24),
            fileLabel.topAnchor.constraint(equalTo: header.topAnchor, constant: 12),
            fileLabel.trailingAnchor.constraint(lessThanOrEqualTo: progressLabel.leadingAnchor, constant: -24),
            detailLabel.leadingAnchor.constraint(equalTo: fileLabel.leadingAnchor),
            detailLabel.topAnchor.constraint(equalTo: fileLabel.bottomAnchor, constant: 3),
            detailLabel.trailingAnchor.constraint(lessThanOrEqualTo: countsLabel.leadingAnchor, constant: -24),
            progressLabel.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -24),
            progressLabel.firstBaselineAnchor.constraint(equalTo: fileLabel.firstBaselineAnchor),
            countsLabel.trailingAnchor.constraint(equalTo: progressLabel.trailingAnchor),
            countsLabel.firstBaselineAnchor.constraint(equalTo: detailLabel.firstBaselineAnchor),

            progressStrip.topAnchor.constraint(equalTo: header.bottomAnchor),
            progressStrip.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            progressStrip.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            progressStrip.heightAnchor.constraint(equalToConstant: 3),

            preview.topAnchor.constraint(equalTo: progressStrip.bottomAnchor),
            preview.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            preview.bottomAnchor.constraint(equalTo: footer.topAnchor),

            messageView.topAnchor.constraint(equalTo: preview.topAnchor),
            messageView.bottomAnchor.constraint(equalTo: preview.bottomAnchor),
            messageView.leadingAnchor.constraint(equalTo: preview.leadingAnchor),
            messageView.trailingAnchor.constraint(equalTo: preview.trailingAnchor),

            footer.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 128),

            statusLabel.topAnchor.constraint(equalTo: footer.topAnchor, constant: 12),
            statusLabel.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -24),

            big.centerXAnchor.constraint(equalTo: footer.centerXAnchor),
            big.bottomAnchor.constraint(equalTo: footer.bottomAnchor, constant: -22),
            undoButton.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 24),
            undoButton.centerYAnchor.constraint(equalTo: big.centerYAnchor),
            rightButtons.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -24),
            rightButtons.centerYAnchor.constraint(equalTo: big.centerYAnchor)
        ])
        window.initialFirstResponder = rootView
        window.makeFirstResponder(rootView)
    }

    // MARK: State → UI

    var canAct: Bool {
        guard let window = window, keepPanel == nil else { return false }
        // A finished Keep sheet that is still animating away must not swallow the next key.
        if let sheet = window.attachedSheet, !(sheet is KeepPanel) { return false }
        return true
    }

    private func setStatus(_ text: String, isError: Bool = false) {
        statusLabel.stringValue = text
        statusLabel.textColor = isError
            ? NSColor(calibratedRed: 1.0, green: 0.50, blue: 0.45, alpha: 1)
            : NSColor(calibratedWhite: 0.72, alpha: 1)
    }

    func refresh() {
        let hasCurrent = session?.current != nil
        binButton.isEnabled = hasCurrent
        keepButton.isEnabled = hasCurrent
        skipButton.isEnabled = hasCurrent
        revealButton.isEnabled = session != nil
        undoButton.isEnabled = session?.undoTitle != nil
        undoButton.toolTip = session?.undoTitle

        guard let session = session else {
            window?.subtitle = ""
            fileLabel.stringValue = "No folder selected"
            detailLabel.stringValue = "Choose a folder of photos to begin"
            progressLabel.stringValue = ""
            countsLabel.stringValue = ""
            progressStrip.fraction = 0
            showMessage(symbol: "photo.on.rectangle.angled",
                        title: "Choose a photo folder",
                        body: "Photo Triage shows each image in the folder, one at a time. Press B to move it to the bin, or K to keep it in a project. Only images directly in the folder are shown — subfolders are never touched.",
                        buttons: [bigMessageButton("Choose Photo Folder…  ⌘O", #selector(chooseFolderAction(_:)))])
            return
        }
        window?.subtitle = abbreviatePath(session.engine.sourcePath)
        let total = session.total
        let done = session.keptCount + session.binnedCount
        countsLabel.stringValue = "\(session.keptCount) kept · \(session.binnedCount) binned · \(session.skippedCount) skipped"
        progressStrip.fraction = total == 0 ? 0 : CGFloat(done + session.skippedCount) / CGFloat(total)

        if let name = session.current {
            messageView.isHidden = true
            fileLabel.stringValue = name
            progressLabel.stringValue = "\(session.position) of \(total)"
            showPreview(for: name)
        } else {
            shownPath = nil
            loadToken += 1
            preview.content = .empty
            fileLabel.stringValue = total == 0 ? "No photos found" : "End of folder"
            detailLabel.stringValue = abbreviatePath(session.engine.sourcePath)
            progressLabel.stringValue = total == 0 ? "" : "\(done) of \(total) done"
            if total == 0 {
                showMessage(symbol: "tray",
                            title: "No photos in this folder",
                            body: "There are no image files directly inside this folder. Photos inside subfolders (such as project folders or the bin) are intentionally left alone.",
                            buttons: [bigMessageButton("Choose Another Folder…  ⌘O", #selector(chooseFolderAction(_:)))])
            } else if session.queue.isEmpty {
                showMessage(symbol: "checkmark.circle",
                            title: "All done",
                            body: "\(session.keptCount) kept and \(session.binnedCount) binned. You can still undo with ⌘Z.",
                            buttons: [bigMessageButton("Choose Another Folder…  ⌘O", #selector(chooseFolderAction(_:)))])
            } else {
                let n = session.queue.count
                showMessage(symbol: "arrow.uturn.backward.circle",
                            title: "End of folder",
                            body: "\(session.keptCount) kept, \(session.binnedCount) binned, and \(n) skipped photo\(n == 1 ? "" : "s") still in the folder.",
                            buttons: [bigMessageButton("Review Skipped Photos", #selector(reviewSkippedAction(_:))),
                                      bigMessageButton("Choose Another Folder…  ⌘O", #selector(chooseFolderAction(_:)))])
            }
        }
    }

    private func bigMessageButton(_ title: String, _ action: Selector) -> NSButton {
        let b = makeButton(title, target: self, action: action)
        b.controlSize = .large
        b.refusesFirstResponder = true
        return b
    }

    private func showMessage(symbol: String, title: String, body: String, buttons: [NSView]) {
        preview.content = .empty
        messageView.configure(symbol: symbol, title: title, body: body, buttons: buttons)
        messageView.isHidden = false
    }

    // MARK: Preview loading

    private var maxPreviewPixel: Int {
        let screen = window?.screen ?? NSScreen.main
        let size = screen?.frame.size ?? NSSize(width: 1440, height: 900)
        let scale = screen?.backingScaleFactor ?? 2
        return Int(min(max(max(size.width, size.height) * scale, 1600), 5120))
    }

    private func cacheImage(_ image: LoadedImage, for path: String) {
        if imageCache[path] == nil { cacheOrder.append(path) }
        imageCache[path] = image
        while cacheOrder.count > 4 {
            imageCache.removeValue(forKey: cacheOrder.removeFirst())
        }
    }

    private func detailText(path: String, image: LoadedImage?) -> String {
        var parts: [String] = []
        if let image = image { parts.append("\(image.pixelWidth) × \(image.pixelHeight)") }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
           let size = attrs[.size] as? NSNumber {
            parts.append(ByteCountFormatter.string(fromByteCount: size.int64Value, countStyle: .file))
        }
        return parts.joined(separator: " · ")
    }

    private func showPreview(for name: String) {
        guard let session = session, let path = session.currentPath else { return }
        if shownPath == path { return }
        shownPath = path
        loadToken += 1
        let token = loadToken
        let maxPixel = maxPreviewPixel
        if let cached = imageCache[path] {
            preview.content = .image(cached.image)
            detailLabel.stringValue = detailText(path: path, image: cached)
        } else {
            // Never leave the previous photo on screen under a new file name.
            preview.content = .empty
            detailLabel.stringValue = detailText(path: path, image: nil)
            decodeQueue.async { [weak self] in
                let loaded = ImageLoader.load(path: path, maxPixel: maxPixel)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if let loaded = loaded { self.cacheImage(loaded, for: path) }
                    guard self.loadToken == token else { return }
                    if let loaded = loaded {
                        self.preview.content = .image(loaded.image)
                    } else {
                        self.preview.content = .failed(name: name)
                    }
                    self.detailLabel.stringValue = self.detailText(path: path, image: loaded)
                }
            }
        }
        // Warm the next photo so B/K feel instant.
        if let nextName = session.next {
            let nextPath = (session.engine.sourcePath as NSString).appendingPathComponent(nextName)
            if imageCache[nextPath] == nil {
                decodeQueue.async { [weak self] in
                    guard let loaded = ImageLoader.load(path: nextPath, maxPixel: maxPixel) else { return }
                    DispatchQueue.main.async { self?.cacheImage(loaded, for: nextPath) }
                }
            }
        }
    }

    private func resetPreviewState() {
        imageCache.removeAll()
        cacheOrder.removeAll()
        shownPath = nil
        loadToken += 1
    }

    // MARK: Keyboard

    /// Single-key shortcuts. Only called when the triage view itself has keyboard focus.
    func handleKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty, canAct else { return false }
        switch event.keyCode {
        case 124, 49: // right arrow, space
            skipAction(nil); return true
        case 123: // left arrow
            previousAction(nil); return true
        case 53: // escape: nothing to cancel here, and it must never move anything
            return true
        default:
            break
        }
        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch chars {
        case "b":
            // Ignore key repeat so holding the key can't bin a run of photos.
            if !event.isARepeat { binAction(nil) }
            return true
        case "k":
            if !event.isARepeat { keepAction(nil) }
            return true
        case "s":
            skipAction(nil); return true
        case "?", "/":
            helpAction(nil); return true
        default:
            return false
        }
    }

    // MARK: Actions

    func presentError(_ title: String, _ error: Error) {
        NSSound.beep()
        let message = describe(error)
        setStatus(title, isError: true)
        showAlert(on: window, style: .critical, title: title, message: message)
    }

    @objc func chooseFolderAction(_ sender: Any?) {
        guard let window = window, canAct else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.message = "Choose the folder that contains the photos to triage"
        panel.prompt = "Choose Folder"
        if let last = session?.engine.sourcePath ?? store.settings.lastSourceFolder {
            panel.directoryURL = URL(fileURLWithPath: last)
        }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            // Let the sheet finish closing before any error sheet appears.
            DispatchQueue.main.async { self?.openFolder(path: url.path) }
        }
    }

    /// Starts a fresh session (counters and undo history reset) for the given folder.
    @discardableResult
    func openFolder(path: String, remember: Bool = true, quiet: Bool = false) -> Bool {
        do {
            let engine = try TriageEngine(sourceFolder: path)
            if SettingsLocator.isInsideBundle(engine.sourcePath) {
                throw TriageError("That folder is inside an application bundle and can't be used as a photo folder.")
            }
            let newSession = try TriageSession(engine: engine)
            session = newSession
            resetPreviewState()
            setStatus(newSession.queue.isEmpty ? "" : "\(newSession.queue.count) photo\(newSession.queue.count == 1 ? "" : "s") to triage")
            refresh()
            window?.makeFirstResponder(rootView)
            if remember && store.settings.lastSourceFolder != engine.sourcePath {
                do {
                    try store.update { $0.lastSourceFolder = engine.sourcePath }
                } catch {
                    if !quiet { presentError("Couldn't save settings", error) }
                }
            }
            do {
                try engine.checkBin(settings: store.settings)
            } catch {
                if !quiet {
                    showAlert(on: window, title: "Check the bin folder", message: describe(error))
                }
                setStatus("Bin folder needs attention — see Preferences (⌘,)", isError: true)
            }
            return true
        } catch {
            if !quiet { presentError("Couldn't open the folder", error) }
            return false
        }
    }

    func reopenLastFolderIfPossible() {
        guard session == nil, let last = store.settings.lastSourceFolder else { return }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: last, isDirectory: &isDir), isDir.boolValue else { return }
        _ = openFolder(path: last, remember: false, quiet: true)
    }

    @objc func rescanAction(_ sender: Any?) {
        guard let session = session, canAct else { return }
        _ = openFolder(path: session.engine.sourcePath, remember: false)
    }

    @objc func reviewSkippedAction(_ sender: Any?) {
        guard let session = session, canAct else { return }
        session.restart()
        setStatus("Reviewing skipped photos")
        refresh()
    }

    @objc func binAction(_ sender: Any?) {
        guard let session = session, canAct, let name = session.current else { return }
        do {
            let record = try session.binCurrent(settings: store.settings)
            var text = "Moved “\(name)” to \(abbreviatePath(record.destDir))"
            if record.destName != name { text += " as “\(record.destName)”" }
            setStatus(text + "  ·  ⌘Z to undo")
        } catch {
            presentError("“\(name)” was not moved to the bin", error)
        }
        refresh()
    }

    @objc func skipAction(_ sender: Any?) {
        guard let session = session, canAct, let name = session.current else { return }
        session.skip()
        setStatus("Skipped “\(name)” — it stays in the folder")
        refresh()
    }

    @objc func previousAction(_ sender: Any?) {
        guard let session = session, canAct, session.index > 0 else { return }
        session.goBack()
        setStatus("")
        refresh()
    }

    @objc func keepAction(_ sender: Any?) {
        guard let session = session, canAct, let name = session.current, let window = window else { return }
        let settings = store.settings
        if settings.projects.isEmpty {
            showAlert(on: window, title: "No projects yet",
                      message: "Add at least one project in Preferences before keeping photos.",
                      buttons: ["Open Preferences", "Cancel"]) { [weak self] index in
                if index == 0 { self?.appDelegate?.showPreferences(nil) }
            }
            return
        }
        let panel = KeepPanelController(fileName: name, settings: settings)
        keepPanel = panel
        panel.onFinish = { [weak self] result in
            guard let self = self else { return }
            self.keepPanel = nil
            self.window?.makeFirstResponder(self.rootView)
            guard let result = result else {
                self.setStatus("Keep cancelled — nothing was moved")
                return
            }
            self.commitKeep(name: name, project: result.project, tags: result.tags)
        }
        panel.begin(on: window)
    }

    private func commitKeep(name: String, project: Project, tags: [String]) {
        guard let session = session, session.current == name else { return }
        do {
            let record = try session.keepCurrent(project: project, tags: tags, settings: store.settings)
            setStatus("Kept as “\(record.destName)”  ·  ⌘Z to undo")
            do {
                try store.update { s in
                    s.lastProjectID = project.id
                    guard let i = s.projects.firstIndex(where: { $0.id == project.id }) else { return }
                    var catalogue = s.projects[i].tags
                    for tag in tags where !catalogue.contains(tag) { catalogue.append(tag) }
                    s.projects[i].tags = catalogue.sorted(by: TriageEngine.orderedBefore)
                }
                appDelegate?.preferences?.absorbSavedTags()
            } catch {
                refresh()
                presentError("The photo was kept, but new tags couldn't be saved", error)
                return
            }
        } catch {
            presentError("“\(name)” was not moved", error)
        }
        refresh()
    }

    @objc func undoAction(_ sender: Any?) {
        guard let session = session, canAct, session.undoTitle != nil else { return }
        do {
            let result = try session.undo()
            setStatus(result.message)
            refresh()
            if let note = result.renamedNote {
                showAlert(on: window, style: .informational, title: "Photo put back under a different name", message: note)
            }
        } catch {
            refresh()
            presentError("Undo didn't complete", error)
        }
    }

    @objc func revealAction(_ sender: Any?) {
        guard let session = session else { return }
        if let path = session.currentPath {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } else {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: session.engine.sourcePath)
        }
    }

    @objc func helpAction(_ sender: Any?) {
        appDelegate?.showHelp(sender)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let hasCurrent = session?.current != nil && canAct
        switch menuItem.action {
        case #selector(binAction(_:)), #selector(keepAction(_:)), #selector(skipAction(_:)):
            return hasCurrent
        case #selector(previousAction(_:)):
            return (session?.index ?? 0) > 0 && canAct
        case #selector(revealAction(_:)):
            return session != nil
        case #selector(rescanAction(_:)):
            return session != nil && canAct
        case #selector(chooseFolderAction(_:)):
            return canAct
        default:
            return true
        }
    }

    // MARK: Window delegate

    func windowDidBecomeKey(_ notification: Notification) {
        if window?.firstResponder === window {
            window?.makeFirstResponder(rootView)
        }
    }
}
