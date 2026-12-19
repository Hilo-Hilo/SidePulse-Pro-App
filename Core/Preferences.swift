import Foundation

typealias JSONObject = [String: Any]

struct Recipe: Equatable, Sendable {
    var pattern: Pattern
    var source: String
    var isExternal = false

    init(_ pattern: Pattern, source: String? = nil, external: Bool = false) {
        self.pattern = pattern
        self.source = source ?? pattern.program
        self.isExternal = external
    }
}

enum BaseMode: String, CaseIterable, Identifiable, Sendable {
    case agent, battery, off, external
    var id: String {
        rawValue
    }

    var name: String {
        switch self {
        case .agent: "Agents"
        case .battery: "Battery"
        case .off: "Off"
        case .external: "Custom"
        }
    }
}

struct QuietHours: Codable, Equatable, Sendable {
    var enabled = false
    var start = 0
    var end = 390
    var days = Array(0...6)
    var allowWaiting = false
    var allowError = false

    init(_ object: JSONObject = [:]) {
        self.enabled = object["enabled"] as? Bool ?? false
        self.start = min(1439, max(0, object["start_minute"] as? Int ?? 0))
        self.end = min(1439, max(0, object["end_minute"] as? Int ?? 390))
        self.days = (object["weekdays"] as? [Int] ?? Array(0...6)).filter { (0...6).contains($0) }
        self.allowWaiting = object["allow_waiting"] as? Bool ?? false
        self.allowError = object["allow_error"] as? Bool ?? false
    }

    var json: JSONObject {
        [
            "enabled": enabled,
            "start_minute": start,
            "end_minute": end,
            "weekdays": days,
            "allow_waiting": allowWaiting,
            "allow_error": allowError,
        ]
    }

    func active(at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        let moment = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        let weekday = ((moment.weekday ?? 1) + 5) % 7
        let minute = (moment.hour ?? 0) * 60 + (moment.minute ?? 0)
        if start < end {
            return days.contains(weekday) && minute >= start && minute < end
        }
        if minute >= start {
            return days.contains(weekday)
        }
        return minute < end && days.contains((weekday + 6) % 7)
    }

    func allows(_ signal: Signal) -> Bool {
        (signal == .waiting && allowWaiting) || (signal == .error && allowError)
    }
}

/// SidePulse converts inline light programs to named files and omits unknown keys on save.
/// Keep only our editable values locally. Never cache or restore an external program.
struct TuningProfile: Codable, Equatable {
    var matches: ColorMatches
    var observations: ColorMatches
    var patterns: [Signal: Pattern]
    var seconds: Int?
    var light: Signal

    var isEmpty: Bool {
        matches.isEmpty && observations.isEmpty && patterns.isEmpty && seconds == nil
    }
}

/// A read-modify-write transaction. Keep unknown SidePulse settings, user profiles and other devices intact.
struct Preferences {
    static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/sidepulse/agent-monitor/settings.json")
    static let backup = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/SidePulse Tuner/Before Tuning.json")
    var object: JSONObject
    let file: URL
    let backup: URL
    private let original: Data
    private var recovered: TuningProfile?
    private var namedSources: [String: String] = [:]

    init(file: URL = Self.file, backup: URL = Self.backup) throws {
        self.file = file
        self.backup = backup
        let data = try Data(contentsOf: file)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? JSONObject,
            json["devices"] == nil || json["devices"] is [JSONObject],
            json["agent_animations"] == nil || json["agent_animations"] is [String: JSONObject]
        else { throw TunerError("Unexpected SidePulse settings. The file was left unchanged.") }
        self.object = json
        self.original = data
    }

