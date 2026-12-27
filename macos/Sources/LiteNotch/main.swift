import AppKit
import CLiteNotch
import LiteNotchUI

/// Sends shell commands to the Rust core.
final class RustBridge: CoreBridge {
    func send(_ commandJSON: String) {
        _ = commandJSON.withCString { ln_send($0) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let bridge = RustBridge()
    private lazy var model = AppModel(bridge: bridge)
    private lazy var panel = NotchPanelController(model: model)
    private lazy var systemNotifications = SystemNotificationObserver(model: model)
    private lazy var calendar = CalendarObserver(model: model)
    private lazy var attention = AgentAttentionObserver(model: model)
    private lazy var screenPresence = ScreenPresenceObserver(model: model)
    private lazy var power = PowerObserver(model: model)
    private lazy var thermal = ThermalObserver(model: model)
    private lazy var camera = CameraUse(system: CoreMediaIOSystem()) { [weak model] in model?.send(.cameraInUse($0)) }
    private lazy var clipboardPopup = ClipboardPopupController(model: model)
    private lazy var panelHotKey = PanelHotKeyController(model: model)
    private lazy var levelHud = MainActor.assumeIsolated { LevelHUD(model: model) }
    private var started = false
    private var dstWork: DispatchWorkItem?
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // First: the socket answers as soon as the core starts, and a kill
        // before the handler existed ended the app without saving.
        quitCleanlyOnSignals()
        guard startCore() else {
            // Another LiteNotch owns the socket, or the data directory is unusable.
            NSApp.terminate(nil)
            return
        }
        started = true
        sendUTCOffset()
        // The offset also changes with daylight saving, which posts no
        // notification, so it is re-read on a new day and after waking too.
        for name in [Notification.Name.NSSystemTimeZoneDidChange, .NSCalendarDayChanged] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.sendUTCOffset()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.sendUTCOffset() }
        panel.show()
        model.onResetAccessibility = { [weak self] in
            self?.systemNotifications.resetPermission()
            MainActor.assumeIsolated { self?.levelHud.askAgain() }
        }
        systemNotifications.start()
        attention.start()
        // A benchmark run supplies its own events and must not put up the
        // calendar permission question.
        if !Bench.scripted { calendar.start() }
        model.readPermissions = PrivacyText.readSystem
        model.shelf = FileShelfStore(file: FileShelfStore.file(dataDir: Bench.dataDir))
        // Never in a benchmark run: it would ask to control Notes.
        if !Bench.scripted { model.notes = MainActor.assumeIsolated { NotesStore(source: OsaNotesSource()) } }
        if !Bench.scripted {
            MainActor.assumeIsolated {
                model.mac = MacStore(probe: SystemMacProbe())
                model.screenshots = ScreenshotWatcher()
                let audio = AudioDevices(
                    system: CoreAudioSystem(), report: { [weak model] in model?.send(.audioOutput(name: $0)) },
                    reportMic: { [weak model] in model?.send(.micInUse($0)) })
                model.audio = audio
                audio.start()
                let mixer = VolumeMixer(system: CoreAudioMixer())
                let eq = Equalizer(system: CoreAudioEqualizer())
                mixer.onTaps = { [weak eq] in eq?.exclude($0) }
                mixer.onSave = { [weak model] apps in
                    guard var s = model?.view?.settings else { return }
                    s.mixer.apps = apps
                    model?.send(.setSettings(s))
                }
                if let s = model.view?.settings.mixer.apps { mixer.load(s) }
                model.mixer = mixer
                model.equalizer = eq
                if let s = model.view?.settings.eq { eq.set(s) }
            }
            camera.start()
        }
        screenPresence.start()
        power.start()
        thermal.start()
        clipboardPopup.start()
        panelHotKey.start()
        // A benchmark run must not take the keys or ask for Accessibility.
        if !Bench.scripted { MainActor.assumeIsolated { levelHud.start() } }
        Bench.run(model: model)
        // A benchmark measures the closed notch; it must not open by itself.
        if !Bench.enabled { model.welcomeIfFirstRun() }
    }

