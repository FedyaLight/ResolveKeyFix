import ApplicationServices
import Carbon
import Cocoa
import Combine
import Foundation
import ResolveKeyFixCore

struct DiagnosticLogEntry: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let message: String
}

@MainActor
final class LayoutFixEngine: ObservableObject {
    let inputManager: InputSourceManager
    private let axInspector: ResolveAXInspector
    private let prefs: Preferences

    private var stateMachine: LayoutStateMachine
    private var globalEventMonitor: Any?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var trustPollTimer: Timer?
    private var pendingRecheckWorkItems: [DispatchWorkItem] = []

    private var activeResolvePID: pid_t?
    private var lastShortcutModifierActive: Bool = false
    private var activityToken: NSObjectProtocol?
    @Published private(set) var isTrusted: Bool = AXIsProcessTrusted()
    @Published private(set) var isResolveRunning: Bool = false
    @Published private(set) var isResolveActive: Bool = false
    @Published private(set) var mode: LayoutFixMode = .outsideResolve
    @Published private(set) var currentLayoutID: String = ""
    @Published private(set) var userPreferredLayoutID: String = ""
    @Published private(set) var shortcutLayoutID: String?
    @Published private(set) var lastFocusInfo: FocusElementInfo? = nil
    @Published private(set) var eventLog: [DiagnosticLogEntry] = []
    @Published var isLoggingEnabled = false {
        didSet {
            if !isLoggingEnabled { clearLog() }
        }
    }

    var onStateUpdated: (() -> Void)?

    private static let maxLogEntries = 100

    init(prefs: Preferences = .shared) {
        self.prefs = prefs
        self.inputManager = InputSourceManager()
        self.axInspector = ResolveAXInspector()

        let initialCurrent = inputManager.currentLayoutID()
        let initialShortcut = inputManager.resolveShortcutLayoutID(preferred: prefs.preferredShortcutLayoutID)

        self.stateMachine = LayoutStateMachine(
            shortcutLayoutID: initialShortcut,
            initialLayoutID: initialCurrent,
            isEnabled: prefs.isEnabled,
            fixModifiersInTextFields: prefs.fixModifiersInTextFields,
            restoreLayoutOnLeave: prefs.restoreLayoutOnLeave
        )

        self.currentLayoutID = initialCurrent
        self.userPreferredLayoutID = initialCurrent
        self.shortcutLayoutID = initialShortcut

        setupCallbacks()
        setupWorkspaceObservers()
        checkInitialResolveState()

        if !isTrusted { startTrustPolling() }
        syncPublishedState()
    }

    func shutdown() {
        restoreLayoutBeforeQuit()
        stopMonitoring()
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()
        trustPollTimer?.invalidate()
        trustPollTimer = nil
        inputManager.stop()
    }

    // MARK: - Public Controls

    var isEnabled: Bool {
        get { stateMachine.isEnabled }
        set {
            prefs.isEnabled = newValue
            inputManager.pollManualChangeIfNeeded()
            if newValue, stateMachine.isResolveActive, let activeResolvePID,
               let focus = axInspector.queryCurrentFocus(pid: activeResolvePID) {
                // Capture focus while still paused to avoid a transient switch on resume.
                lastFocusInfo = focus.info
                _ = stateMachine.handleFocusChanged(
                    isTextField: focus.info.isEditableText,
                    elementGeneration: focus.elementGeneration
                )
            }
            let action = stateMachine.setEnabled(newValue)
            apply(action)
            if newValue && stateMachine.isResolveActive {
                startMonitoring()
            } else if !newValue {
                stopMonitoring()
            }
            appendLog(newValue ? String(localized: "Enabled") : String(localized: "Paused"))
            syncPublishedState()
        }
    }

    var fixModifiersInTextFields: Bool {
        get { stateMachine.fixModifiersInTextFields }
        set {
            prefs.fixModifiersInTextFields = newValue
            stateMachine.fixModifiersInTextFields = newValue
            appendLog(newValue
                ? String(localized: "Text field shortcuts enabled")
                : String(localized: "Text field shortcuts disabled"))
            syncPublishedState()
        }
    }

    var restoreLayoutOnLeave: Bool {
        get { stateMachine.restoreLayoutOnLeave }
        set {
            prefs.restoreLayoutOnLeave = newValue
            stateMachine.restoreLayoutOnLeave = newValue
            appendLog(newValue
                ? String(localized: "Restore on exit enabled")
                : String(localized: "Restore on exit disabled"))
            syncPublishedState()
        }
    }

