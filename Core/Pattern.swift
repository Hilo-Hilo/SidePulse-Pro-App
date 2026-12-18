import Foundation

enum Signal: String, CaseIterable, Codable, Identifiable, Sendable {
    case idle, working, waiting, error, done
    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .idle: "Idle"
        case .working: "Working"
        case .waiting: "Needs input"
        case .error: "Error"
        case .done: "Done"
        }
    }

    var symbol: String {
        switch self {
        case .idle: "moon.zzz.fill"
        case .working: "waveform"
        case .waiting: "hand.raised.fill"
        case .error: "exclamationmark.triangle.fill"
        case .done: "checkmark.circle.fill"
        }
    }

    var keys: [String] {
        switch self {
        case .idle: ["idle_ready", "unknown"]
        case .working: ["working", "tool_running", "long_task_progress"]
        case .waiting: ["waiting_for_input"]
        case .error: ["blocked_error"]
        case .done: ["completed"]
        }
    }

    init(mode: String) {
        self = Self.allCases.first { $0.keys.contains(mode) } ?? .idle
    }

    var original: Pattern {
        switch self {
        case .idle: Pattern(0x00E5FF, .breathe)
        case .working: Pattern(0x00E5FF, .wave)
        case .waiting, .error: Pattern(0xFF3A00, .pulse)
        case .done: Pattern(0x00E5FF, .solid)
        }
    }
}

enum Effect: String, CaseIterable, Identifiable, Codable, Sendable {
    case solid, breathe, pulse, wave, scan, off
    var id: String {
        rawValue
    }

    var title: String {
        rawValue.capitalized
    }

    var animated: Bool {
        self != .solid && self != .off
    }

    var sample: [Double] {
        switch self {
        case .solid: [1, 1, 1, 1, 1, 1, 1, 1]
        case .breathe: [0, 0, 0.4, 1, 1, 0.4, 0, 0]
        case .pulse: [0.23, 0.48, 0.78, 1, 1, 0.78, 0.48, 0.23]
        case .wave: [0.06, 0.15, 0.36, 0.74, 1, 0.62, 0.22, 0.05]
        case .scan: [0, 0.02, 0.3, 1, 0.35, 0.04, 0, 0]
        case .off: [0, 0, 0, 0, 0, 0, 0, 0]
        }
    }
}

enum Speed: String, Identifiable, CaseIterable, Codable, Sendable {
    case slow, normal, fast
    var id: String {
        rawValue
    }

    var title: String {
        rawValue.capitalized
    }

    var multiplier: Double {
        switch self {
        case .slow: 1.75
        case .normal: 1
        case .fast: 0.6
        }
    }
}

struct Pattern: Codable, Equatable, Sendable {
    var rgb: Int
    var effect: Effect
    var speed: Speed

    init(_ value: Int, _ effect: Effect, _ speed: Speed = .normal) {
        self.rgb = value & 0xFFFFFF
        self.effect = effect
        self.speed = speed
    }

    var hex: String {
        String(format: "#%06X", rgb & 0xFFFFFF)
    }

    func scaled(_ fraction: Double) -> String {
        "#"
            + [16, 8, 0].map { shift in
                String(format: "%02X", Int((Double((rgb >> shift) & 255) * fraction).rounded()))
            }.joined()
    }

    /// Timing is encoded once. The eight LEDs then animate on the card.
    var program: String {
        func ms(_ time: Int) -> String {
            "\(Int((Double(time) * speed.multiplier).rounded()))ms"
        }
        func line(indices: [Int], duration: Int, offset: Int) -> String {
            indices.enumerated().map { step, pixel in
                "\(pixel):\(hex) \(ms(duration)) pulse \(ms(step * offset))"
            }.joined(separator: ";")
        }
        switch effect {
        case .solid: return "\(hex) 320ms cosine"
        case .off: return "off"
        case .pulse: return "off\n\(hex) \(ms(1600)) pulse\nrepeat"
        case .breathe:
            let edge = scaled(0.4)
            return "off \(ms(2000))\n2:\(edge) 3:\(hex) 4:\(hex) 5:\(edge) \(ms(2000)) ease\nrepeat"
        case .wave:
            return ["off \(ms(320)) cosine", line(indices: Array(0...7), duration: 760, offset: 95), "repeat"]
                .joined(separator: "\n")
        case .scan:
            return [
                "off \(ms(80)) cosine",
                line(indices: Array(0...7), duration: 320, offset: 85),
                line(indices: Array((1...6).reversed()), duration: 320, offset: 85),
                "repeat",
            ]
            .joined(separator: "\n")
        }
    }

