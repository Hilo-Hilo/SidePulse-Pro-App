import Foundation
import XCTest

private final class FakeTransport: PulseTransport, @unchecked Sendable {
    var writes: [(String, Int)] = []
    var failure = false
    var count = 1
    var deviceID = "sidepulse:sample"
    var deviceModel = "SidePulse Pro"
    var lightCount: Int? = 8
    var connection = "drive"
    var enabled = true
    var mode = "working"
    var activeCount = 1
    var age: Double = 15
    var recentAge: Double?
    var battery: MonitorState.Runtime.Battery?
    var sessions: [MonitorState.Snapshot.Row]?
    var origin: String? = "Codex UI"
    func read() throws -> MonitorState {
        let device = Card(
            root: "/Volumes/SidePulse",
            target: "/Volumes/SidePulse/LEDS.LED",
            deviceId: deviceID,
            model: deviceModel,
            version: "1.1",
            connection: connection,
            ledCount: lightCount
        )
        let status = MonitorState.Snapshot.Aggregate(
            mode: mode,
            activeCount: activeCount,
            representative: .init(provider: "codex", ageSeconds: age, origin: origin)
        )
        return MonitorState(
            devices: Array(repeating: device, count: count),
            snapshot: .init(
                aggregate: status,
                statuses: sessions,
                staleStatuses: recentAge.map { [.init(mode: "completed", ageSeconds: $0)] }
            ),
            outputsEnabled: enabled,
            outputErrors: [:],
            runtime: .init(battery: battery)
        )
    }

    func write(_ program: String, to _: Card, hold: Int) throws {
        if failure {
            throw TunerError("Test write error")
        }
        writes.append((program, hold))
    }
}

final class TunerTests: XCTestCase {
    private var folder: URL!
    private var settings: URL!
    private var backup: URL!
    private var stub: FakeTransport!
    private var engine: Engine!
    private var suite: String!
    private let initial = Data(
        """
        {"devices":[{"id":"other","brightness":126,"led_display":"battery","unknown":"keep"},
        {"id":"sidepulse:sample","brightness":255,"led_display":"agent","extra":9}],
         "unrelated":{"favorite":23}, "agent_animations":{"lid_open":{"style":"lid-open"}},
         "dark_hours":{"enabled":false, "do_not_lose":true}}
        """.utf8)

    override func setUpWithError() throws {
        suite = "test." + UUID().uuidString
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        settings = folder.appendingPathComponent("settings.json")
        backup = folder.appendingPathComponent("backup/settings.json")
        try initial.write(to: settings)
        stub = FakeTransport()
        engine = Engine(transport: stub, file: settings, backup: backup, suite: suite)
    }

