import SwiftUI

struct PatternEditor: View {
    @ObservedObject var model: PanelModel
    let signal: Signal
    let initial: Recipe
    let back: () -> Void
    @State private var pattern: Pattern
    @State private var text: String
    private let swatches = [0x00E5FF, 0x458BFF, 0x9A64FF, 0xFF548F, 0xFF3A00, 0xFFB11C, 0x30D158, 0xFFFFFF]
    private var valid: Bool {
        Pattern.parseHex(text) != nil || pattern.effect == .off
    }

    init(model: PanelModel, signal: Signal, initial: Recipe, back: @escaping () -> Void) {
        self.model = model
        self.signal = signal
        self.initial = initial
        self.back = back
        _pattern = State(initialValue: initial.pattern)
        _text = State(initialValue: initial.pattern.hex)
    }

    private func choose(_ value: Int) {
        pattern.rgb = value
        text = pattern.hex
        if pattern.effect == .off {
            pattern.effect = .solid
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    back()
                } label: {
                    Image(systemName: "chevron.left").frame(width: 17, height: 18)
                }
                .help("Back without saving").accessibilityLabel("Back without saving")
                Text(signal.title).font(.system(size: 23, weight: .semibold)).padding(.leading, 4)
                Spacer()
                Button("Reset") {
                    pattern = signal.original
                    text = pattern.hex
                }.buttonStyle(.link)
                    .help("Load the SidePulse default")
            }.padding(.top, 37)
            HStack {
                LightStrip(pattern: pattern).environment(\.colorScheme, .dark)
                Spacer()
                Button {
                    model.set(.preview(signal, pattern))
                } label: {
                    Label("Test for 5s", systemImage: "play.fill").font(.system(size: 12, weight: .medium))
                }.controlSize(.large).environment(\.colorScheme, .dark)
                    .disabled(
                        !valid || !model.dashboard.connected || model.dashboard.quietNow
                            || [.off, .external]
                                .contains(model.dashboard.mode)
                    )
                    .help("Replace any manual light for five seconds, then resume the selected display")
            }
            .padding(.horizontal, 21).frame(height: 72)
            .background(Color(rgb: 0x101B29), in: RoundedRectangle(cornerRadius: 13))
            .padding(.top, 21)
            HStack {
                Text("Color").font(.headline)
                Button("Calibrate…") { model.calibrate(pattern.rgb) }.buttonStyle(.link).font(.callout)
                Spacer()
                TextField(
                    "#RRGGBB",
                    text: Binding(
                        get: { text },
                        set: { value in
                            text = value
                            guard let rgb = Pattern.parseHex(value) else { return }
                            pattern.rgb = rgb
                            if pattern.effect == .off { pattern.effect = .solid }
                        }
                    )
                ).textFieldStyle(.roundedBorder).font(
                    .system(
                        .body,
                        design: .monospaced
                    )
                )
                .frame(width: 87).accessibilityLabel("Hex color")
                ColorPicker(
                    "Custom color",
                    selection: Binding(
                        get: { Color(rgb: pattern.rgb) },
                        set: {
                            if let v = $0.rgbValue {
                                choose(v)
                            }
                        }
                    ),
                    supportsOpacity: false
                )
                .labelsHidden().help("Choose any color")
            }.padding(.top, 22)
            HStack(spacing: 0) {
                ForEach(swatches, id: \.self) { value in
                    Button {
                        choose(value)
                    } label: {
                        Circle().fill(Color(rgb: value))
                            .overlay(Circle().stroke(.black.opacity(0.12), lineWidth: 1))
                            .frame(width: 26, height: 26)
                            .padding(3)
                            .overlay(
                                Circle().stroke(
                                    pattern.rgb == value ? Color.primary.opacity(0.82) : .clear,
                                    lineWidth: 1.6
                                )
                            )
                            .contentShape(Circle())
                    }.accessibilityLabel(String(format: "Color #%06X", value)).buttonStyle(.plain)
                    if value != swatches.last {
                        Spacer()
                    }
                }
            }.padding(.top, 12)
            Text("Pattern").font(.headline).padding(.top, 22)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Effect.allCases) { effect in
                    Button {
                        pattern.effect = effect
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: effect.icon).frame(width: 15)
                            Text(effect.title)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .foregroundStyle(effect == pattern.effect ? Color.accentColor : .primary)
                        .background(
                            effect == pattern.effect
                                ? Color.accentColor
                                    .opacity(0.11) : Color(nsColor: .controlBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 9)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9).stroke(
                                effect == pattern.effect ? Color.accentColor : .primary.opacity(0.12),
                                lineWidth: 1
                            )
                        )
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(effect == pattern.effect ? .isSelected : [])
                }
            }.padding(.top, 12)
            HStack {
                Text("Speed").font(.headline)
                Spacer()
                Picker("Speed", selection: $pattern.speed) {
                    ForEach(Speed.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 248)
            }.disabled(!pattern.effect.animated).padding(.top, 20)
            Spacer()
            HStack {
                if !valid {
                    Text("Use a six-digit hex color.").foregroundStyle(.red).font(.caption)
                } else if initial
                    .isExternal
                {
                    Text("Saving replaces this custom pattern.").font(.caption).foregroundStyle(.secondary)
                } else if model.dashboard
                    .quietNow
                {
                    Text("Testing pauses during dark hours.").font(.caption).foregroundStyle(.secondary)
                } else if [.off, .external]
                    .contains(model.dashboard.mode)
                {
                    Text("Select Agents or Battery to test.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { back() }.keyboardShortcut(.cancelAction)
                Button("Save") { model.set(.edit(signal, pattern), completion: back) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(
                        !valid
                            || !model.dashboard
                                .connected
                            || (pattern == initial.pattern && !initial.isExternal))
            }.controlSize(.large).padding(.bottom, 24)
        }.padding(.horizontal, 27)
    }
}

extension Effect {
    var icon: String {
        switch self {
        case .solid: "circle.fill"
        case .breathe: "wind"
        case .pulse: "waveform.path.ecg"
        case .wave: "water.waves"
        case .scan: "arrow.left.and.right"
        case .off: "power"
        }
    }
}
