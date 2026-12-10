import AppKit

/// Sheet window for the Keep flow. Esc always cancels without moving anything.
final class KeepPanel: NSPanel {
    weak var controller: KeepPanelController?

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        controller?.cancel()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.type == .keyDown, mods == [.command], event.keyCode == 36 || event.keyCode == 76 {
            controller?.commandReturn()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// First responder during the project step: there is no text field then, so digits and
/// arrows can be used directly.
final class KeyCatcherView: NSView {
    var onKey: ((NSEvent) -> Bool)?
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true { return }
        super.keyDown(with: event)
    }
}

final class ProjectRowButton: NSButton {
    var number: Int = 0
    var isChosen = false { didSet { needsDisplay = true } }

    override var acceptsFirstResponder: Bool { false }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 46) }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0, dy: 2)
        let base: NSColor = isChosen ? NSColor.controlAccentColor : NSColor(calibratedWhite: 1, alpha: 0.07)
        (isHighlighted ? (base.blended(withFraction: 0.2, of: .black) ?? base) : base).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9).fill()

        let badge = NSRect(x: rect.minX + 10, y: rect.midY - 13, width: 26, height: 26)
        NSColor.black.withAlphaComponent(0.28).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 6, yRadius: 6).fill()
        let numberText = number <= 9 ? "\(number)" : "·"
        let num = NSAttributedString(string: numberText, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        let ns = num.size()
        num.draw(at: NSPoint(x: badge.midX - ns.width / 2, y: badge.midY - ns.height / 2))

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let name = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 17, weight: .medium),
            .foregroundColor: NSColor.white,
            .paragraphStyle: style
        ])
        let h = name.size().height
        name.draw(in: NSRect(x: badge.maxX + 12, y: rect.midY - h / 2, width: rect.width - badge.width - 36, height: h))
    }
}

final class NonFocusTableView: NSTableView {
    override var acceptsFirstResponder: Bool { false }
}

