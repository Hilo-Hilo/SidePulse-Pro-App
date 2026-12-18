import Foundation

@main struct Check {
    static func main() async throws {
        if CommandLine.arguments.contains("--service-fixture") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let file = root.appendingPathComponent("settings.json")
            let json = """
                {"devices":[{"id":"sidepulse:fixture","name":"SidePulse Pro","path":"/Volumes/SidePulse",
                "led_display":"agent","brightness":96}],"agent_animations":{}}
                """
            try Data(json.utf8).write(to: file)
            var prefs = try Preferences(file: file, backup: root.appendingPathComponent("backup.json"))
            try prefs.match(0x00E5FF, to: 0x00AAFF)
            try prefs.setAutoOff(AutoOff(seconds: 1800))
            try prefs.commit()
            try FileHandle.standardOutput.write(Data(contentsOf: file))
            return
        }
        if CommandLine.arguments.contains("--timers") {
            struct Record: Encodable {
                var seconds: Int
                var program: String
                var effect: String
            }
            var timers = [Record]()
            for seconds in [
                0,
                1,
                5,
                10,
                30,
                59,
                60,
                61,
                119,
                120,
                300,
                600,
                900,
                1200,
                1800,
                1807,
                2700,
                3600,
                7200,
                14400,
            ] {
                for effect in Effect.allCases {
                    for speed in Speed.allCases {
                        let pattern = Pattern(0x00AAFF, effect, speed)
                        let source = try pattern.timedProgram(seconds: seconds)
                        let scaled = try Pattern.scaledProgram(source, brightness: 96)
                        timers.append(Record(seconds: seconds, program: scaled, effect: effect.rawValue))
                    }
                }
            }
            try FileHandle.standardOutput.write(JSONEncoder().encode(timers))
            return
        }
        if CommandLine.arguments.contains("--programs") {
            var programs = try [
                ComparisonStrip.program,
                Pattern.scaledProgram(ComparisonStrip.program, brightness: 96),
                Pattern(0x00AAFF, .solid).program,
                Pattern(0xAACCEE, .solid).program,
            ]
            let card = Card(
                root: "/Volumes/Test", target: "/Volumes/Test/LEDS.LED",
                deviceId: "fixture", model: "SidePulse Pro", version: "test",
                connection: "drive", ledCount: 8)
            let defaults = Dictionary(uniqueKeysWithValues: Signal.allCases.map { ($0, Recipe($0.original)) })
            for full in [true, false] {
                var guide = GuidedCalibration(card: card, matches: [:], recipes: defaults, full: full)
                for _ in 0..<guide.pairCount {
                    programs.append(guide.comparisonProgram)
                    guide.select(2)
                    guide.select(5)
                    guide.forward()
                }
                programs.append(try guide.previewProgram())
            }
            for effect in Effect.allCases {
                for speed in Speed.allCases {
                    for power in [1, 64, 255] {
                        let p = Pattern(0x00EEA3, effect, speed)
                        try programs.append(Pattern.scaledProgram(p.program, brightness: power))
                    }
                }
            }
            for palette in Palette.allCases {
                for signal in Signal.allCases {
                    programs.append(palette.pattern(signal).program)
                }
            }
            try FileHandle.standardOutput.write(JSONEncoder().encode(programs))
            return
        }
        throw TunerError("Choose --programs, --timers or --service-fixture.")
    }
}
