import Cocoa
import ResolveKeyFixCore
import SwiftUI

struct DiagnosticsView: View {
    @ObservedObject var engine: LayoutFixEngine
    @Binding var alwaysOnTop: Bool

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ResolveKeyFix — Diagnostics")
                        .font(.headline)
                    Text(engine.modeLabel(engine.mode))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Keep on top", isOn: $alwaysOnTop)
                    .toggleStyle(.checkbox)
            }

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    Text("Accessibility").foregroundStyle(.secondary)
                    Text(engine.isTrusted ? String(localized: "Granted") : String(localized: "Not granted"))
                        .foregroundStyle(engine.isTrusted ? .green : .orange)
                        .fontWeight(.medium)
                }
                GridRow {
                    Text("DaVinci Resolve").foregroundStyle(.secondary)
                    Text(resolveStatusText)
                }
                GridRow {
                    Text("Current layout").foregroundStyle(.secondary)
                    Text(engine.inputManager.localizedName(for: engine.currentLayoutID))
                        .fontWeight(.medium)
                }
                GridRow {
                    Text("Typing layout").foregroundStyle(.secondary)
                    Text(engine.inputManager.localizedName(for: engine.userPreferredLayoutID))
                }
                GridRow {
                    Text("Shortcut layout").foregroundStyle(.secondary)
                    Text(engine.inputManager.localizedName(for: engine.shortcutLayoutID))
                }
            }
            .font(.system(size: 12))

            GroupBox("Focus in DaVinci Resolve") {
                if let focus = engine.lastFocusInfo {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Role")
                                .foregroundStyle(.secondary)
                            Text(focus.role.isEmpty ? "—" : focus.role)
                                .font(.system(size: 12, design: .monospaced))
                            if !focus.subrole.isEmpty {
                                Text(verbatim: "(\(focus.subrole))")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(focus.isEditableText ? String(localized: "TEXT FIELD") : String(localized: "NON-TEXT"))
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    (focus.isEditableText ? Color.blue : Color.green).opacity(0.18)
                                )
                                .foregroundStyle(focus.isEditableText ? .blue : .green)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        HStack(spacing: 14) {
                            Text(verbatim: "AXValue settable: \(focus.isValueSettable ? String(localized: "Yes") : String(localized: "No"))")
                            Text(verbatim: "AXSelectedTextRange settable: \(focus.isSelectedTextRangeSettable ? String(localized: "Yes") : String(localized: "No"))")
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                } else {
                    Text("Click a control in DaVinci Resolve to see its accessibility role.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(4)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Toggle("Record events in memory", isOn: $engine.isLoggingEnabled)
                        .toggleStyle(.checkbox)
                        .font(.subheadline)
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(engine.formattedLogText(), forType: .string)
                    }
                    .controlSize(.small)
                    .disabled(engine.eventLog.isEmpty)
                    Button("Clear") {
                        engine.clearLog()
                    }
                    .controlSize(.small)
                    .disabled(engine.eventLog.isEmpty)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(engine.eventLog) { entry in
                                Text(verbatim: "[\(Self.timeFormatter.string(from: entry.timestamp))] \(entry.message)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(entry.id)
                            }
                        }
                        .padding(6)
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                    )
                    .onChange(of: engine.eventLog.last?.id) { _ in
                        if let lastID = engine.eventLog.last?.id {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(minWidth: 480, minHeight: 400)
    }

    private var resolveStatusText: String {
        if engine.isResolveActive { return String(localized: "Active") }
        if engine.isResolveRunning { return String(localized: "In background") }
        return String(localized: "Not running")
    }
}

@MainActor
final class DiagnosticsWindowController {
    private var panel: NSPanel?
    private var alwaysOnTop: Bool = true {
        didSet {
            panel?.level = alwaysOnTop ? .floating : .normal
        }
    }

    func show(engine: LayoutFixEngine) {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 430),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.title = String(localized: "ResolveKeyFix — Diagnostics")
        newPanel.level = .floating
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.center()

        let binding = Binding<Bool>(
            get: { [weak self] in self?.alwaysOnTop ?? true },
            set: { [weak self] value in self?.alwaysOnTop = value }
        )
        newPanel.contentViewController = NSHostingController(
            rootView: DiagnosticsView(engine: engine, alwaysOnTop: binding)
        )
        newPanel.makeKeyAndOrderFront(nil)
        self.panel = newPanel
    }
}
