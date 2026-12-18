import SwiftUI
import WidgetKit

struct ControlsGuide: View {
    @Environment(\.dismiss) var dismiss
    @State private var count: Int?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Control Center").font(.title2.bold())
                Spacer()
                if let count {
                    Text("\(count) added").foregroundStyle(.secondary)
                }
            }
            Text(
                "Open Control Center in the menu bar. Click Edit Controls, then search for SidePulse Tuner. Drag in the buttons you want."
            )
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 13) {
                row("slider.horizontal.3", "Open SidePulse Tuner", "Open this window.")
                row("circle.dotted", "Set Agent Status", "Press to show Working for 5 minutes by default.")
                row("sun.max", "Set Brightness", "Choose a level from 1% to 100%.")
                row("waveform.path.ecg", "Follow Agents", "Cancel a manual status and follow live activity.")
                row("lightbulb.slash", "Lights Off", "Keep the lights off until you switch modes.")
                row("timer", "Set Auto-Off", "Set the delay after an agent finishes.")
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).panelBackground()
            Text(
                "Control-click a button to change its settings. Add another copy for a different status or brightness."
            )
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 430)
            .task { count = try? await ControlCenter.shared.currentControls().count }
    }

    func row(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16)).frame(width: 24).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).foregroundStyle(.secondary).font(.callout).fixedSize(
                    horizontal: false, vertical: true)
            }
        }
    }
}

struct HoursEditor: View {
    @ObservedObject var model: PanelModel
    @State var hours: QuietHours
    @Environment(\.dismiss) private var dismiss
    init(model: PanelModel, initial: QuietHours) {
        self.model = model
        _hours = State(initialValue: initial)
    }

    func date(_ key: WritableKeyPath<QuietHours, Int>) -> Binding<Date> {
        Binding(
            get: {
                let value = hours[keyPath: key]
                return Calendar.current
                    .date(bySettingHour: value / 60, minute: value % 60, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                hours[keyPath: key] =
                    Calendar.current.component(.hour, from: date) * 60
                    + Calendar.current.component(
                        .minute,
                        from: date
                    )
            })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Toggle("Dark hours", isOn: $hours.enabled).toggleStyle(.switch).font(.title2.bold())
            Text(
                "SidePulse turns off the lights on the selected days. Overnight schedules start on the day you choose."
            )
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    DatePicker("From", selection: date(\.start), displayedComponents: .hourAndMinute)
                    Spacer()
                    DatePicker("To", selection: date(\.end), displayedComponents: .hourAndMinute)
                }
                if hours.start == hours.end {
                    Text("Equal times turn the lights off for 24 hours.").font(.callout)
                }
                HStack {
                    ForEach(0..<7, id: \.self) { day in
                        let shortName = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"][day]
                        Toggle(
                            shortName,
                            isOn: Binding(
                                get: { hours.days.contains(day) },
                                set: { checked in
                                    hours.days.removeAll { $0 == day }
                                    if checked {
                                        hours.days.append(day)
                                        hours.days.sort()
                                    }
                                })
                        ).toggleStyle(.button).controlSize(.small)
                    }
                }
                Divider()
                Text("Allow these alerts").font(.headline)
                Toggle("Needs input", isOn: $hours.allowWaiting)
                Toggle("Error", isOn: $hours.allowError)
            }.disabled(!hours.enabled)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { model.set(.saveSchedule(hours)) { dismiss() } }.keyboardShortcut(
                    .defaultAction
                )
                .disabled(hours.enabled && hours.days.isEmpty)
            }
        }.padding(24).frame(width: 404)
    }
}

struct SaveDialog: View {
    @ObservedObject var model: PanelModel
    @State private var name = ""
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Save light preset").font(.title2.bold())
            Text("Save the colors, patterns and speeds of all five statuses.").foregroundStyle(.secondary)
                .fixedSize(
                    horizontal: false,
                    vertical: true
                )
            TextField("Preset name", text: $name).textFieldStyle(.roundedBorder)
            let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let used =
                model.presets.contains { $0.name.caseInsensitiveCompare(title) == .orderedSame }
                || Palette.allCases.contains { $0.rawValue.caseInsensitiveCompare(title) == .orderedSame }
            HStack {
                if used {
                    Text("Name already in use").foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    model.savePreset(title)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
                    .disabled(title.isEmpty || title.count > 42 || used)
            }
        }.padding(24).frame(width: 360)
    }
}

struct PresetManager: View {
    @ObservedObject var model: PanelModel
    @Environment(\.dismiss) var dismiss
    @State private var removing: SavedPreset?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Saved presets").font(.title2.bold())
            List(model.presets) { preset in
                HStack {
                    Text(preset.name)
                    Spacer()
                    Button {
                        removing = preset
                    } label: {
                        Image(systemName: "trash")
                    }.buttonStyle(.plain)
                        .accessibilityLabel("Delete " + preset.name)
                }
            }.frame(height: 140)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 380)
            .confirmationDialog(
                "Delete this saved preset?",
                isPresented: Binding(
                    get: { removing != nil },
                    set: {
                        if !$0 {
                            removing = nil
                        }
                    }),
                titleVisibility: .visible,
                presenting: removing
            ) { preset in
                Button("Delete " + preset.name, role: .destructive) { model.delete(preset) }
            }
    }
}
