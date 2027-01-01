import Testing
@testable import ResolveKeyFixCore

@Suite("ResolveFocusClassifier — Qt5 AX widget classification")
struct ResolveFocusClassifierTests {
    @Test("Distinguishes editable Resolve text inputs from sliders, dropdowns, and timeline split groups")
    func classifiesResolveWidgets() {
        let cases: [(String, FocusElementInfo, Bool)] = [
            (
                "Timeline AXSplitGroup (Qt exposes non-settable AXSelectedTextRange)",
                FocusElementInfo(role: "AXSplitGroup", isValueSettable: false, isSelectedTextRangeSettable: false),
                false
            ),
            (
                "Inspector AXSlider (Qt exposes settable string AXValue, non-settable selection)",
                FocusElementInfo(role: "AXSlider", isValueSettable: true, isSelectedTextRangeSettable: false),
                false
            ),
            (
                "Non-editable AXComboBox dropdown",
                FocusElementInfo(role: "AXComboBox", isValueSettable: false, isSelectedTextRangeSettable: false),
                false
            ),
            (
                "Editable AXComboBox",
                FocusElementInfo(role: "AXComboBox", isValueSettable: true, isSelectedTextRangeSettable: true),
                true
            ),
            (
                "Standard editable AXTextField",
                FocusElementInfo(role: "AXTextField", isValueSettable: true, isSelectedTextRangeSettable: true),
                true
            ),
            (
                "Multiline AXTextArea (Titles / Subtitles / Fusion StyledText)",
                FocusElementInfo(role: "AXTextArea", isValueSettable: true, isSelectedTextRangeSettable: true),
                true
            ),
            (
                "Read-only AXTextField (neither value nor selection settable)",
                FocusElementInfo(role: "AXTextField", isValueSettable: false, isSelectedTextRangeSettable: false),
                false
            ),
            (
                "ScrollBar (Qt exposes settable AXValue, non-settable selection)",
                FocusElementInfo(role: "AXScrollBar", isValueSettable: true, isSelectedTextRangeSettable: false),
                false
            ),
            (
                "Custom Qt inline editor widget inside AXGroup (selection settable even if value not)",
                FocusElementInfo(role: "AXGroup", isValueSettable: false, isSelectedTextRangeSettable: true),
                true
            )
        ]

        for (label, info, expected) in cases {
            #expect(ResolveFocusClassifier.isEditableText(info) == expected, "Failed for: \(label)")
        }
    }
}

@Suite("LayoutStateMachine — DaVinci Resolve layout contracts")
struct LayoutStateMachineTests {
    private let shortcuts = "test.shortcuts"
    private let typing = "test.typing"

    private func apply(_ action: LayoutAction?, to sm: inout LayoutStateMachine) -> String? {
        guard let action else { return nil }
        sm.handleProgrammaticLayoutApplied(newLayoutID: action.targetLayoutID)
        return action.targetLayoutID
    }

    @Test("Typing layout survives timeline navigation, temporary shortcuts and leaving Resolve")
    func fullResolveLifecycle() {
        var sm = LayoutStateMachine(shortcutLayoutID: shortcuts, initialLayoutID: typing)

        // Enter Resolve on timeline
        #expect(apply(sm.handleResolveActivated(isTextField: false, elementGeneration: 1), to: &sm) == shortcuts)
        #expect(sm.mode == .shortcuts)
        #expect(sm.userPreferredLayoutID == typing)

        // Click into Title/Search text field
        #expect(apply(sm.handleFocusChanged(isTextField: true, elementGeneration: 2), to: &sm) == typing)
        #expect(sm.mode == .textFieldUserLayout)

        #expect(apply(sm.handleModifierShortcutStateChanged(active: true), to: &sm) == shortcuts)
        #expect(sm.mode == .modifierShortcut)

        #expect(apply(sm.handleModifierShortcutStateChanged(active: false), to: &sm) == typing)
        #expect(sm.mode == .textFieldUserLayout)

        #expect(apply(sm.handleFocusChanged(isTextField: false, elementGeneration: 3), to: &sm) == shortcuts)
        #expect(sm.mode == .shortcuts)

        #expect(apply(sm.handleResolveDeactivated(), to: &sm) == typing)
        #expect(sm.mode == .outsideResolve)
    }

    @Test("Leaving a field with Cmd held keeps the shortcut layout on release")
    func focusLeavesTextDuringModifierHold() {
        var sm = LayoutStateMachine(shortcutLayoutID: shortcuts, initialLayoutID: typing)
        _ = apply(sm.handleResolveActivated(isTextField: true, elementGeneration: 1), to: &sm)
        #expect(sm.currentLayoutID == typing)

        // User holds Cmd in Marker dialog, presses Cmd+Return which closes dialog onto timeline
        #expect(apply(sm.handleModifierShortcutStateChanged(active: true), to: &sm) == shortcuts)
        #expect(apply(sm.handleFocusChanged(isTextField: false, elementGeneration: 2), to: &sm) == nil)

        #expect(apply(sm.handleModifierShortcutStateChanged(active: false), to: &sm) == nil)
        #expect(sm.currentLayoutID == shortcuts)
        #expect(sm.mode == .shortcuts)

        #expect(apply(sm.handleResolveDeactivated(), to: &sm) == typing)
    }

