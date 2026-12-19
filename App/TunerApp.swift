import AppKit
import SwiftUI
import WidgetKit

@main
struct TunerApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycle.self) private var lifecycle

    var body: some Scene {
        Window("SidePulse Tuner", id: "tuner") {
            TunerView()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .help) {
                Button("Add Control Center Buttons") { WindowCoordinator.present(.controls) }
            }
            CommandMenu("Lights") {
                Button("Auto-Off…") { WindowCoordinator.present(.autoOff) }.keyboardShortcut("t")
                Divider()
                Button("Follow Agents") { PanelModel.shared.set(.base(.agent)) }.keyboardShortcut("1")
                Button("Battery Level") { PanelModel.shared.set(.base(.battery)) }.keyboardShortcut("2")
                Button("Lights Off") { PanelModel.shared.set(.base(.off)) }.keyboardShortcut("0")
                Divider()
                ForEach(Signal.allCases) { signal in
                    Button("Show " + signal.title) { PanelModel.shared.show(signal) }
                }
                Divider()
                Button("Refresh") { PanelModel.shared.refresh() }.keyboardShortcut("r")
            }
        }
        Settings {
            TunerSettings()
        }
        .windowResizability(.contentSize)
    }
}

enum MenuPreference {
    static let key = "showTunerInMenuBar"
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }
}

@MainActor
final class AppLifecycle: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_: Notification) {
        TunerStatusItem.shared.setVisible(MenuPreference.enabled)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        !MenuPreference.enabled
    }

    func applicationDidBecomeActive(_: Notification) {
        PanelModel.shared.refresh()
    }
}

@MainActor
enum WindowCoordinator {
    static var openWindow: OpenWindowAction?
    static var openSettings: OpenSettingsAction?
    private static var errorAlert: NSAlert?

    static func present(_ sheet: TunerSheet) {
        show()
        if PanelModel.shared.sheet == nil { PanelModel.shared.sheet = sheet }
    }

    /// A menu command can fail while the editor is closed or a Settings sheet is open.
    static func report(_ message: String) {
        if let errorAlert {
            errorAlert.informativeText = message
            return
        }
        let alert = NSAlert()
        alert.messageText = "SidePulse Tuner"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        errorAlert = alert
        NSApp.activate()
        if var owner = NSApp.keyWindow ?? NSApp.mainWindow, owner.isVisible {
            while let sheet = owner.attachedSheet { owner = sheet }
            alert.beginSheetModal(for: owner) { _ in errorAlert = nil }
        } else {
            alert.runModal()
            errorAlert = nil
        }
    }

    static func show() {
        NSApp.activate()
        let window = NSApp.windows.first { $0.title == "SidePulse Tuner" }
        if window?.isMiniaturized == true {
            window?.deminiaturize(nil)
        }
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
        } else if let openWindow {
            openWindow(id: "tuner")
        } else {
            window?.makeKeyAndOrderFront(nil)
        }
        PanelModel.shared.refresh()
    }
}

enum TunerActions {
    static func display(_ choice: DisplayChoice, duration: HoldTime) async throws {
        let action: Action
        switch choice {
        case .automatic: action = .base(.agent)
        case .battery: action = .base(.battery)
        case .off: action = .base(.off)
        default:
            guard let signal = Signal(rawValue: choice.rawValue) else { throw TunerIntentError.unavailable }
            action = .show(signal, seconds: duration.seconds)
        }
        try await PanelModel.shared.perform(action)
    }

    static func brightness(_ percent: Int) async throws {
        try await PanelModel.shared.perform(.brightness(percent))
    }
}

enum TunerSheet: String, Identifiable {
    case controls, schedule, autoOff, save, manage, calibration
    var id: String {
        rawValue
    }
}

struct SavedPreset: Codable, Identifiable {
    let id: UUID
    let name: String
    let patterns: [Signal: Pattern]
}

@MainActor final class PanelModel: ObservableObject {
    static let shared = PanelModel()
    @Published private(set) var dashboard = Dashboard()
    @Published var sheet: TunerSheet?
    var reference = ComparisonStrip.original
    func calibrate(_ rgb: Int = ComparisonStrip.original) {
        reference = rgb
        sheet = .calibration
    }

    @Published var duration: HoldTime =
        .init(rawValue: UserDefaults.standard.string(forKey: "holdTime") ?? "") ?? .five
    {
        didSet { UserDefaults.standard.set(duration.rawValue, forKey: "holdTime") }
    }

