public enum LayoutFixMode: Equatable, Sendable {
    case disabled
    case outsideResolve
    case noShortcutLayout
    case shortcuts
    case textFieldUserLayout
    case modifierShortcut
    case manualOverride
}

public struct LayoutAction: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        case enterText, enterTimeline, leaveResolve, focusText, focusTimeline
        case modifierDown, modifierUp, escape, quit, disabled, enabled, shortcutChanged
    }

    public let targetLayoutID: String
    public let reason: Reason
}

/// Typing follows the user's last manual selection anywhere in macOS.
/// Only exact input source IDs matter here, including for variants of the same language.
public struct LayoutStateMachine: Sendable {
    public private(set) var isEnabled: Bool
    public var fixModifiersInTextFields: Bool
    public var restoreLayoutOnLeave: Bool
    public private(set) var shortcutLayoutID: String?

    public private(set) var currentLayoutID: String
    public private(set) var userPreferredLayoutID: String
    public private(set) var isResolveActive = false
    public private(set) var isInTextField = false
    private var forcedShortcutLayout = false
    private var modifierShortcut = false
    private var cancelModifierRestore = false
    public private(set) var currentElementGeneration = 0
    private var manualOverrideElementGeneration: Int?

    public init(
        shortcutLayoutID: String?,
        initialLayoutID: String,
        isEnabled: Bool = true,
        fixModifiersInTextFields: Bool = true,
        restoreLayoutOnLeave: Bool = true
    ) {
        self.shortcutLayoutID = shortcutLayoutID
        self.currentLayoutID = initialLayoutID
        self.userPreferredLayoutID = initialLayoutID
        self.isEnabled = isEnabled
        self.fixModifiersInTextFields = fixModifiersInTextFields
        self.restoreLayoutOnLeave = restoreLayoutOnLeave
    }

    private var hasManualOverride: Bool {
        manualOverrideElementGeneration == currentElementGeneration
    }

    public var mode: LayoutFixMode {
        if !isEnabled { return .disabled }
        if !isResolveActive { return .outsideResolve }
        if shortcutLayoutID == nil { return .noShortcutLayout }
        if modifierShortcut { return .modifierShortcut }
        if isInTextField { return .textFieldUserLayout }
        if hasManualOverride { return .manualOverride }
        return .shortcuts
    }

    private func select(_ id: String, reason: LayoutAction.Reason) -> LayoutAction? {
        guard !id.isEmpty, id != currentLayoutID else { return nil }
        return LayoutAction(targetLayoutID: id, reason: reason)
    }

    private mutating func followFocus(_ reason: LayoutAction.Reason) -> LayoutAction? {
        guard isEnabled, isResolveActive, let shortcutLayoutID, !modifierShortcut else { return nil }
        if isInTextField {
            forcedShortcutLayout = false
            return select(userPreferredLayoutID, reason: reason)
        }
        guard !hasManualOverride else { return nil }
        forcedShortcutLayout = userPreferredLayoutID != shortcutLayoutID
        return select(shortcutLayoutID, reason: reason)
    }

    public mutating func handleResolveActivated(isTextField: Bool, elementGeneration: Int) -> LayoutAction? {
        isResolveActive = true
        isInTextField = isTextField
        currentElementGeneration = elementGeneration
        manualOverrideElementGeneration = nil
        modifierShortcut = false
        cancelModifierRestore = false
        return followFocus(isTextField ? .enterText : .enterTimeline)
    }

    public mutating func handleResolveDeactivated() -> LayoutAction? {
        let action = stopOverride(reason: .leaveResolve)
        isResolveActive = false
        return restoreLayoutOnLeave ? action : nil
    }

    public mutating func handleFocusChanged(isTextField: Bool, elementGeneration: Int) -> LayoutAction? {
        guard isResolveActive else { return nil }
        if elementGeneration != currentElementGeneration || isTextField {
            manualOverrideElementGeneration = nil
        }
        currentElementGeneration = elementGeneration
        isInTextField = isTextField
        // Focus may move while a modifier is held. Use the latest focus on release.
        return followFocus(isTextField ? .focusText : .focusTimeline)
    }