    static func scaledProgram(_ source: String, brightness: Int) throws -> String {
        let brightness = min(255, max(0, brightness))
        var authored = false
        var lines = source.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        for i in lines.indices {
            let words = lines[i].split(whereSeparator: \.isWhitespace)
            if words.count == 2, words[0].lowercased() == "brightness", let base = Int(words[1]) {
                authored = true
                lines[i] =
                    "brightness \(Int((Double(min(255, max(0, base)) * brightness) / 255).rounded(.toNearestOrEven)))"
            }
        }
        if !authored, brightness < 255, source != "off" {
            lines.insert("brightness \(brightness)", at: 0)
        }
        let result = lines.joined(separator: "\n")
        guard !result.isEmpty, result.utf8.count <= 512, lines.count <= 20 else {
            throw TunerError("A light pattern must fit in 512 bytes and 20 lines.")
        }
        return result
    }

    static func parseHex(_ text: String) -> Int? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hex = input.hasPrefix("#") ? String(input.dropFirst()) : input
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit) else { return nil }
        return Int(hex, radix: 16)
    }
}

enum Palette: String, CaseIterable, Identifiable, Sendable {
    case ocean = "Ocean"
    case quiet = "Quiet"
    case sunset = "Sunset"
    case original = "SidePulse default"
    var id: String {
        rawValue
    }

    func pattern(_ signal: Signal) -> Pattern {
        if self == .original {
            return signal.original
        }
        switch (self, signal) {
        case (.quiet, .idle), (.quiet, .done): return Pattern(0x11D6AC, .off)
        case (.quiet, .working): return Pattern(0x216E8C, .breathe, .slow)
        case (.quiet, .waiting): return Pattern(0xFF9C37, .pulse, .slow)
        case (.sunset, .idle): return Pattern(0xA177FF, .breathe, .slow)
        case (.sunset, .working): return Pattern(0xFF6337, .scan)
        case (.sunset, .waiting): return Pattern(0xFFD052, .pulse)
        case (.sunset, .done): return Pattern(0xFFA28D, .solid)
        case (_, .idle): return Pattern(0x5C8BFF, .breathe, .slow)
        case (_, .working): return Pattern(0x00E5FF, .wave)
        case (_, .waiting): return Pattern(0xFFA02B, .pulse)
        case (_, .error): return Pattern(0xFF3055, .pulse, .fast)
        case (_, .done): return Pattern(0x30D158, .solid)
        }
    }
}

struct TunerError: LocalizedError, Sendable {
    let message: String
    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? {
        message
    }
}

/// Four whites followed by four cyans. Keep the physical positions fixed across tests.
enum ComparisonStrip {
    static let original = 0x00E5FF
    static let white = 0xFFFFFF
    static let row = [white, 0xC1D2FF, 0x829AFF, 0x4362FF, original, 0x00B6FF, 0x0087FF, 0x0058FF]
    static func target(at index: Int) -> Int {
        index < 4 ? white : original
    }

    static var program: String {
        program(for: row)
    }

    static func program(for colors: [Int]) -> String {
        colors.enumerated().map { "\($0.offset):\(Pattern($0.element, .solid).hex)" }
            .joined(separator: " ") + " 240ms ease"
    }
}

typealias ColorMatches = [Int: Int]

extension Pattern {
    func adjusted(_ matches: ColorMatches) -> Pattern {
        guard effect != .off, let output = matches[rgb] else { return self }
        return Pattern(output, effect, speed)
    }
}

/// The wheel is a static HSV disk. Coordinates use the same clockwise angles as SwiftUI.
struct WheelPosition: Equatable, Sendable {
    var hue: Double
    var saturation: Double
    var value: Double

    init(rgb: Int) {
        let red = Double(rgb >> 16 & 255) / 255
        let green = Double(rgb >> 8 & 255) / 255
        let blue = Double(rgb & 255) / 255
        let top = max(red, green, blue)
        let delta = top - min(red, green, blue)
        self.value = top
        self.saturation = top == 0 ? 0 : delta / top
        if delta == 0 {
            self.hue = 0
        } else if top == red {
            self.hue = (green - blue) / (6 * delta)
        } else if top == green {
            self.hue = ((blue - red) / delta + 2) / 6
        } else {
            self.hue = ((red - green) / delta + 4) / 6
        }
        if hue < 0 {
            hue += 1
        }
    }

    var rgb: Int {
        let h = (hue - floor(hue)) * 6
        let c = value * saturation
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let rgb: [Double] =
            switch Int(h) {
            case 0: [c, x, 0]
            case 1: [x, c, 0]
            case 2: [0, c, x]
            case 3: [0, x, c]
            case 4: [x, 0, c]
            default: [c, 0, x]
            }
        return rgb.reduce(0) { code, channel in
            code << 8 | Int((min(1, max(0, channel + value - c)) * 255).rounded())
        }
    }

    var x: Double {
        cos(hue * 2 * Double.pi) * saturation
    }

    var y: Double {
        sin(hue * 2 * Double.pi) * saturation
    }

    mutating func move(x: Double, y: Double) {
        saturation = min(1, hypot(x, y))
        if saturation < 0.018 {
            saturation = 0
            return
        }
        hue = atan2(y, x) / (2 * Double.pi)
        if hue < 0 {
            hue += 1
        }
    }
}