    override func tearDownWithError() throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: folder)
    }

    func read() throws -> Preferences {
        try Preferences(file: settings, backup: backup)
    }

    func testPatternLimitsAndBrightness() throws {
        for effect in Effect.allCases {
            for speed in Speed.allCases {
                let program = Pattern(0xFF00FB, effect, speed).program
                let scaled = try Pattern.scaledProgram(program, brightness: 127)
                XCTAssertLessThanOrEqual(scaled.utf8.count, 512)
                XCTAssertLessThanOrEqual(scaled.components(separatedBy: "\n").count, 20)
                if effect != .off {
                    XCTAssertTrue(scaled.hasPrefix("brightness 127\n"))
                }
            }
        }
        XCTAssertEqual(
            try Pattern.scaledProgram("brightness 80\n#ABCDEF", brightness: 128),
            "brightness 40\n#ABCDEF"
        )
        XCTAssertThrowsError(try Pattern.scaledProgram(String(repeating: "a", count: 513), brightness: 255))
        XCTAssertThrowsError(try Pattern.scaledProgram(String(repeating: "x\n", count: 21), brightness: 255))
    }

    func testSignalMapping() {
        XCTAssertEqual(Signal(mode: "long_task_progress"), .working)
        XCTAssertEqual(Signal(mode: "tool_running"), .working)
        XCTAssertEqual(Signal(mode: "waiting_for_input"), .waiting)
        XCTAssertEqual(Signal(mode: "blocked_error"), .error)
        XCTAssertEqual(Signal(mode: "completed"), .done)
        XCTAssertEqual(Signal(mode: "unknown"), .idle)
        XCTAssertEqual(Signal.allCases.flatMap(\.keys).count, 8)
    }

    func testWheelRoundTripAndGesture() {
        for r in stride(from: 0, through: 255, by: 17) {
            for g in stride(from: 0, through: 255, by: 17) {
                for b in stride(from: 0, through: 255, by: 17) {
                    let original = r << 16 | g << 8 | b
                    XCTAssertEqual(WheelPosition(rgb: original).rgb, original)
                }
            }
        }
        var wheel = WheelPosition(rgb: 0x00E5FF)
        wheel.move(x: 0, y: 0)
        XCTAssertEqual(wheel.rgb, 0xFFFFFF)
        wheel.move(x: -2, y: 0)
        XCTAssertEqual(wheel.rgb, 0x00FFFF)
        wheel.move(x: 1, y: 0)
        XCTAssertEqual(wheel.rgb, 0xFF0000)
        XCTAssertEqual(Pattern.parseHex("#00e5ff"), 0x00E5FF)
        XCTAssertNil(Pattern.parseHex("a"))
        XCTAssertNil(Pattern.parseHex("-12345"))
    }

    func testNoWriteOnRead() async throws {
        let snapshot = try await engine.run(.refresh)
        XCTAssertTrue(snapshot.connected)
        XCTAssertEqual(snapshot.live, .working)
        XCTAssertEqual(snapshot.level, 100)
        XCTAssertNil(snapshot.manual)
        XCTAssertEqual(try Data(contentsOf: settings), initial)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path))
        XCTAssertTrue(stub.writes.isEmpty)
    }

    func testTemporaryOverrideKeepsTrueAgentStatusAndExpires() async throws {
        let result = try await engine.run(.show(.done, seconds: 1))
        XCTAssertEqual(result.manual?.signal, .done)
        XCTAssertEqual(result.live, .working)
        XCTAssertEqual(stub.writes.last?.1, 1)
        XCTAssertEqual(try Data(contentsOf: settings), initial)
        try await Task.sleep(for: .milliseconds(1100))
        let after = try await engine.run(.refresh)
        XCTAssertNil(after.manual)
        XCTAssertEqual(after.live, .working)
        XCTAssertEqual(stub.writes.count, 1)
    }

    func testCancelManualReturnsToAuto() async throws {
        try await engine.run(.show(.waiting, seconds: 300))
        let result = try await engine.run(.base(.agent))
        XCTAssertNil(result.manual)
        XCTAssertEqual(stub.writes.last?.0, "off")
        XCTAssertEqual(stub.writes.last?.1, 0)
        XCTAssertEqual(result.mode, .agent)
    }

    func testPreserveSettingsAndBackup() async throws {
        try await engine.run(.brightness(32))
        let result = try await engine.run(.base(.battery))
        XCTAssertEqual(result.mode, .battery)
        XCTAssertEqual(result.level, 32)
        XCTAssertEqual(try Data(contentsOf: backup), initial)
        let obj = try read().object
        XCTAssertEqual((obj["unrelated"] as? [String: Int])?["favorite"], 23)
        let rows = try XCTUnwrap(obj["devices"] as? [JSONObject])
        XCTAssertEqual(rows[0]["unknown"] as? String, "keep")
        XCTAssertEqual(rows[0]["brightness"] as? Int, 126)
        XCTAssertEqual(rows[1]["extra"] as? Int, 9)
        XCTAssertTrue(stub.writes.isEmpty)
    }

    func testOffUsesOneWriteAndPreservesBrightness() async throws {
        try await engine.run(.brightness(37))
        let off = try await engine.run(.base(.off))
        XCTAssertEqual(off.mode, .off)
        XCTAssertEqual(stub.writes.count, 1)
        XCTAssertEqual(stub.writes.last?.0, "off")
        let auto = try await engine.run(.base(.agent))
        XCTAssertEqual(auto.level, 37)
        XCTAssertEqual(auto.mode, .agent)
    }

    func testRollbackOnWriteError() async throws {
        stub.failure = true
        do {
            try await engine.run(.base(.off))
            XCTFail("Write should fail")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: settings), initial)
    }

    func testSafeWithMissingAndMultipleCards() async throws {
        for count in [0, 2] {
            stub.count = count
            let snapshot = try await engine.run(.refresh)
            XCTAssertFalse(snapshot.connected)
            do {
                try await engine.run(.base(.off))
                XCTFail("Should require one card")
            } catch {}
            XCTAssertEqual(try Data(contentsOf: settings), initial)
        }
        XCTAssertTrue(stub.writes.isEmpty)
    }

    func testInvalidAndChangedPreferencesAreNeverOverwritten() throws {
        var prefs = try read()
        try prefs.configure([.idle: Pattern(0, .off)])
        try Data("[]".utf8).write(to: settings)
        XCTAssertThrowsError(try prefs.commit())
        XCTAssertThrowsError(try read())
        XCTAssertEqual(try Data(contentsOf: settings), Data("[]".utf8))
    }

    func testEditsAndDefaultRestoration() async throws {
        let sample = Pattern(0x55FF22, .wave, .slow)
        let result = try await engine.run(.edit(.working, sample))
        XCTAssertEqual(result.recipes[.working]?.pattern, sample)
        let entries = try XCTUnwrap(try read().object["agent_animations"] as? [String: JSONObject])
        for key in Signal.working
            .keys
        {
            XCTAssertEqual(entries[key]?["custom_program"] as? String, sample.program)
        }
        try await engine.run(.preset(.original))
        let restored = try XCTUnwrap(try read().object["agent_animations"] as? [String: JSONObject])
        XCTAssertEqual(Set(restored.keys), Set(["lid_open"]))
    }

    func testManualLightBrightnessDoesNotRenewDeadline() async throws {
        try await engine.run(.show(.working, seconds: 300))
        let updated = try await engine.run(.brightness(25))
        XCTAssertTrue(stub.writes.last?.0.hasPrefix("brightness 64\n") == true)
        XCTAssertLessThanOrEqual(stub.writes.last?.1 ?? 999, 300)
        XCTAssertEqual(updated.level, 25)
        XCTAssertEqual(updated.manual?.signal, .working)
    }

    func testCalibrationScopedAndReversible() async throws {
        let changed = try await engine.run(.calibrate(0x00E5FF, 0x009FFF))
        XCTAssertEqual(changed.matches[0x00E5FF], 0x009FFF)
        XCTAssertEqual(changed.recipes[.working]?.pattern.rgb, 0x00E5FF)
        XCTAssertTrue(try XCTUnwrap(changed.recipes[.working]?.source.contains("#009FFF")))
        XCTAssertEqual(changed.recipes[.waiting]?.source, Signal.waiting.original.program)
        XCTAssertEqual(changed.current.rgb, 0x009FFF)
        try await engine.run(.show(.working, seconds: 60))
        XCTAssertTrue(try XCTUnwrap(stub.writes.last?.0.contains("#009FFF")))
        let result = try await engine.run(.calibrate(0x00E5FF, 0x00E5FF))
        XCTAssertTrue(result.matches.isEmpty)
        XCTAssertTrue(try XCTUnwrap(result.recipes[.working]?.source.contains("#00E5FF")))
        XCTAssertTrue(try XCTUnwrap(stub.writes.last?.0.contains("#00E5FF")))
    }

    func testColorTestsReturnToBattery() async throws {
        try await engine.run(.base(.battery))
        let before = try Data(contentsOf: settings)
        try await engine.run(.testColor(nil))
        XCTAssertEqual(stub.writes.last?.0, ComparisonStrip.program)
        XCTAssertEqual(stub.writes.last?.1, 30)
        try await engine.run(.testColor(0x0047FF))
        XCTAssertEqual(stub.writes.last?.1, 10)
        let result = try await engine.run(.endTest)
        XCTAssertEqual(result.mode, .battery)
        XCTAssertEqual(try Data(contentsOf: settings), before)
        XCTAssertNil(result.manual)
    }

    func testOvernightAndFullDaySchedules() throws {
        var hours = QuietHours([
            "enabled": true, "start_minute": 23 * 60, "end_minute": 7 * 60, "weekdays": [0],
        ])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        func active(_ day: Int, _ hour: Int) -> Bool {
            hours.active(
                at: calendar.date(from: .init(year: 2026, month: 12, day: day, hour: hour))!,
                calendar: calendar
            )
        }
        XCTAssertFalse(active(14, 22))
        XCTAssertTrue(active(14, 23))
        XCTAssertTrue(active(15, 6))
        XCTAssertFalse(active(15, 7))
        XCTAssertFalse(active(15, 23))
        hours.end = hours.start
        XCTAssertTrue(active(15, 22))
        XCTAssertFalse(active(15, 23))
    }

    func testSuspendedAndDarkHoursBlockManualChanges() async throws {
        let hours = QuietHours(["enabled": true, "start_minute": 0, "end_minute": 0])
        try await engine.run(.saveSchedule(hours))
        do {
            try await engine.run(.testColor(nil))
            XCTFail()
        } catch {}
        do {
            try await engine.run(.show(.working, seconds: 30))
            XCTFail()
        } catch {}
        stub.enabled = false
        do {
            try await engine.run(.brightness(10))
            XCTFail()
        } catch {}
        XCTAssertTrue(stub.writes.isEmpty)
        XCTAssertTrue(try (read().object["dark_hours"] as? JSONObject)?["do_not_lose"] as? Bool == true)
    }
}

