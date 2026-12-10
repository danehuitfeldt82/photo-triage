import AppKit

/// Scripted check of the real windows (`--ui-test <dir>`): drives the app with synthetic
/// key events against generated fixtures and temporary settings, verifies the results on
/// disk, and writes PNG snapshots of each window. It is an automated smoke test, not a
/// substitute for a person using the app.
final class UITest {
    private let app: AppDelegate
    private let work: String
    private var checks = 0
    private var failures: [String] = []
    private var shotsDir = ""
    private var log: [String] = []

    private func say(_ line: String) {
        print(line)
        log.append(line)
    }

    private let runDir: String

    /// `runDirectory` is a fresh folder created for this run; fixtures, the log and the
    /// snapshots all stay inside it.
    init(app: AppDelegate, runDirectory: String) {
        self.app = app
        self.work = runDirectory
        self.runDir = runDirectory
    }

    /// Edit ▸ Undo. Uses the real ⌘Z menu key equivalent when the app is frontmost;
    /// otherwise (for example when the screen is locked and no app can be frontmost)
    /// sends the same `undo:` action along the window's responder chain.
    private func undo(in window: NSWindow) -> String {
        if NSApp.isActive && window.isKeyWindow {
            _ = menuKey("z", 6)
            return "⌘Z menu key equivalent"
        }
        let sent = window.firstResponder?.tryToPerform(Selector(("undo:")), with: nil) ?? false
        pump(0.05)
        return sent ? "undo: action sent along the responder chain (app not frontmost)" : "undo: found no responder"
    }

    private func check(_ ok: Bool, _ what: String, line: Int = #line) {
        checks += 1
        say("  \(ok ? "ok  " : "FAIL") \(what)")
        if !ok { failures.append("\(what) (UITest.swift:\(line))") }
    }

    private func pump(_ seconds: Double) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func path(_ parts: String...) -> String {
        parts.dropFirst().reduce(parts[0]) { ($0 as NSString).appendingPathComponent($1) }
    }