    func restoreLayoutBeforeQuit() {
        let action = stateMachine.handleQuit()
        apply(action)
    }

    var preferredShortcutLayoutID: String? {
        guard let id = prefs.preferredShortcutLayoutID,
              inputManager.descriptor(for: id)?.isASCIICapable == true else { return nil }
        return id
    }

    func selectShortcutLayout(id: String?) {
        prefs.preferredShortcutLayoutID = id
        let resolved = inputManager.resolveShortcutLayoutID(preferred: id)
        apply(stateMachine.setShortcutLayoutID(resolved))
        let name = inputManager.localizedName(for: resolved)
        appendLog(String(localized: "Shortcut layout: \(name)"))
        syncPublishedState()
    }

    func requestAccessibilityPermission(prompt: Bool) {
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        updateTrustStatus(trusted)
        if !trusted {
            startTrustPolling()
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func clearLog() {
        eventLog.removeAll()
    }

    func formattedLogText() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return eventLog.map { "[\(formatter.string(from: $0.timestamp))] \($0.message)" }.joined(separator: "\n")
    }

    func refreshFocusNow() {
        guard let pid = activeResolvePID, isResolveActive, isEnabled, isTrusted else { return }
        if let result = axInspector.queryCurrentFocus(pid: pid) {
            processFocusResult(result, source: "recheck")
        }
    }

    // MARK: - Setup

    private func setupCallbacks() {
        inputManager.onManualLayoutChanged = { [weak self] newID in
            guard let self else { return }
            self.stateMachine.handleManualUserLayoutChanged(newLayoutID: newID)
            let name = self.inputManager.localizedName(for: newID)
            if self.stateMachine.isResolveActive {
                self.appendLog(String(localized: "Manual selection → \(name) • \(self.modeLabel(self.stateMachine.mode))"))
            }
            self.syncPublishedState()
        }

        inputManager.onEnabledSourcesChanged = { [weak self] in
            guard let self else { return }
            self.inputManager.pollManualChangeIfNeeded()
            let action = self.stateMachine.handleEnabledSourcesChanged(
                self.inputManager.enabledSources,
                preferredShortcutID: self.prefs.preferredShortcutLayoutID
            )
            self.apply(action)
            self.syncPublishedState()
        }

        axInspector.onFocusDidChange = { [weak self] result in
            guard let self, self.stateMachine.isResolveActive else { return }
            self.processFocusResult(result, source: "AXObserver")
        }
    }

    private func setupWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter

        workspaceObservers.append(nc.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                self?.handleAppActivated(app)
            }
        })

        workspaceObservers.append(nc.addObserver(
            forName: NSWorkspace.didDeactivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                self?.handleAppDeactivated(app)
            }
        })

        workspaceObservers.append(nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                if ResolveAXInspector.isResolveApplication(app), let app {
                    self?.isResolveRunning = true
                    self?.activeResolvePID = app.processIdentifier
                    self?.appendLog(String(localized: "DaVinci Resolve started (PID \(String(app.processIdentifier)))"))
                    self?.syncPublishedState()
                }
            }
        })

        workspaceObservers.append(nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                if ResolveAXInspector.isResolveApplication(app) {
                    self?.isResolveRunning = false
                    self?.activeResolvePID = nil
                    self?.lastFocusInfo = nil
                    self?.stopMonitoring()
                    let action = self?.stateMachine.handleResolveDeactivated()
                    self?.apply(action)
                    self?.appendLog(String(localized: "DaVinci Resolve quit"))
                    self?.syncPublishedState()
                }
            }
        })
    }

    private func checkInitialResolveState() {
        if let resolveApp = ResolveAXInspector.runningResolveApplication() {
            isResolveRunning = true
            activeResolvePID = resolveApp.processIdentifier
            if resolveApp.isActive {
                handleAppActivated(resolveApp)
            }
        }
    }

    private func startTrustPolling() {
        trustPollTimer?.invalidate()
        trustPollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                let trusted = AXIsProcessTrusted()
                if trusted {
                    self?.updateTrustStatus(true)
                }
            }
        }
    }

    private func updateTrustStatus(_ trusted: Bool) {
        let wasTrusted = isTrusted
        isTrusted = trusted
        if trusted && !wasTrusted {
            trustPollTimer?.invalidate()
            trustPollTimer = nil
            appendLog(String(localized: "Accessibility permission granted"))
            if let resolveApp = ResolveAXInspector.runningResolveApplication() {
                activeResolvePID = resolveApp.processIdentifier
                if resolveApp.isActive {
                    handleAppActivated(resolveApp)
                }
            }
        }
        syncPublishedState()
    }

    private func startMonitoring() {
        guard isTrusted, isEnabled, globalEventMonitor == nil else { return }
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Monitor DaVinci Resolve focus and keyboard layout"
        )
        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.flagsChanged, .keyDown, .leftMouseUp]
        ) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleGlobalEvent(event)
            }
        }

        if let pid = activeResolvePID {
            axInspector.attachIfNeeded(pid: pid)
        }
        appendLog(String(localized: "Monitoring active • Shortcuts: \(inputManager.localizedName(for: stateMachine.shortcutLayoutID))"))
    }

    private func stopMonitoring() {
        cancelPendingRechecks()
        lastShortcutModifierActive = false
        if let globalEventMonitor {
            NSEvent.removeMonitor(globalEventMonitor)
            self.globalEventMonitor = nil
        }
        axInspector.detach()
        if let activityToken {
            ProcessInfo.processInfo.endActivity(activityToken)
            self.activityToken = nil
        }
    }

    // MARK: - Event Handling

    private func handleAppActivated(_ app: NSRunningApplication?) {
        guard ResolveAXInspector.isResolveApplication(app), let app else { return }

        isResolveRunning = true
        activeResolvePID = app.processIdentifier
        lastShortcutModifierActive = false

        // Sync actual layout before evaluating activation in case anything changed outside our awareness
        inputManager.pollManualChangeIfNeeded()

        // Until focus can be inspected, leave the user's typing source alone.
        guard isTrusted else { return }
        startMonitoring()
        let result = isEnabled ? axInspector.queryCurrentFocus(pid: app.processIdentifier) : nil
        lastFocusInfo = result?.info
        let action = stateMachine.handleResolveActivated(
            isTextField: result?.info.isEditableText ?? false,
            elementGeneration: result?.elementGeneration ?? stateMachine.currentElementGeneration
        )
        apply(action)
        let role = lastFocusInfo?.role ?? "—"
        appendLog(String(localized: "Resolve active • \(role) • \(modeLabel(stateMachine.mode))"))
        syncPublishedState()

        // Confirm focus shortly after window activation settles (Qt dialogs / panels)
        if isEnabled { scheduleFocusRechecks(delays: [0.06, 0.18]) }
    }

    private func handleAppDeactivated(_ app: NSRunningApplication?) {
        guard ResolveAXInspector.isResolveApplication(app) else { return }
        inputManager.pollManualChangeIfNeeded()
        stopMonitoring()

        let action = stateMachine.handleResolveDeactivated()
        apply(action)
        appendLog(String(localized: "Left Resolve"))
        syncPublishedState()
    }

    private func handleGlobalEvent(_ event: NSEvent) {
        guard isEnabled, stateMachine.isResolveActive else { return }

        switch event.type {
        case .flagsChanged:
            let flags = event.modifierFlags
            let cmd = flags.contains(.command)
            let ctrl = flags.contains(.control) && !inputManager.systemHotkeys.usesControl
            let active = cmd || ctrl
            if active != lastShortcutModifierActive {
                inputManager.pollManualChangeIfNeeded()
                lastShortcutModifierActive = active
                let action = stateMachine.handleModifierShortcutStateChanged(active: active)
                apply(action)
                syncPublishedState()
            }

        case .keyDown:
            let keyCode = event.keyCode
            // Space (49) while holding modifier
            if keyCode == UInt16(kVK_Space), lastShortcutModifierActive {
                let flags = event.modifierFlags
                let isSysLayoutSwitch =
                    (flags.contains(.command) && inputManager.systemHotkeys.usesCommand) ||
                    (flags.contains(.control) && inputManager.systemHotkeys.usesControl)
                stateMachine.handleSpacePressedWhileModifierHeld(isSystemLayoutSwitchHotkey: isSysLayoutSwitch)
            }

            // Escape (53): clears manual override & often exits inline text editors
            if keyCode == UInt16(kVK_Escape) {
                let action = stateMachine.handleEscapePressed()
                apply(action)
                syncPublishedState()
                scheduleFocusRechecks(delays: [0.04, 0.12])
                return
            }

            // Keys that frequently open/close inline text boxes or dialogs in Resolve:
            // Return (36), Keypad Enter (76), Tab (48), F2 (120), or any Cmd-modified key (e.g. Cmd+F)
            let focusShiftingKeys: Set<UInt16> = [
                UInt16(kVK_Return),
                UInt16(kVK_ANSI_KeypadEnter),
                UInt16(kVK_Tab),
                UInt16(kVK_F2),
                UInt16(kVK_ANSI_M)
            ]
            if focusShiftingKeys.contains(keyCode) || event.modifierFlags.contains(.command) {
                scheduleFocusRechecks(delays: [0.05, 0.16])
            }

        case .leftMouseUp:
            // Clicking into or out of Resolve panels/text fields (including double-click rename)
            scheduleFocusRechecks(delays: [0.035, 0.14])

        default:
            break
        }
    }

    private func processFocusResult(_ result: FocusQueryResult, source: String) {
        inputManager.pollManualChangeIfNeeded()
        let prevInfo = lastFocusInfo
        let prevMode = stateMachine.mode
        lastFocusInfo = result.info

        let action = stateMachine.handleFocusChanged(
            isTextField: result.info.isEditableText,
            elementGeneration: result.elementGeneration
        )
        apply(action)

        if prevInfo != result.info || prevMode != stateMachine.mode || action != nil {
            appendLog(
                "[\(source)] \(result.info.role) " +
                "(valSet=\(result.info.isValueSettable ? "1" : "0"), selSet=\(result.info.isSelectedTextRangeSettable ? "1" : "0")) " +
                "→ \(modeLabel(stateMachine.mode))"
            )
        }
        syncPublishedState()
    }

    private func scheduleFocusRechecks(delays: [TimeInterval]) {
        cancelPendingRechecks()
        for delay in delays {
            let item = DispatchWorkItem { [weak self] in
                self?.refreshFocusNow()
            }
            pendingRecheckWorkItems.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }
    }

    private func cancelPendingRechecks() {
        for item in pendingRecheckWorkItems {
            item.cancel()
        }
        pendingRecheckWorkItems.removeAll()
    }

    private func apply(_ action: LayoutAction?) {
        guard let action else { return }
        let ok = inputManager.selectLayout(id: action.targetLayoutID)
        if ok {
            stateMachine.handleProgrammaticLayoutApplied(newLayoutID: action.targetLayoutID)
            let targetName = inputManager.localizedName(for: action.targetLayoutID)
            appendLog(String(localized: "↳ Layout → \(targetName) (\(action.reason.localizedDescription))"))
        } else {
            appendLog(String(localized: "⚠ Could not select \(action.targetLayoutID)"))
        }
    }

    private func syncPublishedState() {
        isResolveActive = stateMachine.isResolveActive
        mode = stateMachine.mode
        currentLayoutID = stateMachine.currentLayoutID
        userPreferredLayoutID = stateMachine.userPreferredLayoutID
        shortcutLayoutID = stateMachine.shortcutLayoutID
        onStateUpdated?()
    }

    private func appendLog(_ message: String) {
        guard isLoggingEnabled else { return }
        eventLog.append(DiagnosticLogEntry(timestamp: Date(), message: message))
        if eventLog.count > Self.maxLogEntries {
            eventLog.removeFirst(eventLog.count - Self.maxLogEntries)
        }
    }

    func modeLabel(_ mode: LayoutFixMode) -> String {
        let badge = inputManager.shortBadge(for: stateMachine.currentLayoutID)
        switch mode {
        case .disabled: return String(localized: "Disabled")
        case .outsideResolve: return String(localized: "Waiting for DaVinci Resolve")
        case .noShortcutLayout: return String(localized: "Add an ASCII-compatible keyboard layout in macOS")
        case .shortcuts: return String(localized: "Shortcuts (\(badge))")
        case .textFieldUserLayout: return String(localized: "Text field (\(badge))")
        case .modifierShortcut: return String(localized: "⌘/⌃ shortcut (\(badge))")
        case .manualOverride: return String(localized: "Manual layout (\(badge))")
        }
    }
}

private extension LayoutAction.Reason {
    var localizedDescription: String {
        switch self {
        case .enterText: return String(localized: "Entered Resolve in a text field")
        case .enterTimeline: return String(localized: "Entered Resolve outside a text field")
        case .leaveResolve: return String(localized: "Left Resolve")
        case .focusText: return String(localized: "Focused a text field")
        case .focusTimeline: return String(localized: "Left a text field")
        case .modifierDown: return String(localized: "Held ⌘/⌃")
        case .modifierUp: return String(localized: "Released ⌘/⌃")
        case .escape: return String(localized: "Pressed Escape")
        case .quit: return String(localized: "Quit ResolveKeyFix")
        case .disabled: return String(localized: "Disabled")
        case .enabled: return String(localized: "Enabled")
        case .shortcutChanged: return String(localized: "Changed shortcut layout")
        }
    }
}
