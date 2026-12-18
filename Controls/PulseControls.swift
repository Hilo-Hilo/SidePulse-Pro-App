import AppIntents
import SwiftUI
import WidgetKit

/// Use the containing app ID so a developer can sign both targets under a personal prefix.
private let controlNamespace =
    Bundle.main.bundleIdentifier
    .map { $0.hasSuffix(".Controls") ? String($0.dropLast(".Controls".count)) : $0 }
    ?? "io.github.hilo-hilo.SidePulseTuner"

@main
struct PulseControls: WidgetBundle {
    var body: some Widget {
        OpenPanel()
        SelectDisplay()
        AdjustBrightness()
        FollowAgents()
        LightsOff()
        AdjustAutoOff()
    }
}

struct OpenPanel: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "\(controlNamespace).open") {
            ControlWidgetButton(action: OpenTuner()) {
                Label("SidePulse Tuner", systemImage: "slider.horizontal.3")
            }
        }.displayName("Open SidePulse Tuner")
            .description("Tune the lights for each agent status.")
    }
}

struct DisplayConfig: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a display"
    @Parameter(title: "Display", default: .working) var display: DisplayChoice
    @Parameter(title: "Manual duration", default: .five) var duration: HoldTime
}

struct SelectDisplay: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: "\(controlNamespace).display",
            intent: DisplayConfig.self
        ) { config in
            ControlWidgetButton(action: SetDisplay(config.display, duration: config.duration)) {
                Label(config.display.name, systemImage: config.display.symbol)
            } actionLabel: { running in
                if running {
                    Text("Setting display…")
                } else if ![.automatic, .battery, .off].contains(config.display) {
                    Text(config.duration.name)
                }
            }
        }.displayName("Set Agent Status")
            .description("Set the status and duration when you edit the button. Press it to apply that choice.")
    }
}

struct BrightnessConfig: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose brightness"
    @Parameter(title: "Brightness (%)", default: 25, inclusiveRange: (1, 100)) var level: Int
}

struct AdjustBrightness: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: "\(controlNamespace).brightness",
            intent: BrightnessConfig.self
        ) { config in
            ControlWidgetButton(action: SetBrightness(config.level)) {
                Label("\(config.level)% brightness", systemImage: "sun.max")
            } actionLabel: { running in
                if running {
                    Text("Adjusting…")
                }
            }
        }.displayName("Set Brightness")
            .description("Set a fixed light level. Add a second button for a different level.")
    }
}

struct FollowAgents: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "\(controlNamespace).follow") {
            ControlWidgetButton(action: SetDisplay(.automatic)) {
                Label("Follow agents", systemImage: "waveform.path.ecg")
            } actionLabel: { running in
                if running {
                    Text("Resuming…")
                }
            }
        }.displayName("Follow Agents")
            .description("Cancel a manual display and restore agent tracking.")
    }
}

struct LightsOff: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "\(controlNamespace).off") {
            ControlWidgetButton(action: SetDisplay(.off)) {
                Label("Lights off", systemImage: "lightbulb.slash")
            } actionLabel: { running in
                if running {
                    Text("Turning off…")
                }
            }
        }.displayName("Lights Off")
            .description("Turn off the LEDs. Use Follow Agents to restore them.")
    }
}

struct AutoOffConfig: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose auto-off delay"
    @Parameter(title: "Minutes", default: 30, inclusiveRange: (0, 240)) var minutes: Int
}

struct AdjustAutoOff: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: "\(controlNamespace).autooff",
            intent: AutoOffConfig.self
        ) { config in
            ControlWidgetButton(action: SetAutoOff(config.minutes)) {
                Label("Auto-off · \(config.minutes) min", systemImage: "timer")
            } actionLabel: { running in
                if running {
                    Text("Setting timer…")
                }
            }
        }.displayName("Set Auto-Off")
            .description(
                "Choose the delay after the last agent finishes. Zero turns the lights off immediately.")
    }
}
