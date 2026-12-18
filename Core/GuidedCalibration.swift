import Foundation

/// The same target names and reference colors are used by setup and the color wheel.
enum CalibrationPalette {
    static let standards = [
        ComparisonStrip.white, ComparisonStrip.original, 0x30D158, 0xFFB11C,
        0xFF3A00, 0x458BFF, 0x9A64FF, 0xFF548F,
    ]

    static func name(_ color: Int) -> String {
        let labels = ["White", "Cyan", "Green", "Amber", "Orange", "Blue", "Purple", "Pink"]
        guard let index = standards.firstIndex(of: color) else { return Pattern(color, .solid).hex }
        return labels[index]
    }

    /// Two orientation references plus up to five distinct, editable status colors.
    /// Fill open positions with common targets, so a review always fits one card.
    static func targets(recipes: [Signal: Recipe], full: Bool) -> [Int] {
        var colors = Array(standards.prefix(2))
        for signal in Signal.allCases {
            guard let recipe = recipes[signal], !recipe.isExternal,
                recipe.pattern.effect != .off, recipe.pattern.rgb != 0,
                !colors.contains(recipe.pattern.rgb)
            else { continue }
            colors.append(recipe.pattern.rgb)
        }
        let count = full ? 8 : colors.count + colors.count % 2
        for color in standards where colors.count < count && !colors.contains(color) {
            colors.append(color)
        }
        // Keep the standard pairs in a predictable order and preserve custom targets.
        return standards.filter(colors.contains) + colors.filter { !standards.contains($0) }
    }

    /// The first candidate is always the user's current output. No device-specific
    /// measurements are shipped. The other commands explore nearby hues and saturation.
    static func candidates(target: Int, current: Int) -> [Int] {
        var values = [current]
        func add(_ rgb: Int) {
            if values.count < 4 && !values.contains(rgb) { values.append(rgb) }
        }
        add(target)
        if target == ComparisonStrip.white || target == ComparisonStrip.original {
            let candidates =
                target == ComparisonStrip.white ? ComparisonStrip.row.prefix(4) : ComparisonStrip.row.suffix(4)
            for rgb in candidates { add(rgb) }
            if !candidates.contains(current) { values[3] = candidates.last ?? target }
            return values
        }

        let base = WheelPosition(rgb: target)
        for offset in [-1.0, 1.0] {
            var variant = base
            if base.saturation < 0.12 {
                variant.hue = offset < 0 ? 0.08 : 0.62
                variant.saturation = 0.26
            } else {
                variant.hue += offset / 22
            }
            add(variant.rgb)
        }
        var softer = base
        softer.saturation = max(0, base.saturation - 0.21)
        add(softer.rgb)
        // At very low brightness multiple HSV values may round to the same byte.
        for mask in [0x080000, 0x000800, 0x000008] { add(target ^ mask) }
        return values
    }
}

/// The draft owns all choices. No correction is applied until the final save.
struct GuidedCalibration: Sendable {
    enum Operation: Sendable { case compare, preview, save, cancel }

    static let comparisonSeconds = 90
    static let previewSeconds = 45
    let id = UUID()
    let targets: [Int]
    private let deviceID: String
    private let startingColors: ColorMatches
    private var selections: [Int: Int] = [:]
    private(set) var pair = 0

    init(card: Card, matches: ColorMatches, recipes: [Signal: Recipe] = [:], full: Bool = false) {
        deviceID = card.deviceId
        startingColors = matches
        targets = CalibrationPalette.targets(recipes: recipes, full: full)
    }

    var pairCount: Int { targets.count / 2 }
    var left: Int { targets[pair * 2] }
    var right: Int { targets[pair * 2 + 1] }
    var leftIndex: Int? { selections[left] }
    var rightIndex: Int? { selections[right] }
    var pairComplete: Bool { leftIndex != nil && rightIndex != nil }
    var isComplete: Bool { selections.count == targets.count }
    var lastPair: Bool { pair == pairCount - 1 }

    private func options(_ target: Int) -> [Int] {
        CalibrationPalette.candidates(target: target, current: startingColors[target] ?? target)
    }

    var comparisonProgram: String {
        ComparisonStrip.program(for: options(left) + options(right))
    }

    mutating func select(_ index: Int) {
        guard (0..<8).contains(index) else { return }
        selections[index < 4 ? left : right] = index
    }

    mutating func keepPair() {
        select(0)
        select(4)
    }

    mutating func forward() {
        if pairComplete && !lastPair { pair += 1 }
    }

    mutating func back() {
        if pair > 0 { pair -= 1 }
    }

    func validate(card: Card, current: ColorMatches) throws {
        guard card.isPro, card.deviceId == deviceID else {
            throw TunerError("The card has changed. Start calibration again with one SidePulse Pro.")
        }
        for target in targets where current[target] != startingColors[target] {
            throw TunerError("A color match changed during setup. Start again to use the new settings.")
        }
    }

    private func output(for target: Int) throws -> Int {
        guard let index = selections[target] else { throw TunerError("Select a light for each color.") }
        return options(target)[index % 4]
    }

    func previewProgram() throws -> String {
        let outputs = try targets.map(output)
        return ComparisonStrip.program(for: outputs + Array(repeating: 0, count: 8 - outputs.count))
    }

    func apply(to preferences: inout Preferences) throws -> Bool {
        guard isComplete else { throw TunerError("Select a light for each color.") }
        let before = preferences.matches
        for target in targets {
            try preferences.match(target, to: output(for: target))
        }
        return before != preferences.matches
    }
}
