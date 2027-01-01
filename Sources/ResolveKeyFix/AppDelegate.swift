import Cocoa
import ResolveKeyFixCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var engine: LayoutFixEngine!
    private let diagnosticsController = DiagnosticsWindowController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prevent duplicate menu bar instances
        let myBundleID = Bundle.main.bundleIdentifier ?? "com.fedaefimov.ResolveKeyFix"
        let runningSame = NSRunningApplication.runningApplications(withBundleIdentifier: myBundleID)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        if !runningSame.isEmpty {
            NSApp.terminate(nil)
            return
        }

        engine = LayoutFixEngine()
        engine.onStateUpdated = { [weak self] in
            self?.updateStatusItemAppearance()
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        updateStatusItemAppearance()

        if !engine.isTrusted {
            engine.requestAccessibilityPermission(prompt: true)
        }
    }

    // MARK: - Status Bar Icon

    private func updateStatusItemAppearance() {
        guard let button = statusItem?.button else { return }

        let label = engine.isTrusted
            ? engine.modeLabel(engine.mode)
            : String(localized: "Accessibility permission required")
        button.toolTip = "ResolveKeyFix — \(label)"
        button.title = ""
        button.appearsDisabled = false
        if !engine.isTrusted || engine.mode == .noShortcutLayout {
            button.image = symbol("exclamationmark.triangle", description: label)
            return
        }

        switch engine.mode {
        case .disabled, .outsideResolve, .noShortcutLayout:
            button.image = symbol("keyboard", description: label)
            button.appearsDisabled = engine.mode == .disabled

        case .shortcuts, .modifierShortcut:
            button.image = symbol("command", description: label)
            button.title = " \(engine.inputManager.shortBadge(for: engine.currentLayoutID))"

        case .textFieldUserLayout, .manualOverride:
            button.image = symbol("character.cursor.ibeam", description: label)
            button.title = " \(engine.inputManager.shortBadge(for: engine.currentLayoutID))"
        }
    }

    private func symbol(_ name: String, description: String) -> NSImage? {
        let img = NSImage(systemSymbolName: name, accessibilityDescription: description)
        img?.isTemplate = true
        return img
    }

    // MARK: - Menu Construction

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()

        // Status header
        let statusTitle: String
        if !engine.isTrusted {
            statusTitle = String(localized: "⚠ Accessibility permission required")
        } else {
            statusTitle = "ResolveKeyFix — \(engine.modeLabel(engine.mode))"
        }
        let header = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let typing = engine.inputManager.localizedName(for: engine.userPreferredLayoutID)
        let shortcuts = engine.inputManager.localizedName(for: engine.shortcutLayoutID)
        let layoutSummary = NSMenuItem(
            title: String(localized: "Text: \(typing)  •  Shortcuts: \(shortcuts)"),
            action: nil,
            keyEquivalent: ""
        )
        layoutSummary.isEnabled = false
        menu.addItem(layoutSummary)

        if !engine.isTrusted {
            menu.addItem(.separator())
            let permItem = NSMenuItem(
                title: String(localized: "Open Accessibility Settings…"),
                action: #selector(openAccessibility),
                keyEquivalent: ""
            )
            permItem.target = self
            menu.addItem(permItem)
        }

        menu.addItem(.separator())

        let enabledItem = NSMenuItem(
            title: String(localized: "Enable for DaVinci Resolve"),
            action: #selector(toggleEnabled),
            keyEquivalent: ""
        )
        enabledItem.target = self
        enabledItem.state = engine.isEnabled ? .on : .off
        menu.addItem(enabledItem)

        let modItem = NSMenuItem(
            title: String(localized: "Use shortcut layout for ⌘ and ⌃ in text fields"),
            action: #selector(toggleFixModifiers),
            keyEquivalent: ""
        )
        modItem.target = self
        modItem.state = engine.fixModifiersInTextFields ? .on : .off
        menu.addItem(modItem)

        let restoreItem = NSMenuItem(
            title: String(localized: "Restore typing layout when leaving Resolve"),
            action: #selector(toggleRestoreOnLeave),
            keyEquivalent: ""
        )
        restoreItem.target = self
        restoreItem.state = engine.restoreLayoutOnLeave ? .on : .off
        menu.addItem(restoreItem)

        // ASCII layout selector submenu
        let asciiSubmenuItem = NSMenuItem(title: String(localized: "Shortcut Layout"), action: nil, keyEquivalent: "")
        let asciiSubmenu = NSMenu()
        let automatic = NSMenuItem(
            title: String(localized: "Automatic"),
            action: #selector(selectShortcutLayout(_:)),
            keyEquivalent: ""
        )
        automatic.target = self
        let preferred = engine.preferredShortcutLayoutID
        automatic.state = preferred == nil ? .on : .off
        asciiSubmenu.addItem(automatic)
        asciiSubmenu.addItem(.separator())
        for source in engine.inputManager.asciiSources {
            let item = NSMenuItem(
                title: source.localizedName,
                action: #selector(selectShortcutLayout(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = source.id
            item.state = (source.id == preferred) ? .on : .off
            asciiSubmenu.addItem(item)
        }
        asciiSubmenuItem.submenu = asciiSubmenu
        menu.addItem(asciiSubmenuItem)

        menu.addItem(.separator())

        let loginItem = NSMenuItem(
            title: String(localized: "Launch at Login"),
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.state = Preferences.shared.launchAtLoginEnabled ? .on : .off
        menu.addItem(loginItem)

        let diagItem = NSMenuItem(
            title: String(localized: "Focus Diagnostics…"),
            action: #selector(openDiagnostics),
            keyEquivalent: "d"
        )
        diagItem.target = self
        menu.addItem(diagItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: String(localized: "Quit ResolveKeyFix"),
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Actions

    @objc private func toggleEnabled() {
        engine.isEnabled.toggle()
    }

    @objc private func toggleFixModifiers() {
        engine.fixModifiersInTextFields.toggle()
    }

    @objc private func toggleRestoreOnLeave() {
        engine.restoreLayoutOnLeave.toggle()
    }

    @objc private func selectShortcutLayout(_ sender: NSMenuItem) {
        engine.selectShortcutLayout(id: sender.representedObject as? String)
    }

    @objc private func toggleLaunchAtLogin() {
        let next = !Preferences.shared.launchAtLoginEnabled
        do {
            try Preferences.shared.setLaunchAtLogin(next)
        } catch {
            let alert = NSAlert()
            alert.messageText = String(localized: "Could not update login settings")
            alert.informativeText = String(localized: "Run ResolveKeyFix from the Applications folder.\n\n\(error.localizedDescription)")
            alert.runModal()
        }
    }

    @objc private func openAccessibility() {
        engine.requestAccessibilityPermission(prompt: true)
        engine.openAccessibilitySettings()
    }

    @objc private func openDiagnostics() {
        diagnosticsController.show(engine: engine)
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine?.shutdown()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
