import AppKit

final class HelpWindowController: NSWindowController {
    static let shortcuts: [(keys: String, text: String)] = [
        ("B", "Bin — move the photo to the bin folder (it is never deleted)"),
        ("K", "Keep — choose a project, then optional tags"),
        ("1 to 9", "In the project chooser: pick that project (or ↑ ↓ and Return)"),
        ("Return", "In the tag step: add the highlighted tag; with an empty field, keep the photo"),
        ("⌘ Return", "In the tag step: keep the photo right away"),
        ("Delete", "In the tag step with an empty field: remove the last tag, or go back to projects"),
        ("Esc", "Cancel the Keep chooser — nothing is moved"),
        ("S  /  →  /  Space", "Skip — leave the photo in the folder and show the next one"),
        ("←", "Go back to the previous skipped photo"),
        ("⌘ Z", "Undo the last Bin, Keep or Skip (repeat to go further back)"),
        ("⌘ O", "Choose a photo folder"),
        ("⌘ R", "Rescan the current folder (restarts the counters)"),
        ("⇧ ⌘ R", "Reveal the current photo in Finder"),
        ("⌘ ,", "Preferences — projects, tags, bin folder, settings file"),
        ("⌘ /", "Show this list")
    ]

    init() {
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 600),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Photo Triage Keys"
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = false
        window.hidesOnDeactivate = false
        window.isRestorable = false
        buildUI()
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        var rows: [[NSView]] = []
        for item in HelpWindowController.shortcuts {
            let key = makeLabel(item.keys, size: 13, weight: .semibold)
            key.alignment = .right
            key.setContentCompressionResistancePriority(.required, for: .horizontal)
            let text = makeLabel(item.text, size: 13, wraps: true)
            rows.append([key, text])
        }
        let grid = NSGridView(views: rows)
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.columnSpacing = 18
        grid.rowSpacing = 9
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.setContentHuggingPriority(.required, for: .vertical)

        let note = makeLabel(
            "Single keys only work while the photo is in front: when you are typing in a text field (a tag, a project name) letters go to the field instead.\n\nKept photos are renamed  Project -- tag -- tag -- original-name.ext  and moved into the project's folder inside the photo folder. Nothing is ever overwritten: if a name is taken, “ (2)”, “ (3)” … is added.",
            size: 12, color: .secondaryLabelColor, wraps: true)

        content.addSubview(grid)
        content.addSubview(note)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),
            note.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 20),
            note.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            note.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),
            note.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -22),
            content.widthAnchor.constraint(equalToConstant: 640)
        ])
        // Size the window to its content so rows are never stretched apart.
        content.layoutSubtreeIfNeeded()
        window?.setContentSize(content.fittingSize)
    }
}
