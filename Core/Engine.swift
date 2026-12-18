import Foundation

struct ManualLight: Codable, Equatable, Sendable {
    let device: String
    let signal: Signal
    let recipe: Pattern
    let source: String
    let deadline: Date
    let preview: Bool
    var guideID: UUID? = nil
}

struct Dashboard: Equatable, Sendable {
    var card: Card?
    var live: Signal = .idle
    var agentCount = 0
    var visibleCounts: [Signal: Int] = [:]
    var sessionTimeout: TimeInterval = 3600
    var alertExpiry: Date?
    var provider: String?
    var mode: BaseMode = .agent
    var level = 100
    var battery: Int?
    var charging = false
    var matches: ColorMatches = [:]
    var observations: ColorMatches = [:]
    var autoOff = AutoOff()
    var autoOffAt: Date?
    var inactiveDark = false
    var timed: Bool {
        mode == .agent && manual == nil && autoOff.seconds != nil && !quietNow && agentCount == 0
            && AutoOff.inactive.contains(live)
    }

    var matching: Bool {
        manual?.source == ComparisonStrip.program
    }

    var levelCode: String {
        if matching {
            return "Test strip"
        }
        if current.effect == .off {
            return "Off"
        }
        if manual == nil, mode == .agent, recipes[live]?.isExternal == true {
            return "Custom"
        }
        return "LED " + current.hex
    }

    var recipes = Dictionary(uniqueKeysWithValues: Signal.allCases.map { ($0, Recipe($0.original)) })
    var quiet = QuietHours()
    var manual: ManualLight?
    var problem: String?
    var nextChange: Date?
    var quietNow = false
    var reported: Bool = false
    var connected: Bool {
        card != nil && problem == nil
    }

    var title: String {
        if !reported {
            return "Connecting"
        }
        if card == nil {
            return "Disconnected"
        }
        if matching {
            return "Compare colors"
        }
        if let manual {
            return manual.preview ? "Light test" : manual.signal.title
        }
        if mode == .off {
            return "Lights off"
        }
        if quietNow, !quiet.allows(live) {
            return "Dark hours"
        }
        if mode == .battery, !quietNow {
            return battery.map { "\($0)% charged" } ?? "Battery"
        }
        if mode == .external {
            return "Custom"
        }
        if timed, inactiveDark {
            return "Lights off"
        }
        return live.title
    }

    var current: Pattern {
        if let manual {
            return manual.recipe
        }
        if !connected || mode == .off || mode == .external || (quietNow && !quiet.allows(live)) {
            return Pattern(
                0,
                .off
            )
        }
        if mode == .battery && !quietNow {
            let value = battery ?? 100
            return Pattern(
                charging ? 0x80FFC8 : value <= 20 ? 0xFF2600 : value <= 50 ? 0xFFB000 : 0x00FF66, .solid)
        }
        if timed && inactiveDark {
            return Pattern(0, .off)
        }
        let displayed = timed ? autoOff.light : live
        return (recipes[displayed]?.pattern ?? displayed.original).adjusted(matches)
    }

    var samples: [Double] {
        if manual == nil, mode == .battery, !quietNow, connected {
            let value = Double(battery ?? 0) / 100 * 8
            return (0..<8).map { min(1, max(0, value - Double($0))) }
        }
        return current.effect.sample
    }
}

enum Action: Sendable {
    case base(BaseMode)
    case brightness(Int)
    case show(Signal, seconds: Int)
    case preview(Signal, Pattern)
    case testColor(Int?)
    case calibrate(Int, Int)
    case guide(GuidedCalibration, GuidedCalibration.Operation)
    case recordAppearance(Int, Int)
    case referenceTest(Int)
    case endTest
    case edit(Signal, Pattern)
    case preset(Palette)
    case saveSchedule(QuietHours)
    case saveAutoOff(AutoOff)
    case setAutoOffDelay(Int?)
    case previewAutoOff(Signal)
    case restore([Signal: Pattern])
    case refresh
}

