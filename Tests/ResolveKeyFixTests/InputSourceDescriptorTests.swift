import Testing
@testable import ResolveKeyFixCore

@Suite("Input source metadata")
struct InputSourceDescriptorTests {
    private func source(_ id: String, _ tag: String?, ascii: Bool = false, name: String = "Sample") -> InputSourceDescriptor {
        InputSourceDescriptor(id: id, localizedName: name, isASCIICapable: ascii, languageTag: tag)
    }

    @Test("Badges use the primary language supplied by macOS, regardless of the ID or display language")
    func languageTags() {
        for (tag, badge) in [("el", "EL"), ("fr-CA", "FR"), ("sr_Latn", "SR"), ("fil-Tglg", "FIL"),
                             ("zh-Hans", "ZH"), ("ar", "AR"), ("he", "HE"), ("ja", "JA"), ("uk", "UK")] {
            #expect(source("vendor.fixed-id", tag, name: "Custom").shortBadge == badge)
        }
    }

    @Test("Missing language metadata falls back to the local name or a keyboard glyph")
    func fallback() {
        for tag: String? in [nil, "", "und", "123", "invalid", "zxx", "mul"] {
            #expect(source("vendor.layout", tag, ascii: true, name: "Violet").shortBadge == "VI")
        }
        #expect(source("vendor.mode", nil, name: "가").shortBadge == "가")
        #expect(source("vendor.mode", nil, name: "").shortBadge == "⌨")
        #expect(source("vendor.mode", nil, name: "123").shortBadge == "⌨")
    }

    @Test("An exact preference wins over the automatic choice, including same-language variants")
    func shortcutSelection() {
        let local = source("one", "de", ascii: true)
        let variant = source("two", "de-DE", ascii: true)
        let defaultLayout = source("third-party.layout", "en-GB", ascii: true)
        let other = source("other", "ka")
        let sources = [other, local, variant, defaultLayout]
        #expect(InputSourceDescriptor.shortcutSource(in: sources, preferredID: variant.id) == variant)
        for id: String? in [nil, "removed", other.id] {
            #expect(InputSourceDescriptor.shortcutSource(in: sources, preferredID: id) == defaultLayout)
        }
        #expect(InputSourceDescriptor.shortcutSource(in: [other, local], preferredID: nil) == local)
        #expect(InputSourceDescriptor.shortcutSource(in: [other], preferredID: nil) == nil)
        #expect(InputSourceDescriptor.shortcutSource(in: [], preferredID: nil) == nil)
    }
}
