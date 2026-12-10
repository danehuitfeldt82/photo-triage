import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// When set, the app runs the scripted UI check against temporary fixtures in this
    /// folder (and temporary settings) instead of the user's real settings.
    var uiTestDirectory: String?

    private(set) var store: SettingsStore!
    private(set) var mainController: MainWindowController!
    private(set) var preferences: PreferencesWindowController?
    private(set) var help: HelpWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let dir = uiTestDirectory {
            // A fresh folder per run, so the check never sees settings from an earlier run.
            let runDir = URL(fileURLWithPath: dir).appendingPathComponent("ui-\(UUID().uuidString.prefix(8))", isDirectory: true)
            uiTestDirectory = runDir.path
            let settingsDir = runDir.appendingPathComponent("settings", isDirectory: true)
            try? FileManager.default.createDirectory(at: settingsDir, withIntermediateDirectories: true)
            store = SettingsStore(locator: SettingsLocator(besideAppDir: settingsDir, besideAppProblem: nil,
                                                           appSupportDir: settingsDir.appendingPathComponent("support")))
        } else {
            store = SettingsStore(locator: SettingsLocator.forRunningApp())
        }
        mainController = MainWindowController(store: store)
        mainController.appDelegate = self
        buildMenu()
        mainController.showWindow(nil)
        mainController.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if let dir = uiTestDirectory {
            // Started from a timer (not a main-queue block) so that work the app itself
            // dispatches to the main queue keeps running while the script waits.
            Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { _ in
                let code = UITest(app: self, runDirectory: dir).run()
                exit(code)
            }
            return
        }

        resolveUnreadableSettingsIfNeeded()
        if store.settings.setupDone {
            mainController.reopenLastFolderIfPossible()
        } else {
            showPreferences(setup: true)
        }
    }

    /// Quitting with unsaved Preferences changes asks first instead of dropping them.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard uiTestDirectory == nil, let prefs = preferences,
              prefs.window?.isVisible == true, prefs.hasUnsavedChanges else { return .terminateNow }
        prefs.window?.makeKeyAndOrderFront(nil)
        let alert = NSAlert()
        alert.messageText = "Save the changes you made in Preferences?"
        alert.informativeText = "Your changes to projects, tags or the bin folder have not been saved yet."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            do {
                try prefs.save()
                return .terminateNow
            } catch {
                showAlert(on: nil, style: .critical, title: "The settings couldn't be saved", message: describe(error))
                return .terminateCancel
            }
        case .alertSecondButtonReturn:
            return .terminateNow
        default:
            return .terminateCancel
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        uiTestDirectory == nil
    }


    /// A settings file that exists but can't be used is never overwritten. The user either
    /// sets it aside (renamed, not deleted) or quits to repair it.
    private func resolveUnreadableSettingsIfNeeded() {
        while let problem = store.loadProblem {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "The settings file can't be used"
            alert.informativeText = "\(problem.url.path)\n\n\(problem.reason)\n\nThe file has not been changed. You can set it aside and start with fresh settings — it is renamed in the same folder, not deleted — or quit and repair it."
            alert.addButton(withTitle: "Set Aside and Start Fresh")
            alert.addButton(withTitle: "Reveal in Finder")
            alert.addButton(withTitle: "Quit")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                do {
                    let kept = try store.startFreshPreservingUnreadableFile()
                    showAlert(on: nil, style: .informational, title: "Starting with fresh settings",
                              message: "The previous file was kept as:\n\(kept.path)")
                } catch {
                    showAlert(on: nil, style: .critical, title: "The file couldn't be set aside", message: describe(error))
                }
            case .alertSecondButtonReturn:
                NSWorkspace.shared.activateFileViewerSelecting([problem.url])
            default:
                NSApp.terminate(nil)
                return
            }
        }
    }

    // MARK: Windows

    @objc func showPreferences(_ sender: Any?) {
        showPreferences(setup: false)
    }

    func showPreferences(setup: Bool) {
        if preferences == nil {
            let controller = PreferencesWindowController(store: store)
            controller.currentEngine = { [weak self] in self?.mainController.session?.engine }
            preferences = controller
        }
        preferences?.present(setup: setup || !store.settings.setupDone)
    }

    @objc func showHelp(_ sender: Any?) {
        if help == nil { help = HelpWindowController() }
        help?.showWindow(nil)
        help?.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Menu

    private func item(_ title: String, _ action: Selector?, _ key: String = "",
                      mods: NSEvent.ModifierFlags = [.command], target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = key.isEmpty ? [] : mods
        item.target = target
        return item
    }

    private func buildMenu() {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(item("About Photo Triage", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Preferences…", #selector(showPreferences(_:)), ",", target: self))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Hide Photo Triage", #selector(NSApplication.hide(_:)), "h"))
        appMenu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", mods: [.command, .option]))
        appMenu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Quit Photo Triage", #selector(NSApplication.terminate(_:)), "q"))
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        main.addItem(appItem)

        // Single-key shortcuts (B, K, S) are handled by the triage view itself, not as menu
        // key equivalents, so they can never fire while a text field is being edited.
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(item("Choose Photo Folder…", #selector(MainWindowController.chooseFolderAction(_:)), "o", target: mainController))
        fileMenu.addItem(item("Rescan Folder", #selector(MainWindowController.rescanAction(_:)), "r", target: mainController))
        fileMenu.addItem(.separator())
        fileMenu.addItem(item("Reveal Photo in Finder", #selector(MainWindowController.revealAction(_:)), "r", mods: [.command, .shift], target: mainController))
        fileMenu.addItem(.separator())
        fileMenu.addItem(item("Close Window", #selector(NSWindow.performClose(_:)), "w"))
        let fileItem = NSMenuItem()
        fileItem.submenu = fileMenu
        main.addItem(fileItem)

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(item("Undo", Selector(("undo:")), "z"))
        editMenu.addItem(item("Redo", Selector(("redo:")), "z", mods: [.command, .shift]))
        editMenu.addItem(.separator())
        editMenu.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        editMenu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        editMenu.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        editMenu.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        let editItem = NSMenuItem()
        editItem.submenu = editMenu
        main.addItem(editItem)

        let photoMenu = NSMenu(title: "Photo")
        photoMenu.addItem(item("Move to Bin   (B)", #selector(MainWindowController.binAction(_:)), target: mainController))
        photoMenu.addItem(item("Keep in Project…   (K)", #selector(MainWindowController.keepAction(_:)), target: mainController))
        photoMenu.addItem(item("Skip   (S, → or Space)", #selector(MainWindowController.skipAction(_:)), target: mainController))
        photoMenu.addItem(item("Previous Skipped Photo   (←)", #selector(MainWindowController.previousAction(_:)), target: mainController))
        let photoItem = NSMenuItem()
        photoItem.submenu = photoMenu
        main.addItem(photoItem)

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        windowMenu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        let windowItem = NSMenuItem()
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu

        let helpMenu = NSMenu(title: "Help")
        helpMenu.addItem(item("Keyboard Shortcuts", #selector(showHelp(_:)), "/", target: self))
        let helpItem = NSMenuItem()
        helpItem.submenu = helpMenu
        main.addItem(helpItem)

        NSApp.mainMenu = main
    }
}