extension TunerTests {
    private func command(_ key: String) throws -> String {
        let raw = try XCTUnwrap(try read().object["agent_animations"] as? [String: JSONObject])
        return try XCTUnwrap(raw[key]?["custom_program"] as? String)
    }

    func testSessionCountsAndExpiryDoNotChangeTheLight() async throws {
        stub.mode = "blocked_error"
        stub.age = 3590
        stub.activeCount = 4
        stub.sessions = [
            .init(mode: "blocked_error", ageSeconds: 3590),
            .init(mode: "waiting_for_input", ageSeconds: 60),
            .init(mode: "tool_running", ageSeconds: 10),
            .init(mode: "long_task_progress", ageSeconds: 3),
        ]
        let state = try await engine.run(.refresh)
        XCTAssertEqual(state.live, .error)
        XCTAssertEqual(state.visibleCounts, [.error: 1, .waiting: 1, .working: 2])
        XCTAssertEqual(state.sessionTimeout, 3600)
        XCTAssertEqual(try XCTUnwrap(state.alertExpiry).timeIntervalSinceNow, 10, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(state.nextChange).timeIntervalSinceNow, 10, accuracy: 1)
        XCTAssertEqual(try Data(contentsOf: settings), initial)
        XCTAssertTrue(stub.writes.isEmpty)
    }

    func testSessionExpiryFollowsAgentListPreference() async throws {
        var object = try read().object
        object["agent_list"] = ["session_timeout_seconds": 600, "idle_timeout_seconds": 1800]
        try JSONSerialization.data(withJSONObject: object).write(to: settings)
        stub.mode = "waiting_for_input"
        stub.age = 580
        stub.origin = "Codex CLI"
        stub.sessions = [.init(mode: "waiting_for_input", ageSeconds: 580)]
        let state = try await engine.run(.refresh)
        XCTAssertEqual(state.sessionTimeout, 600)
        XCTAssertEqual(try XCTUnwrap(state.alertExpiry).timeIntervalSinceNow, 20, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(state.nextChange).timeIntervalSinceNow, 20, accuracy: 1)
        XCTAssertTrue(stub.writes.isEmpty)
    }

    func testOnlyLocalCodexAlertsShowAnExpiryEstimate() async throws {
        stub.mode = "blocked_error"
        stub.origin = "Codex UI · Remote"
        let forwarded = try await engine.run(.refresh)
        XCTAssertNil(forwarded.alertExpiry)
        stub.origin = nil
        let unknown = try await engine.run(.refresh)
        XCTAssertNil(unknown.alertExpiry)
        stub.origin = "Codex UI"
        stub.mode = "working"
        let working = try await engine.run(.refresh)
        XCTAssertNil(working.alertExpiry)
        stub.mode = "blocked_error"
        stub.age = 20
        let updated = try await engine.run(.refresh)
        XCTAssertEqual(try XCTUnwrap(updated.alertExpiry).timeIntervalSinceNow, 3580, accuracy: 1)
        XCTAssertEqual(updated.nextChange, updated.alertExpiry)
        XCTAssertTrue(stub.writes.isEmpty)
    }

    func testAutoOffDeadlineFollowsTheLastAgent() async throws {
        stub.activeCount = 0
        stub.mode = "completed"
        stub.age = 1180
        let first = try await engine.run(.saveAutoOff(AutoOff(seconds: 1800)))
        XCTAssertFalse(first.inactiveDark)
        XCTAssertEqual(try XCTUnwrap(first.autoOffAt).timeIntervalSinceNow, 620, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(first.nextChange).timeIntervalSinceNow, 20, accuracy: 1)
        stub.mode = "idle_ready"
        stub.recentAge = 1240
        let idle = try await engine.run(.refresh)
        XCTAssertEqual(idle.current, first.current)
        XCTAssertEqual(try XCTUnwrap(idle.autoOffAt).timeIntervalSinceNow, 560, accuracy: 1)
        stub.recentAge = 1801
        let asleep = try await engine.run(.refresh)
        XCTAssertTrue(asleep.inactiveDark)
        XCTAssertEqual(asleep.current.effect, .off)
        XCTAssertNil(asleep.autoOffAt)
        stub.activeCount = 1
        for state in ["waiting_for_input", "working", "blocked_error"] {
            stub.mode = state
            let active = try await engine.run(.refresh)
            XCTAssertFalse(active.timed)
            XCTAssertNotEqual(active.current.effect, .off)
        }
        XCTAssertTrue(stub.writes.isEmpty)
    }