    /// `kill` and Ctrl-C go through the normal quit path, so state is saved
    /// and keep-awake is released just as with the Quit button.
    private func quitCleanlyOnSignals() {
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard started else { return }
        systemNotifications.stop()
        attention.stop()
        calendar.stop()
        screenPresence.stop()
        power.stop()
        thermal.stop()
        camera.stop()
        MainActor.assumeIsolated {
            model.audio?.stop()
            model.mixer?.stop()
            model.equalizer?.stop()
        }
        clipboardPopup.stop()
        panelHotKey.stop()
        MainActor.assumeIsolated { levelHud.stop() }
        ln_stop()
    }

    private func startCore() -> Bool {
        let environment = ProcessInfo.processInfo.environment
        var config: [String: String] = [
            "home": NSHomeDirectory(),
            "cli_path": Self.cliPath(),
            // System-wide now playing is read by the core through this helper.
            "nowplaying_lib": Bundle.main.bundleURL
                .appendingPathComponent("Contents/Helpers/libnowplaying.dylib").path,
        ]
        // Benchmark builds only: keep state away from the real app's.
        if let dataDir = Bench.dataDir {
            config["data_dir"] = dataDir
            if let lib = Bench.nowPlayingLib { config["nowplaying_lib"] = lib }
            if let lyrics = Bench.lyricsFile { config["lyrics_file"] = lyrics }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: config),
            let json = String(data: data, encoding: .utf8)
        else { return false }
        let context = Unmanaged.passUnretained(model).toOpaque()
        return json.withCString { ln_start($0, viewCallback, context) }
    }

    /// The CLI ships inside the bundle; hooks are registered with this path.
    private static func cliPath() -> String {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/litenotch").path
    }

    private func sendUTCOffset() {
        NSTimeZone.resetSystemTimeZone()
        let zone = TimeZone.current
        model.send(.setUtcOffset(secs: zone.secondsFromGMT()))
        // One-shot, at the next daylight-saving change (if the zone has any).
        dstWork?.cancel()
        guard let next = zone.nextDaylightSavingTimeTransition else { return }
        let work = DispatchWorkItem { [weak self] in self?.sendUTCOffset() }
        dstWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1, next.timeIntervalSinceNow + 1), execute: work)
    }
}

/// Switches used by `scripts/bench.sh` to put the app in a known state:
/// another data directory, start-up commands, the panel open, a stand-in
/// now-playing library. They exist only in the benchmark build
/// (`scripts/build-app.sh --bench`, `-DLITENOTCH_BENCH`). In the app people
/// run they are compiled out: the start-up commands go through the same
/// path as the user's clicks (settings, hook install), and the library would
/// be loaded into the entitled perl, so any process that could relaunch
/// LiteNotch with its own environment could use them. `build-app.sh` fails a
/// release build whose binary still names them.
enum Bench {
    #if LITENOTCH_BENCH
        private static let env = ProcessInfo.processInfo.environment

        /// The data directory; the other switches count only with it.
        static var dataDir: String? { env["LITENOTCH_DATA_DIR"].flatMap { $0.isEmpty ? nil : $0 } }
        static var enabled: Bool { dataDir != nil }

        /// True when start-up commands were given: a scripted run.
        static var scripted: Bool { enabled && !(env["LITENOTCH_BENCH_COMMANDS"] ?? "").isEmpty }

        /// A stand-in now-playing helper (the benchmark's "music is playing").
        static var nowPlayingLib: String? {
            enabled ? env["LITENOTCH_BENCH_NOWPLAYING_LIB"].flatMap { $0.isEmpty ? nil : $0 } : nil
        }

