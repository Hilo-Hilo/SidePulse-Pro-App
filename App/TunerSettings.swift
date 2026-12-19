import AppKit
import SwiftUI
import WidgetKit

/// The system Settings scene owns the app-menu command and the standard shortcut.
struct TunerSettings: View {
    @ObservedObject private var model = PanelModel.shared
    @AppStorage(MenuPreference.key) private var showMenuBarItem = true
    @AppStorage("hasSeenCalibrationSetup") private var hasSeenSetup = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var detail: Detail?
    @State private var controlCount: Int?
    private enum Detail: String, Identifiable {
        case timer, hours, calibration, setup, controls, priority
        var id: String {
            rawValue
        }
    }

    private var data: Dashboard {
        model.dashboard
    }

    private var colors: String {
        let count = data.matches.count
        return count == 1 ? "1 match" : "\(count) matches"
    }

    var body: some View {
        Form {
            Section("Agent lights") {
                setting(
                    "Status priority",
                    icon: "list.number",
                    value: data.reported && data.card != nil ? data.live.title : "How it works",
                    detail: .priority
                )
                Picker("Manual status duration", selection: $model.duration) {
                    ForEach(HoldTime.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                setting("Auto-off", icon: "timer", value: data.autoOff.label, detail: .timer)
                    .disabled(!data.connected)
                setting(
                    "Dark hours", icon: "moon.fill", value: data.quiet.enabled ? "On" : "Off", detail: .hours
                )
                .disabled(!data.connected)
                setting("Guided calibration", icon: "lightbulb.max", value: "Up to 8 colors", detail: .setup)
                    .disabled(!hasSeenSetup)
                setting("Color wheel", icon: "dial.medium", value: colors, detail: .calibration)
                    .disabled(!data.connected)
                if let error = data.problem {
                    HStack {
                        Text(error).foregroundStyle(.secondary).font(.callout)
                        Spacer()
                        Button("Refresh") { model.refresh() }
                    }
                }
            }
            Section {
                Toggle("Show SidePulse Tuner in the menu bar", isOn: $showMenuBarItem)
                    .toggleStyle(.switch)
                setting(
                    "Control Center",
                    icon: "switch.2",
                    value: controlCount.map { "\($0) added" } ?? "Setup guide",
                    detail: .controls
                )
            } header: {
                Text("Quick access")
            } footer: {
                Text(
                    showMenuBarItem
                        ? "Close the window to keep the menu available. Press ⌘Q to quit."
                        : "Open SidePulse Tuner again from Applications."
                )
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 464, height: 484)
        .background(VisibilityReader())
        .onAppear {
            WindowCoordinator.openWindow = openWindow
            WindowCoordinator.openSettings = openSettings
            model.refresh()
        }
        .onChange(of: showMenuBarItem) { _, visible in
            TunerStatusItem.shared.setVisible(visible)
        }
        .task {
            if ControlsGuide.supportsActions {
                controlCount = try? await ControlCenter.shared.currentControls().count
            }
        }
        .sheet(item: $detail) { panel in
            switch panel {
            case .priority: StatusPriority(model: model)
            case .setup: CalibrationSetup(model: model) { detail = nil }
            case .timer: AutoOffEditor(model: model, initial: data.autoOff)
            case .hours: HoursEditor(model: model, initial: data.quiet)
            case .calibration: Calibration(model: model, reference: ComparisonStrip.original)
            case .controls: ControlsGuide()
            }
        }
    }

    private func setting(_ title: String, icon: String, value: String, detail item: Detail) -> some View {
        Button {
            detail = item
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 19)
                Text(title)
                Spacer()
                Text(value).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

/// A stable identifier lets macOS restore the user's position. No timer or global key monitor.
@MainActor
final class TunerStatusItem: NSObject {
    static let shared = TunerStatusItem()
    private var item: NSStatusItem?

    func setVisible(_ visible: Bool) {
        guard visible else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        guard item == nil else { return }
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.autosaveName = "SidePulseTuner"
        let title = "SidePulse Tuner"
        let icon = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: title)
        icon?.isTemplate = true
        status.button?.image = icon
        status.button?.toolTip = title
        status.button?.setAccessibilityLabel(title)
        let menu = NSMenu(title: title)
        add("Open SidePulse Tuner", to: menu, action: #selector(openTuner))
        add("Settings…", to: menu, action: #selector(settings), key: ",")
        menu.addItem(.separator())
        add("Follow Agents", to: menu, action: #selector(follow))
        let signals = NSMenu(title: "Set Agent Status")
        for signal in Signal.allCases {
            add(signal.title, to: signals, action: #selector(show(_:))).representedObject = signal.rawValue
        }
        menu.addItem(withTitle: signals.title, action: nil, keyEquivalent: "").submenu = signals
        add("Battery Level", to: menu, action: #selector(battery))
        add("Lights Off", to: menu, action: #selector(lightsOff))
        menu.addItem(.separator())
        add("Quit SidePulse Tuner", to: menu, action: #selector(quit), key: "q")
        status.menu = menu
        status.isVisible = true
        item = status
    }

    @discardableResult private func add(_ title: String, to menu: NSMenu, action: Selector, key: String = "")
        -> NSMenuItem
    {
        let command = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        command.target = self
        return command
    }

    @objc private func openTuner() { WindowCoordinator.show() }
    @objc private func settings() {
        NSApp.activate()
        WindowCoordinator.openSettings?()
    }
    @objc private func follow() { PanelModel.shared.set(.base(.agent)) }
    @objc private func battery() { PanelModel.shared.set(.base(.battery)) }
    @objc private func lightsOff() { PanelModel.shared.set(.base(.off)) }
    @objc private func show(_ command: NSMenuItem) {
        if let name = command.representedObject as? String, let signal = Signal(rawValue: name) {
            PanelModel.shared.show(signal)
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

private struct StatusPriority: View {
    @ObservedObject var model: PanelModel
    @Environment(\.dismiss) private var dismiss
    private var data: Dashboard {
        model.dashboard
    }

    private let order: [Signal] = [.error, .waiting, .working, .done, .idle]

    private var expiry: String {
        let time = data.sessionTimeout
        return time.truncatingRemainder(dividingBy: 60) == 0
            ? "\(Int(min(1_000_000, time / 60))) min"
            : "\(Int(min(60_000_000, time))) sec"
    }

    private var countdown: String {
        if data.autoOff.seconds == nil {
            return "Done and Idle use their own patterns. Auto-off is disabled."
        }
        if data.autoOff.seconds == 0 {
            return "Auto-off turns off the lights as soon as the last agent stops."
        }
        return
            "Done and Idle share the \(data.autoOff.light.title) light for \(data.autoOff.label) in total. The change to Idle keeps the timer running."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Status priority").font(.title2.bold())
                Spacer()
                Button {
                    model.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Refresh status")
            }
            Text(
                "The first eligible status wins. Working includes tool calls, long tasks and other work, in that order. The latest update breaks a tie."
            )
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(Array(order.enumerated()), id: \.element) { index, signal in
                    let selected = data.reported && data.card != nil && data.live == signal
                    let count = data.visibleCounts[signal] ?? 0
                    HStack(spacing: 10) {
                        Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary).frame(width: 12)
                        Image(systemName: signal.symbol).frame(width: 20)
                        Text(signal.title).fontWeight(selected ? .semibold : .regular)
                        Spacer()
                        if selected {
                            Label("Selected", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Color.accentColor).font(.callout)
                        }
                        Text("\(count)").monospacedDigit().frame(minWidth: 22, alignment: .trailing)
                            .accessibilityLabel("\(count) eligible sessions")
                    }
                    .padding(.horizontal, 14).frame(height: 35)
                    if index < order.count - 1 {
                        Divider().padding(.leading, 42)
                    }
                }
            }.panelBackground()
            if let deadline = data.alertExpiry {
                Label {
                    Text(
                        "If this Codex thread sends no more updates, its alert expires around \(deadline.formatted(date: .omitted, time: .shortened))."
                    )
                    .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "clock").foregroundStyle(Color.accentColor)
                }
            }
            Text(
                "Local agent sessions expire after \(expiry) without updates. Discarding a thread can leave its last alert active. When it clears, the next eligible session takes over."
            )
            .fixedSize(horizontal: false, vertical: true)
            Text(
                "Done can show for 20 minutes after completion if no agent is active. If no status qualifies, SidePulse shows Idle."
            )
            .fixedSize(horizontal: false, vertical: true)
            Text(countdown).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if data.manual != nil || data.mode != .agent || data.quietNow {
                    Text("A display override or dark hours can change the light.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 484)
    }
}
