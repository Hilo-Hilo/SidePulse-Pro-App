import SwiftUI

struct AutoOffEditor: View {
    private enum Timing { case immediate, delay, never }
    @ObservedObject var model: PanelModel
    @Environment(\.dismiss) private var dismiss
    @State private var timing: Timing
    @State private var minutes: String
    @State private var seconds: String
    @State private var light: Signal
    @State private var testing = false

    init(model: PanelModel, initial: AutoOff) {
        self.model = model
        let start = (initial.seconds ?? 0) > 0 ? initial.seconds! : AutoOff.defaultSeconds
        _timing = State(
            initialValue: initial.seconds == nil ? .never : initial.seconds == 0 ? .immediate : .delay)
        _minutes = State(initialValue: String(start / 60))
        _seconds = State(initialValue: String(start % 60))
        _light = State(initialValue: initial.light)
    }

    private var delay: Int? {
        guard let min = Int(minutes), let sec = Int(seconds), (0...240).contains(min), (0...59).contains(sec),
            (1...AutoOff.limit).contains(min * 60 + sec)
        else { return nil }
        return min * 60 + sec
    }

    private var chosen: AutoOff {
        AutoOff(seconds: timing == .never ? nil : timing == .immediate ? 0 : delay, light: light)
    }

    private var invalid: Bool {
        timing == .delay && delay == nil
    }

    private var data: Dashboard {
        model.dashboard
    }

    private var ready: Bool {
        data.connected && !data.quietNow && [.battery, .agent].contains(data.mode)
            && data.recipes[light]?.isExternal == false && data.recipes[light]?.pattern.effect != .off
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Auto-off", systemImage: "timer").font(.title2.bold())
                Spacer()
                Text("Agents mode").font(.callout).foregroundStyle(.secondary)
            }
            Text(
                "Turn off all eight lights after the last agent finishes or becomes idle. New activity turns the lights back on."
            )
            .fixedSize(horizontal: false, vertical: true)
            Picker("Turn off", selection: $timing) {
                Text("Immediately").tag(Timing.immediate)
                Text("After a delay").tag(Timing.delay)
                Text("Never").tag(Timing.never)
            }.labelsHidden().pickerStyle(.segmented)
            if timing == .delay {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        number("Minutes", text: $minutes, limit: 240)
                        Spacer()
                        number("Seconds", text: $seconds, limit: 59)
                    }
                    HStack(spacing: 6) {
                        ForEach([30, 300, 900, 1800, 3600], id: \.self) { value in
                            Button(AutoOff(seconds: value).label) {
                                minutes = String(value / 60)
                                seconds = String(value % 60)
                            }.controlSize(.small).tint(value == delay ? Color.accentColor : nil)
                            if value < 3600 {
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    Divider()
                    HStack {
                        Text("Light during countdown")
                        Spacer()
                        Picker("Light during countdown", selection: $light) {
                            Text("Done").tag(Signal.done)
                            Text("Idle").tag(Signal.idle)
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 140)
                    }
                }.padding(16).panelBackground()
                if invalid {
                    Text("Set a delay from 1 second to 240 minutes. Use 0–59 in the seconds field.")
                        .foregroundStyle(.red).font(.callout)
                } else if data.recipes[light]?.pattern.effect == .off {
                    Text("The \(light.title) pattern is off. Select a lit pattern to see the countdown.")
                        .foregroundStyle(.orange).font(.callout)
                } else {
                    Text(
                        "Done and Idle share one countdown. Changing from Done to Idle keeps the same light and time remaining."
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if timing == .never {
                Text("Done and Idle use their own patterns. The Idle pattern repeats until the next activity.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Battery, manual status and dark hours keep their own settings.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if timing == .delay {
                    if testing, data.manual?.preview == true {
                        Button("End test") {
                            model.set(.endTest)
                            testing = false
                        }
                    } else {
                        Button("Test for 5s") {
                            testing = true
                            model.set(.previewAutoOff(light))
                        }.disabled(!ready)
                            .help(
                                "Show this light for five seconds, go dark for three, then restore the display. This ends any manual status."
                            )
                    }
                }
                Spacer()
                Button("Cancel") { finish(save: false) }.keyboardShortcut(.cancelAction)
                Button("Save") { finish(save: true) }.keyboardShortcut(.defaultAction)
                    .disabled(invalid || !data.connected)
            }
        }.padding(24).frame(width: 446)
    }

    private func number(_ title: String, text: Binding<String>, limit: Int) -> some View {
        HStack(spacing: 5) {
            TextField(title, text: text).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                .monospacedDigit().frame(width: 53).accessibilityLabel(title)
            Stepper(
                title,
                value: Binding(get: { Int(text.wrappedValue) ?? 0 }, set: { text.wrappedValue = String($0) }),
                in: 0...limit
            )
            .labelsHidden()
            Text(title.lowercased()).font(.callout)
        }
    }

    private func finish(save: Bool) {
        if testing {
            model.set(.endTest)
        }
        if save {
            model.set(.saveAutoOff(chosen)) { dismiss() }
        } else {
            dismiss()
        }
    }
}
