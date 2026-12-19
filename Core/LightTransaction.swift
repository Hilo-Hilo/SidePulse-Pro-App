import Foundation

extension Recipe {
    /// After a reset in SidePulse, a saved color match can outlive the program that used it.
    func displayed(using matches: ColorMatches) -> Pattern {
        guard !isExternal, matches[pattern.rgb] != nil else { return pattern }
        let corrected = pattern.adjusted(matches)
        return source == corrected.program ? corrected : pattern
    }
}

/// Prepare one command from one snapshot. No device or file writes happen until commit.
struct LightTransaction {
    private let card: Card
    private let hold: ManualLight?
    private let mode: BaseMode
    private let now: Date
    private var changed = false
    private var outgoing: (program: String, seconds: Int)?
    private(set) var prefs: Preferences
    private(set) var next: ManualLight?

    init(card: Card, preferences: Preferences, hold: ManualLight?, at time: Date) {
        self.card = card
        self.prefs = preferences
        self.mode = preferences.mode(card)
        self.hold = hold
        self.next = hold
        self.now = time
    }

    mutating func prepare(_ action: Action) throws {
        let previousRecipe = hold.map { prefs.recipe($0.signal) }
        switch action {
        case .refresh: return
        case .guide(let guide, let operation): try calibrate(guide, operation)
        case .base(let base): try changeMode(base)
        case .brightness(let percent): try changeLevel(percent)
        case .show(let signal, let seconds):
            try manual(signal, recipe: prefs.recipe(signal), seconds: seconds, preview: false)
        case .preview(let signal, let pattern):
            try manual(
                signal, recipe: Recipe(pattern.adjusted(prefs.matches)), seconds: 5, preview: true)
        case .referenceTest(let reference):
            guard (0...0xFFFFFF).contains(reference) else {
                throw TunerError("Choose a valid reference color.")
            }
            let sample = Pattern(reference, .solid)
            try manual(.idle, recipe: Recipe(sample), seconds: 45, preview: true)
        case .testColor(let rgb):
            if let rgb, !(0...0xFFFFFF).contains(rgb) {
                throw TunerError("Choose a sample from the test strip.")
            }
            let sample = Pattern(rgb ?? ComparisonStrip.original, .solid)
            let recipe = Recipe(sample, source: rgb == nil ? ComparisonStrip.program : sample.program)
            try manual(.idle, recipe: recipe, seconds: rgb == nil ? 30 : 10, preview: true)
        case .endTest:
            endPreview()
        case .recordAppearance(let reference, let seen):
            try prefs.record(reference, seen: seen)
            changed = true
            endPreview()
        case .calibrate(let reference, let output):
            if (prefs.matches[reference] ?? reference) != output {
                try prefs.match(reference, to: output)
                changed = true
            }
            endPreview()
        case .edit(let signal, let pattern):
            try prefs.configure([signal: pattern])
            changed = true
        case .preset(let palette):
            let patterns = Dictionary(uniqueKeysWithValues: Signal.allCases.map { ($0, palette.pattern($0)) })
            try prefs.configure(patterns, restoreOriginals: palette == .original)
            changed = true
        case .restore(let patterns):
            try prefs.configure(patterns)
            changed = true
        case .saveAutoOff(let timer):
            changed = prefs.autoOff != timer
            try prefs.setAutoOff(timer)
        case .setAutoOffDelay(let seconds):
            changed = prefs.autoOff.seconds != seconds
            try prefs.setAutoOff(AutoOff(seconds: seconds, light: prefs.autoOff.light))
        case .previewAutoOff(let signal):
            guard AutoOff.inactive.contains(signal) else { throw TunerError("Choose Done or Idle.") }
            let pattern = prefs.recipe(signal).pattern.adjusted(prefs.matches)
            let test = try Recipe(pattern, source: pattern.timedProgram(seconds: 5))
            try manual(signal, recipe: test, seconds: 8, preview: true)
        case .saveSchedule(let quiet):
            guard !quiet.enabled || !quiet.days.isEmpty else { throw TunerError("Choose at least one day.") }
            prefs.quiet = quiet
            if quiet.active(at: now) {
                next = nil
            }
            changed = true
        }
        // A pattern edit should affect a matching manual light, but never renew the original deadline.
        if changed, outgoing == nil, let hold, next != nil, hold.signal == next?.signal,
            !hold.preview, prefs.recipe(hold.signal) != previousRecipe, mode == .agent
        {
            let remaining = max(1, min(3600, Int(hold.deadline.timeIntervalSince(now).rounded())))
            try manual(
                hold.signal, recipe: prefs.recipe(hold.signal), seconds: remaining, preview: false)
        }
    }