    func testTimerPreservesExternalPrograms() async throws {
        var prefs = try read()
        let custom: JSONObject = ["style": "custom", "custom_program": "#AB00FF 120ms cosine"]
        prefs.object["agent_animations"] = ["completed": custom]
        try prefs.commit()
        let original = try Data(contentsOf: settings)
        do {
            try await engine.run(.setAutoOffDelay(1800))
            XCTFail("A third-party completion light must not be replaced.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Done"))
        }
        XCTAssertEqual(try Data(contentsOf: settings), original)
        XCTAssertTrue(stub.writes.isEmpty)
    }

    func testThirtyMinuteTimerSurvivesStatusTransition() async throws {
        try await engine.run(.edit(.idle, Pattern(0x9A64FF, .breathe, .slow)))
        try await engine.run(.calibrate(0x00E5FF, 0x0087FF))
        try await engine.run(.base(.battery))
        try await engine.run(.brightness(16))
        let before = try XCTUnwrap(try read().object["devices"] as? [JSONObject])
        let dashboard = try await engine.run(.saveAutoOff(AutoOff(seconds: 1800)))
        XCTAssertEqual(dashboard.mode, .battery)
        XCTAssertEqual(dashboard.level, 16)
        XCTAssertEqual(dashboard.autoOff.label, "30 min")
        XCTAssertEqual(try command("completed"), "#0087FF 60s none\nrepeat 30\noff")
        XCTAssertEqual(try command("completed"), try command("idle_ready"))
        XCTAssertEqual(try command("completed"), try command("unknown"))
        XCTAssertFalse(try command("working").contains("repeat 30"))
        XCTAssertEqual(dashboard.recipes[.idle]?.pattern, Pattern(0x9A64FF, .breathe, .slow))
        XCTAssertTrue(stub.writes.isEmpty)
        let after = try XCTUnwrap(try read().object["devices"] as? [JSONObject])
        XCTAssertTrue(NSArray(array: before).isEqual(to: after))
        let reopened = Engine(transport: stub, file: settings, backup: backup, suite: suite)
        let reloaded = try await reopened.run(.refresh)
        XCTAssertEqual(reloaded.autoOff, AutoOff(seconds: 1800))
        XCTAssertEqual(reloaded.recipes[.idle]?.pattern.rgb, 0x9A64FF)
        _ = try await reopened.run(.saveAutoOff(AutoOff()))
        XCTAssertEqual(try command("idle_ready"), Pattern(0x9A64FF, .breathe, .slow).program)
        XCTAssertEqual(try command("completed"), Pattern(0x0087FF, .solid).program)
    }

    func testTimerDoesNotCutOffManualStatus() async throws {
        try await engine.run(.saveAutoOff(AutoOff(seconds: 0)))
        XCTAssertEqual(try command("completed"), "off")
        XCTAssertEqual(try command("idle_ready"), "off")
        try await engine.run(.show(.done, seconds: 3600))
        XCTAssertEqual(stub.writes.last?.1, 3600)
        XCTAssertEqual(stub.writes.last?.0, Signal.done.original.program)
        try await engine.run(.setAutoOffDelay(600))
        XCTAssertEqual(stub.writes.count, 1)
        XCTAssertEqual(try command("completed"), "#00E5FF 60s none\nrepeat 10\noff")
        try await engine.run(.base(.agent))
        XCTAssertEqual(stub.writes.last?.1, 0)
    }

    func testTimerRemainsLinkedAfterEditsAndPresets() async throws {
        try await engine.run(.saveAutoOff(AutoOff(seconds: 1800, light: .idle)))
        try await engine.run(.edit(.idle, Pattern(0xFFFFFF, .scan, .slow)))
        try await engine.run(.calibrate(0xFFFFFF, 0x4362FF))
        XCTAssertEqual(try command("completed"), try command("idle_ready"))
        XCTAssertTrue(try command("completed").contains("#4362FF"))
        let result = try await engine.run(.setAutoOffDelay(91))
        XCTAssertEqual(result.autoOff, AutoOff(seconds: 91, light: .idle))
        XCTAssertEqual(try command("completed"), try Pattern(0x4362FF, .scan, .slow).timedProgram(seconds: 91))
        for preset in Palette.allCases {
            let snapshot = try await engine.run(.preset(preset))
            XCTAssertEqual(try command("completed"), try command("idle_ready"))
            XCTAssertEqual(snapshot.recipes[.idle]?.pattern, preset.pattern(.idle))
            XCTAssertEqual(snapshot.recipes[.done]?.pattern, preset.pattern(.done))
        }
    }

    func testInvalidTimerAndPreviewAreSafe() async throws {
        for value in [AutoOff(seconds: -1), AutoOff(seconds: 14401), AutoOff(seconds: 10, light: .error)] {
            do {
                try await engine.run(.saveAutoOff(value))
                XCTFail()
            } catch {}
            XCTAssertEqual(try Data(contentsOf: settings), initial)
        }
        try await engine.run(.base(.battery))
        let start = try Data(contentsOf: settings)
        try await engine.run(.previewAutoOff(.done))
        XCTAssertEqual(stub.writes.last?.0, "#00E5FF 5s none\noff")
        XCTAssertEqual(stub.writes.last?.1, 8)
        let finished = try await engine.run(.endTest)
        XCTAssertEqual(finished.mode, .battery)
        XCTAssertEqual(try Data(contentsOf: settings), start)
    }

    func testObservedAndOutputColorsRemainSeparate() async throws {
        let cyan = ComparisonStrip.original
        let measured = try await engine.run(.recordAppearance(cyan, 0x12D38A))
        XCTAssertEqual(measured.observations[cyan], 0x12D38A)
        let estimate = try XCTUnwrap(measured.matches[cyan])
        XCTAssertEqual(estimate & 255, 255)
        XCTAssertLessThan((estimate >> 8) & 255, 229)
        XCTAssertFalse(try XCTUnwrap(measured.recipes[.done]?.source.contains("#12D38A")))
        let manual = try await engine.run(.calibrate(cyan, ComparisonStrip.row[6]))
        XCTAssertEqual(manual.matches[cyan], 0x0087FF)
        XCTAssertEqual(manual.observations[cyan], 0x12D38A)
        try await engine.run(.referenceTest(cyan))
        XCTAssertEqual(stub.writes.last?.0, Pattern(cyan, .solid).program)
        XCTAssertEqual(stub.writes.last?.1, 45)
        try await engine.run(.endTest)
        try await engine.run(.testColor(nil))
        XCTAssertEqual(
            stub.writes.last?.0,
            "0:#FFFFFF 1:#C1D2FF 2:#829AFF 3:#4362FF 4:#00E5FF 5:#00B6FF 6:#0087FF 7:#0058FF 240ms ease"
        )
        XCTAssertEqual(ComparisonStrip.target(at: 3), 0xFFFFFF)
        XCTAssertEqual(ComparisonStrip.target(at: 6), cyan)
    }
}

extension TunerTests {
    private func guide() throws -> GuidedCalibration {
        GuidedCalibration(card: try XCTUnwrap(stub.read().card), matches: try read().matches)
    }

