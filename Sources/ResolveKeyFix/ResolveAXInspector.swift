import ApplicationServices
import Cocoa
import Foundation
import ResolveKeyFixCore

struct FocusQueryResult {
    let info: FocusElementInfo
    let elementGeneration: Int
}

@MainActor
final class ResolveAXInspector {
    static let targetBundleIDs: Set<String> = [
        "com.blackmagic-design.DaVinciResolve",
        "com.blackmagic-design.DaVinciResolveLite"
    ]

    private var observedPID: pid_t?
    private var axApp: AXUIElement?
    private var observer: AXObserver?
    private var lastFocusedElement: AXUIElement?
    private var elementGeneration: Int = 0

    var onFocusDidChange: ((FocusQueryResult) -> Void)?

    static func isResolveApplication(_ app: NSRunningApplication?) -> Bool {
        guard let bundleID = app?.bundleIdentifier else { return false }
        return targetBundleIDs.contains(bundleID)
    }

    static func runningResolveApplication() -> NSRunningApplication? {
        for bundleID in targetBundleIDs {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
                return app
            }
        }
        return nil
    }

    func attachIfNeeded(pid: pid_t) {
        guard AXIsProcessTrusted() else { return }
        if observedPID == pid, observer != nil {
            return
        }
        detach()

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.25)

        var newObserver: AXObserver?
        let callback: AXObserverCallback = { _, element, _, refcon in
            guard let refcon else { return }
            let inspector = Unmanaged<ResolveAXInspector>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated {
                inspector.handleAXNotification(element: element)
            }
        }

        let err = AXObserverCreate(pid, callback, &newObserver)
        guard err == .success, let newObserver else {
            return
        }

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notifications: [CFString] = [
            kAXFocusedUIElementChangedNotification as CFString,
            kAXFocusedWindowChangedNotification as CFString,
            kAXMainWindowChangedNotification as CFString,
            kAXWindowCreatedNotification as CFString
        ]
        for notif in notifications {
            AXObserverAddNotification(newObserver, appElement, notif, refcon)
        }

        CFRunLoopAddSource(
            CFRunLoopGetMain(),
            AXObserverGetRunLoopSource(newObserver),
            .commonModes
        )

        self.observedPID = pid
        self.axApp = appElement
        self.observer = newObserver
    }

    func detach() {
        if let observer {
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(),
                AXObserverGetRunLoopSource(observer),
                .commonModes
            )
        }
        observer = nil
        axApp = nil
        observedPID = nil
        lastFocusedElement = nil
    }

    func queryCurrentFocus(pid: pid_t) -> FocusQueryResult? {
        guard AXIsProcessTrusted() else { return nil }
        if observedPID != pid || axApp == nil {
            attachIfNeeded(pid: pid)
        }
        guard let axApp else { return nil }

        var focusedRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(axApp, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        if err == .success, let focusedRef {
            let el = focusedRef as! AXUIElement
            return buildResult(for: el)
        }

        // Fallback via system-wide focused element verified to belong to Resolve PID
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.25)
        var sysRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &sysRef) == .success,
           let sysRef {
            let el = sysRef as! AXUIElement
            var elPID: pid_t = 0
            if AXUIElementGetPid(el, &elPID) == .success, elPID == pid {
                return buildResult(for: el)
            }
        }

        return nil
    }

    private func handleAXNotification(element: AXUIElement) {
        guard let pid = observedPID else { return }
        // Always re-query kAXFocusedUIElementAttribute on the application so window-level notifications
        // resolve to the actual focused child widget inside that window.
        if let result = queryCurrentFocus(pid: pid) {
            onFocusDidChange?(result)
        } else {
            onFocusDidChange?(buildResult(for: element))
        }
    }

    private func buildResult(for element: AXUIElement) -> FocusQueryResult {
        AXUIElementSetMessagingTimeout(element, 0.25)
        if let prev = lastFocusedElement {
            if !CFEqual(prev, element) {
                elementGeneration += 1
                lastFocusedElement = element
            }
        } else {
            elementGeneration += 1
            lastFocusedElement = element
        }

        let info = FocusElementInfo(
            role: copyString(element, kAXRoleAttribute as CFString),
            subrole: copyString(element, kAXSubroleAttribute as CFString),
            isValueSettable: isSettable(element, kAXValueAttribute as CFString),
            isSelectedTextRangeSettable: isSettable(element, kAXSelectedTextRangeAttribute as CFString)
        )
        return FocusQueryResult(info: info, elementGeneration: elementGeneration)
    }

    private func copyString(_ element: AXUIElement, _ attribute: CFString) -> String {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let str = value as? String else {
            return ""
        }
        return str
    }

    private func isSettable(_ element: AXUIElement, _ attribute: CFString) -> Bool {
        var settable: DarwinBoolean = false
        let err = AXUIElementIsAttributeSettable(element, attribute, &settable)
        return err == .success && settable.boolValue
    }
}