    func commit(to transport: any PulseTransport) throws {
        func send() throws {
            if let outgoing {
                try transport.write(outgoing.program, to: card, hold: outgoing.seconds)
            }
        }
        if changed {
            try prefs.commit(afterWrite: send)
        } else {
            try send()
        }
    }

    private mutating func changeMode(_ base: BaseMode) throws {
        guard base != .external else { throw TunerError("Use SidePulse to select a custom file.") }
        if mode != base {
            prefs.update(card, mode: base)
            changed = true
        }
        if base == .off || hold != nil || mode == .external || mode == .off {
            // A zero-second write invalidates the service's cached pattern and cancels an earlier hold.
            outgoing = ("off", 0)
        }
        next = nil
    }

    private mutating func changeLevel(_ level: Int) throws {
        guard (1...100).contains(level) else { throw TunerError("Choose a brightness from 1% to 100%.") }
        let byte = Int((Double(level) * 255 / 100).rounded())
        if prefs.brightness(card) != byte {
            prefs.update(card, brightness: byte)
            changed = true
            if let hold {
                let remaining = min(3600, max(1, Int(hold.deadline.timeIntervalSince(now).rounded())))
                outgoing = try (Pattern.scaledProgram(hold.source, brightness: byte), remaining)
            }
        }
    }

    private mutating func manual(_ signal: Signal, recipe: Recipe, seconds: Int, preview: Bool) throws {

        guard (1...3600).contains(seconds)
        else { throw TunerError("Choose a duration of 1 second to 1 hour.") }
        guard !prefs.quiet.active(at: now)
        else { throw TunerError("Manual lights are paused during dark hours.") }
        if preview, mode == .off || mode == .external {
            throw TunerError("Choose Agents or Battery to preview a light.")
        }
        if !preview, mode != .agent {
            prefs.update(card, mode: .agent)
            changed = true
        }
        outgoing = try (Pattern.scaledProgram(recipe.source, brightness: prefs.brightness(card)), seconds)
        next = ManualLight(
            device: card.deviceId,
            signal: signal,
            recipe: preview ? recipe.pattern : recipe.displayed(using: prefs.matches),
            source: recipe.source,
            deadline: now.addingTimeInterval(Double(seconds)),
            preview: preview
        )
    }

    private mutating func endPreview() {
        if hold?.preview == true {
            outgoing = ("off", 0)
            next = nil
        }
    }

    private mutating func calibrate(_ guide: GuidedCalibration, _ operation: GuidedCalibration.Operation) throws
    {
        if operation == .cancel {
            if hold?.guideID == guide.id {
                outgoing = ("off", 0)
                next = nil
            }
            return
        }
        try guide.validate(card: card, current: prefs.matches)
        guard hold == nil || hold?.guideID == guide.id else {
            throw TunerError("A manual light is active. Wait for it to end or select Follow Agents.")
        }
        if operation == .save {
            changed = try guide.apply(to: &prefs)
            if hold?.guideID == guide.id {
                outgoing = ("off", 0)
                next = nil
            }
        } else {
            let compare = operation == .compare
            let program = try compare ? guide.comparisonProgram : guide.previewProgram()
            let test = Recipe(Pattern(ComparisonStrip.original, .solid), source: program)
            let duration = compare ? GuidedCalibration.comparisonSeconds : GuidedCalibration.previewSeconds
            try manual(.idle, recipe: test, seconds: duration, preview: true)
            next?.guideID = guide.id
        }
    }
}