    func testGuideRequiresAnExplicitChoiceInEachGroup() throws {
        var setup = try guide()
        XCTAssertFalse(setup.isComplete)
        for index in [-1, 0, 2, 8] { setup.select(index) }
        XCTAssertEqual(setup.leftIndex, 2)
        XCTAssertNil(setup.rightIndex)
        XCTAssertThrowsError(try setup.previewProgram())
        setup.select(5)
        XCTAssertTrue(setup.isComplete)
        let preview = try setup.previewProgram()
        for index in 0..<8 {
            let color = index < 2 ? ComparisonStrip.row[index == 0 ? 2 : 5] : 0
            let code = Pattern(color, .solid).hex
            XCTAssertTrue(preview.contains("\(index):\(code)"))
        }
    }

    func testPreviewAndSaveAreSeparateTransactions() async throws {
        let before = try Data(contentsOf: settings)
        let first = try await engine.run(.refresh)
        XCTAssertTrue(first.matches.isEmpty && first.observations.isEmpty)
        XCTAssertTrue(stub.writes.isEmpty)
        var setup = try guide()
        try await engine.run(.guide(setup, .compare))
        XCTAssertEqual(stub.writes.last?.0, ComparisonStrip.program)
        XCTAssertEqual(stub.writes.last?.1, 90)
        setup.select(1)
        setup.select(5)
        let preview = try await engine.run(.guide(setup, .preview))
        XCTAssertEqual(preview.manual?.guideID, setup.id)
        XCTAssertEqual(stub.writes.last?.0, try setup.previewProgram())
        XCTAssertEqual(stub.writes.last?.1, 45)
        XCTAssertEqual(try Data(contentsOf: settings), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path))
        let result = try await engine.run(.guide(setup, .save))
        XCTAssertEqual(
            result.matches,
            [
                ComparisonStrip.white: ComparisonStrip.row[1],
                ComparisonStrip.original: ComparisonStrip.row[5],
            ])
        XCTAssertEqual(try read().matches, result.matches)
        XCTAssertNil(result.manual)
        XCTAssertEqual(stub.writes.last?.1, 0)
        XCTAssertEqual(try Data(contentsOf: backup), before)
        XCTAssertEqual(try read().device(try XCTUnwrap(stub.read().card))["extra"] as? Int, 9)
    }

    func testCancellingAndRetryingPreserveExistingMatches() async throws {
        try await engine.run(.calibrate(ComparisonStrip.original, 0x00ABFE))
        let saved = try Data(contentsOf: settings)
        var setup = try guide()
        try await engine.run(.guide(setup, .compare))
        setup.select(3)
        setup.select(4)
        try await engine.run(.guide(setup, .preview))
        try await engine.run(.guide(setup, .compare))
        let cancelled = try await engine.run(.guide(setup, .cancel))
        XCTAssertNil(cancelled.manual)
        XCTAssertEqual(cancelled.matches, [ComparisonStrip.original: 0x00ABFE])
        XCTAssertEqual(try Data(contentsOf: settings), saved)
        try await engine.run(.show(.waiting, seconds: 300))
        let writes = stub.writes.count
        let latest = try await engine.run(.guide(setup, .cancel))
        XCTAssertEqual(latest.manual?.signal, .waiting)
        XCTAssertEqual(stub.writes.count, writes)
        do {
            try await engine.run(.guide(setup, .compare))
            XCTFail("Do not interrupt another light")
        } catch {}
    }

    func testSetupRejectsDisconnectedReplacedOrUnsupportedCards() async throws {
        var setup = try guide()
        setup.select(1)
        setup.select(6)
        for (model, count, connection) in [
            ("SidePulse Dot", 2, "drive"),
            ("SidePulse Pro", 2, "drive"),
            ("SidePulse Pro", nil, "drive"),
            ("SidePulse Pro", 8, "serial"),
        ] as [(String, Int?, String)] {
            stub.deviceModel = model
            stub.lightCount = count
            stub.connection = connection
            let state = try await engine.run(.refresh)
            XCTAssertFalse(state.connected)
            do {
                try await engine.run(.guide(setup, .compare))
                XCTFail("Unsupported hardware")
            } catch {}
            do {
                try await engine.run(.brightness(55))
                XCTFail("Unsupported hardware")
            } catch {}
        }
        stub.connection = "drive"
        stub.deviceID = "sidepulse:another"
        do {
            try await engine.run(.guide(setup, .save))
            XCTFail("Card was replaced")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: settings), initial)
        XCTAssertTrue(stub.writes.isEmpty)
    }

    func testSetupRespectsChangesFromAnotherEditorAndFailedWrites() async throws {
        var old = try guide()
        old.select(2)
        old.select(6)
        try await engine.run(.calibrate(ComparisonStrip.original, 0x00C0F0))
        let before = try Data(contentsOf: settings)
        do {
            try await engine.run(.guide(old, .save))
            XCTFail("A newer choice is available")
        } catch {}
        var current = try guide()
        current.select(1)
        current.select(7)
        try await engine.run(.guide(current, .preview))
        stub.failure = true
        do {
            try await engine.run(.guide(current, .save))
            XCTFail("Write should fail")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: settings), before)
    }

    func testUnchangedReferenceColorsRequireNoCorrection() async throws {
        var setup = try guide()
        setup.select(0)
        setup.select(4)
        let result = try await engine.run(.guide(setup, .save))
        XCTAssertTrue(result.matches.isEmpty)
        XCTAssertEqual(try Data(contentsOf: settings), initial)
        XCTAssertTrue(stub.writes.isEmpty)
    }
}

extension TunerTests {
    func testPaletteIncludesEveryEditableStatusOnce() throws {
        let custom = [0x345678, 0xA50B56, 0x890123, 0x197BA2, 0x159031]
        var recipes = Dictionary(
            uniqueKeysWithValues: zip(Signal.allCases, custom).map {
                ($0.0, Recipe(Pattern($0.1, .solid)))
            })
        for full in [true, false] {
            let colors = CalibrationPalette.targets(recipes: recipes, full: full)
            XCTAssertEqual(colors.prefix(2), [ComparisonStrip.white, ComparisonStrip.original])
            XCTAssertEqual(Set(colors).count, 8)
            XCTAssertTrue(Set(custom).isSubset(of: Set(colors)))
        }
        recipes[.idle] = recipes[.working]
        recipes[.waiting] = Recipe(Pattern(0x102238, .off))
        recipes[.error] = Recipe(Pattern(0x302244, .wave), external: true)
        let short = CalibrationPalette.targets(recipes: recipes, full: false)
        XCTAssertEqual(short, [ComparisonStrip.white, ComparisonStrip.original, custom[1], custom[4]])
        XCTAssertTrue(Set(short).isSubset(of: Set(CalibrationPalette.targets(recipes: recipes, full: true))))
    }