    func commit(afterWrite: () throws -> Void = {}) throws {
        let data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        let manager = FileManager.default
        guard try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]).isRegularFile == true,
            try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
            try Data(contentsOf: file) == original
        else { throw TunerError("SidePulse settings changed. Refresh before saving again.") }
        if !manager.fileExists(atPath: backup.path) {
            try manager.createDirectory(
                at: backup.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try original.write(to: backup, options: .withoutOverwriting)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
        }
        // The official editor can edit a named file without changing settings.json.
        guard namedSources.allSatisfy({ namedProgram($0.key, requireFile: true) == $0.value }),
            try Data(contentsOf: file) == original
        else { throw TunerError("SidePulse settings changed. Refresh before saving again.") }
        try data.write(to: file, options: .atomic)
        do {
            try afterWrite()
        } catch {
            // A failed device command may roll back only the bytes written by this transaction.
            if (try? Data(contentsOf: file)) == data {
                try original.write(to: file, options: .atomic)
            }
            throw error
        }
    }

    func device(_ card: Card) -> JSONObject {
        let list = object["devices"] as? [JSONObject] ?? []
        return list.first(where: { $0["id"] as? String == card.deviceId }) ?? [
            "id": card.deviceId,
            "name": card.model,
            "path": card.root,
            "led_display": object["led_display"] as? String ?? "agent",
            "brightness": 255,
        ]
    }

    mutating func update(_ card: Card, mode: BaseMode? = nil, brightness: Int? = nil) {
        var list = object["devices"] as? [JSONObject] ?? []
        var row = device(card)
        if let mode, mode != .external {
            row["led_display"] = mode == .off ? "custom" : mode.rawValue
            row["tuner_lights_off"] = mode == .off ? true : nil
        }
        if let brightness {
            row["brightness"] = min(255, max(1, brightness))
        }
        if let index = list.firstIndex(where: { $0["id"] as? String == card.deviceId }) {
            list[index] = row
        } else {
            list.append(row)
        }
        object["devices"] = list
    }

    func mode(_ card: Card) -> BaseMode {
        let value = device(card)
        if let mode = BaseMode(rawValue: value["led_display"] as? String ?? "agent") {
            return mode
        }
        return value["tuner_lights_off"] as? Bool == true ? .off : .external
    }

    func brightness(_ card: Card) -> Int {
        min(255, max(0, device(card)["brightness"] as? Int ?? 255))
    }

    var quiet: QuietHours {
        get { QuietHours(object["dark_hours"] as? JSONObject ?? [:]) }
        set {
            var value = object["dark_hours"] as? JSONObject ?? [:]
            value.merge(newValue.json) { _, new in new }
            object["dark_hours"] = value
        }
    }

    var matches: ColorMatches {
        colors("tuner_color_matches", fallback: recovered?.matches)
    }

    var observations: ColorMatches {
        colors("tuner_observed_colors", fallback: recovered?.observations)
    }

    /// SidePulse owns expiry. Match the key order used by its settings reader.
    var sessionTimeout: TimeInterval {
        let group = object["agent_list"] as? JSONObject ?? [:]
        var value: TimeInterval = 3600
        for key in ["recent_session_retention_seconds", "idle_timeout_seconds", "session_timeout_seconds"] {
            if let seconds = (group[key] ?? object[key]) as? NSNumber {
                value = max(0, seconds.doubleValue)
            }
        }
        return value
    }

    var autoOff: AutoOff {
        if object["tuner_auto_off"] == nil, let recovered, let seconds = recovered.seconds {
            return AutoOff(seconds: seconds, light: recovered.light)
        }
        guard let setting = object["tuner_auto_off"] as? JSONObject,
            let seconds = setting["seconds"] as? Int,
            (0...AutoOff.limit).contains(seconds)
        else { return AutoOff() }
        return AutoOff(seconds: seconds, light: setting["light"] as? String == "idle" ? .idle : .done)
    }

    mutating func setAutoOff(_ value: AutoOff) throws {
        try value.validate()
        guard value != autoOff else { return }
        let patterns = try inactivePatterns()
        recovered?.seconds = nil
        if let seconds = value.seconds {
            object["tuner_auto_off"] = ["seconds": seconds, "light": value.light.rawValue] as JSONObject
        } else {
            object.removeValue(forKey: "tuner_auto_off")
        }
        try configure(patterns)
    }

    private func inactivePatterns() throws -> [Signal: Pattern] {
        var patterns = [Signal: Pattern]()
        for signal in AutoOff.inactive {
            let saved = recipe(signal)
            guard !saved.isExternal else {
                throw TunerError(
                    "The \(signal.title) pattern comes from another app. Select a Tuner pattern for it before changing auto-off."
                )
            }
            patterns[signal] = saved.pattern
        }
        return patterns
    }

    private func colors(_ key: String, fallback: ColorMatches?) -> ColorMatches {
        if object[key] == nil, let fallback { return fallback }
        let raw = object[key] as? [String: Int] ?? [:]
        var map: ColorMatches = [:]
        for (input, output) in raw {
            if let rgb = Pattern.parseHex(input), (0...0xFFFFFF).contains(output) {
                map[rgb] = output
            }
        }
        return map
    }

    private func hexMap(_ values: ColorMatches) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: values.map { (Pattern($0.key, .solid).hex, $0.value) })
    }

    mutating func record(_ reference: Int, seen: Int) throws {
        guard (0...0xFFFFFF).contains(reference), (0...0xFFFFFF).contains(seen) else {
            throw TunerError("Choose a valid observation.")
        }
        var samples = hexMap(observations)
        samples[Pattern(reference, .solid).hex] = seen
        object["tuner_observed_colors"] = samples
        try match(reference, to: ColorCorrection.estimate(target: reference, observed: seen))
    }

    mutating func match(_ reference: Int, to output: Int) throws {
        guard (0...0xFFFFFF).contains(reference), (0...0xFFFFFF).contains(output) else {
            throw TunerError("Choose a valid LED color.")
        }
        if output == (matches[reference] ?? reference) {
            return
        }
        let compatible = Signal.allCases.compactMap { signal -> (Signal, Pattern)? in
            let old = recipe(signal)
            guard !old.isExternal, old.pattern.rgb == reference, old.pattern.effect != .off else { return nil }
            return (signal, old.pattern)
        }
        var patterns = Dictionary(uniqueKeysWithValues: compatible)
        if autoOff.seconds != nil && AutoOff.inactive.contains(where: { patterns[$0] != nil }) {
            try patterns.merge(inactivePatterns()) { current, _ in current }
        }
        var colors = hexMap(matches)
        recovered?.matches.removeAll()
        colors[Pattern(reference, .solid).hex] = output == reference ? nil : output
        object["tuner_color_matches"] = colors.isEmpty ? nil : colors
        try configure(patterns)
    }

    mutating func configure(_ patterns: [Signal: Pattern], restoreOriginals: Bool = false) throws {
        var patterns = patterns
        let timer = autoOff
        var sharedProgram: String?
        if let seconds = timer.seconds, AutoOff.inactive.contains(where: { patterns[$0] != nil }) {
            for signal in AutoOff.inactive where patterns[signal] == nil {
                let saved = recipe(signal)
                guard !saved.isExternal
                else { throw TunerError("Choose a Tuner pattern for \(signal.title) first.") }
                patterns[signal] = saved.pattern
            }
            sharedProgram = try patterns[timer.light]?.adjusted(matches).timedProgram(seconds: seconds)
        }
        var settings = object["agent_animations"] as? [String: JSONObject] ?? [:]
        for (signal, pattern) in patterns {
            let timed = AutoOff.inactive.contains(signal) ? sharedProgram : nil
            let program = try Pattern.scaledProgram(timed ?? pattern.adjusted(matches).program, brightness: 255)
            _ = try Pattern.scaledProgram(program, brightness: 1)
            for key in signal.keys {
                if restoreOriginals, timed == nil,
                    pattern.adjusted(matches) == pattern
                {
                    settings[key] = nil
                    continue
                }
                // SidePulse accepts inline custom programs and normalizes the three working modes together.
                settings[key] = [
                    "style": "custom",
                    "custom_program": program,
                    "tuner_rgb": pattern.rgb,
                    "tuner_effect": pattern.effect.rawValue,
                    "tuner_speed": pattern.speed.rawValue,
                ]
            }
        }
        object["agent_animations"] = settings
    }

    private func storedPattern(_ entry: JSONObject) -> Pattern? {
        guard let value = entry["tuner_rgb"] as? Int, (0...0xFFFFFF).contains(value),
            let effect = Effect(rawValue: entry["tuner_effect"] as? String ?? ""),
            let speed = Speed(rawValue: entry["tuner_speed"] as? String ?? "")
        else { return nil }
        return Pattern(value, effect, speed)
    }

    var tuningProfile: TuningProfile {
        let settings = object["agent_animations"] as? [String: JSONObject] ?? [:]
        var patterns: [Signal: Pattern] = [:]
        for signal in Signal.allCases {
            guard let entry = signal.keys.compactMap({ settings[$0] }).first,
                let style = entry["style"] as? String,
                style == "custom" || style.hasPrefix("custom:")
            else { continue }
            let candidate = recipe(signal)
            if !candidate.isExternal { patterns[signal] = candidate.pattern }
        }
        let timer = AutoOff.inactive.allSatisfy { patterns[$0] != nil } ? autoOff : AutoOff()
        return TuningProfile(
            matches: matches, observations: observations, patterns: patterns,
            seconds: timer.seconds, light: timer.light)
    }

    /// Compare every alias, including all three Working states, before treating a vendor
    /// file as editable. Leave the vendor's references in place until the user edits a pattern.
    mutating func recover(_ profile: TuningProfile) {
        guard (try? AutoOff(seconds: profile.seconds, light: profile.light).validate()) != nil,
            [profile.matches, profile.observations].allSatisfy({ map in
                map.allSatisfy { (0...0xFFFFFF).contains($0.key) && (0...0xFFFFFF).contains($0.value) }
            })
        else { return }
        let settings = object["agent_animations"] as? [String: JSONObject] ?? [:]
        let corrections = object["tuner_color_matches"] == nil ? profile.matches : matches
        var restored = profile
        var files: [String: String] = [:]
        restored.patterns = profile.patterns.filter { signal, pattern in
            guard (0...0xFFFFFF).contains(pattern.rgb) else { return false }
            let expected: String
            if let seconds = profile.seconds, AutoOff.inactive.contains(signal) {
                guard let selected = profile.patterns[profile.light],
                    let timed = try? selected.adjusted(corrections).timedProgram(seconds: seconds)
                else { return false }
                expected = timed
            } else {
                expected = pattern.adjusted(corrections).program
            }
            let entries = signal.keys.compactMap { settings[$0] }
            guard !entries.isEmpty else { return false }
            return entries.allSatisfy { entry in
                guard let style = entry["style"] as? String else { return false }
                if style == "custom" {
                    return storedPattern(entry) == pattern && entry["custom_program"] as? String == expected
                }
                guard (files[style] ?? namedProgram(style, requireFile: true)) == expected else {
                    return false
                }
                files[style] = expected
                return true
            }
        }
        // Done and Idle share one timer. A change to either invalidates the entire pair.
        if profile.seconds != nil, AutoOff.inactive.contains(where: { restored.patterns[$0] == nil }) {
            restored.seconds = nil
            for signal in AutoOff.inactive { restored.patterns[signal] = nil }
        }
        // Color measurements belong to the card, even when the user changes all patterns.
        recovered = restored
        namedSources = files
    }

    private func namedProgram(_ style: String, requireFile: Bool = false) -> String? {
        guard style.hasPrefix("custom:"),
            let custom = (object["custom_agent_animations"] as? [String: JSONObject])?[style]
        else { return nil }
        let directory = file.deletingLastPathComponent().appendingPathComponent("animations")
        if let name = custom["file"] as? String, name == (name as NSString).lastPathComponent,
            name.uppercased().hasSuffix(".LED")
        {
            let url = directory.appendingPathComponent(name)
            if let info = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]),
                info.isSymbolicLink == false, info.isRegularFile == true,
                let data = try? String(contentsOf: url, encoding: .utf8)
            {
                return data.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return requireFile ? nil : custom["program"] as? String
    }

    func recipe(_ signal: Signal) -> Recipe {
        let settings = object["agent_animations"] as? [String: JSONObject] ?? [:]
        let entries = signal.keys.compactMap { settings[$0] }
        guard let first = entries.first else { return Recipe(signal.original) }
        var result = resolve(signal, first, settings)
        // Working and Idle each map to several SidePulse states. Do not replace a
        // different program on a secondary state when recalibrating or changing a timer.
        if !result.isExternal, entries.dropFirst().contains(where: { resolve(signal, $0, settings) != result })
        {
            result.isExternal = true
        }
        return result
    }

    private func resolve(_ signal: Signal, _ entry: JSONObject, _ settings: [String: JSONObject]) -> Recipe {
        guard let style = entry["style"] as? String, style != "default"
        else { return Recipe(signal.original) }
        if style == "custom", let program = entry["custom_program"] as? String {
            if let pattern = storedPattern(entry) {
                let manualProgram = pattern.adjusted(matches).program
                // Explicit manual actions always use their requested duration and individual pattern.
                if let seconds = autoOff.seconds, AutoOff.inactive.contains(signal),
                    let timerPattern = autoOff.light.keys.compactMap({ settings[$0] }).first.flatMap(
                        storedPattern),
                    let actual = try? timerPattern.adjusted(matches).timedProgram(seconds: seconds),
                    actual == program
                {
                    return Recipe(pattern, source: manualProgram)
                }
                if manualProgram == program {
                    return Recipe(pattern, source: program)
                }
            }
            return Recipe(signal.original, source: program, external: true)
        }
        if style.hasPrefix("custom:"), let pattern = recovered?.patterns[signal] {
            return Recipe(pattern, source: pattern.adjusted(matches).program)
        }
        if let program = namedProgram(style) {
            return Recipe(signal.original, source: program, external: true)
        }
        let known: [String: Pattern] = [
            "idle-pulse": Signal.idle.original, "cyan-roll": Signal.working.original,
            "amber-pulse": Signal.waiting.original,
            "cyan-complete": Signal.done.original, "solid-green": Pattern(0x00FF66, .solid),
            "immediate-off": Pattern(
                0,
                .off
            ),
            "off": Pattern(0, .off), "purple-attention": Pattern(0xFF00FF, .pulse),
            "purple-complete": Pattern(
                0xFF00FF,
                .solid
            ),
            "purple-idle": Pattern(0xFF00FF, .breathe), "purple-tide": Pattern(0xFF00FF, .wave),
            "ember-attention": Pattern(0xF23819, .pulse), "ember-complete": Pattern(0xF23819, .solid),
            "ember-idle": Pattern(0xF23819, .breathe), "ember-tide": Pattern(0xF23819, .wave),
            "neon-attention": Pattern(0xFF006E, .pulse), "kitt-red": Pattern(0xFF1200, .scan),
        ]
        // Respect patterns installed by the vendor, including multi-color patterns.
        if let program = Self.builtIn(style) {
            return Recipe(known[style] ?? signal.original, source: program, external: known[style] == nil)
        }
        return Recipe(known[style] ?? signal.original, external: known[style] == nil)
    }

    static func builtIn(_ style: String) -> String? {
        guard !style.isEmpty, style.count < 64, style.allSatisfy({ $0.isLetter || $0 == "-" }) else {
            return nil
        }
        let library = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/share/sidepulse/venv/lib")
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? []
        for version in versions where version.hasPrefix("python") {
            let animations =
                library
                .appendingPathComponent(version + "/site-packages/sidepulse/resources/animations")
            for suffix in ["-8.LED", ".LED"] {
                if let text = try? String(
                    contentsOf: animations.appendingPathComponent(style + suffix),
                    encoding: .utf8
                ) {
                    return text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        return nil
    }
}