    @Test("Manual switch inside unrecognized non-text widget is respected until focus changes or Escape")
    func manualOverrideRespectedUntilFocusChangeOrEscape() {
        var sm = LayoutStateMachine(shortcutLayoutID: shortcuts, initialLayoutID: typing)
        _ = apply(sm.handleResolveActivated(isTextField: false, elementGeneration: 1), to: &sm)
        #expect(sm.currentLayoutID == shortcuts)

        sm.handleManualUserLayoutChanged(newLayoutID: typing)
        #expect(sm.mode == .manualOverride)

        // Repeated focus notifications on the same element must NOT overwrite user's choice
        #expect(apply(sm.handleFocusChanged(isTextField: false, elementGeneration: 1), to: &sm) == nil)
        #expect(sm.currentLayoutID == typing)

        #expect(apply(sm.handleEscapePressed(), to: &sm) == shortcuts)
        #expect(sm.mode == .shortcuts)

        // Manual override again, then moving to a different element clears override
        sm.handleManualUserLayoutChanged(newLayoutID: typing)
        #expect(sm.mode == .manualOverride)
        #expect(apply(sm.handleFocusChanged(isTextField: false, elementGeneration: 2), to: &sm) == shortcuts)
        #expect(sm.mode == .shortcuts)
    }

    @Test("System layout-switch Space chord while holding modifier cancels restore on modifier release")
    func systemLayoutHotkeyCancelsModifierRestore() {
        var sm = LayoutStateMachine(shortcutLayoutID: shortcuts, initialLayoutID: typing)
        _ = apply(sm.handleResolveActivated(isTextField: true, elementGeneration: 1), to: &sm)

        #expect(apply(sm.handleModifierShortcutStateChanged(active: true), to: &sm) == shortcuts)
        sm.handleSpacePressedWhileModifierHeld(isSystemLayoutSwitchHotkey: true)
        #expect(apply(sm.handleModifierShortcutStateChanged(active: false), to: &sm) == nil)
        #expect(sm.currentLayoutID == shortcuts)
    }

    @Test("The shortcut layout can also be chosen for typing")
    func manualLayoutChoiceInTextFieldPersists() {
        var sm = LayoutStateMachine(shortcutLayoutID: shortcuts, initialLayoutID: typing)
        _ = apply(sm.handleResolveActivated(isTextField: true, elementGeneration: 1), to: &sm)
        sm.handleManualUserLayoutChanged(newLayoutID: shortcuts)

        #expect(sm.userPreferredLayoutID == shortcuts)
        #expect(apply(sm.handleFocusChanged(isTextField: false, elementGeneration: 2), to: &sm) == nil)
        #expect(apply(sm.handleFocusChanged(isTextField: true, elementGeneration: 3), to: &sm) == nil)
        #expect(sm.currentLayoutID == shortcuts)
    }

    @Test("Duplicate shortcut notifications preserve the typing layout")
    func duplicateShortcutNotificationsDoNotResetUserGlobalLayout() {
        var sm = LayoutStateMachine(shortcutLayoutID: shortcuts, initialLayoutID: shortcuts)
        _ = apply(sm.handleResolveActivated(isTextField: true, elementGeneration: 1), to: &sm)

        sm.handleManualUserLayoutChanged(newLayoutID: typing)
        #expect(sm.userPreferredLayoutID == typing)

        #expect(apply(sm.handleFocusChanged(isTextField: false, elementGeneration: 2), to: &sm) == shortcuts)
        #expect(sm.currentLayoutID == shortcuts)

        sm.handleManualUserLayoutChanged(newLayoutID: shortcuts)
        #expect(sm.userPreferredLayoutID == typing)

        #expect(apply(sm.handleFocusChanged(isTextField: true, elementGeneration: 3), to: &sm) == typing)
        #expect(sm.currentLayoutID == typing)

        #expect(apply(sm.handleFocusChanged(isTextField: false, elementGeneration: 4), to: &sm) == shortcuts)
        sm.handleManualUserLayoutChanged(newLayoutID: shortcuts) // echo again
        #expect(apply(sm.handleResolveDeactivated(), to: &sm) == typing)
    }