    func testFourDistinctCandidatesStartWithExistingOutput() {
        for target in CalibrationPalette.standards + [
            0x101010, 0x123456, 0x000001, 0xFF0000, 0x00FF00, 0x0000FF,
        ] {
            for current in [target, 0xABCDFF] {
                let values = CalibrationPalette.candidates(target: target, current: current)
                XCTAssertEqual(Set(values).count, 4)
                XCTAssertEqual(values.count, 4)
                XCTAssertEqual(values.first, current)
                XCTAssertTrue(values.allSatisfy { (0...0xFFFFFF).contains($0) })
            }
        }
    }

    func testFullGuidePreservesKeptPairAndEditsOnlyChosenColors() async throws {
        try await engine.run(.calibrate(0x30D158, 0x1DB855))
        let before = try Data(contentsOf: settings)
        let current = try read().matches
        var setup = GuidedCalibration(card: try XCTUnwrap(stub.read().card), matches: current, full: true)
        XCTAssertEqual(setup.pairCount, 4)
        setup.forward()
        XCTAssertEqual(setup.pair, 0)
        for pair in 0..<4 {
            try await engine.run(.guide(setup, .compare))
            XCTAssertEqual(setup.pair, pair)
            XCTAssertEqual(stub.writes.last?.0, setup.comparisonProgram)
            XCTAssertEqual(try Data(contentsOf: settings), before)
            if pair == 1 {
                XCTAssertTrue(setup.comparisonProgram.contains("0:#1DB855"))
                setup.keepPair()
            } else {
                setup.select(1)
                setup.select(5)
            }
            setup.forward()
        }
        XCTAssertTrue(setup.isComplete)
        setup.back()
        XCTAssertEqual(setup.pair, 2)
        XCTAssertEqual(setup.rightIndex, 5)
        setup.select(4)
        setup.forward()
        try await engine.run(.guide(setup, .preview))
        XCTAssertEqual(try Data(contentsOf: settings), before)
        let saved = try await engine.run(.guide(setup, .save))
        XCTAssertEqual(saved.matches[0x30D158], current[0x30D158])
        XCTAssertNil(saved.matches[0xFFB11C])
        XCTAssertNil(saved.matches[0x458BFF])
        XCTAssertEqual(saved.matches.count, 6)
    }
}

extension TunerTests {
    func testServiceSnapshotDecodesWireKeysAndPreservesDeviceIdentifiers() throws {
        let response = Data(
            """
            {"ok":true,"devices":[{"root":"/Volumes/Pro","target":"/Volumes/Pro/LEDS.LED",
            "device_id":"card_with_underscores","model":"SidePulse Pro","version":"test",
            "connection":"drive","led_count":8}],
            "snapshot":{"aggregate":{"mode":"blocked_error","active_count":2,
            "representative":{"provider":"codex","origin":"Codex UI","age_seconds":7.5}},
            "statuses":[{"mode":"blocked_error","age_seconds":7.5}],
            "stale_statuses":[{"mode":"completed","age_seconds":1234}]},
            "outputs_enabled":true,"output_errors":{"card_with_underscores":"Example"},
            "runtime":{"battery":{"percent":44,"is_charging":true,"is_charged":false,"is_plugged":true}}}
            """.utf8)
        let state = try MonitorState.decode(response)
        let card = try XCTUnwrap(state.card)
        XCTAssertEqual(card.deviceId, "card_with_underscores")
        XCTAssertEqual(state.outputErrors[card.deviceId], "Example")
        XCTAssertTrue(state.outputsEnabled)
        XCTAssertEqual(state.live, .error)
        XCTAssertEqual(state.snapshot.aggregate.activeCount, 2)
        XCTAssertEqual(state.snapshot.aggregate.representative?.ageSeconds, 7.5)
        XCTAssertEqual(state.snapshot.statuses?.first?.ageSeconds, 7.5)
        XCTAssertEqual(state.snapshot.staleStatuses?.first?.ageSeconds, 1234)
        XCTAssertEqual(state.runtime?.battery?.isCharging, true)
    }
}

extension TunerTests {
    func testRollbackNeverReplacesAnotherEditorsNewerSettings() throws {
        var prefs = try read()
        try prefs.configure([.idle: Pattern(0x66AAFF, .wave)])
        let otherWrite = Data(#"{"agent_animations":{},"other_editor":true}"#.utf8)
        XCTAssertThrowsError(
            try prefs.commit {
                try otherWrite.write(to: settings, options: .atomic)
                throw TunerError("Simulated transport failure")
            })
        XCTAssertEqual(try Data(contentsOf: settings), otherWrite)
        XCTAssertEqual(try Data(contentsOf: backup), initial)
    }
}

extension TunerTests {
    func testMissingOrMalformedBatteryFollowsAgentOutput() async throws {
        let withoutBattery = try await engine.run(.base(.battery))
        XCTAssertEqual(withoutBattery.mode, .battery)
        XCTAssertEqual(withoutBattery.current, Signal.working.original)
        XCTAssertEqual(withoutBattery.samples, Signal.working.original.effect.sample)
        for bad in [Double.nan, .infinity, 1e100, -1, 101] {
            stub.battery = .init(percent: bad, isCharging: true, isCharged: false, isPlugged: true)
            let result = try await engine.run(.refresh)
            XCTAssertNil(result.battery)
            XCTAssertFalse(result.charging)
            XCTAssertEqual(result.current, Signal.working.original)
        }
        XCTAssertTrue(stub.writes.isEmpty)
    }

    func testBatteryPreviewMatchesServiceWhenChargingOrCharged() async throws {
        stub.battery = .init(percent: 12.5, isCharging: true, isCharged: false, isPlugged: true)
        let low = try await engine.run(.base(.battery))
        XCTAssertEqual(low.current.rgb, 0x80FFC8)
        XCTAssertTrue(low.charging)
        stub.battery = .init(percent: 96, isCharging: false, isCharged: true, isPlugged: true)
        let full = try await engine.run(.refresh)
        XCTAssertEqual(full.current.rgb, 0x00FF66)
        XCTAssertEqual(full.battery, 96)
        XCTAssertEqual(full.samples, [Double](repeating: 1, count: 8))
        XCTAssertFalse(full.charging)
    }