    private func key(_ chars: String, _ code: UInt16, mods: NSEvent.ModifierFlags = [], isRepeat: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods,
                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                         characters: chars, charactersIgnoringModifiers: chars, isARepeat: isRepeat, keyCode: code)!
    }

    private func press(_ chars: String, _ code: UInt16, in window: NSWindow, isRepeat: Bool = false) {
        window.sendEvent(key(chars, code, isRepeat: isRepeat))
        pump(0.05)
    }

    private func menuKey(_ chars: String, _ code: UInt16, mods: NSEvent.ModifierFlags = [.command]) -> Bool {
        let handled = NSApp.mainMenu?.performKeyEquivalent(with: key(chars, code, mods: mods)) ?? false
        pump(0.05)
        return handled
    }

    private func type(_ text: String, in window: NSWindow) {
        guard let editor = window.firstResponder as? NSTextView else {
            check(false, "a text field is focused for typing “\(text)”")
            return
        }
        editor.insertText(text, replacementRange: editor.selectedRange())
        pump(0.05)
    }

    private func snapshot(_ window: NSWindow?, _ name: String) {
        guard let window = window, let view = window.contentView?.superview ?? window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        view.display()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path(shotsDir, name + ".png")))
    }

    private func dismissSheet(on window: NSWindow?) {
        if let window = window, let sheet = window.attachedSheet {
            window.endSheet(sheet)
            pump(0.4)
        }
    }

    func run() -> Int32 {
        say("Photo Triage UI check")
        let photos = path(runDir, "photos")
        shotsDir = path(work, "screenshots")
        Fixtures.mkdir(photos)
        Fixtures.mkdir(shotsDir)
        for (i, hue) in [0.58, 0.08, 0.33, 0.0, 0.78, 0.14].enumerated() where i != 3 {
            _ = Fixtures.writePNG(to: path(photos, String(format: "IMG_%04d.png", i + 1)), width: 1500, height: 1000, hue: CGFloat(hue))
        }
        Fixtures.write("not really a jpeg", to: path(photos, "IMG_0004 broken.jpg"))
        Fixtures.write("notes", to: path(photos, "notes.txt"))
        Fixtures.mkdir(path(photos, "Old Stuff"))
        _ = Fixtures.writePNG(to: path(photos, "Old Stuff", "inside.png"))
        let real = TriageEngine.realPath(photos) ?? photos

        guard let main = app.mainController, let window = main.window else {
            check(false, "main window exists")
            return finish()
        }
        let store = app.store!
        pump(0.5)
        say("  (app active: \(NSApp.isActive), main window key: \(window.isKeyWindow), visible: \(window.isVisible))")
        check(window.isVisible, "main window is visible")
        check(!Fixtures.exists(store.fileURL.path), "no settings file is written just by launching")
        snapshot(window, "01-no-folder")

        // Stray keys with no folder open do nothing.
        press("b", 11, in: window)
        press("k", 40, in: window)
        check(window.attachedSheet == nil && main.session == nil, "B and K do nothing without a folder")

        check(main.openFolder(path: photos), "photo folder opens")
        pump(0.8)
        check(main.session?.queue.count == 6, "six images queued (subfolder, text file ignored)")
        check(main.session?.current == "IMG_0001.png", "first photo is current")
        snapshot(window, "02-photo")

        // B moves to the bin.
        press("b", 11, in: window)
        check(Fixtures.exists(path(real, "Bin", "IMG_0001.png")), "B moved the photo into Bin")
        check(main.session?.current == "IMG_0002.png", "next photo shown after B")
        press("b", 11, in: window, isRepeat: true)
        check(Fixtures.exists(path(real, "IMG_0002.png")), "held-down B (key repeat) does not bin the next photo")
        pump(0.5)
        snapshot(window, "03-after-bin")

        // K opens the chooser; Esc cancels without moving.
        press("k", 40, in: window)
        pump(0.5)
        guard let sheet1 = window.attachedSheet as? KeepPanel, let chooser1 = sheet1.controller else {
            check(false, "K opens the project chooser")
            return finish()
        }
        check(true, "K opens the project chooser")
        snapshot(sheet1, "04-keep-projects")
        press("x", 7, in: sheet1)
        check(chooser1.chosenProject == nil, "a stray letter in the chooser selects nothing")
        press("\u{1b}", 53, in: sheet1)
        pump(0.5)
        check(window.attachedSheet == nil, "Esc closes the chooser")
        check(Fixtures.exists(path(real, "IMG_0002.png")) && !Fixtures.exists(path(real, "Remys")), "Esc moved nothing and created no folder")
        check(main.session?.current == "IMG_0002.png", "same photo still current after Esc")

        // K, 2 → tags.
        press("k", 40, in: window)
        pump(0.5)
        guard let sheet2 = window.attachedSheet as? KeepPanel, let chooser2 = sheet2.controller else {
            check(false, "K opens the chooser again")
            return finish()
        }
        press("2", 19, in: sheet2)
        check(chooser2.chosenProject?.name == "King Tea", "2 selects the second project")
        check(chooser2.tagField.currentEditor() != nil, "tag field has keyboard focus")
        // A letter typed while the tag field is focused must go to the field, not bin the photo.
        press("b", 11, in: sheet2)
        check(Fixtures.exists(path(real, "IMG_0002.png")), "typing B in the tag field does not bin the photo")
        let typedViaEvent = chooser2.tagField.stringValue == "b"
        say("  (key event reached the field editor as text: \(typedViaEvent))")
        if let editor = sheet2.firstResponder as? NSTextView { editor.selectAll(nil) }
        type("Golden Hour", in: sheet2)
        check(chooser2.rows.contains(.create("golden-hour")), "typed text offers a new normalized tag “golden-hour”")
        snapshot(sheet2, "05-keep-tags-typing")
        press("\r", 36, in: sheet2)
        check(chooser2.selectedTags == ["golden-hour"] && chooser2.tagField.stringValue.isEmpty, "Return adds the tag and clears the field")
        type("K", in: sheet2)
        check(Fixtures.exists(path(real, "IMG_0002.png")) && chooser2.tagField.stringValue == "K", "typing K in the tag field is just text")
        if let editor = sheet2.firstResponder as? NSTextView { editor.selectAll(nil) }
        type("wide_angle", in: sheet2)
        press("\r", 36, in: sheet2)
        check(chooser2.selectedTags == ["golden-hour", "wide-angle"], "second tag normalized and added")
        snapshot(sheet2, "06-keep-tags-selected")
        press("\r", 36, in: sheet2)
        let keptName = "King Tea -- golden-hour -- wide-angle -- IMG_0002.png"
        check(Fixtures.exists(path(real, "King Tea", keptName)), "Return on an empty field keeps the photo with the expected name")
        check(!Fixtures.exists(path(real, "IMG_0002.png")), "kept photo left the photo folder")
        check(store.settings.projects[1].tags == ["golden-hour", "wide-angle"], "new tags were added to the project's catalogue")
        check(Fixtures.exists(store.fileURL.path), "settings saved to the temporary settings file")
        // Next key straight away, while the sheet may still be closing.
        press("s", 1, in: window)
        check(main.session?.current == "IMG_0004 broken.jpg", "S skips immediately after a keep")
        pump(0.8)
        check(window.attachedSheet == nil, "chooser is gone after keeping")
        snapshot(window, "07-undecodable")
        press("b", 11, in: window)
        check(Fixtures.exists(path(real, "Bin", "IMG_0004 broken.jpg")), "an undecodable image can still be binned")

        // While a tag is being typed, Undo must not reach the triage history.
        press("k", 40, in: window)
        pump(0.5)
        if let sheetU = window.attachedSheet as? KeepPanel {
            press("1", 18, in: sheetU)
            type("abc", in: sheetU)
            let how = undo(in: sheetU)
            check(Fixtures.exists(path(real, "Bin", "IMG_0004 broken.jpg")), "Undo while typing a tag does not undo the last bin (\(how))")
            press("\u{1b}", 53, in: sheetU)
            pump(0.5)
        } else {
            check(false, "chooser opens for the undo-while-typing test")
        }

        // Undo chain through Edit ▸ Undo.
        window.makeKeyAndOrderFront(nil)
        pump(0.2)
        let how = undo(in: window)
        say("  (undo exercised via: \(how))")
        check(Fixtures.exists(path(real, "IMG_0004 broken.jpg")) && main.session?.current == "IMG_0004 broken.jpg", "Undo puts the binned photo back")
        _ = undo(in: window)
        check(main.session?.current == "IMG_0003.png", "Undo again undoes the skip")
        _ = undo(in: window)
        check(Fixtures.exists(path(real, "IMG_0002.png")) && !Fixtures.exists(path(real, "King Tea", keptName)), "Undo again undoes the keep")
        check(!Fixtures.exists(path(real, "King Tea")), "the project folder created by that keep is removed again when empty")
        check(main.session?.current == "IMG_0002.png" && main.session?.keptCount == 0, "counters and position follow undo")

        // Suggestions from the catalogue: type-filter then Return, then ⌘Return.
        press("k", 40, in: window)
        pump(0.5)
        if let sheet3 = window.attachedSheet as? KeepPanel, let chooser3 = sheet3.controller {
            press("\r", 36, in: sheet3) // Return on the highlighted (last used) project
            check(chooser3.chosenProject?.name == "King Tea", "Return picks the highlighted, last-used project")
            type("gol", in: sheet3)
            check(chooser3.rows.first == .existing("golden-hour"), "typing filters the catalogue; best match first")
            press("\r", 36, in: sheet3)
            check(chooser3.selectedTags == ["golden-hour"], "Return selects the suggested tag")
            type("night", in: sheet3)
            _ = sheet3.performKeyEquivalent(with: key("\r", 36, mods: [.command]))
            pump(0.6)
            check(Fixtures.exists(path(real, "King Tea", "King Tea -- golden-hour -- night -- IMG_0002.png")), "⌘Return keeps at once, including the tag being typed")
        } else {
            check(false, "chooser opens for the suggestion test")
        }

        // Left arrow / right arrow.
        press("", 124, in: window)
        check(main.session?.current == "IMG_0004 broken.jpg", "→ skips")
        press("", 123, in: window)
        check(main.session?.current == "IMG_0003.png", "← goes back")

        // Preferences / first-run setup. Edits live in a draft until Done.
        check(!store.settings.setupDone, "setup not marked done yet")
        let savedBefore = store.settings
        let bytesBefore = FileManager.default.contents(atPath: store.fileURL.path)
        app.showPreferences(setup: true)
        pump(0.5)
        guard let prefs = app.preferences, let pw = prefs.window else {
            check(false, "setup window opens")
            return finish()
        }
        snapshot(pw, "08-setup")
        prefs.renameProject(row: 0, to: "king tea")
        pump(0.5)
        check(pw.attachedSheet != nil, "a duplicate project name shows an error")
        check(prefs.draft.projects[0].name == "Remys", "duplicate project name rejected")
        dismissSheet(on: pw)
        prefs.renameProject(row: 0, to: "Bin")
        pump(0.5)
        check(pw.attachedSheet != nil && prefs.draft.projects[0].name == "Remys", "a project named like the bin is rejected with an error")
        dismissSheet(on: pw)
        prefs.renameProject(row: 0, to: "Remys Bistro")
        check(prefs.draft.projects[0].name == "Remys Bistro", "project renamed in the window")
        check(prefs.hasUnsavedChanges, "the window knows it has unsaved changes")

        // Inline rename through the real field editor: letters are text, Return commits
        // the name and must not close the window or touch any photo.
        let photosBefore = Fixtures.list(real)
        prefs.beginEditingProject(row: 1)
        pump(0.3)
        if pw.firstResponder is NSTextView {
            press("b", 11, in: pw)
            press("k", 40, in: pw)
            if let editor = pw.firstResponder as? NSTextView { editor.selectAll(nil) }
            type("Tea / House", in: pw)
            press("\r", 36, in: pw)
            pump(0.4)
            check(prefs.draft.projects[1].name == "Tea - House", "inline rename commits on Return and the name is made folder-safe")
            check(pw.isVisible && !store.settings.setupDone, "Return in a name field does not trigger Done")
            check(Fixtures.list(real) == photosBefore, "typing B and K in a name field moved no photos")
        } else {
            check(false, "inline rename starts editing")
        }
        prefs.applyCustomBin(path: real)
        pump(0.5)
        check(pw.attachedSheet != nil && prefs.draft.binMode == .insideSource, "choosing the photo folder itself as the bin is refused")
        dismissSheet(on: pw)

        // Nothing has been saved so far.
        check(store.settings == savedBefore, "edits are not applied to saved settings before Done")
        check(FileManager.default.contents(atPath: store.fileURL.path) == bytesBefore, "settings file is byte-for-byte unchanged before Done")

        // Close without Done → asked; "Don't Save" discards.
        pw.performClose(nil)
        pump(0.5)
        if let sheet = pw.attachedSheet {
            check(true, "closing with unsaved changes asks first")
            pw.endSheet(sheet, returnCode: .alertSecondButtonReturn)
            pump(0.6)
        } else {
            check(false, "closing with unsaved changes asks first")
        }
        check(!pw.isVisible, "Don't Save closes the window")
        check(store.settings == savedBefore && !store.settings.setupDone, "cancelling leaves saved settings and setup state unchanged")
        check(FileManager.default.contents(atPath: store.fileURL.path) == bytesBefore, "cancelling leaves the settings file unchanged")

        // Open again, edit, Done → persisted.
        app.showPreferences(setup: true)
        pump(0.4)
        check(prefs.draft.projects[0].name == "Remys", "reopened window starts from the saved settings")
        prefs.renameProject(row: 0, to: "Remys Bistro")
        prefs.selectProject(row: 0)
        prefs.addTag(nil)
        pump(0.2)
        check(prefs.draft.projects[0].tags == ["new-tag"], "tag added to the catalogue")
        pw.makeFirstResponder(nil)
        pump(0.2)
        prefs.renameTag(row: 0, to: "Late Night")
        check(prefs.draft.projects[0].tags == ["late-night"], "tag renamed and normalized in the catalogue")
        snapshot(pw, "09-preferences-edited")
        prefs.done(nil)
        pump(0.6)
        check(store.settings.setupDone, "Done marks setup as complete")
        check(store.settings.projects[0].name == "Remys Bistro" && store.settings.projects[0].tags == ["late-night"], "Done saves the edits")
        let reloaded = SettingsStore(locator: store.locator)
        check(reloaded.settings.setupDone && reloaded.settings.projects[0].name == "Remys Bistro", "setup and edits persist when settings are loaded again")
        check(!pw.isVisible, "Done closes the window")
        check(Fixtures.exists(path(real, "King Tea", "King Tea -- golden-hour -- night -- IMG_0002.png")), "renaming projects leaves existing files and folders alone")

        // Keeping a photo while Preferences is open: the new tag survives a later Done.
        app.showPreferences(setup: false)
        pump(0.4)
        prefs.renameProject(row: 2, to: "Hai Hai Two")
        window.makeKeyAndOrderFront(nil)
        press("k", 40, in: window)
        pump(0.5)
        if let sheetP = window.attachedSheet as? KeepPanel {
            press("2", 19, in: sheetP)
            type("fresh", in: sheetP)
            _ = sheetP.performKeyEquivalent(with: key("\r", 36, mods: [.command]))
            pump(0.6)
        }
        check(store.settings.projects[1].tags.contains("fresh"), "tag added by keeping while Preferences is open")
        prefs.done(nil)
        pump(0.6)
        check(store.settings.projects[1].tags.contains("fresh") && store.settings.projects[2].name == "Hai Hai Two", "Done keeps that tag and saves the pending rename")

        app.showHelp(nil)
        pump(0.4)
        snapshot(app.help?.window, "10-keys")
        app.help?.window?.close()

        // Run to the end of the folder.
        window.makeKeyAndOrderFront(nil)
        pump(0.2)
        for _ in 0..<8 { press("s", 1, in: window) }
        check(main.session?.isAtEnd == true, "skipping reaches the end of the folder")
        pump(0.3)
        snapshot(window, "11-end-of-folder")

        check(Fixtures.list(path(real, "Old Stuff")) == ["inside.png"], "subfolder contents were never touched")
        check(Fixtures.exists(path(real, "notes.txt")), "non-image file was never touched")
        return finish()
    }

    private func finish() -> Int32 {
        say("")
        say("Snapshots: \(shotsDir)")
        if failures.isEmpty {
            say("UI CHECK PASSED: \(checks) checks")
        } else {
            say("UI CHECK FAILED: \(failures.count) of \(checks) checks")
            for f in failures { say("  - \(f)") }
        }
        // Also written to a file because the app is normally started through `open`.
        try? (log.joined(separator: "\n") + "\n").write(toFile: path(work, "ui-test.log"), atomically: true, encoding: .utf8)
        return failures.isEmpty ? 0 : 1
    }
}