/// One serialized transaction per user action. LED timing, agent aggregation and expiry stay in SidePulse.
actor Engine {
    static let shared = Engine()
    private let transport: any PulseTransport
    private let file: URL
    private let backup: URL
    private let store: UserDefaults
    private let holdKey = "currentManualLight.v1"
    private var active: ManualLight? {
        get { store.data(forKey: holdKey).flatMap { try? JSONDecoder().decode(ManualLight.self, from: $0) } }
        set {
            if let newValue {
                store.set(try? JSONEncoder().encode(newValue), forKey: holdKey)
            } else {
                store.removeObject(forKey: holdKey)
            }
        }
    }

    init(
        transport: any PulseTransport = SidePulseSocket(),
        file: URL = Preferences.file,
        backup: URL = Preferences.backup,
        suite: String? = nil
    ) {
        self.transport = transport
        self.file = file
        self.backup = backup
        self.store = suite.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    private func currentHold(_ card: Card?, _ prefs: Preferences, _ date: Date) -> ManualLight? {
        guard let hold = active, let card, hold.device == card.deviceId, hold.deadline > date,
            hold.deadline.timeIntervalSince(date) <= 3601, prefs.mode(card) != .off,
            prefs.mode(card) != .external, !prefs.quiet.active(at: date)
        else { return nil }
        return hold
    }

    private func view(_ state: MonitorState, _ prefs: Preferences, at time: Date) -> Dashboard {
        var result = Dashboard()
        result.reported = true
        result.card = state.card
        result.live = state.live
        result.provider = state.provider
        result.agentCount = state.snapshot.aggregate.activeCount
        result.sessionTimeout = prefs.sessionTimeout
        // A forwarded or custom report need not follow the local session timeout.
        if result.live == .error || result.live == .waiting,
            let selected = state.snapshot.aggregate.representative, selected.provider == "codex",
            selected.origin == "Codex UI" || selected.origin == "Codex CLI",
            let age = selected.ageSeconds, age >= 0, age <= result.sessionTimeout,
            result.sessionTimeout < 86400 * 30
        {
            result.alertExpiry = time.addingTimeInterval(result.sessionTimeout - age)
        }
        for row in state.snapshot.statuses ?? [] {
            result.visibleCounts[Signal(mode: row.mode), default: 0] += 1
        }
        result.recipes = Dictionary(uniqueKeysWithValues: Signal.allCases.map { ($0, prefs.recipe($0)) })
        result.quiet = prefs.quiet
        result.quietNow = prefs.quiet.active(at: time)
        result.battery = state.runtime?.battery?.percent.map { Int($0.rounded()) }
        result.matches = prefs.matches
        result.observations = prefs.observations
        result.autoOff = prefs.autoOff
        if let battery = state.runtime?.battery {
            result.charging =
                battery.isCharging == true && battery.isCharged != true
                && battery.isPlugged == true
                && (result.battery ?? 100) < 100
        }
        result.manual = currentHold(state.card, prefs, time)
        if let card = state.card {
            result.mode = prefs.mode(card)
            result.level = Int((Double(prefs.brightness(card)) * 100 / 255).rounded())
            result.problem = state.outputErrors[card.deviceId]
        } else {
            result.problem =
                state.devices.count > 1
                ? "Connect only one SidePulse Pro to change its lights."
                : "Insert the SidePulse Pro in the SD slot and refresh."
        }
        if !state.outputsEnabled {
            result.problem = "Resume light output in SidePulse first."
        }
        // Use single deadlines for transitions that generate no hook event.
        var changes: [Date] = []
        if let deadline = result.manual?.deadline {
            changes.append(deadline)
        }
        if let expiry = result.alertExpiry {
            changes.append(expiry)
        }
        // A session can age out without another event. Only schedule a single refresh.
        for row in state.snapshot.statuses ?? [] {
            let limit = row.mode == "completed" ? 1200 : result.sessionTimeout
            if let age = row.ageSeconds, age >= 0, age <= limit, limit - age <= 86400 * 30 {
                changes.append(time.addingTimeInterval(limit - age))
            }
        }
        if result.timed, let seconds = result.autoOff.seconds {
            // The service removes Done from the foreground at 20 min. Use the age
            // of the recent completion for the UI without reading session content.
            let age =
                result.live == .done
                ? state.snapshot.aggregate.representative?.ageSeconds
                : state.snapshot.staleStatuses?.filter { $0.mode == "completed" }.compactMap(\.ageSeconds)
                    .min()
            result.inactiveDark = seconds == 0 || result.recipes[result.autoOff.light]?.pattern.effect == .off
            if let age, age >= 0, !result.inactiveDark {
                let remaining = Double(seconds) - age
                if remaining > 0 {
                    result.autoOffAt = time.addingTimeInterval(remaining)
                    changes.append(time.addingTimeInterval(remaining))
                } else {
                    result.inactiveDark = true
                }
            }
        }
        if result.live == .done, let age = state.snapshot.aggregate.representative?.ageSeconds, age < 1200 {
            changes.append(time.addingTimeInterval(1200 - age))
        }
        if prefs.quiet.enabled {
            for minute in [prefs.quiet.start, prefs.quiet.end] {
                if let date = Calendar.current.nextDate(
                    after: time,
                    matching: DateComponents(hour: minute / 60, minute: minute % 60),
                    matchingPolicy: .nextTime
                ) {
                    changes.append(date)
                }
            }
        }
        result.nextChange = changes.min()
        return result
    }

    @discardableResult
    func run(_ action: Action) throws -> Dashboard {
        let state = try transport.read()
        if case .refresh = action, state.card == nil {
            var result = Dashboard()
            result.reported = true
            switch state.devices.count {
            case 0: result.problem = "Insert a SidePulse Pro and check the connection."
            case 1: result.problem = "This app requires the eight-light SidePulse Pro SD card."
            default: result.problem = "Connect only one SidePulse Pro during setup."
            }
            return result
        }
        let prefs = try Preferences(file: file, backup: backup)
        let now = Date()
        if case .refresh = action {
            return view(state, prefs, at: now)
        }
        guard let card = state.card
        else { throw TunerError("Connect one SidePulse Pro before changing the lights.") }
        guard state.outputsEnabled else { throw TunerError("SidePulse output is paused.") }
        var transaction = LightTransaction(
            card: card, preferences: prefs, hold: currentHold(card, prefs, now), at: now)
        try transaction.prepare(action)
        try transaction.commit(to: transport)
        if transaction.next != active { active = transaction.next }
        return view(state, transaction.prefs, at: Date())
    }
}
