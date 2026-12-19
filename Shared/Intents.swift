import AppIntents
import Foundation

enum DisplayChoice: String, AppEnum, CaseIterable {
    case automatic, working, waiting, done, idle, error, battery, off

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Display")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .automatic: "Follow agents", .working: "Working", .waiting: "Needs input", .done: "Done",
        .idle: "Idle", .error: "Error", .battery: "Battery level", .off: "Lights off",
    ]
    var name: String {
        switch self {
        case .automatic: "Follow agents"
        case .working: "Working"
        case .waiting: "Needs input"
        case .done: "Done"
        case .idle: "Idle"
        case .error: "Error"
        case .battery: "Battery level"
        case .off: "Lights off"
        }
    }

    var symbol: String {
        switch self {
        case .automatic: "waveform.path.ecg"
        case .working: "circle.dotted"
        case .waiting: "hand.raised"
        case .done: "checkmark.circle"
        case .idle: "moon.zzz"
        case .error: "exclamationmark.triangle"
        case .battery: "battery.75percent"
        case .off: "lightbulb.slash"
        }
    }
}

enum HoldTime: String, AppEnum, CaseIterable {
    case brief, minute, five, fifteen, hour

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Manual duration")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .brief: "10 seconds", .minute: "1 minute", .five: "5 minutes", .fifteen: "15 minutes", .hour: "1 hour",
    ]
    var seconds: Int {
        switch self {
        case .brief: 10
        case .minute: 60
        case .five: 300
        case .fifteen: 900
        case .hour: 3600
        }
    }

    var name: String {
        switch self {
        case .brief: "10 seconds"
        case .minute: "1 minute"
        case .five: "5 minutes"
        case .fifteen: "15 minutes"
        case .hour: "1 hour"
        }
    }
}

enum TunerDestination: String, AppEnum {
    case editor
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "SidePulse Tuner")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.editor: "Agent lights"]
}

struct OpenTuner: OpenIntent {
    static let title: LocalizedStringResource = "Open SidePulse Tuner"
    @available(macOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets {
        .main
    }

    static var supportedModes: IntentModes {
        .foreground(.immediate)
    }

    @Parameter(title: "View", default: .editor) var target: TunerDestination
    init() {
        self.target = .editor
    }

    @MainActor func perform() async throws -> some IntentResult {
        #if TUNER_APP
            WindowCoordinator.show()
        #endif
        return .result()
    }
}

struct SetDisplay: AppIntent {
    static let title: LocalizedStringResource = "Set SidePulse Display"
    static let description =
        IntentDescription("Show an agent status temporarily or switch to automatic, battery, or off.")
    @available(macOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets {
        .main
    }

    static var supportedModes: IntentModes {
        .background
    }

    @Parameter(title: "Display", default: .automatic) var display: DisplayChoice
    @Parameter(title: "Manual duration", default: .five) var duration: HoldTime
    init() {}
    init(_ display: DisplayChoice, duration: HoldTime = .five) {
        self.display = display
        self.duration = duration
    }

    func perform() async throws -> some IntentResult {
        #if TUNER_APP
            try await TunerActions.display(display, duration: duration)
        #else
            try rejectExtensionCall()
        #endif
        return .result()
    }
}

struct SetBrightness: AppIntent {
    static let title: LocalizedStringResource = "Set SidePulse Brightness"
    @available(macOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets {
        .main
    }

    static var supportedModes: IntentModes {
        .background
    }

    @Parameter(title: "Brightness (%)", default: 25, inclusiveRange: (1, 100)) var level: Int
    init() {}
    init(_ value: Int) {
        self.level = value
    }

    func perform() async throws -> some IntentResult {
        #if TUNER_APP
            try await TunerActions.brightness(level)
        #else
            try rejectExtensionCall()
        #endif
        return .result()
    }
}

enum TunerIntentError: LocalizedError {
    case unavailable
    var errorDescription: String? {
        "Use the SidePulse Tuner menu bar. Control Center needs a team-signed build on macOS 27 or later."
    }
}

/// The sandboxed gallery renders controls. Only the main app can contact the SidePulse service.
private func rejectExtensionCall() throws {
    throw TunerIntentError.unavailable
}

struct SetAutoOff: AppIntent {
    static let title: LocalizedStringResource = "Set SidePulse Auto-Off"
    static let description =
        IntentDescription(
            "Choose how many minutes to light the card after the last agent stops. Zero turns it off immediately."
        )
    @available(macOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets {
        .main
    }

    static var supportedModes: IntentModes {
        .background
    }

    @Parameter(title: "Minutes", default: 30, inclusiveRange: (0, 240)) var minutes: Int
    init() {}
    init(_ value: Int) {
        self.minutes = value
    }

    func perform() async throws -> some IntentResult {
        #if TUNER_APP
            guard (0...240).contains(minutes) else { throw TunerError("Choose a delay from 0 to 240 minutes.") }
            try await PanelModel.shared.perform(.setAutoOffDelay(minutes * 60))
        #else
            try rejectExtensionCall()
        #endif
        return .result()
    }
}
