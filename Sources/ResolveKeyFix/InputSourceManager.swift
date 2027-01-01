import Carbon
import Cocoa
import Foundation
import ResolveKeyFixCore

struct SystemLayoutHotkeys: Sendable {
    let usesCommand: Bool
    let usesControl: Bool
    let usesOption: Bool
}

@MainActor
final class InputSourceManager {
    private struct ProgrammaticGuard {
        let layoutID: String
        let expiresAt: CFAbsoluteTime
    }

    private var lastProgrammatic: ProgrammaticGuard?
    private var lastKnownLayoutID: String = ""
    private var sourcesByID: [String: TISInputSource] = [:]
    private(set) var enabledSources: [InputSourceDescriptor] = []
    var asciiSources: [InputSourceDescriptor] { enabledSources.filter(\.isASCIICapable) }
    private(set) var systemHotkeys = SystemLayoutHotkeys(usesCommand: false, usesControl: false, usesOption: false)

    var onManualLayoutChanged: ((String) -> Void)?
    var onEnabledSourcesChanged: (() -> Void)?

    private var layoutObserver: NSObjectProtocol?
    private var enabledObserver: NSObjectProtocol?

    init() {
        refreshEnabledSources()
        refreshSystemHotkeys()
        lastKnownLayoutID = currentLayoutID()
        startObserving()
    }

    func stop() {
        if let layoutObserver {
            DistributedNotificationCenter.default().removeObserver(layoutObserver)
            self.layoutObserver = nil
        }
        if let enabledObserver {
            DistributedNotificationCenter.default().removeObserver(enabledObserver)
            self.enabledObserver = nil
        }
    }

    private func startObserving() {
        let center = DistributedNotificationCenter.default()
        layoutObserver = center.addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleSystemInputSourceNotification()
            }
        }

        enabledObserver = center.addObserver(
            forName: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshEnabledSources()
                self?.refreshSystemHotkeys()
                self?.onEnabledSourcesChanged?()
            }
        }
    }

    func refreshEnabledSources() {
        var byID: [String: TISInputSource] = [:]
        var list: [InputSourceDescriptor] = []

        guard let cfList = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else {
            return
        }

        for source in cfList {
            let category = stringProperty(source, kTISPropertyInputSourceCategory)
            guard category == (kTISCategoryKeyboardInputSource as String) else { continue }
            guard boolProperty(source, kTISPropertyInputSourceIsSelectCapable),
                  boolProperty(source, kTISPropertyInputSourceIsEnabled) else { continue }

            let id = stringProperty(source, kTISPropertyInputSourceID)
            guard !id.isEmpty else { continue }
            let name = stringProperty(source, kTISPropertyLocalizedName)
            let isASCII = boolProperty(source, kTISPropertyInputSourceIsASCIICapable)

            byID[id] = source
            list.append(InputSourceDescriptor(
                id: id,
                localizedName: name,
                isASCIICapable: isASCII,
                languageTag: primaryLanguage(of: source)
            ))
        }

        sourcesByID = byID
        enabledSources = list
    }

    func refreshSystemHotkeys() {
        // Read AppleSymbolicHotKeys 60 (Select previous input source) and 61 (Select next source in Input menu)
        guard let domain = UserDefaults.standard.persistentDomain(forName: "com.apple.symbolichotkeys"),
              let hotkeys = domain["AppleSymbolicHotKeys"] as? [String: Any] else {
            systemHotkeys = SystemLayoutHotkeys(usesCommand: false, usesControl: false, usesOption: false)
            return
        }

        var usesCmd = false
        var usesCtrl = false
        var usesOpt = false

        for key in ["60", "61"] {
            guard let entry = hotkeys[key] as? [String: Any],
                  let enabled = entry["enabled"] as? Bool, enabled,
                  let value = entry["value"] as? [String: Any],
                  let params = value["parameters"] as? [Int],
                  params.count >= 3 else {
                continue
            }
            let flags = params[2]
            if (flags & 0x100000) != 0 { usesCmd = true }
            if (flags & 0x040000) != 0 { usesCtrl = true }
            if (flags & 0x080000) != 0 { usesOpt = true }
        }

        systemHotkeys = SystemLayoutHotkeys(usesCommand: usesCmd, usesControl: usesCtrl, usesOption: usesOpt)
    }

    func resolveShortcutLayoutID(preferred: String?) -> String? {
        InputSourceDescriptor.shortcutSource(in: enabledSources, preferredID: preferred)?.id
    }

    private func primaryLanguage(of source: TISInputSource) -> String? {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else {
            return nil
        }
        let languages = Unmanaged<CFArray>.fromOpaque(ptr).takeUnretainedValue() as? [String]
        return languages?.first
    }

    func currentLayoutID() -> String {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return ""
        }
        return stringProperty(source, kTISPropertyInputSourceID)
    }

    func descriptor(for id: String) -> InputSourceDescriptor? {
        enabledSources.first { $0.id == id }
    }

    func localizedName(for id: String?) -> String {
        guard let id, !id.isEmpty else { return "—" }
        return descriptor(for: id)?.localizedName ?? id
    }

    func shortBadge(for id: String) -> String {
        descriptor(for: id)?.shortBadge ?? "⌨"
    }

    @discardableResult
    func selectLayout(id: String) -> Bool {
        if sourcesByID[id] == nil {
            refreshEnabledSources()
        }
        guard let source = sourcesByID[id] else {
            return false
        }

        let current = currentLayoutID()
        if current == id {
            lastKnownLayoutID = id
            return true
        }

        let now = CFAbsoluteTimeGetCurrent()
        // Keep the guard active for the full window (do not delete on first notification),
        // because macOS frequently delivers duplicate kTISNotifySelectedKeyboardInputSourceChanged
        // notifications for a single TISSelectInputSource call.
        lastProgrammatic = ProgrammaticGuard(layoutID: id, expiresAt: now + 0.6)

        let status = TISSelectInputSource(source)
        if status != noErr {
            lastProgrammatic = nil
            return false
        }
        lastKnownLayoutID = id
        return true
    }

    /// Synchronously checks whether the OS input source changed without waiting for the asynchronous
    /// DistributedNotificationCenter callback (eliminates races when a user switches layout right before clicking away).
    func pollManualChangeIfNeeded() {
        handleSystemInputSourceNotification()
    }

    private func handleSystemInputSourceNotification() {
        let now = CFAbsoluteTimeGetCurrent()
        let actualID = currentLayoutID()
        guard !actualID.isEmpty else { return }

        if let guardState = lastProgrammatic {
            if now > guardState.expiresAt {
                lastProgrammatic = nil
            } else if actualID == guardState.layoutID {
                lastKnownLayoutID = actualID
                return
            } else {
                // Layout changed to a DIFFERENT source than our programmatic target -> genuine user switch!
                lastProgrammatic = nil
            }
        }

        // Ignore duplicate/echo OS notifications where the layout did not actually change.
        if actualID == lastKnownLayoutID {
            return
        }

        lastKnownLayoutID = actualID
        onManualLayoutChanged?(actualID)
    }

    private func stringProperty(_ source: TISInputSource, _ key: CFString) -> String {
        guard let ptr = TISGetInputSourceProperty(source, key) else { return "" }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }

    private func boolProperty(_ source: TISInputSource, _ key: CFString) -> Bool {
        guard let ptr = TISGetInputSourceProperty(source, key) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(ptr).takeUnretainedValue())
    }
}