    @Test("Quit restores user layout without mutating enabled state")
    func quitRestoresLayoutWithoutDisabling() {
        var sm = LayoutStateMachine(shortcutLayoutID: shortcuts, initialLayoutID: typing)
        _ = apply(sm.handleResolveActivated(isTextField: false, elementGeneration: 1), to: &sm)
        #expect(sm.currentLayoutID == shortcuts)

        #expect(apply(sm.handleQuit(), to: &sm) == typing)
        #expect(sm.isEnabled == true)
    }

    @Test("Switching between three input sources preserves the exact last selection")
    func multipleTypingSources() {
        var sm = LayoutStateMachine(shortcutLayoutID: shortcuts, initialLayoutID: typing)
        let variant = "vendor.layout.variant"
        let other = "vendor.inputmethod.mode"
        #expect(apply(sm.handleResolveActivated(isTextField: false, elementGeneration: 1), to: &sm) == shortcuts)
        #expect(apply(sm.handleFocusChanged(isTextField: true, elementGeneration: 2), to: &sm) == typing)
        sm.handleManualUserLayoutChanged(newLayoutID: variant)
        #expect(apply(sm.handleFocusChanged(isTextField: false, elementGeneration: 3), to: &sm) == shortcuts)
        sm.handleManualUserLayoutChanged(newLayoutID: shortcuts)
        #expect(apply(sm.handleFocusChanged(isTextField: true, elementGeneration: 4), to: &sm) == variant)
        #expect(apply(sm.handleModifierShortcutStateChanged(active: true), to: &sm) == shortcuts)
        #expect(apply(sm.handleModifierShortcutStateChanged(active: false), to: &sm) == variant)
        #expect(apply(sm.handleFocusChanged(isTextField: false, elementGeneration: 5), to: &sm) == shortcuts)
        #expect(apply(sm.handleResolveDeactivated(), to: &sm) == variant)
        sm.handleManualUserLayoutChanged(newLayoutID: other)
        #expect(apply(sm.handleResolveActivated(isTextField: true, elementGeneration: 6), to: &sm) == nil)
        #expect(sm.currentLayoutID == other)
        #expect(sm.userPreferredLayoutID == other)
    }

    @Test("A new shortcut target does not replace the typing layout")
    func chooseShortcutLayout() {
        var sm = LayoutStateMachine(shortcutLayoutID: shortcuts, initialLayoutID: typing)
        _ = apply(sm.handleResolveActivated(isTextField: false, elementGeneration: 1), to: &sm)
        let other = "vendor.alternative"
        #expect(apply(sm.setShortcutLayoutID(other), to: &sm) == other)
        #expect(apply(sm.handleFocusChanged(isTextField: true, elementGeneration: 2), to: &sm) == typing)
        #expect(apply(sm.setShortcutLayoutID(shortcuts), to: &sm) == nil)
        #expect(sm.currentLayoutID == typing)
        #expect(apply(sm.handleFocusChanged(isTextField: false, elementGeneration: 3), to: &sm) == shortcuts)
        #expect(apply(sm.handleResolveDeactivated(), to: &sm) == typing)
    }

    @Test("No eligible shortcut source leaves typing alone and recovers when one becomes available")
    func unavailableShortcutLayout() {
        var sm = LayoutStateMachine(shortcutLayoutID: nil, initialLayoutID: typing)
        #expect(apply(sm.handleResolveActivated(isTextField: false, elementGeneration: 1), to: &sm) == nil)
        #expect(sm.mode == .noShortcutLayout)
        #expect(apply(sm.handleModifierShortcutStateChanged(active: true), to: &sm) == nil)
        #expect(apply(sm.setShortcutLayoutID(shortcuts), to: &sm) == shortcuts)
        #expect(apply(sm.setShortcutLayoutID(nil), to: &sm) == typing)
        #expect(sm.mode == .noShortcutLayout)
    }

    @Test("Adding a layout preserves typing, removing the typing layout uses the current source")
    func enabledSourcesChange() {
        var sm = LayoutStateMachine(shortcutLayoutID: shortcuts, initialLayoutID: typing)
        _ = apply(sm.handleResolveActivated(isTextField: false, elementGeneration: 1), to: &sm)
        let first = InputSourceDescriptor(id: typing, localizedName: "First", isASCIICapable: false, languageTag: "el")
        let second = InputSourceDescriptor(id: shortcuts, localizedName: "Second", isASCIICapable: true, languageTag: "it")
        let third = InputSourceDescriptor(id: "test.new", localizedName: "Third", isASCIICapable: true, languageTag: "de")
        let added = sm.handleEnabledSourcesChanged([first, second, third], preferredShortcutID: third.id)
        #expect(apply(added, to: &sm) == third.id)
        #expect(sm.userPreferredLayoutID == typing)
        let removed = sm.handleEnabledSourcesChanged([second, third], preferredShortcutID: third.id)
        #expect(removed == nil)
        #expect(sm.userPreferredLayoutID == third.id)
        #expect(sm.handleFocusChanged(isTextField: true, elementGeneration: 2) == nil)
    }
}
