import Foundation
import ServiceManagement

@MainActor
final class Preferences {
    static let shared = Preferences()

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let isEnabled = "isEnabled"
        static let fixModifiersInTextFields = "fixModifiersInTextFields"
        static let restoreLayoutOnLeave = "restoreLayoutOnLeave"
        // Retain the stored key so upgrades keep the user's shortcut layout.
        static let shortcutLayoutID = "englishLayoutID"
    }

    private init() {
        defaults.register(defaults: [
            Keys.isEnabled: true,
            Keys.fixModifiersInTextFields: true,
            Keys.restoreLayoutOnLeave: true
        ])
    }

    var isEnabled: Bool {
        get { defaults.bool(forKey: Keys.isEnabled) }
        set { defaults.set(newValue, forKey: Keys.isEnabled) }
    }

    var fixModifiersInTextFields: Bool {
        get { defaults.bool(forKey: Keys.fixModifiersInTextFields) }
        set { defaults.set(newValue, forKey: Keys.fixModifiersInTextFields) }
    }

    var restoreLayoutOnLeave: Bool {
        get { defaults.bool(forKey: Keys.restoreLayoutOnLeave) }
        set { defaults.set(newValue, forKey: Keys.restoreLayoutOnLeave) }
    }

    var preferredShortcutLayoutID: String? {
        get { defaults.string(forKey: Keys.shortcutLayoutID) }
        set { defaults.set(newValue, forKey: Keys.shortcutLayoutID) }
    }

    var launchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
