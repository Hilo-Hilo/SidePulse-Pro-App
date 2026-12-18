import Foundation

/// The daemon compares the complete program before each write. Done and Idle must
/// produce identical bytes so its transition at 20 minutes cannot restart a timer.
struct AutoOff: Equatable, Sendable {
    static let defaultSeconds = 30 * 60
    static let limit = 240 * 60
    static let inactive: [Signal] = [.done, .idle]
    var seconds: Int?
    var light: Signal = .done
    var label: String {
        guard let seconds else { return "Never" }
        if seconds == 0 {
            return "Immediately"
        }
        if seconds % 60 == 0 {
            return "\(seconds / 60) min"
        }
        if seconds < 60 {
            return "\(seconds) sec"
        }
        return "\(seconds / 60) min \(seconds % 60) sec"
    }

    init(seconds: Int? = nil, light: Signal = .done) {
        self.seconds = seconds
        self.light = light
    }

    func validate() throws {
        guard Self.inactive.contains(light), seconds.map({ (0...Self.limit).contains($0) }) ?? true
        else { throw TunerError("Choose a time from zero to 240 minutes.") }
    }
}

extension Pattern {
    /// A finite light program. No app, background agent or system timer has to wake to switch it off.
    func timedProgram(seconds: Int) throws -> String {
        guard (0...AutoOff.limit).contains(seconds) else { throw TunerError("Invalid light duration.") }
        guard effect != .off, seconds > 0 else { return "off" }
        if effect == .solid {
            // A single firmware instruction supports up to 60 seconds.
            var lines: [String] = []
            if seconds >= 60 {
                lines.append("\(hex) 60s none")
                if seconds >= 120 {
                    lines.append("repeat \(seconds / 60)")
                }
            }
            if seconds % 60 > 0 {
                lines.append("\(hex) \(seconds % 60)s none")
            }
            lines.append("off")
            return lines.joined(separator: "\n")
        }

        // Fit complete cycles to the deadline. Partition the milliseconds exactly,
        // including per-pixel delays and the short final fade.
        let nominal: Int
        switch effect {
        case .breathe: nominal = 4000
        case .pulse: nominal = 1620
        case .wave: nominal = 1745
        case .scan: nominal = 1740
        default: return "off"
        }
        let total = seconds * 1000
        let cycles = max(1, Int((Double(total) / (Double(nominal) * speed.multiplier)).rounded()))
        let length = total / cycles
        let tail = total % cycles
        var lines = [String]()
        func sequence(_ pixels: [Int], length: Int, pulse: Int, offset: Int) -> String {
            let duration = length * pulse / (pulse + offset * (pixels.count - 1))
            return pixels.enumerated().map { step, index in
                let delay = step * (length - duration) / (pixels.count - 1)
                return "\(index):\(hex) \(duration)ms pulse \(delay)ms"
            }.joined(separator: ";")
        }
        switch effect {
        case .pulse:
            lines = ["off 20ms none", "\(hex) \(length - 20)ms pulse"]
        case .breathe:
            let edge = scaled(0.4)
            lines = [
                "off \(length / 2)ms", "2:\(edge) 3:\(hex) 4:\(hex) 5:\(edge) \(length - length / 2)ms ease",
            ]
        case .wave:
            let initial = length * 320 / nominal
            lines = [
                "off \(initial)ms cosine",
                sequence(Array(0...7), length: length - initial, pulse: 760, offset: 95),
            ]
        case .scan:
            let initial = length * 80 / nominal
            let outward = (length - initial) * 915 / 1660
            lines = [
                "off \(initial)ms cosine",
                sequence(Array(0...7), length: outward, pulse: 320, offset: 85),
                sequence(
                    Array((1...6).reversed()),
                    length: length - initial - outward,
                    pulse: 320,
                    offset: 85
                ),
            ]
        default: return "off"
        }
        if cycles > 1 {
            lines.append("repeat \(cycles)")
        }
        if tail > 0 {
            lines.append("off \(tail)ms cosine")
        }
        lines.append("off")
        return lines.joined(separator: "\n")
    }
}
