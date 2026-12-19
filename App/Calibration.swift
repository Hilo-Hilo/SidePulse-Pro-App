import SwiftUI

struct Calibration: View {
    private enum Mode: String, CaseIterable {
        case observe = "Record what I see"
        case output = "Adjust LED output"
        case strip = "Compare 8 lights"
    }

    @ObservedObject var model: PanelModel
    @Environment(\.dismiss) private var dismiss
    @State private var reference: Int
    @State private var position: WheelPosition
    @State private var text: String
    @State private var mode: Mode = .observe
    @State private var testAfterMove = true
    @State private var testing = false
    @State private var drafts: [Int: Int] = [:]
    @State private var replacingManual = false
    private var data: Dashboard {
        model.dashboard
    }

    private var ready: Bool {
        data.connected && [.agent, .battery].contains(data.mode) && !data.quietNow
    }

    private var valid: Bool {
        Pattern.parseHex(text) != nil
    }

    private var saved: Int {
        data.matches[reference] ?? reference
    }

    private var observation: Int? {
        data.observations[reference]
    }

    private var estimate: Int {
        ColorCorrection.estimate(target: reference, observed: position.rgb)
    }

    private var savedKind: String {
        if saved == reference {
            return "Original"
        }
        if let observation,
            ColorCorrection.estimate(target: reference, observed: observation) == saved
        {
            return "Estimate"
        }
        return "Manual"
    }

    private var canSave: Bool {
        guard data.connected, valid else { return false }
        if mode == .observe {
            // A manual change can replace a previous estimate without erasing the observation.
            return observation != position.rgb || estimate != saved
        }
        return saved != position.rgb
    }

    init(model: PanelModel, reference: Int) {
        self.model = model
        _reference = State(initialValue: reference)
        let seen = model.dashboard.observations[reference] ?? reference
        _position = State(initialValue: WheelPosition(rgb: seen))
        _text = State(initialValue: Pattern(seen, .solid).hex)
    }

    private var references: [Int] {
        var list = CalibrationPalette.standards
        let all = Signal.allCases.compactMap { data.recipes[$0]?.pattern.rgb }
        for candidate in all + data.matches.keys.sorted() + data.observations.keys.sorted() + [reference] {
            if !list.contains(candidate) {
                list.append(candidate)
            }
        }
        return list
    }

    private func code(_ rgb: Int) -> String {
        Pattern(rgb, .solid).hex
    }

    private func sample(_ action: Action) {
        guard ready else { return }
        testing = true
        model.set(action)
    }

    private func select(_ rgb: Int) {
        position = WheelPosition(rgb: rgb)
        text = code(rgb)
    }

    private func finishedChange(_ choice: WheelPosition) {
        position = choice
        text = code(choice.rgb)
        if mode == .output, testAfterMove {
            sample(.testColor(choice.rgb))
        }
    }

    private func switchTo(_ next: Mode, reference newReference: Int) {
        let key = reference + (mode == .observe ? 0 : 0x1000000)
        if valid {
            drafts[key] = position.rgb
        }
        if testing && data.manual?.preview == true {
            model.set(.endTest)
        }
        testing = false
        mode = next
        reference =
            next == .strip
                && ![ComparisonStrip.white, ComparisonStrip.original]
                    .contains(newReference)
            ? ComparisonStrip.original : newReference
        let nextKey = reference + (next == .observe ? 0 : 0x1000000)
        select(drafts[nextKey] ?? (next == .observe ? observation ?? reference : saved))
    }