    public mutating func handleModifierShortcutStateChanged(active: Bool) -> LayoutAction? {
        guard isEnabled, isResolveActive, let shortcutLayoutID else { return nil }
        if active {
            guard fixModifiersInTextFields, !modifierShortcut, currentLayoutID != shortcutLayoutID else {
                return nil
            }
            modifierShortcut = true
            cancelModifierRestore = false
            return select(shortcutLayoutID, reason: .modifierDown)
        }

        guard modifierShortcut else { return nil }
        modifierShortcut = false
        defer { cancelModifierRestore = false }
        guard !cancelModifierRestore else { return nil }
        if hasManualOverride {
            return select(userPreferredLayoutID, reason: .modifierUp)
        }
        return followFocus(.modifierUp)
    }

    public mutating func handleSpacePressedWhileModifierHeld(isSystemLayoutSwitchHotkey: Bool) {
        if modifierShortcut && isSystemLayoutSwitchHotkey {
            cancelModifierRestore = true
        }
    }

    public mutating func handleEscapePressed() -> LayoutAction? {
        guard hasManualOverride, !isInTextField else { return nil }
        manualOverrideElementGeneration = nil
        return followFocus(.escape)
    }

    public mutating func handleManualUserLayoutChanged(newLayoutID: String) {
        // Duplicate notifications for our own switch must never overwrite the typing source.
        guard !newLayoutID.isEmpty, newLayoutID != currentLayoutID else { return }
        currentLayoutID = newLayoutID
        userPreferredLayoutID = newLayoutID
        forcedShortcutLayout = false
        if modifierShortcut { cancelModifierRestore = true }

        // A custom editor may appear as a non-text element. Keep a manual choice there.
        if isEnabled, isResolveActive, !isInTextField, let shortcutLayoutID, newLayoutID != shortcutLayoutID {
            manualOverrideElementGeneration = currentElementGeneration
        } else {
            manualOverrideElementGeneration = nil
        }
    }

    public mutating func handleProgrammaticLayoutApplied(newLayoutID: String) {
        currentLayoutID = newLayoutID
    }

    private mutating func stopOverride(reason: LayoutAction.Reason) -> LayoutAction? {
        let shouldRestore = isResolveActive && (forcedShortcutLayout || modifierShortcut)
        forcedShortcutLayout = false
        modifierShortcut = false
        cancelModifierRestore = false
        manualOverrideElementGeneration = nil
        return shouldRestore ? select(userPreferredLayoutID, reason: reason) : nil
    }

    public mutating func handleQuit() -> LayoutAction? {
        stopOverride(reason: .quit)
    }

    public mutating func setEnabled(_ enabled: Bool) -> LayoutAction? {
        isEnabled = enabled
        return enabled ? followFocus(.enabled) : stopOverride(reason: .disabled)
    }

    public mutating func handleEnabledSourcesChanged(
        _ sources: [InputSourceDescriptor], preferredShortcutID: String?
    ) -> LayoutAction? {
        // Removing the typing source while the timeline is active may leave the
        // actual keyboard unchanged, so there may be no selection notification.
        if !sources.contains(where: { $0.id == userPreferredLayoutID }),
           sources.contains(where: { $0.id == currentLayoutID }) {
            userPreferredLayoutID = currentLayoutID
            forcedShortcutLayout = false
        }
        let target = InputSourceDescriptor.shortcutSource(in: sources, preferredID: preferredShortcutID)
        return shortcutLayoutID == target?.id ? nil : setShortcutLayoutID(target?.id)
    }

    public mutating func setShortcutLayoutID(_ newID: String?) -> LayoutAction? {
        shortcutLayoutID = newID
        guard let newID else { return stopOverride(reason: .shortcutChanged) }
        if modifierShortcut && !cancelModifierRestore {
            return select(newID, reason: .shortcutChanged)
        }
        return followFocus(.shortcutChanged)
    }
}
