import Foundation

/// Immutable snapshot of accessibility properties for a focused UI element in DaVinci Resolve.
public struct FocusElementInfo: Equatable, Sendable {
    public let role: String
    public let subrole: String
    public let isValueSettable: Bool
    public let isSelectedTextRangeSettable: Bool

    public init(
        role: String,
        subrole: String = "",
        isValueSettable: Bool = false,
        isSelectedTextRangeSettable: Bool = false
    ) {
        self.role = role
        self.subrole = subrole
        self.isValueSettable = isValueSettable
        self.isSelectedTextRangeSettable = isSelectedTextRangeSettable
    }

    public var isEditableText: Bool {
        ResolveFocusClassifier.isEditableText(self)
    }
}

/// Classifies DaVinci Resolve (Qt 5) AXUIElement snapshots into editable text inputs vs. non-text UI.
///
/// Key Qt 5 macOS Accessibility behavior verified against DaVinci Resolve 21.x:
/// - Timeline / SplitGroup exposes `AXSelectedTextRange` with `settable = false` and no `AXValue`.
/// - Sliders (`AXSlider`) expose `AXValue` as a settable string (e.g. "36000") with `AXSelectedTextRange` `settable = false`.
/// - Non-editable dropdowns (`AXComboBox`) expose both `AXValue` and `AXSelectedTextRange` as `settable = false`.
/// - Editable text inputs (`AXTextField`, `AXTextArea`, editable `AXComboBox`) expose `AXValue` and/or
///   `AXSelectedTextRange` with `settable = true`.
public enum ResolveFocusClassifier {
    private static let nonTextRoles: Set<String> = [
        "AXSlider",
        "AXCheckBox",
        "AXRadioButton",
        "AXButton",
        "AXPopUpButton",
        "AXMenuButton",
        "AXMenu",
        "AXMenuItem",
        "AXScrollBar",
        "AXIncrementor",
        "AXSplitter",
        "AXToolbar",
        "AXTabGroup",
        "AXSplitGroup",
        "AXStaticText"
    ]

    private static let directTextRoles: Set<String> = [
        "AXTextField",
        "AXTextArea",
        "AXSearchField"
    ]

    private static let directTextSubroles: Set<String> = [
        "AXSearchField",
        "AXSecureTextField"
    ]

    public static func isEditableText(_ info: FocusElementInfo) -> Bool {
        if nonTextRoles.contains(info.role) {
            return false
        }

        if directTextRoles.contains(info.role) || directTextSubroles.contains(info.subrole) {
            return info.isValueSettable || info.isSelectedTextRangeSettable
        }

        if info.role == "AXComboBox" {
            return info.isValueSettable || info.isSelectedTextRangeSettable
        }

        if info.role == "AXWebArea" {
            return info.isSelectedTextRangeSettable
        }

        // Custom Qt text widgets (e.g. Fusion StyledText or inline editors inside AXGroup/AXCell):
        // Verified against Resolve 21.x that sliders, scrollbars, dropdowns, buttons, lists, and split groups
        // all report isSelectedTextRangeSettable == false, while text-cursor widgets report true.
        return info.isSelectedTextRangeSettable
    }
}