    /// SidePulse turns inline patterns into named .LED files when it saves an unrelated preference.
    private func simulateServiceSave() throws {
        let directory = folder.appendingPathComponent("animations")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var data = try read().object.filter { !$0.key.hasPrefix("tuner_") }
        var entries = try XCTUnwrap(data["agent_animations"] as? [String: JSONObject])
        var library = data["custom_agent_animations"] as? [String: JSONObject] ?? [:]
        for (key, entry) in entries where entry["style"] as? String == "custom" {
            let source = try XCTUnwrap(entry["custom_program"] as? String)
            let filename = key + ".LED"
            let id = "custom:" + key
            try Data((source + "\n").utf8).write(to: directory.appendingPathComponent(filename))
            library[id] = ["name": key, "file": filename]
            entries[key] = ["style": id, "custom_program": ""]
        }
        data["agent_animations"] = entries
        data["custom_agent_animations"] = library
        data["unrelated"] = ["favorite": 42]
        try JSONSerialization.data(withJSONObject: data).write(to: settings, options: .atomic)
    }

    func testOfficialSavePreservesCalibrationTimerAndEditablePatterns() async throws {
        let edited = Pattern(0x82A844, .scan, .slow)
        try await engine.run(.edit(.working, edited))
        try await engine.run(.recordAppearance(0xFFFFFF, 0xABAA88))
        try await engine.run(.calibrate(edited.rgb, 0x987654))
        let before = try await engine.run(.saveAutoOff(AutoOff(seconds: 850, light: .idle)))
        try simulateServiceSave()
        let normalized = try Data(contentsOf: settings)
        let reopened = Engine(transport: stub, file: settings, backup: backup, suite: suite)
        let restored = try await reopened.run(.refresh)
        XCTAssertEqual(restored.matches, before.matches)
        XCTAssertEqual(restored.observations, before.observations)
        XCTAssertEqual(restored.autoOff, before.autoOff)
        XCTAssertEqual(restored.recipes, before.recipes)
        XCTAssertEqual(try Data(contentsOf: settings), normalized)
        try await reopened.run(.brightness(50))
        let saved = try read().object
        XCTAssertEqual((saved["unrelated"] as? [String: Int])?["favorite"], 42)
        let entries = try XCTUnwrap(saved["agent_animations"] as? [String: JSONObject])
        XCTAssertEqual(entries["working"]?["style"] as? String, "custom:working")
        XCTAssertEqual(entries["completed"]?["style"] as? String, "custom:completed")
        let result = try await reopened.run(.setAutoOffDelay(300))
        XCTAssertEqual(result.autoOff, AutoOff(seconds: 300, light: .idle))
        XCTAssertEqual(try command("completed"), try command("idle_ready"))
        XCTAssertTrue(stub.writes.isEmpty)
    }

    func testModifiedExternalProgramNeverRecoversAnOldTimer() async throws {
        try await engine.run(.saveAutoOff(AutoOff(seconds: 900)))
        try simulateServiceSave()
        let vendorFile = folder.appendingPathComponent("animations/completed.LED")
        let newer = Data("#AB00FF 120ms cosine\n".utf8)
        try newer.write(to: vendorFile)
        let normalized = try Data(contentsOf: settings)
        let result = try await engine.run(.refresh)
        XCTAssertNil(result.autoOff.seconds)
        XCTAssertTrue(result.recipes[.done]?.isExternal == true)
        XCTAssertTrue(result.recipes[.idle]?.isExternal == true)
        do {
            try await engine.run(.setAutoOffDelay(60))
            XCTFail("An external timer program must remain unchanged.")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: vendorFile), newer)
        XCTAssertEqual(try Data(contentsOf: settings), normalized)
    }

    func testVendorChangeToAnyWorkingAliasCancelsRecovery() async throws {
        try await engine.run(.edit(.working, Pattern(0x0087FF, .scan)))
        try simulateServiceSave()
        let changed = folder.appendingPathComponent("animations/tool_running.LED")
        try Data("#AA22AA\n".utf8).write(to: changed)
        let state = try await engine.run(.refresh)
        XCTAssertTrue(state.recipes[.working]?.isExternal == true)
        XCTAssertTrue(stub.writes.isEmpty)
    }

