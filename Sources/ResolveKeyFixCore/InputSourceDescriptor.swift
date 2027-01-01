import Foundation

/// A snapshot of one selectable keyboard source. Only its full system ID identifies it.
public struct InputSourceDescriptor: Identifiable, Equatable, Sendable {
    public let id: String
    public let localizedName: String
    public let isASCIICapable: Bool
    public let primaryLanguageCode: String?

    public init(id: String, localizedName: String, isASCIICapable: Bool, languageTag: String?) {
        self.id = id
        self.localizedName = localizedName.isEmpty ? id : localizedName
        self.isASCIICapable = isASCIICapable

        // TIS supplies language tags with either '-' or '_' before the script or region.
        let code = languageTag?.prefix { $0 != "-" && $0 != "_" }.lowercased() ?? ""
        if (2...3).contains(code.count), code.allSatisfy({ $0.isASCII && $0.isLetter }),
           !["und", "mul", "zxx"].contains(code) {
            primaryLanguageCode = code
        } else {
            primaryLanguageCode = nil
        }
    }

    public var shortBadge: String {
        if let primaryLanguageCode { return primaryLanguageCode.uppercased() }
        guard localizedName != id else { return "⌨" }
        let letters = localizedName.filter(\.isLetter).prefix(2).uppercased()
        return letters.isEmpty ? "⌨" : letters
    }

    /// The shortcut default is English when available. Typing never uses this policy.
    public static func shortcutSource(
        in sources: [Self], preferredID: String?
    ) -> Self? {
        let candidates = sources.filter(\.isASCIICapable)
        return candidates.first { $0.id == preferredID }
            ?? candidates.first { $0.primaryLanguageCode == "en" }
            ?? candidates.first
    }
}