    private func save() {
        let action: Action =
            mode == .observe
            ? .recordAppearance(reference, position.rgb)
            : .calibrate(
                reference,
                position.rgb
            )
        model.set(action) { dismiss() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Color calibration").font(.title2.bold())
                Spacer()
                if mode == .output {
                    Button("Use original") { select(reference) }.buttonStyle(.link)
                        .help("Save this output to remove the correction for this target.")
                }
            }
            Picker("Method", selection: Binding(get: { mode }, set: { switchTo($0, reference: reference) })) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
            if mode == .strip {
                strip
            } else {
                HStack(spacing: 8) {
                    Circle().fill(Color(rgb: reference)).frame(width: 16, height: 16)
                        .overlay(Circle().stroke(.primary.opacity(0.12)))
                    Picker(
                        "Target",
                        selection: Binding(get: { reference }, set: { switchTo(mode, reference: $0) })
                    ) {
                        ForEach(references, id: \.self) { value in
                            Text(referenceName(value) + " " + code(value)).tag(value)
                        }
                    }.fixedSize()
                    Spacer()
                    Text("LED " + code(saved) + " · " + savedKind).font(.callout).foregroundStyle(.secondary)
                        .help("Saved LED command for this target, before brightness scaling.")
                }
                Text(
                    mode == .observe
                        ? "Show the original color. Use the wheel to match what the card looks like. Moving the wheel keeps the light fixed."
                        : "Change the signal sent to the LEDs until the card matches the target. If cyan looks too green, move toward blue."
                )
                .fixedSize(horizontal: false, vertical: true).font(.callout)
                wheel
            }
            Divider()
            HStack(alignment: .firstTextBaseline) {
                Text(
                    ready
                        ? "Tests use \(data.level)% brightness and replace any manual status."
                        : "Select Agents or Battery outside dark hours to test."
                )
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if testing, data.manual?.preview == true {
                    Button("End test") {
                        model.set(.endTest)
                        testing = false
                    }.buttonStyle(.link)
                }
            }
            HStack {
                Text("Battery colors stay automatic.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") {
                    if testing {
                        model.set(.endTest)
                    }
                    dismiss()
                }.keyboardShortcut(.cancelAction)
                Button(mode == .observe ? "Save estimate" : "Save LED output") {
                    if mode == .observe, savedKind == "Manual" {
                        replacingManual = true
                    } else {
                        save()
                    }
                }.keyboardShortcut(.defaultAction).disabled(!canSave)
            }
        }.padding(24).frame(width: 552)
            .alert("Replace your manual match?", isPresented: $replacingManual) {
                Button("Cancel", role: .cancel) {}
                Button("Use estimate") { save() }
            } message: {
                Text(
                    "This saves your observation and changes the LED output from \(code(saved)) to \(code(estimate))."
                )
            }
    }

    private var wheel: some View {
        HStack(spacing: 24) {
            HueWheel(position: position, commit: finishedChange)
                .frame(width: 212, height: 212).padding(10)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    chip("Target", reference)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    chip(mode == .observe ? "What I see" : "LED output", position.rgb)
                }
                HStack {
                    Text(mode == .observe ? "Observed" : "Output").font(.callout)
                    TextField("#RRGGBB", text: $text).font(.system(.body, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel(mode == .observe ? "Observed hex color" : "Output hex color")
                        .onChange(of: text) { _, value in
                            if let rgb = Pattern.parseHex(value),
                                position.rgb != rgb
                            {
                                position = WheelPosition(rgb: rgb)
                            }
                        }
                }
                HStack {
                    Text("Intensity").font(.callout)
                    Slider(value: $position.value, in: 0...1) {
                        Text("Intensity")
                    } onEditingChanged: {
                        if !$0 {
                            finishedChange(position)
                        }
                    }.labelsHidden()
                    Text("\(Int((position.value * 100).rounded()))%").monospacedDigit().font(.caption).frame(
                        width: 34,
                        alignment: .trailing
                    )
                }
                if mode == .observe {
                    Button("Show original for 45s") { sample(.referenceTest(reference)) }
                        .disabled(!ready)
                    Button("Test estimate  " + code(estimate)) { sample(.testColor(estimate)) }
                        .disabled(!valid || !ready).help("Show the estimated correction for 10 seconds.")
                } else {
                    Toggle("Test when I release", isOn: $testAfterMove).disabled(!ready)
                    Button {
                        sample(.testColor(position.rgb))
                    } label: {
                        Label("Test output for 10s", systemImage: "play.fill")
                    }.disabled(!valid || !ready)
                }
            }
        }
    }

    private func chip(_ title: String, _ rgb: Int) -> some View {
        VStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 9).fill(Color(rgb: rgb)).frame(height: 48)
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(.primary.opacity(0.12)))
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var strip: some View {
        Text(
            "Count from the white end of the card. Choose the light that looks closest to the target. Save one target at a time."
        )
        .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 12) {
            ForEach([ComparisonStrip.white, ComparisonStrip.original], id: \.self) { target in
                HStack {
                    RoundedRectangle(cornerRadius: 6).fill(Color(rgb: target)).frame(width: 48, height: 32)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.primary.opacity(0.12)))
                    Text(referenceName(target) + " " + code(target)).fontWeight(.medium)
                }.frame(maxWidth: .infinity)
            }
        }
        HStack(spacing: 0) {
            ForEach(Array(ComparisonStrip.row.enumerated()), id: \.offset) { index, rgb in
                let selected = position.rgb == rgb && ComparisonStrip.target(at: index) == reference
                Button {
                    reference = ComparisonStrip.target(at: index)
                    select(rgb)
                } label: {
                    VStack(spacing: 9) {
                        RoundedRectangle(cornerRadius: 6).fill(Color(rgb: rgb))
                            .frame(width: 33, height: 40).padding(5)
                            .overlay(
                                RoundedRectangle(cornerRadius: 9).stroke(
                                    selected ? Color.white : .clear,
                                    lineWidth: 2
                                ))
                        Text("\(index + 1)").monospacedDigit().fontWeight(selected ? .bold : .regular)
                    }.frame(maxWidth: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Light \(index + 1)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                if index == 3 {
                    Divider().frame(height: 63).overlay(.white.opacity(0.3))
                }
            }
        }.padding(14).background(Color(rgb: 0x0C1623), in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(.white)
        HStack {
            Button("Show 8 lights for 30s") { sample(.testColor(nil)) }.disabled(!ready)
            Spacer()
            Button("Test selected light for 10s") { sample(.testColor(position.rgb)) }.disabled(!ready)
        }
        Text("\(referenceName(reference))  \(code(reference))   →   LED \(code(position.rgb))")
            .font(.system(.body, design: .monospaced))
    }

    private func referenceName(_ value: Int) -> String {
        let name = CalibrationPalette.name(value)
        return name.hasPrefix("#") ? "Custom" : name
    }
}

struct HueWheel: View {
    let position: WheelPosition
    let commit: (WheelPosition) -> Void
    @GestureState private var moving: WheelPosition?
    private static let gradient = Gradient(colors: [
        .init(rgb: 0xFF0000),
        .init(rgb: 0xFFFF00),
        .init(rgb: 0x00FF00),
        .init(rgb: 0x00FFFF),
        .init(rgb: 0x0000FF),
        .init(rgb: 0xFF00FF),
        .init(rgb: 0xFF0000),
    ])
    private func choice(_ point: CGPoint, _ radius: Double) -> WheelPosition {
        var value = position
        value.move(x: point.x / radius - 1, y: point.y / radius - 1)
        return value
    }

    var body: some View {
        GeometryReader { proxy in
            let radius = min(proxy.size.width, proxy.size.height) / 2
            let marker = moving ?? position
            ZStack {
                Circle().fill(AngularGradient(gradient: Self.gradient, center: .center))
                Circle().fill(
                    RadialGradient(
                        colors: [.white, .white.opacity(0)],
                        center: .center,
                        startRadius: 0,
                        endRadius: radius
                    ))
                Circle().fill(Color.black.opacity(1 - position.value))
                Circle().strokeBorder(Color.black.opacity(0.13), lineWidth: 1)
                Circle().fill(Color(rgb: marker.rgb)).frame(width: 21, height: 21)
                    .overlay(Circle().stroke(.white, lineWidth: 3))
                    .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
                    .offset(x: radius * marker.x, y: radius * marker.y)
            }
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0).updating($moving) { move, drag, _ in
                    drag = choice(move.location, radius)
                }.onEnded { move in commit(choice(move.location, radius)) }
            )
            .accessibilityElement().accessibilityLabel("Hue and saturation")
            .accessibilityValue(Pattern(position.rgb, .solid).hex)
            .accessibilityAdjustableAction { direction in
                var value = position
                value.hue += direction == .increment ? 1.0 / 60 : -1.0 / 60
                commit(value)
            }
        }
    }
}
