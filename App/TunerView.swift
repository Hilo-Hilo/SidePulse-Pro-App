import AppKit
import SwiftUI

extension Color {
    init(rgb: Int) {
        self.init(
            .sRGB,
            red: Double(rgb >> 16 & 255) / 255,
            green: Double(rgb >> 8 & 255) / 255,
            blue: Double(rgb & 255) / 255,
            opacity: 1
        )
    }

    var rgbValue: Int? {
        guard let color = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let parts = [color.redComponent, color.greenComponent, color.blueComponent]
            .map { Int((min(1, max(0, $0)) * 255).rounded()) }
        return parts[0] << 16 | parts[1] << 8 | parts[2]
    }
}

/// A static light sample so the window never needs an animation loop.
struct LightStrip: View {
    var pattern: Pattern
    var samples: [Double]?
    var power: Double = 1
    var compact = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let level = samples ?? pattern.effect.sample
        let ink = Color(rgb: pattern.rgb)
        HStack(spacing: compact ? 3 : 7) {
            ForEach(0..<8, id: \.self) { i in
                let intensity = level[i] * max(0.05, min(power, 1))
                let back = compact && scheme == .light ? Color.black.opacity(0.1) : Color.white.opacity(0.1)
                let shape = RoundedRectangle(cornerRadius: compact ? 2.2 : 4.5, style: .continuous)
                shape.fill(back)
                    .overlay(shape.fill(ink.opacity(intensity)))
                    .overlay(shape.stroke(.white.opacity(compact ? 0 : 0.16 * intensity), lineWidth: 1))
                    .shadow(color: compact ? .clear : ink.opacity(intensity * 0.75), radius: 7)
                    .shadow(color: compact ? .clear : ink.opacity(intensity * 0.42), radius: 14)
                    .frame(width: compact ? 6 : 16, height: compact ? 15 : 32)
            }
        }.accessibilityHidden(true)
    }
}

