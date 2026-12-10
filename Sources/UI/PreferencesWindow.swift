import AppKit
import UniformTypeIdentifiers

/// Preferences, also used as the first-run setup screen (with a welcome banner).
///
/// Edits are made to a draft held in memory. Nothing is written to the settings file
/// until Done is clicked; Cancel or closing the window discards the draft (after asking,
/// if there are changes).
final class PreferencesWindowController: NSWindowController, NSWindowDelegate,
                                         NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    let store: SettingsStore
    /// Supplies the engine of the folder currently open, so a custom bin can be checked against it.
    var currentEngine: (() -> TriageEngine?)?
    var onClose: (() -> Void)?

    private let projectsTable = NSTableView()
    private let tagsTable = NSTableView()
    private let tagsTitle = makeLabel("Tags", size: 13, weight: .semibold)
    private var removeProjectButton: NSButton!
    private var upButton: NSButton!
    private var downButton: NSButton!
    private var addTagButton: NSButton!
    private var removeTagButton: NSButton!
    private var binInsideRadio: NSButton!
    private var binCustomRadio: NSButton!
    private var chooseBinButton: NSButton!
    private let binPathLabel = makeLabel("", size: 12, color: .secondaryLabelColor)
    private let settingsPathLabel = makeLabel("", size: 12)
    private let settingsNoteLabel = makeLabel("", size: 11, color: .secondaryLabelColor, wraps: true)
    private var relocateButton: NSButton!
    private let banner = NSView()
    private var bannerHeight: NSLayoutConstraint!
    private var setupMode = false

    /// What the window shows and edits. Saved only by Done.
    private(set) var draft: AppSettings
    private var closeConfirmed = false
    private let pendingLabel = makeLabel("", size: 11, color: .secondaryLabelColor)

    private var projects: [Project] { draft.projects }

    /// True when the draft differs from what is saved.
    var hasUnsavedChanges: Bool {
        let saved = store.settings
        return draft.projects != saved.projects || draft.binMode != saved.binMode
            || draft.customBinPath != saved.customBinPath
    }

    /// Applies a change to the draft after validating it. Nothing is written to disk.
    private func editDraft(_ body: (inout AppSettings) throws -> Void) throws {
        var copy = draft
        try body(&copy)
        try copy.validate()
        draft = copy
        updatePendingState()
    }

    private func updatePendingState() {
        let pending = hasUnsavedChanges
        window?.isDocumentEdited = pending
        if pending {
            pendingLabel.stringValue = "Unsaved changes — click Done to save them."
        } else if !store.settings.setupDone {
            pendingLabel.stringValue = "Nothing is saved until you click Done."
        } else {
            pendingLabel.stringValue = "Changes are saved when you click Done."
        }
    }

    init(store: SettingsStore) {
        self.store = store
        self.draft = store.settings
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 700),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Photo Triage Preferences"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        buildUI()
        window.center()
        reloadAll(selectProject: 0)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func present(setup: Bool) {
        if window?.isVisible != true {
            // Start from what is saved each time the window is opened.
            draft = store.settings
            closeConfirmed = false
        }
        setupMode = setup
        banner.isHidden = !setup
        bannerHeight.constant = setup ? 74 : 0
        window?.title = setup ? "Welcome to Photo Triage" : "Photo Triage Preferences"
        reloadAll(selectProject: max(projectsTable.selectedRow, 0))
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Layout

    private func sectionTitle(_ text: String) -> NSTextField {
        makeLabel(text, size: 13, weight: .semibold)
    }

    private func smallButton(_ title: String, _ action: Selector, tip: String) -> NSButton {
        let b = makeButton(title, target: self, action: action)
        b.toolTip = tip
        b.setAccessibilityLabel(tip)
        b.widthAnchor.constraint(greaterThanOrEqualToConstant: 34).isActive = true
        return b
    }

    private func makeTable(_ table: NSTableView, columns: [(id: String, title: String, width: CGFloat)]) -> NSScrollView {
        for c in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(c.id))
            column.title = c.title
            column.width = c.width
            column.minWidth = min(c.width, 30)
            column.resizingMask = c.id == "key" ? [] : .autoresizingMask
            table.addTableColumn(column)
        }
        table.rowHeight = 26
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        return scroll
    }

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        return box
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        // Banner (setup only)
        banner.translatesAutoresizingMaskIntoConstraints = false
        banner.wantsLayer = true
        banner.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
        banner.layer?.cornerRadius = 10
        let bannerTitle = makeLabel("Welcome — let's set things up", size: 15, weight: .semibold)
        let bannerBody = makeLabel("Check your projects and the bin folder below, then click Done. Everything here can be changed later in Preferences (⌘,).",
                                   size: 12, color: .secondaryLabelColor, wraps: true)
        banner.addSubview(bannerTitle)
        banner.addSubview(bannerBody)
        bannerHeight = banner.heightAnchor.constraint(equalToConstant: 0)

        // Projects + tags
        let projectsTitle = sectionTitle("Projects")
        let projectsScroll = makeTable(projectsTable, columns: [("key", "Key", 38), ("name", "Name (also the folder name)", 250)])
        let tagsScroll = makeTable(tagsTable, columns: [("tag", "Tag", 250)])
        tagsTable.headerView = nil
        let addProject = smallButton("+", #selector(addProject(_:)), tip: "Add a project")
        removeProjectButton = smallButton("−", #selector(removeProject(_:)), tip: "Remove the selected project from the list")
        upButton = smallButton("↑", #selector(moveProjectUp(_:)), tip: "Move the project up (changes its number key)")
        downButton = smallButton("↓", #selector(moveProjectDown(_:)), tip: "Move the project down (changes its number key)")
        addTagButton = smallButton("+", #selector(addTag(_:)), tip: "Add a tag to this project's catalogue")
        removeTagButton = smallButton("−", #selector(removeTag(_:)), tip: "Remove the selected tag from the catalogue")
        let projectButtons = NSStackView(views: [addProject, removeProjectButton, upButton, downButton])
        projectButtons.spacing = 6
        projectButtons.translatesAutoresizingMaskIntoConstraints = false
        let tagButtons = NSStackView(views: [addTagButton, removeTagButton])
        tagButtons.spacing = 6
        tagButtons.translatesAutoresizingMaskIntoConstraints = false
        let editHint = makeLabel("Double-click a name to edit it.", size: 11, color: .secondaryLabelColor)
        let note = makeLabel(
            "Each project is a folder inside your photo folder, created the first time you keep a photo in it. Renaming or removing a project or tag only affects photos you keep from now on: existing folders and file names are never renamed, moved or deleted. Tags are lowercase with hyphens (“Golden Hour” becomes “golden-hour”) and only appear in file names:  Project -- tag -- tag -- original-name.jpg",
            size: 11, color: .secondaryLabelColor, wraps: true)

        // Bin
        let binTitle = sectionTitle("Bin folder")
        binInsideRadio = NSButton(radioButtonWithTitle: "A folder named “\(NameRules.defaultBinFolderName)” inside the photo folder",
                                  target: self, action: #selector(binModeChanged(_:)))
        binCustomRadio = NSButton(radioButtonWithTitle: "One specific folder for every photo folder:",
                                  target: self, action: #selector(binModeChanged(_:)))
        binInsideRadio.translatesAutoresizingMaskIntoConstraints = false
        binCustomRadio.translatesAutoresizingMaskIntoConstraints = false
        binCustomRadio.setContentHuggingPriority(.required, for: .horizontal)
        binInsideRadio.setContentHuggingPriority(.required, for: .horizontal)
        chooseBinButton = makeButton("Choose…", target: self, action: #selector(chooseBin(_:)))
        chooseBinButton.setContentHuggingPriority(.required, for: .horizontal)
        let binNote = makeLabel("Binned photos are only moved there — Photo Triage never deletes a photo. A specific folder is stored as a full path, so on another Mac you may need to choose it again.",
                                size: 11, color: .secondaryLabelColor, wraps: true)

        // Settings file
        let settingsTitle = sectionTitle("Settings file")
        settingsPathLabel.isSelectable = true
        let reveal = makeButton("Reveal in Finder", target: self, action: #selector(revealSettings(_:)))
        let export = makeButton("Export…", target: self, action: #selector(exportSettings(_:)))
        let importButton = makeButton("Import…", target: self, action: #selector(importSettings(_:)))
        relocateButton = makeButton("Move", target: self, action: #selector(relocateSettings(_:)))
        let settingsButtons = NSStackView(views: [reveal, export, importButton, relocateButton])
        settingsButtons.spacing = 8
        settingsButtons.translatesAutoresizingMaskIntoConstraints = false

        let cancel = makeButton("Cancel", target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        cancel.controlSize = .large
        let done = makeButton("Done", target: self, action: #selector(done(_:)))
        // Deliberately no Return key equivalent: Return ends an inline rename and must not close the window.
        done.bezelColor = .controlAccentColor
        done.controlSize = .large

        let sep1 = separator()
        let sep2 = separator()
        let all: [NSView] = [banner, projectsTitle, tagsTitle, projectsScroll, tagsScroll, projectButtons, tagButtons,
                             editHint, note, sep1, binTitle, binInsideRadio, binCustomRadio, chooseBinButton,
                             binPathLabel, binNote, sep2, settingsTitle, settingsPathLabel, settingsNoteLabel,
                             settingsButtons, done, cancel, pendingLabel]
        for v in all { content.addSubview(v) }

        let m: CGFloat = 24
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            banner.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            banner.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),
            bannerHeight,
            bannerTitle.topAnchor.constraint(equalTo: banner.topAnchor, constant: 10),
            bannerTitle.leadingAnchor.constraint(equalTo: banner.leadingAnchor, constant: 14),
            bannerBody.topAnchor.constraint(equalTo: bannerTitle.bottomAnchor, constant: 4),
            bannerBody.leadingAnchor.constraint(equalTo: bannerTitle.leadingAnchor),
            bannerBody.trailingAnchor.constraint(equalTo: banner.trailingAnchor, constant: -14),

            projectsTitle.topAnchor.constraint(equalTo: banner.bottomAnchor, constant: 14),
            projectsTitle.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            tagsTitle.topAnchor.constraint(equalTo: projectsTitle.topAnchor),
            tagsTitle.leadingAnchor.constraint(equalTo: tagsScroll.leadingAnchor),
            tagsTitle.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),

            projectsScroll.topAnchor.constraint(equalTo: projectsTitle.bottomAnchor, constant: 8),
            projectsScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            projectsScroll.heightAnchor.constraint(equalToConstant: 190),
            tagsScroll.topAnchor.constraint(equalTo: projectsScroll.topAnchor),
            tagsScroll.leadingAnchor.constraint(equalTo: projectsScroll.trailingAnchor, constant: 20),
            tagsScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),
            tagsScroll.widthAnchor.constraint(equalTo: projectsScroll.widthAnchor),
            tagsScroll.heightAnchor.constraint(equalTo: projectsScroll.heightAnchor),

            projectButtons.topAnchor.constraint(equalTo: projectsScroll.bottomAnchor, constant: 8),
            projectButtons.leadingAnchor.constraint(equalTo: projectsScroll.leadingAnchor),
            editHint.centerYAnchor.constraint(equalTo: projectButtons.centerYAnchor),
            editHint.trailingAnchor.constraint(equalTo: projectsScroll.trailingAnchor),
            editHint.leadingAnchor.constraint(greaterThanOrEqualTo: projectButtons.trailingAnchor, constant: 8),
            tagButtons.topAnchor.constraint(equalTo: projectButtons.topAnchor),
            tagButtons.leadingAnchor.constraint(equalTo: tagsScroll.leadingAnchor),

            note.topAnchor.constraint(equalTo: projectButtons.bottomAnchor, constant: 12),
            note.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            note.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),

            sep1.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 14),
            sep1.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            sep1.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),

            binTitle.topAnchor.constraint(equalTo: sep1.bottomAnchor, constant: 14),
            binTitle.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            binInsideRadio.topAnchor.constraint(equalTo: binTitle.bottomAnchor, constant: 8),
            binInsideRadio.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            binCustomRadio.topAnchor.constraint(equalTo: binInsideRadio.bottomAnchor, constant: 8),
            binCustomRadio.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            chooseBinButton.leadingAnchor.constraint(equalTo: binCustomRadio.trailingAnchor, constant: 10),
            chooseBinButton.centerYAnchor.constraint(equalTo: binCustomRadio.centerYAnchor),
            binPathLabel.leadingAnchor.constraint(equalTo: chooseBinButton.trailingAnchor, constant: 10),
            binPathLabel.centerYAnchor.constraint(equalTo: binCustomRadio.centerYAnchor),
            binPathLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),
            binNote.topAnchor.constraint(equalTo: binCustomRadio.bottomAnchor, constant: 10),
            binNote.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            binNote.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),

            sep2.topAnchor.constraint(equalTo: binNote.bottomAnchor, constant: 14),
            sep2.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            sep2.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),

            settingsTitle.topAnchor.constraint(equalTo: sep2.bottomAnchor, constant: 14),
            settingsTitle.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            settingsPathLabel.topAnchor.constraint(equalTo: settingsTitle.bottomAnchor, constant: 8),
            settingsPathLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            settingsPathLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),
            settingsNoteLabel.topAnchor.constraint(equalTo: settingsPathLabel.bottomAnchor, constant: 4),
            settingsNoteLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            settingsNoteLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),
            settingsButtons.topAnchor.constraint(equalTo: settingsNoteLabel.bottomAnchor, constant: 10),
            settingsButtons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),

            done.topAnchor.constraint(greaterThanOrEqualTo: settingsButtons.bottomAnchor, constant: 10),
            done.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),
            done.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
            done.widthAnchor.constraint(greaterThanOrEqualToConstant: 96),
            cancel.trailingAnchor.constraint(equalTo: done.leadingAnchor, constant: -10),
            cancel.centerYAnchor.constraint(equalTo: done.centerYAnchor),
            cancel.widthAnchor.constraint(greaterThanOrEqualToConstant: 96),
            pendingLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            pendingLabel.centerYAnchor.constraint(equalTo: done.centerYAnchor),
            pendingLabel.trailingAnchor.constraint(lessThanOrEqualTo: cancel.leadingAnchor, constant: -12),
            settingsButtons.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -18)
        ])
    }

    // MARK: Reloading

    private func reloadAll(selectProject: Int? = nil) {
        let keep = selectProject ?? projectsTable.selectedRow
        projectsTable.reloadData()
        if !projects.isEmpty {
            let row = max(0, min(keep, projects.count - 1))
            projectsTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        reloadTags()
        reloadBin()
        reloadSettingsSection()
        updatePendingState()
    }

    private var selectedProjectIndex: Int? {
        let row = projectsTable.selectedRow
        return projects.indices.contains(row) ? row : nil
    }

    private func reloadTags() {
        tagsTable.reloadData()
        if let i = selectedProjectIndex {
            tagsTitle.stringValue = "Tags for “\(projects[i].name)”"
        } else {
            tagsTitle.stringValue = "Tags"
        }
        updateButtons()
    }

    private func updateButtons() {
        let p = selectedProjectIndex
        removeProjectButton.isEnabled = p != nil
        upButton.isEnabled = (p ?? 0) > 0
        downButton.isEnabled = p != nil && p! < projects.count - 1
        addTagButton.isEnabled = p != nil
        removeTagButton.isEnabled = p != nil && tagsTable.selectedRow >= 0
    }

    private func reloadBin() {
        let s = draft
        binInsideRadio.state = s.binMode == .insideSource ? .on : .off
        binCustomRadio.state = s.binMode == .custom ? .on : .off
        if let path = s.customBinPath {
            let exists = FileManager.default.fileExists(atPath: path)
            binPathLabel.stringValue = abbreviatePath(path) + (exists ? "" : "   (not found on this Mac)")
            binPathLabel.textColor = exists ? .secondaryLabelColor : .systemRed
            binPathLabel.toolTip = path
        } else {
            binPathLabel.stringValue = "No folder chosen"
            binPathLabel.textColor = .secondaryLabelColor
        }
    }

    private func reloadSettingsSection() {
        settingsPathLabel.stringValue = store.fileURL.path
        settingsPathLabel.toolTip = store.fileURL.path
        var note = store.locationDescription
        if !store.fileExists {
            note += " The file doesn't exist yet; it is created when you click Done."
        }
        settingsNoteLabel.stringValue = note
        switch store.kind {
        case .besideApp:
            relocateButton.title = "Move to Application Support"
            relocateButton.isEnabled = true
            relocateButton.toolTip = "Keep the settings file in ~/Library/Application Support/Photo Triage instead."
        case .applicationSupport:
            relocateButton.title = "Move Beside the App"
            relocateButton.isEnabled = store.locator.besideAppDir != nil
            relocateButton.toolTip = store.locator.besideAppProblem.map { "Not available: \($0)" }
                ?? "Keep the settings file next to Photo Triage.app so they travel together."
        }
    }

    private func fail(_ title: String, _ error: Error) {
        NSSound.beep()
        showAlert(on: window, title: title, message: describe(error))
    }

    // MARK: Tables

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === projectsTable { return projects.count }
        guard let i = selectedProjectIndex else { return 0 }
        return projects[i].tags.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let columnID = tableColumn?.identifier.rawValue ?? ""
        let id = NSUserInterfaceItemIdentifier("cell-" + columnID)
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = id
            let field = NSTextField()
            field.isBordered = false
            field.drawsBackground = false
            field.font = NSFont.systemFont(ofSize: 13)
            field.lineBreakMode = .byTruncatingTail
            field.translatesAutoresizingMaskIntoConstraints = false
            field.cell?.usesSingleLineMode = true
            cell.addSubview(field)
            cell.textField = field
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        }
        guard let field = cell.textField else { return cell }
        field.delegate = self
        if tableView === projectsTable {
            if columnID == "key" {
                field.stringValue = row < 9 ? "\(row + 1)" : "–"
                field.isEditable = false
                field.isSelectable = false
                field.textColor = .secondaryLabelColor
                field.alignment = .center
            } else {
                field.stringValue = projects[row].name
                field.isEditable = true
                field.textColor = .labelColor
            }
        } else if let i = selectedProjectIndex, projects[i].tags.indices.contains(row) {
            field.stringValue = projects[i].tags[row]
            field.isEditable = true
            field.textColor = .labelColor
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if (notification.object as? NSTableView) === projectsTable {
            reloadTags()
        } else {
            updateButtons()
        }
    }

    /// Fires when an inline edit ends for any reason (Return, Tab, or clicking away).
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        let text = field.stringValue
        let projectRow = projectsTable.row(for: field)
        let tagRow = tagsTable.row(for: field)
        // Apply after the field editor has been torn down.
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if projectRow >= 0 {
                self.renameProject(row: projectRow, to: text)
            } else if tagRow >= 0 {
                self.renameTag(row: tagRow, to: text)
            }
        }
    }

    // MARK: Projects

    func selectProject(row: Int) {
        guard projects.indices.contains(row) else { return }
        projectsTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        reloadTags()
    }

    /// Starts an inline rename of a project, exactly as a double-click does.
    func beginEditingProject(row: Int) {
        guard projects.indices.contains(row) else { return }
        projectsTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        projectsTable.editColumn(1, row: row, with: nil, select: true)
    }

    func renameProject(row: Int, to raw: String) {
        guard projects.indices.contains(row) else { return }
        let old = projects[row].name
        if raw == old { return }
        do {
            let others = projects.enumerated().filter { $0.offset != row }.map { $0.element.name }
            let name = try NameRules.validateProjectName(raw, others: others)
            try editDraft { $0.projects[row].name = name }
        } catch {
            fail("The project name wasn't changed", error)
        }
        reloadAll(selectProject: row)
    }

    @objc func addProject(_ sender: Any?) {
        window?.makeFirstResponder(nil)
        let names = projects.map { $0.name }
        var candidate = "New Project"
        var n = 2
        while (try? NameRules.validateProjectName(candidate, others: names)) == nil {
            candidate = "New Project \(n)"
            n += 1
            if n > 500 { return }
        }
        do {
            try editDraft { $0.projects.append(Project(name: candidate)) }
        } catch {
            fail("The project wasn't added", error)
            return
        }
        let row = projects.count - 1
        reloadAll(selectProject: row)
        projectsTable.scrollRowToVisible(row)
        projectsTable.editColumn(1, row: row, with: nil, select: true)
    }

    @objc func removeProject(_ sender: Any?) {
        window?.makeFirstResponder(nil)
        guard let row = selectedProjectIndex else { return }
        let project = projects[row]
        showAlert(on: window, title: "Remove “\(project.name)” from the project list?",
                  message: "Only the list entry and its tag catalogue are removed. The “\(project.name)” folder and every photo already in it stay exactly where they are.",
                  buttons: ["Remove", "Cancel"]) { [weak self] index in
            guard index == 0, let self = self else { return }
            do {
                try self.editDraft { s in
                    s.projects.removeAll { $0.id == project.id }
                    if s.lastProjectID == project.id { s.lastProjectID = nil }
                }
            } catch {
                self.fail("The project wasn't removed", error)
            }
            self.reloadAll(selectProject: row)
        }
    }

    private func moveProject(by delta: Int) {
        window?.makeFirstResponder(nil)
        guard let row = selectedProjectIndex else { return }
        let target = row + delta
        guard projects.indices.contains(target) else { return }
        do {
            try editDraft { $0.projects.swapAt(row, target) }
        } catch {
            fail("The order wasn't changed", error)
        }
        reloadAll(selectProject: target)
    }

    @objc func moveProjectUp(_ sender: Any?) { moveProject(by: -1) }
    @objc func moveProjectDown(_ sender: Any?) { moveProject(by: 1) }

    // MARK: Tags

    func renameTag(row: Int, to raw: String) {
        guard let p = selectedProjectIndex, projects[p].tags.indices.contains(row) else { return }
        let old = projects[p].tags[row]
        if raw == old { return }
        var selectRow = row
        do {
            let others = projects[p].tags.enumerated().filter { $0.offset != row }.map { $0.element }
            let tag = try NameRules.validateTag(raw, others: others)
            try editDraft { s in
                s.projects[p].tags[row] = tag
                s.projects[p].tags.sort(by: TriageEngine.orderedBefore)
            }
            selectRow = projects[p].tags.firstIndex(of: tag) ?? row
        } catch {
            fail("The tag wasn't changed", error)
        }
        reloadTags()
        tagsTable.selectRowIndexes(IndexSet(integer: selectRow), byExtendingSelection: false)
    }

    @objc func addTag(_ sender: Any?) {
        window?.makeFirstResponder(nil)
        guard let p = selectedProjectIndex else { return }
        let existing = projects[p].tags
        var candidate = "new-tag"
        var n = 2
        while existing.contains(candidate) {
            candidate = "new-tag-\(n)"
            n += 1
        }
        do {
            try editDraft { s in
                s.projects[p].tags.append(candidate)
                s.projects[p].tags.sort(by: TriageEngine.orderedBefore)
            }
        } catch {
            fail("The tag wasn't added", error)
            return
        }
        reloadTags()
        if let row = projects[p].tags.firstIndex(of: candidate) {
            tagsTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tagsTable.scrollRowToVisible(row)
            tagsTable.editColumn(0, row: row, with: nil, select: true)
        }
    }

    @objc func removeTag(_ sender: Any?) {
        window?.makeFirstResponder(nil)
        guard let p = selectedProjectIndex else { return }
        let row = tagsTable.selectedRow
        guard projects[p].tags.indices.contains(row) else { return }
        do {
            try editDraft { $0.projects[p].tags.remove(at: row) }
        } catch {
            fail("The tag wasn't removed", error)
        }
        reloadTags()
        if !projects[p].tags.isEmpty {
            tagsTable.selectRowIndexes(IndexSet(integer: min(row, projects[p].tags.count - 1)), byExtendingSelection: false)
        }
    }

    // MARK: Bin

    @objc func binModeChanged(_ sender: NSButton) {
        window?.makeFirstResponder(nil)
        if sender === binInsideRadio {
            do {
                try editDraft { $0.binMode = .insideSource }
            } catch {
                fail("The bin folder wasn't changed", error)
            }
            reloadBin()
        } else if let path = draft.customBinPath {
            applyCustomBin(path: path)
        } else {
            chooseBin(sender)
        }
    }

    @objc func chooseBin(_ sender: Any?) {
        guard let window = window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose the folder that binned photos are moved to"
        panel.prompt = "Use as Bin"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self = self else { return }
            guard response == .OK, let url = panel.url else {
                self.reloadBin()
                return
            }
            DispatchQueue.main.async { self.applyCustomBin(path: url.path) }
        }
    }

    /// Validates and stores a custom bin folder. The canonical (symlink-free) path is
    /// stored so a later change in where the path leads can be detected.
    func applyCustomBin(path: String) {
        do {
            guard let real = TriageEngine.realPath(path) else {
                throw TriageError("That folder was not found:\n\(path)\nChoose the bin folder again.")
            }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: real, isDirectory: &isDir), isDir.boolValue else {
                throw TriageError("That is not a folder:\n\(real)")
            }
            if SettingsLocator.isInsideBundle(real) {
                throw TriageError("The bin can't be inside an application bundle.")
            }
            var candidate = draft
            candidate.binMode = .custom
            candidate.customBinPath = real
            if let engine = currentEngine?() {
                try engine.checkBin(settings: candidate)
            }
            try editDraft { s in
                s.binMode = .custom
                s.customBinPath = real
            }
        } catch {
            fail("That folder can't be used as the bin", error)
        }
        reloadBin()
    }

    // MARK: Settings file

    @objc func revealSettings(_ sender: Any?) {
        if store.fileExists {
            NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
        } else {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: store.fileURL.deletingLastPathComponent().path)
        }
    }

    @objc func exportSettings(_ sender: Any?) {
        guard let window = window else { return }
        window.makeFirstResponder(nil)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Photo Triage Settings Export.json"
        panel.allowedContentTypes = [.json]
        panel.message = "Export projects, tags and the bin choice as a JSON file"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self = self else { return }
            DispatchQueue.main.async {
                do {
                    try self.store.exportSettings(self.draft, to: url)
                } catch {
                    self.fail("Export didn't complete", error)
                }
            }
        }
    }

    @objc func importSettings(_ sender: Any?) {
        guard let window = window else { return }
        window.makeFirstResponder(nil)
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        panel.message = "Choose a Photo Triage settings JSON file to import"
        panel.prompt = "Import"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self = self else { return }
            DispatchQueue.main.async { self.importSettings(from: url) }
        }
    }

    func importSettings(from url: URL) {
        let imported: AppSettings
        do {
            imported = try SettingsStore.readImport(from: url)
        } catch {
            fail("Nothing was imported", error)
            return
        }
        let names = imported.projects.map { $0.name }.joined(separator: ", ")
        showAlert(on: window, title: "Replace your projects and tags with the imported ones?",
                  message: "The file contains \(imported.projects.count) project\(imported.projects.count == 1 ? "" : "s")\(names.isEmpty ? "" : ": \(names)"). The project list, tag catalogues and bin choice shown here will be replaced; nothing is saved until you click Done. Photos and folders on disk are not touched.",
                  buttons: ["Replace", "Cancel"]) { [weak self] index in
            guard index == 0, let self = self else { return }
            do {
                try self.editDraft { d in
                    d.projects = imported.projects
                    d.binMode = imported.binMode
                    d.customBinPath = imported.customBinPath
                }
            } catch {
                self.fail("Nothing was imported", error)
            }
            self.reloadAll(selectProject: 0)
        }
    }

    @objc func relocateSettings(_ sender: Any?) {
        window?.makeFirstResponder(nil)
        let target: SettingsLocationKind = store.kind == .besideApp ? .applicationSupport : .besideApp
        do {
            try store.relocate(to: target)
        } catch {
            fail("The settings file wasn't moved", error)
        }
        reloadSettingsSection()
    }

    // MARK: Done / Cancel

    /// Tags added by keeping photos while this window is open are carried into the
    /// draft, so clicking Done doesn't drop them.
    func absorbSavedTags() {
        guard window?.isVisible == true else { return }
        for saved in store.settings.projects {
            guard let i = draft.projects.firstIndex(where: { $0.id == saved.id }) else { continue }
            let missing = saved.tags.filter { !draft.projects[i].tags.contains($0) }
            if missing.isEmpty { continue }
            draft.projects[i].tags = (draft.projects[i].tags + missing).sorted(by: TriageEngine.orderedBefore)
        }
        reloadTags()
        updatePendingState()
    }

    /// Writes the draft to the settings file and marks setup as done.
    func save() throws {
        let d = draft
        try store.update { s in
            s.projects = d.projects
            s.binMode = d.binMode
            s.customBinPath = d.customBinPath
            s.setupDone = true
            if let last = s.lastProjectID, !d.projects.contains(where: { $0.id == last }) {
                s.lastProjectID = nil
            }
        }
        draft = store.settings
        updatePendingState()
        reloadSettingsSection()
    }

    @objc func done(_ sender: Any?) {
        guard let window = window else { return }
        // Commit any inline edit first.
        if !window.makeFirstResponder(nil) { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            do {
                try self.save()
            } catch {
                self.fail("The settings couldn't be saved", error)
                return
            }
            self.closeConfirmed = true
            self.window?.close()
        }
    }

    @objc func cancel(_ sender: Any?) {
        // An Esc pressed while renaming only abandons that rename (handled by the field).
        window?.performClose(sender)
    }

    func discardChanges() {
        draft = store.settings
        reloadAll(selectProject: 0)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        _ = sender.makeFirstResponder(nil)
        if closeConfirmed || !hasUnsavedChanges { return true }
        showAlert(on: sender, title: "Save the changes you made?",
                  message: "Your changes to projects, tags or the bin folder have not been saved yet.",
                  buttons: ["Save", "Don't Save", "Cancel"]) { [weak self] index in
            guard let self = self else { return }
            switch index {
            case 0:
                do {
                    try self.save()
                } catch {
                    DispatchQueue.main.async { self.fail("The settings couldn't be saved", error) }
                    return
                }
            case 1:
                self.discardChanges()
            default:
                return
            }
            self.closeConfirmed = true
            DispatchQueue.main.async { self.window?.close() }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        closeConfirmed = false
        onClose?()
    }
}