        /// Stand-in lyrics (LRCLIB-shaped JSON) the core gets instead of asking
        /// lrclib.net; with it the panel opens on Music with lyrics showing.
        static var lyricsFile: String? {
            enabled ? env["LITENOTCH_BENCH_LYRICS"].flatMap { $0.isEmpty ? nil : $0 } : nil
        }

        /// Commands to send at start (JSON array) and whether to open the panel.
        static func run(model: AppModel) {
            guard enabled else { return }
            if lyricsFile != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    MainActor.assumeIsolated {
                        model.primary.open()
                        model.primary.selectTab(.music)
                        model.primary.setLyrics(true)
                        // As after a click: the panel stays open wherever the pointer is.
                        model.primary.requestKeyboard(true)
                    }
                }
            }
            if let json = env["LITENOTCH_BENCH_COMMANDS"],
                let list = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]]
            {
                for command in list {
                    if let data = try? JSONSerialization.data(withJSONObject: command),
                        let text = String(data: data, encoding: .utf8)
                    {
                        _ = text.withCString { ln_send($0) }
                    }
                }
            }
            if env["LITENOTCH_BENCH_OPEN"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    model.primary.open()
                    if let t = env["LITENOTCH_BENCH_TAB"].flatMap(Tab.init(rawValue:)) { model.primary.tab = t }
                }
            }
            // The Notes tab on a stand-in note, open in the editor; with
            // `_NOTES_TYPE` a key every this many seconds, a Return every 40.
            if env["LITENOTCH_BENCH_NOTES"] == "1" {
                let browse = env["LITENOTCH_BENCH_NOTES_BROWSE"].flatMap(Double.init) ?? 0
                MainActor.assumeIsolated {
                    model.notes = NotesStore(source: BenchNotesSource(count: browse > 0 ? 100 : 1))
                }
                // With `_NOTES_BROWSE` another of 100 notes opens every this many seconds.
                if browse > 0 {
                    var n = 0
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                        Timer.scheduledTimer(withTimeInterval: browse, repeats: true) { timer in
                            MainActor.assumeIsolated {
                                guard model.primary.expanded else { return timer.invalidate() }
                                n += 1
                                Task { await model.notes?.openNote("bench-\(n % 100)") }
                            }
                        }
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    MainActor.assumeIsolated {
                        model.primary.open()
                        model.primary.selectTab(.notes)
                        // As a click in the editor does: the panel stays open while typing.
                        model.primary.requestKeyboard(true)
                        Task { await model.notes?.openNote("bench") }
                    }
                }
                if let secs = env["LITENOTCH_BENCH_NOTES_TYPE"].flatMap(Double.init), secs > 0 {
                    var n = 0
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                        Timer.scheduledTimer(withTimeInterval: secs, repeats: true) { _ in
                            n += 1
                            MainActor.assumeIsolated {
                                NotesBench.type(n % 40 == 0 ? "\n" : n % 6 == 0 ? " " : "a")
                            }
                        }
                    }
                }
            }
            // The Calendar tab on a stand-in calendar, its list scrolled with
            // the wheel every this many seconds, back through months then forward.
            if let secs = env["LITENOTCH_BENCH_CALENDAR_SCROLL"].flatMap(Double.init), secs > 0 {
                MainActor.assumeIsolated { CalendarBench.start(model: model) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    MainActor.assumeIsolated {
                        model.primary.open()
                        model.primary.selectTab(.calendar)
                        model.primary.requestKeyboard(true)
                    }
                    var n = 0
                    Timer.scheduledTimer(withTimeInterval: secs, repeats: true) { _ in
                        MainActor.assumeIsolated {
                            // Not invalidated when closed: it may be opening still.
                            guard model.primary.expanded else { return }
                            CalendarBench.step(n)
                            n += 1
                        }
                    }
                }
            }
            // Settings, another section every this many seconds, round the list.
            if let secs = env["LITENOTCH_BENCH_SETTINGS"].flatMap(Double.init), secs > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    MainActor.assumeIsolated {
                        model.primary.open()
                        model.primary.selectTab(.settings)
                        model.primary.requestKeyboard(true)
                    }
                    var n = 0
                    Timer.scheduledTimer(withTimeInterval: secs, repeats: true) { timer in
                        MainActor.assumeIsolated {
                            guard model.primary.expanded else { return timer.invalidate() }
                            n += 1
                            let all = SettingsSection.allCases
                            model.primary.settingsSection = all[n % all.count]
                        }
                    }
                }
            }
            // Close the panel after this many seconds (memory left after use).
            if let secs = env["LITENOTCH_BENCH_CLOSE"].flatMap(Double.init), secs > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + secs) {
                    MainActor.assumeIsolated { model.primary.close() }
                }
            }
            // Change to the next tab every this many seconds, round the bar:
            // the tab change animation, running the whole time.
            if let secs = env["LITENOTCH_BENCH_TABS"].flatMap(Double.init), secs > 0 {
                Timer.scheduledTimer(withTimeInterval: secs, repeats: true) { timer in
                    MainActor.assumeIsolated {
                        guard model.primary.expanded else { return timer.invalidate() }
                        let p = model.primary
                        let tabs = p.swipeTabs
                        let i = tabs.firstIndex(of: p.tab) ?? 0
                        p.selectTab(tabs[(i + 1) % tabs.count])
                    }
                }
            }
            // Change sub-page every this many seconds the way ⌥↑ ⌥↓ does:
            // Agents › Sessions, Usage and back, then Music › Cover, Lyrics and back.
            if let secs = env["LITENOTCH_BENCH_SUBPAGES"].flatMap(Double.init), secs > 0 {
                var n = 0
                // Keys held as after a click, so the panel stays open with the pointer elsewhere.
                MainActor.assumeIsolated { model.primary.requestKeyboard(true) }
                Timer.scheduledTimer(withTimeInterval: secs, repeats: true) { _ in
                    MainActor.assumeIsolated {
                        let p = model.primary
                        guard p.expanded else { return }
                        // Eight changes on one tab, then the other: few tab changes in the figure.
                        let tab: Tab = n / 8 % 2 == 0 ? .agents : .music
                        let forward = n % 2 == 0
                        n += 1
                        if p.tab != tab { p.selectTab(tab) }
                        p.stepSubPage(forward: forward)
                    }
                }
            }
        }
    #else
        static let dataDir: String? = nil
        static let enabled = false
        static let scripted = false
        static let nowPlayingLib: String? = nil
        static let lyricsFile: String? = nil
        static func run(model: AppModel) {}
    #endif
}

/// Called on the core's thread with the new view model. The model outlives
/// the core (it is released only after `ln_stop`), so the unretained
/// reference is valid here.
private let viewCallback: @convention(c) (UnsafePointer<CChar>?, UnsafeMutableRawPointer?) -> Void = { json, context in
    guard let json, let context else { return }
    let model = Unmanaged<AppModel>.fromOpaque(context).takeUnretainedValue()
    // The core's thread is not a GCD or run-loop thread: nothing drains an
    // autorelease pool there, so whatever decoding autoreleased stayed.
    autoreleasepool { model.receive(viewJSON: Data(bytes: json, count: strlen(json))) }
}

// No field here takes a password or an address; without this AppKit starts the
// AutoFill service (~23 MB) the first time any text field gets the keys.
// Key names as AppKit has them on macOS 27 (the earlier "…HeuristicControllerEnabled" does not exist).
UserDefaults.standard.register(defaults: [
    "NSAutoFillHeuristicsEnabled": false,
    "NSAutoFillPanelEnabled": false,
    "NSAutoFillSystemInsertMenuEnabled": false,
    "NSEnableTextInputContextBasedAutoFill": false,
    "NSCreditCardAutoFillEnabled": false,
])
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