struct TunerView: View {
    @ObservedObject var model = PanelModel.shared
    @State private var editing: Signal?
    @AppStorage("hasSeenCalibrationSetup") private var hasSeenSetup = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    private var editor: some View {
        HStack(spacing: 0) {
            DevicePane(model: model).frame(width: 277)
            Group {
                if let signal = editing {
                    PatternEditor(
                        model: model,
                        signal: signal,
                        initial: model.dashboard.recipes[signal] ?? Recipe(signal.original)
                    ) {
                        editing = nil
                    }.id(signal)
                } else {
                    SignalList(model: model, editing: $editing)
                }
            }
            .frame(width: 467)
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    var body: some View {
        Group {
            if hasSeenSetup {
                editor
            } else {
                CalibrationSetup(model: model) { hasSeenSetup = true }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(width: 744, height: 506)
        .background(VisibilityReader())
        .onAppear {
            WindowCoordinator.openWindow = openWindow
            WindowCoordinator.openSettings = openSettings
        }
        .task {
            // A launch by an intent can precede both activation and the first window notification.
            if !model.dashboard.reported {
                model.refresh()
            }
        }
        .sheet(item: $model.sheet) { item in
            switch item {
            case .controls: ControlsGuide()
            case .calibration: Calibration(model: model, reference: model.reference)
            case .schedule: HoursEditor(model: model, initial: model.dashboard.quiet)
            case .autoOff: AutoOffEditor(model: model, initial: model.dashboard.autoOff)
            case .save: SaveDialog(model: model)
            case .manage: PresetManager(model: model)
            }
        }
        .alert(
            "SidePulse Tuner",
            isPresented: Binding(
                get: { model.message != nil },
                set: {
                    if !$0 {
                        model.message = nil
                    }
                })
        ) {
            Button("OK", role: .cancel) { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) {
            _ in
            model.scheduleRefresh(delay: 1.3)
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) {
            _ in
            model.scheduleRefresh(delay: 1.3)
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            model.scheduleRefresh(delay: 1.4)
        }
    }
}

struct DevicePane: View {
    @ObservedObject var model: PanelModel
    @State private var slider: Double?
    private var data: Dashboard {
        model.dashboard
    }

    private let accent = Color(rgb: 0x77E5D4)
    var level: Double {
        slider ?? Double(data.level)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Circle().fill(data.connected ? Color(rgb: 0x67E5A4) : .orange).frame(width: 7, height: 7)
                Text(data.card?.model ?? "SidePulse Pro").font(.system(size: 13, weight: .semibold))
                Spacer()
                SettingsLink {
                    Image(systemName: "gearshape").font(.system(size: 13, weight: .medium))
                        .frame(width: 22, height: 22)
                }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.78))
                    .accessibilityLabel("Settings").help("Settings (⌘,)")
                Button {
                    model.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .medium)).frame(
                        width: 22,
                        height: 22
                    )
                }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.68))
                    .accessibilityLabel("Refresh device").help("Refresh device (⌘R)")
            }
            .padding(.top, 43)
            HStack {
                Spacer()
                LightStrip(pattern: data.current, samples: data.samples, power: level / 100)
                Spacer()
            }
            .frame(height: 73)
            .background(
                RoundedRectangle(cornerRadius: 15).fill(
                    LinearGradient(
                        colors: [Color(rgb: 0x070D14), Color(rgb: 0x0C141E)],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
            )
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(0.11), lineWidth: 1))
            .padding(.top, 17)
            .help("Static sample of the selected light pattern")
            Text(data.title).font(.system(size: 26, weight: .semibold, design: .rounded)).padding(.top, 17)
                .lineLimit(1).minimumScaleFactor(0.8)
            HStack(spacing: 4) {
                if let manual = data.manual {
                    Text(manual.preview ? "Test ends" : "Manual until")
                    Text(manual.deadline, format: .dateTime.hour().minute().second())
                } else if data.timed {
                    if data.inactiveDark {
                        Text("Auto-off · Waiting for activity")
                    } else if let time = data.autoOffAt {
                        Text("Off at")
                        Text(time, format: .dateTime.hour().minute().second())
                    } else {
                        Text("Auto-off after " + data.autoOff.label)
                    }
                } else if data.mode == .agent, !data.quietNow {
                    Text(statusLine)
                } else {
                    Text("Agent status · \(data.live.title)")
                }
            }
            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.68))
            .padding(.top, 3).lineLimit(1).minimumScaleFactor(0.87)
            if let problem = data.problem {
                Text(problem).font(.callout).foregroundStyle(.orange).fixedSize(
                    horizontal: false, vertical: true
                )
                .padding(
                    .top,
                    14
                )
                Spacer()
                Button("Refresh") { model.refresh() }.buttonStyle(.borderedProminent).tint(.blue)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Display").font(.system(size: 12, weight: .medium)).foregroundStyle(
                        .white.opacity(0.77))
                    HStack(spacing: 3) {
                        ForEach([BaseMode.agent, .battery, .off]) { item in
                            let selected = data.manual == nil && item == data.mode
                            Button {
                                model.set(.base(item))
                            } label: {
                                Text(item.name).font(.system(size: 12, weight: selected ? .semibold : .medium))
                                    .frame(maxWidth: .infinity, minHeight: 28)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(selected ? Color.white.opacity(0.16) : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).foregroundStyle(selected ? .white : .white.opacity(0.68))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .help(
                                item == .agent
                                    ? "Follow agent status. This also ends a manual light."
                                    : item
                                        .name)
                        }
                    }
                    .padding(3).background(RoundedRectangle(cornerRadius: 11).fill(.black.opacity(0.24)))
                    .padding(
                        .top,
                        7
                    )
                    HStack {
                        Text("Brightness")
                        Spacer()
                        Text("\(Int(level.rounded()))%").monospacedDigit()
                    }.font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.8)).padding(
                        .top,
                        19
                    )
                    HStack(spacing: 9) {
                        Image(systemName: "sun.min").font(.system(size: 13))
                        Slider(value: Binding(get: { level }, set: { slider = $0 }), in: 1...100) {
                            Text("Brightness")
                        } onEditingChanged: { editing in
                            if !editing, let value = slider {
                                slider = nil
                                model.set(.brightness(Int(value.rounded())))
                            }
                        }.labelsHidden().tint(accent)
                        Image(systemName: "sun.max.fill").font(.system(size: 14))
                    }.foregroundStyle(.white.opacity(0.72)).padding(.top, 5)
                    HStack {
                        Text(data.levelCode).font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.7))
                            .help("Pattern color before brightness scaling")
                        Spacer()
                        Button {
                            model.calibrate()
                        } label: {
                            Label("Calibrate…", systemImage: "dial.medium")
                        }
                        .buttonStyle(.plain).foregroundStyle(accent)
                        .font(.system(size: 12, weight: .medium))
                    }.padding(.top, 12)
                    Spacer()
                    Divider().overlay(.white.opacity(0.08))
                    HStack {
                        Text("Manual status").font(.system(size: 12, weight: .medium))
                        Spacer()
                        Picker("Duration", selection: $model.duration) {
                            ForEach(HoldTime.allCases, id: \.self) { Text($0.name).tag($0) }
                        }.labelsHidden().pickerStyle(.menu).menuStyle(.borderlessButton)
                            .fixedSize().controlSize(.small)
                    }.foregroundStyle(.white.opacity(0.8)).padding(.top, 16)
                    if data.manual != nil {
                        Button {
                            model.set(.base(data.manual?.preview == true ? data.mode : .agent))
                        } label: {
                            Label(
                                data.manual?.preview == true ? "End test" : "Follow agents",
                                systemImage: "arrow.uturn.backward"
                            )
                            .frame(maxWidth: .infinity, minHeight: 35).background(
                                accent,
                                in: RoundedRectangle(cornerRadius: 11)
                            )
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(Color(rgb: 0x093C3A)).font(
                            .system(
                                size: 13,
                                weight: .semibold
                            )
                        ).padding(.top, 8)
                    } else {
                        Menu {
                            ForEach(Signal.allCases) { signal in
                                Button {
                                    model.show(signal)
                                } label: {
                                    Label(
                                        signal.title,
                                        systemImage: signal.symbol
                                    )
                                }
                            }
                        } label: {
                            HStack {
                                Image(systemName: "lightbulb")
                                Text("Set status")
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down").font(.caption)
                            }
                            .padding(.horizontal, 13).frame(height: 35)
                            .contentShape(Rectangle())
                        }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(
                            maxWidth: .infinity,
                            minHeight: 35
                        )
                        .background(.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 11))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11).stroke(.white.opacity(0.09), lineWidth: 1)
                                .allowsHitTesting(false)
                        )
                        .padding(.top, 8).disabled(data.quietNow)
                    }
                    Text(
                        data
                            .quietNow
                            ? "Manual lights pause during dark hours."
                            : "Agent tracking continues in the background."
                    )
                    .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55)).padding(.top, 8)
                    .lineLimit(1).minimumScaleFactor(0.8)
                }.padding(.top, 23).disabled(!data.connected)
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 23)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            LinearGradient(
                colors: [Color(rgb: 0x1C2C3E), Color(rgb: 0x101C2A)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var statusLine: String {
        if !data.reported {
            return "Reading SidePulse…"
        }
        if !data.connected {
            return "Check connection"
        }
        if data.agentCount > 1 {
            return "\(data.agentCount) sessions · Automatic"
        }
        let name = [
            "codex": "Codex",
            "claude": "Claude Code",
            "cursor": "Cursor",
            "opencode": "OpenCode",
        ][data.provider?.lowercased() ?? ""]
        return name.map { "\($0) · Automatic" } ?? "Following agents"
    }
}

struct SignalList: View {
    @ObservedObject var model: PanelModel
    @Binding var editing: Signal?
    @State private var hovering: Signal?
    @State private var pendingPreset: Palette?
    @State private var pendingUser: SavedPreset?
    var data: Dashboard {
        model.dashboard
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Agent lights").font(.system(size: 23, weight: .semibold))
                Spacer()
                Menu {
                    ForEach(Palette.allCases) { palette in
                        Button(palette.rawValue) { pendingPreset = palette }
                    }
                    if !model.presets.isEmpty {
                        Divider()
                        ForEach(model.presets) { preset in Button(preset.name) { pendingUser = preset } }
                    }
                    Divider()
                    Button("Save as Preset…") { model.sheet = .save }
                        .disabled(data.recipes.values.contains(where: \.isExternal))
                    if !model.presets.isEmpty {
                        Button("Manage Presets…") { model.sheet = .manage }
                    }
                } label: {
                    Label("Presets", systemImage: "swatchpalette")
                }.fixedSize().disabled(!data.connected)
            }.padding(.top, 37)
            Text("Choose a status to change its color and pattern.").font(.system(size: 13))
                .foregroundStyle(.secondary).padding(.top, 6)
            VStack(spacing: 0) {
                ForEach(Signal.allCases) { signal in
                    let recipe = data.recipes[signal] ?? Recipe(signal.original)
                    Button {
                        editing = signal
                    } label: {
                        HStack(spacing: 11) {
                            Image(systemName: signal.symbol).font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.secondary).frame(width: 21)
                            Text(signal.title).font(.system(size: 13, weight: .medium))
                            Spacer()
                            if !recipe.isExternal {
                                LightStrip(pattern: recipe.pattern, compact: true)
                            }
                            Text(recipe.isExternal ? "Custom" : recipe.pattern.effect.title)
                                .font(.system(size: 12)).foregroundStyle(.secondary).frame(
                                    width: 55,
                                    alignment: .trailing
                                )
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 15).frame(height: 49)
                        .background(hovering == signal ? Color.primary.opacity(0.04) : .clear)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).onHover { over in hovering = over ? signal : nil }
                        .accessibilityLabel("Edit " + signal.title)
                    if signal != Signal.allCases.last {
                        Divider().padding(.leading, 47)
                    }
                }
            }.panelBackground().padding(.top, 14).disabled(!data.connected)
            Spacer()
            VStack(spacing: 0) {
                settingRow("Auto-off", icon: "timer", value: data.autoOff.label, sheet: .autoOff)
                Divider().padding(.leading, 47)
                settingRow("Dark hours", icon: "moon.fill", value: hoursLabel, sheet: .schedule)
            }.panelBackground().disabled(!data.connected)
            HStack {
                Button {
                    model.sheet = .controls
                } label: {
                    Label("Control Center", systemImage: "switch.2")
                }.buttonStyle(.link).font(.system(size: 12))
                Spacer()
                if let card = data.card {
                    Text("Firmware \(card.version)").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }.padding(.top, 14).padding(.bottom, 20)
        }
        .padding(.horizontal, 27)
        .alert(
            "Replace all five light patterns?",
            isPresented: Binding(
                get: { pendingPreset != nil || pendingUser != nil },
                set: {
                    if !$0 {
                        pendingPreset = nil
                        pendingUser = nil
                    }
                }
            ),
            presenting: presetChoice
        ) { choice in
            Button("Cancel", role: .cancel) {
                pendingUser = nil
                pendingPreset = nil
            }
            Button("Apply") {
                model.set(choice.action)
                pendingPreset = nil
                pendingUser = nil
            }
        } message: { choice in
            Text("\(choice.name) keeps your brightness, calibration, auto-off and dark hours.")
        }
    }

    private var presetChoice: (name: String, action: Action)? {
        if let preset = pendingPreset {
            return (preset.rawValue, .preset(preset))
        }
        if let preset = pendingUser {
            return (preset.name, .restore(preset.patterns))
        }
        return nil
    }

    private func settingRow(_ title: String, icon: String, value: String, sheet: TunerSheet) -> some View {
        Button {
            model.sheet = sheet
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14)).frame(width: 23).foregroundStyle(.secondary)
                Text(title).font(.system(size: 13, weight: .medium))
                Spacer()
                Text(value).font(.system(size: 12)).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }.padding(.horizontal, 15).frame(height: 41).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(value)
    }

    var hoursLabel: String {
        if !data.quiet.enabled {
            return "Off"
        }
        func clock(_ n: Int) -> String {
            Calendar.current.date(bySettingHour: n / 60, minute: n % 60, second: 0, of: Date())?.formatted(
                date: .omitted,
                time: .shortened
            ) ?? ""
        }
        return clock(data.quiet.start) + " – " + clock(data.quiet.end)
    }
}

extension View {
    func panelBackground() -> some View {
        background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
            .clipShape(RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.primary.opacity(0.09), lineWidth: 1))
    }
}