    @Published private(set) var presets: [SavedPreset] = [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(presets), forKey: "presets") }
    }

    private var visibleWindows: Set<UUID> = []
    private var visible: Bool {
        !visibleWindows.isEmpty
    }

    private var observers = [DispatchSourceFileSystemObject]()
    private var deadline: Task<Void, Never>?
    private var pending: Task<Void, Never>?
    private var requestNumber = 0

    private init() {
        if let data = UserDefaults.standard.data(forKey: "presets"),
            let list = try? JSONDecoder().decode([SavedPreset].self, from: data)
        {
            self.presets = list
        }
    }

    var presetPatterns: [Signal: Pattern]? {
        guard dashboard.connected, Signal.allCases.allSatisfy({ dashboard.recipes[$0]?.isExternal == false })
        else { return nil }
        return dashboard.recipes.mapValues(\.pattern)
    }

    func savePreset(_ name: String, patterns: [Signal: Pattern]) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        presets.removeAll { $0.name.caseInsensitiveCompare(title) == .orderedSame }
        presets.append(SavedPreset(id: UUID(), name: title, patterns: patterns))
    }

    func delete(_ preset: SavedPreset) {
        presets.removeAll { $0.id == preset.id }
    }

    func show(_ signal: Signal) {
        set(.show(signal, seconds: duration.seconds))
    }

    func refresh() {
        set(.refresh)
    }

    func runGuide(_ guide: GuidedCalibration, _ operation: GuidedCalibration.Operation) async throws {
        try await perform(.guide(guide, operation))
    }

    // Control Center and the editor share the same ordering for asynchronous results.
    // An older refresh must not replace the result of a newer action.
    func perform(_ action: Action) async throws {
        requestNumber += 1
        let number = requestNumber
        let result = try await Engine.shared.run(action)
        if number == requestNumber { accept(result) }
    }

    private func accept(_ result: Dashboard) {
        if dashboard != result {
            dashboard = result
        }
        deadline?.cancel()
        guard visible, let date = result.nextChange else { return }
        deadline = Task { [weak self] in
            do {
                try await Task.sleep(
                    for: .seconds(max(0, date.timeIntervalSinceNow) + 0.25),
                    tolerance: .milliseconds(250)
                )
            } catch { return }
            self?.refresh()
        }
    }

    func set(_ action: Action, completion: (() -> Void)? = nil) {
        requestNumber += 1
        let number = requestNumber
        Task {
            do {
                let result = try await Engine.shared.run(action)
                if number == requestNumber {
                    accept(result)
                }
                completion?()
            } catch {
                if case .refresh = action {
                    if number == requestNumber {
                        var d = Dashboard()
                        d.reported = true
                        d.problem = error.localizedDescription
                        accept(d)
                    }
                } else {
                    WindowCoordinator.report(error.localizedDescription)
                }
            }
        }
    }

    func track(_ id: UUID, visible onScreen: Bool) {
        let wasVisible = visible
        if onScreen {
            visibleWindows.insert(id)
        } else {
            visibleWindows.remove(id)
        }
        guard visible != wasVisible else { return }
        for observer in observers { observer.cancel() }
        observers.removeAll()
        pending?.cancel()
        pending = nil
        deadline?.cancel()
        guard visible else { return }
        refresh()
        // Observe writes without reading the hook log. No standing timer, session history, or network client.
        for url in [
            Preferences.file.deletingLastPathComponent(),
            SidePulseSocket.directory.appendingPathComponent("event-status.jsonl"),
            SidePulseSocket.directory,
        ] {
            let fd = open(url.path, O_EVTONLY | O_CLOEXEC)
            guard fd >= 0 else { continue }
            let event = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete],
                queue: .main
            )
            event.setEventHandler { [weak self] in self?.scheduleRefresh() }
            event.setCancelHandler { close(fd) }
            event.resume()
            observers.append(event)
        }
    }

    func scheduleRefresh(delay: Double = 0.32) {
        guard visible, pending == nil else { return }
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(100)) } catch { return }
            guard let self else { return }
            pending = nil
            if visible {
                refresh()
            }
        }
    }
}

/// Drop all file watches whenever the window is hidden or covered.
struct VisibilityReader: NSViewRepresentable {
    final class View: NSView {
        let identity = UUID()
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(
                    self,
                    selector: #selector(changed),
                    name: NSWindow.didChangeOcclusionStateNotification,
                    object: window
                )
            }
            changed()
        }

        @objc func changed() {
            let onScreen = window?.occlusionState.contains(.visible) == true
            let id = identity
            DispatchQueue.main.async { PanelModel.shared.track(id, visible: onScreen) }
        }
    }

    func makeNSView(context _: Context) -> View {
        View(frame: .zero)
    }

    func updateNSView(_: View, context _: Context) {}
    static func dismantleNSView(_ view: View, coordinator _: ()) {
        NotificationCenter.default.removeObserver(view)
        let id = view.identity
        DispatchQueue.main.async { PanelModel.shared.track(id, visible: false) }
    }
}