    func testInlineAliasConflictsAreNeverOverwrittenByAutomaticChanges() async throws {
        let cyan = ComparisonStrip.original
        try await engine.run(.edit(.working, Pattern(cyan, .wave)))
        var settingsFile = try read()
        var entries = try XCTUnwrap(settingsFile.object["agent_animations"] as? [String: JSONObject])
        let other: JSONObject = ["style": "custom", "custom_program": "#123456 100ms cosine"]
        entries["tool_running"] = other
        entries["idle_ready"] = ["style": "default"]
        entries["unknown"] = other
        settingsFile.object["agent_animations"] = entries
        try settingsFile.commit()
        let result = try await engine.run(.calibrate(cyan, 0x0099FF))
        XCTAssertTrue(result.recipes[.working]?.isExternal == true)
        XCTAssertTrue(result.recipes[.idle]?.isExternal == true)
        let updated = try XCTUnwrap(try read().object["agent_animations"] as? [String: JSONObject])
        for key in ["tool_running", "unknown", "working", "idle_ready"] {
            XCTAssertTrue(NSDictionary(dictionary: try XCTUnwrap(updated[key])).isEqual(to: entries[key]!))
        }
        let before = try Data(contentsOf: settings)
        do {
            try await engine.run(.setAutoOffDelay(60))
            XCTFail("An external alias prevents an automatic timer change.")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: settings), before)
    }

    func testLegacyFirstRefreshRecoversOwnedPatternsWithMissingAliases() async throws {
        let pattern = Pattern(0x0077AD, .wave, .slow)
        var prefs = try read()
        try prefs.configure([.working: pattern])
        try prefs.match(pattern.rgb, to: 0x0066AA)
        try prefs.setAutoOff(AutoOff(seconds: 750))
        var entries = try XCTUnwrap(prefs.object["agent_animations"] as? [String: JSONObject])
        for key in ["tool_running", "long_task_progress", "unknown"] { entries.removeValue(forKey: key) }
        prefs.object["agent_animations"] = entries
        try prefs.commit()
        let original = try Data(contentsOf: settings)
        let first = try await engine.run(.refresh)
        XCTAssertEqual(first.recipes[.working]?.isExternal, false)
        XCTAssertEqual(try Data(contentsOf: settings), original)
        try simulateServiceSave()
        let reopened = Engine(transport: stub, file: settings, backup: backup, suite: suite)
        let restored = try await reopened.run(.refresh)
        XCTAssertEqual(restored.recipes, first.recipes)
        XCTAssertEqual(restored.matches, first.matches)
        XCTAssertEqual(restored.autoOff, first.autoOff)
        XCTAssertTrue(stub.writes.isEmpty)
    }

    func testIndependentCalibrationSurvivesExternalReplacementAndCanBeReset() async throws {
        let white = ComparisonStrip.white
        try await engine.run(.edit(.working, Pattern(0x0123FF, .solid)))
        let original = try await engine.run(.recordAppearance(white, 0xABAA88))
        try simulateServiceSave()
        let changed = folder.appendingPathComponent("animations/working.LED")
        try Data("#FFAA22\n".utf8).write(to: changed)
        let restored = try await engine.run(.refresh)
        XCTAssertEqual(restored.matches, original.matches)
        XCTAssertEqual(restored.observations, original.observations)
        XCTAssertTrue(restored.recipes[.working]?.isExternal == true)
        try await engine.run(.calibrate(white, white))
        try simulateServiceSave()
        let reset = try await engine.run(.refresh)
        XCTAssertTrue(reset.matches.isEmpty)
        XCTAssertEqual(reset.observations, original.observations)
        XCTAssertEqual(try String(contentsOf: changed, encoding: .utf8), "#FFAA22\n")
    }

    func testConcurrentVendorProgramEditPreventsReplacingItsReference() async throws {
        try await engine.run(.edit(.working, Pattern(0x0087FF, .scan)))
        let saved = try read().tuningProfile
        try simulateServiceSave()
        let normalized = try Data(contentsOf: settings)
        var pending = try read()
        pending.recover(saved)
        XCTAssertFalse(pending.recipe(.working).isExternal)
        try pending.configure([.working: Pattern(0xFF2233, .solid)])
        let changed = folder.appendingPathComponent("animations/working.LED")
        let vendor = Data("#AABB33\n".utf8)
        try vendor.write(to: changed)
        XCTAssertThrowsError(try pending.commit())
        XCTAssertEqual(try Data(contentsOf: changed), vendor)
        XCTAssertEqual(try Data(contentsOf: settings), normalized)
    }

    func testFailedWriteDoesNotStoreNewCalibrationLocally() async throws {
        let cyan = ComparisonStrip.original
        try await engine.run(.calibrate(cyan, 0x0087FF))
        try await engine.run(.show(.working, seconds: 300))
        stub.failure = true
        do {
            try await engine.run(.calibrate(cyan, 0x00B6FF))
            XCTFail("A failed light command should roll back the edit.")
        } catch {}
        try simulateServiceSave()
        let reopened = Engine(transport: stub, file: settings, backup: backup, suite: suite)
        let restored = try await reopened.run(.refresh)
        XCTAssertEqual(restored.matches[cyan], 0x0087FF)
    }

    func testRecoveredMetadataDoesNotCrossCardsOrResurrectExplicitResets() async throws {
        let cyan = ComparisonStrip.original
        try await engine.run(.calibrate(cyan, 0x00ABFF))
        try await engine.run(.saveAutoOff(AutoOff(seconds: 300)))
        try simulateServiceSave()
        stub.deviceID = "sidepulse:other"
        let unrelated = try await engine.run(.refresh)
        XCTAssertTrue(unrelated.matches.isEmpty)
        XCTAssertNil(unrelated.autoOff.seconds)
        stub.deviceID = "sidepulse:sample"
        try await engine.run(.calibrate(cyan, cyan))
        try await engine.run(.setAutoOffDelay(nil))
        try simulateServiceSave()
        let reset = try await engine.run(.refresh)
        XCTAssertTrue(reset.matches.isEmpty)
        XCTAssertNil(reset.autoOff.seconds)
        XCTAssertEqual(reset.recipes[.working]?.pattern.rgb, cyan)
        XCTAssertFalse(reset.recipes[.working]?.isExternal == true)
    }
}

extension TunerTests {
    func testRestoredVendorDefaultShowsTheProgramActuallySent() async throws {
        let cyan = ComparisonStrip.original
        let adjusted = try await engine.run(.calibrate(cyan, 0x0099FF))
        XCTAssertEqual(adjusted.current.rgb, 0x0099FF)
        try simulateServiceSave()
        var prefs = try read()
        var entries = try XCTUnwrap(prefs.object["agent_animations"] as? [String: JSONObject])
        for key in Signal.working.keys { entries[key] = ["style": "default"] }
        prefs.object["agent_animations"] = entries
        try prefs.commit()
        let reset = try await engine.run(.refresh)
        XCTAssertEqual(reset.matches[cyan], 0x0099FF)
        XCTAssertEqual(reset.current, Signal.working.original)
        let manual = try await engine.run(.show(.working, seconds: 60))
        XCTAssertEqual(manual.current, reset.current)
        XCTAssertEqual(stub.writes.last?.0, manual.current.program)
    }

    func testNegativeCompletionAgeDoesNotScheduleAnUnboundedDelay() async throws {
        stub.mode = "completed"
        stub.age = -1e100
        let snapshot = try await engine.run(.refresh)
        XCTAssertNil(snapshot.nextChange)
        XCTAssertTrue(stub.writes.isEmpty)
    }

    func testCalibrationDoesNotApplyTwiceToAManualPreview() async throws {
        let cyan = ComparisonStrip.original
        try await engine.run(.calibrate(cyan, 0x0099FF))
        try await engine.run(.calibrate(0x0099FF, 0x0066FF))
        let shown = try await engine.run(.show(.working, seconds: 60))
        XCTAssertEqual(shown.current.rgb, 0x0099FF)
        XCTAssertEqual(stub.writes.last?.0, shown.current.program)
        let preview = try await engine.run(.preview(.working, Signal.working.original))
        XCTAssertEqual(preview.current, shown.current)
        XCTAssertEqual(stub.writes.last?.0, preview.current.program)
    }
}