final class KeepPanelController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    struct Result {
        let project: Project
        let tags: [String]
    }

    enum Row: Equatable {
        case existing(String)
        case create(String)
        var tag: String {
            switch self {
            case .existing(let t), .create(let t): return t
            }
        }
    }

    /// Called exactly once: with a result when the user commits, nil when cancelled.
    var onFinish: ((Result?) -> Void)?

    let panel: KeepPanel
    private let fileName: String
    private let projects: [Project]
    private var highlightedProject = 0
    private(set) var chosenProject: Project?
    private(set) var selectedTags: [String] = []
    private(set) var rows: [Row] = []
    private var highlightedRow: Int?
    private var finished = false

    private let projectStage = KeyCatcherView()
    private let tagStage = NSView()
    private var projectButtons: [ProjectRowButton] = []
    private let projectScroll = NSScrollView()

    private let tagTitle = makeLabel("", size: 20, weight: .semibold)
    private let selectedLabel = makeLabel("", size: 13, wraps: true)
    let tagField = NSTextField()
    private let table = NonFocusTableView()
    private let previewLabel = makeLabel("", size: 12, color: .secondaryLabelColor, wraps: true)
    private let messageLabel = makeLabel("", size: 12, color: .systemRed, wraps: true)
    private var keepButton: NSButton!

    init(fileName: String, settings: AppSettings) {
        self.fileName = fileName
        self.projects = settings.projects
        panel = KeepPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 520),
                          styleMask: [.titled], backing: .buffered, defer: false)
        super.init()
        panel.controller = self
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isReleasedWhenClosed = false
        if let last = settings.lastProjectID, let i = projects.firstIndex(where: { $0.id == last }) {
            highlightedProject = i
        }
        buildUI()
        showProjectStage()
    }

    func begin(on window: NSWindow) {
        window.beginSheet(panel, completionHandler: nil)
        panel.makeFirstResponder(projectStage)
    }

    // MARK: Layout

    private func buildUI() {
        let content = NSView()
        panel.contentView = content
        projectStage.translatesAutoresizingMaskIntoConstraints = false
        tagStage.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(projectStage)
        content.addSubview(tagStage)
        let insets = NSEdgeInsets(top: 22, left: 26, bottom: 20, right: 26)
        projectStage.pinEdges(to: content, insets: insets)
        tagStage.pinEdges(to: content, insets: insets)
        buildProjectStage()
        buildTagStage()
    }

    private func buildProjectStage() {
        projectStage.onKey = { [weak self] event in self?.handleProjectKey(event) ?? false }
        let title = makeLabel("Keep in which project?", size: 20, weight: .semibold)
        let subtitle = makeLabel(fileName, size: 12, color: .secondaryLabelColor)
        let hint = makeLabel("Press 1–9, or use ↑ ↓ and Return.  Esc cancels — nothing is moved.", size: 12, color: .secondaryLabelColor)
        let cancel = makeButton("Cancel", target: self, action: #selector(cancelClicked(_:)))
        cancel.refusesFirstResponder = true

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        for (i, project) in projects.enumerated() {
            let b = ProjectRowButton(title: project.name, target: self, action: #selector(projectClicked(_:)))
            b.isBordered = false
            b.number = i + 1
            b.tag = i
            b.refusesFirstResponder = true
            b.translatesAutoresizingMaskIntoConstraints = false
            b.setAccessibilityLabel("\(i + 1): \(project.name)")
            projectButtons.append(b)
            stack.addArrangedSubview(b)
            b.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        let flipped = FlippedView()
        flipped.translatesAutoresizingMaskIntoConstraints = false
        flipped.addSubview(stack)
        projectScroll.documentView = flipped
        projectScroll.drawsBackground = false
        projectScroll.hasVerticalScroller = true
        projectScroll.autohidesScrollers = true
        projectScroll.translatesAutoresizingMaskIntoConstraints = false

        for v in [title, subtitle, projectScroll, hint, cancel] as [NSView] { projectStage.addSubview(v) }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: projectStage.topAnchor),
            title.leadingAnchor.constraint(equalTo: projectStage.leadingAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: projectStage.trailingAnchor),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            subtitle.leadingAnchor.constraint(equalTo: projectStage.leadingAnchor),
            subtitle.trailingAnchor.constraint(equalTo: projectStage.trailingAnchor),
            projectScroll.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 16),
            projectScroll.leadingAnchor.constraint(equalTo: projectStage.leadingAnchor),
            projectScroll.trailingAnchor.constraint(equalTo: projectStage.trailingAnchor),
            projectScroll.bottomAnchor.constraint(equalTo: cancel.topAnchor, constant: -16),
            cancel.trailingAnchor.constraint(equalTo: projectStage.trailingAnchor),
            cancel.bottomAnchor.constraint(equalTo: projectStage.bottomAnchor),
            hint.leadingAnchor.constraint(equalTo: projectStage.leadingAnchor),
            hint.centerYAnchor.constraint(equalTo: cancel.centerYAnchor),
            hint.trailingAnchor.constraint(lessThanOrEqualTo: cancel.leadingAnchor, constant: -12),

            flipped.leadingAnchor.constraint(equalTo: projectScroll.contentView.leadingAnchor),
            flipped.trailingAnchor.constraint(equalTo: projectScroll.contentView.trailingAnchor),
            flipped.topAnchor.constraint(equalTo: projectScroll.contentView.topAnchor),
            stack.topAnchor.constraint(equalTo: flipped.topAnchor),
            stack.leadingAnchor.constraint(equalTo: flipped.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: flipped.trailingAnchor, constant: -2),
            stack.bottomAnchor.constraint(equalTo: flipped.bottomAnchor)
        ])
    }

    private func buildTagStage() {
        let back = NSButton(title: "‹ Projects", target: self, action: #selector(backClicked(_:)))
        back.bezelStyle = .inline
        back.refusesFirstResponder = true
        back.translatesAutoresizingMaskIntoConstraints = false

        tagField.translatesAutoresizingMaskIntoConstraints = false
        tagField.font = NSFont.systemFont(ofSize: 16)
        tagField.placeholderString = "Type to filter or add a tag (optional)"
        tagField.delegate = self
        tagField.focusRingType = .default
        tagField.usesSingleLineMode = true
        tagField.cell?.isScrollable = true
        tagField.setAccessibilityLabel("Tag filter")

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("tag"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 30
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked(_:))
        table.allowsEmptySelection = true
        table.allowsMultipleSelection = false
        table.backgroundColor = .clear
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        if #available(macOS 11.0, *) { table.style = .inset }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let hint = makeLabel("Return adds the highlighted tag; with an empty field it keeps the photo.  ⌘Return keeps now.  ⌫ removes the last tag.  Esc cancels.",
                             size: 11, color: .secondaryLabelColor, wraps: true)
        let cancel = makeButton("Cancel", target: self, action: #selector(cancelClicked(_:)))
        cancel.refusesFirstResponder = true
        keepButton = makeButton("Keep Photo", target: self, action: #selector(keepClicked(_:)))
        keepButton.refusesFirstResponder = true
        keepButton.bezelColor = .controlAccentColor
        keepButton.controlSize = .large
        cancel.controlSize = .large

        for v in [back, tagTitle, selectedLabel, tagField, scroll, previewLabel, messageLabel, hint, cancel, keepButton!] as [NSView] {
            tagStage.addSubview(v)
        }
        NSLayoutConstraint.activate([
            tagTitle.topAnchor.constraint(equalTo: tagStage.topAnchor),
            tagTitle.leadingAnchor.constraint(equalTo: tagStage.leadingAnchor),
            tagTitle.trailingAnchor.constraint(lessThanOrEqualTo: back.leadingAnchor, constant: -10),
            back.trailingAnchor.constraint(equalTo: tagStage.trailingAnchor),
            back.centerYAnchor.constraint(equalTo: tagTitle.centerYAnchor),
            selectedLabel.topAnchor.constraint(equalTo: tagTitle.bottomAnchor, constant: 8),
            selectedLabel.leadingAnchor.constraint(equalTo: tagStage.leadingAnchor),
            selectedLabel.trailingAnchor.constraint(equalTo: tagStage.trailingAnchor),
            tagField.topAnchor.constraint(equalTo: selectedLabel.bottomAnchor, constant: 12),
            tagField.leadingAnchor.constraint(equalTo: tagStage.leadingAnchor),
            tagField.trailingAnchor.constraint(equalTo: tagStage.trailingAnchor),
            tagField.heightAnchor.constraint(equalToConstant: 30),
            scroll.topAnchor.constraint(equalTo: tagField.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: tagStage.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: tagStage.trailingAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 110),
            previewLabel.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 10),
            previewLabel.leadingAnchor.constraint(equalTo: tagStage.leadingAnchor),
            previewLabel.trailingAnchor.constraint(equalTo: tagStage.trailingAnchor),
            messageLabel.topAnchor.constraint(equalTo: previewLabel.bottomAnchor, constant: 4),
            messageLabel.leadingAnchor.constraint(equalTo: tagStage.leadingAnchor),
            messageLabel.trailingAnchor.constraint(equalTo: tagStage.trailingAnchor),
            hint.topAnchor.constraint(equalTo: messageLabel.bottomAnchor, constant: 6),
            hint.leadingAnchor.constraint(equalTo: tagStage.leadingAnchor),
            hint.trailingAnchor.constraint(equalTo: tagStage.trailingAnchor),
            keepButton.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 12),
            keepButton.trailingAnchor.constraint(equalTo: tagStage.trailingAnchor),
            keepButton.bottomAnchor.constraint(equalTo: tagStage.bottomAnchor),
            cancel.trailingAnchor.constraint(equalTo: keepButton.leadingAnchor, constant: -10),
            cancel.centerYAnchor.constraint(equalTo: keepButton.centerYAnchor)
        ])
        previewLabel.maximumNumberOfLines = 3
        previewLabel.lineBreakMode = .byCharWrapping
        selectedLabel.maximumNumberOfLines = 3
    }

    // MARK: Project step

    private func showProjectStage() {
        chosenProject = nil
        tagStage.isHidden = true
        projectStage.isHidden = false
        updateProjectHighlight()
        panel.makeFirstResponder(projectStage)
    }

    private func updateProjectHighlight() {
        for (i, b) in projectButtons.enumerated() { b.isChosen = (i == highlightedProject) }
        if projectButtons.indices.contains(highlightedProject) {
            let b = projectButtons[highlightedProject]
            b.scrollToVisible(b.bounds)
        }
    }

    private func handleProjectKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty else { return false }
        switch event.keyCode {
        case 125: // down
            highlightedProject = min(highlightedProject + 1, projects.count - 1)
            updateProjectHighlight(); return true
        case 126: // up
            highlightedProject = max(highlightedProject - 1, 0)
            updateProjectHighlight(); return true
        case 36, 76: // return, enter
            if !event.isARepeat { chooseProject(at: highlightedProject) }
            return true
        case 53: // escape
            cancel(); return true
        default:
            break
        }
        if let chars = event.charactersIgnoringModifiers, chars.count == 1,
           let digit = Int(chars), digit >= 1 {
            if digit <= projects.count {
                chooseProject(at: digit - 1)
            } else {
                NSSound.beep()
            }
            return true
        }
        // Swallow other plain keys: a stray letter must never do anything here.
        return true
    }

    @objc private func projectClicked(_ sender: NSButton) {
        chooseProject(at: sender.tag)
    }

    func chooseProject(at index: Int) {
        guard projects.indices.contains(index) else { return }
        highlightedProject = index
        chosenProject = projects[index]
        selectedTags = []
        highlightedRow = nil
        tagField.stringValue = ""
        tagTitle.stringValue = "Keep in “\(projects[index].name)”"
        projectStage.isHidden = true
        tagStage.isHidden = false
        refilter()
        updateSummary()
        panel.makeFirstResponder(tagField)
    }

    // MARK: Tag step

    private var catalogue: [String] { chosenProject?.tags ?? [] }

    private func refilter() {
        let query = NameRules.normalizeTag(tagField.stringValue)
        var result: [Row] = []
        if query.isEmpty {
            result = catalogue.map { .existing($0) }
            // Tags typed this time but not yet in the catalogue stay visible so they can be unticked.
            for tag in selectedTags where !catalogue.contains(tag) { result.append(.create(tag)) }
            highlightedRow = nil
        } else {
            let known = catalogue + selectedTags.filter { !catalogue.contains($0) }
            let prefix = known.filter { $0.hasPrefix(query) }
            let inner = known.filter { !$0.hasPrefix(query) && $0.contains(query) }
            result = (prefix + inner).map { catalogue.contains($0) ? Row.existing($0) : Row.create($0) }
            if !known.contains(query) { result.append(.create(query)) }
            highlightedRow = result.isEmpty ? nil : 0
        }
        rows = result
        table.reloadData()
        applyHighlight()
    }

    private func applyHighlight() {
        if let row = highlightedRow, rows.indices.contains(row) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        } else {
            table.deselectAll(nil)
        }
    }

    private func updateSummary() {
        guard let project = chosenProject else { return }
        if selectedTags.isEmpty {
            selectedLabel.stringValue = "No tags selected — tags are optional."
            selectedLabel.textColor = .secondaryLabelColor
        } else {
            selectedLabel.stringValue = "Tags:  " + selectedTags.joined(separator: "   ·   ")
            selectedLabel.textColor = .labelColor
        }
        do {
            let name = try NameRules.keptFileName(project: project.name, tags: selectedTags, originalName: fileName)
            previewLabel.stringValue = "File name:  \(name)"
            keepButton.isEnabled = true
            if messageLabel.stringValue.hasPrefix("The file name") { messageLabel.stringValue = "" }
        } catch {
            previewLabel.stringValue = ""
            messageLabel.stringValue = describe(error)
            keepButton.isEnabled = false
        }
    }

    private func toggle(_ row: Row) {
        let tag = row.tag
        if let i = selectedTags.firstIndex(of: tag) {
            selectedTags.remove(at: i)
        } else {
            do {
                selectedTags.append(try NameRules.validateTagShape(tag))
            } catch {
                NSSound.beep()
                messageLabel.stringValue = describe(error)
                return
            }
        }
        messageLabel.stringValue = ""
        tagField.stringValue = ""
        refilter()
        updateSummary()
    }

    /// Adds whatever is typed in the field as a tag. Returns false if it isn't usable.
    private func absorbTypedText() -> Bool {
        let raw = tagField.stringValue
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        do {
            let tag = try NameRules.validateTagShape(raw)
            if !selectedTags.contains(tag) { selectedTags.append(tag) }
            tagField.stringValue = ""
            messageLabel.stringValue = ""
            refilter()
            updateSummary()
            return true
        } catch {
            NSSound.beep()
            messageLabel.stringValue = describe(error)
            return false
        }
    }

    private func handleReturn() {
        let raw = tagField.stringValue
        let hasText = !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let row = highlightedRow, rows.indices.contains(row) {
            toggle(rows[row])
        } else if hasText {
            _ = absorbTypedText()
        } else {
            commit()
        }
    }

    /// ⌘Return: keep immediately, including a tag that is still being typed.
    func commandReturn() {
        guard chosenProject != nil else {
            chooseProject(at: highlightedProject)
            return
        }
        if absorbTypedText() { commit() }
    }

    private func moveHighlight(_ delta: Int) {
        guard !rows.isEmpty else { return }
        if let row = highlightedRow {
            highlightedRow = max(0, min(rows.count - 1, row + delta))
        } else {
            highlightedRow = delta > 0 ? 0 : rows.count - 1
        }
        applyHighlight()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            handleReturn(); return true
        case #selector(NSResponder.cancelOperation(_:)):
            cancel(); return true
        case #selector(NSResponder.moveDown(_:)):
            moveHighlight(1); return true
        case #selector(NSResponder.moveUp(_:)):
            moveHighlight(-1); return true
        case #selector(NSResponder.insertTab(_:)):
            if highlightedRow != nil { handleReturn() }
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            return true
        case #selector(NSResponder.deleteBackward(_:)):
            guard tagField.stringValue.isEmpty else { return false }
            if selectedTags.isEmpty {
                showProjectStage()
            } else {
                selectedTags.removeLast()
                refilter()
                updateSummary()
            }
            return true
        default:
            return false
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        let text = tagField.stringValue
        if text.contains(",") {
            // A comma finishes the tag being typed.
            let parts = text.components(separatedBy: ",")
            for part in parts.dropLast() {
                if let tag = try? NameRules.validateTagShape(part), !selectedTags.contains(tag) {
                    selectedTags.append(tag)
                }
            }
            tagField.stringValue = parts.last ?? ""
            updateSummary()
        }
        messageLabel.stringValue = ""
        refilter()
        updateSummary()
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("tagCell")
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = id
            let label = makeLabel("", size: 14)
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        }
        let item = rows[row]
        let chosen = selectedTags.contains(item.tag)
        switch item {
        case .existing(let tag):
            cell.textField?.stringValue = (chosen ? "✓  " : "     ") + tag
        case .create(let tag):
            cell.textField?.stringValue = chosen ? "✓  \(tag)   (new)" : "＋  Add new tag “\(tag)”"
        }
        cell.textField?.font = NSFont.systemFont(ofSize: 14, weight: chosen ? .semibold : .regular)
        return cell
    }

    @objc private func rowClicked(_ sender: Any?) {
        let row = table.clickedRow
        guard rows.indices.contains(row) else { return }
        toggle(rows[row])
        panel.makeFirstResponder(tagField)
    }

    // MARK: Finish

    @objc private func cancelClicked(_ sender: Any?) { cancel() }
    @objc private func backClicked(_ sender: Any?) { showProjectStage() }
    @objc private func keepClicked(_ sender: Any?) { commandReturn() }

    func commit() {
        guard !finished, let project = chosenProject else { return }
        do {
            _ = try NameRules.keptFileName(project: project.name, tags: selectedTags, originalName: fileName)
        } catch {
            NSSound.beep()
            messageLabel.stringValue = describe(error)
            return
        }
        finish(Result(project: project, tags: selectedTags))
    }

    func cancel() {
        finish(nil)
    }

    private func finish(_ result: Result?) {
        guard !finished else { return }
        finished = true
        if let parent = panel.sheetParent {
            parent.endSheet(panel)
        }
        panel.orderOut(nil)
        onFinish?(result)
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
