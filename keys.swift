// keys: a menu bar utility that animates the MacBook keyboard backlight.
// This file holds the backlight bridge, the controller that owns it, and the entry point.
// Modes, UI and system integration live in Sources/. Build with ./build.sh

import Cocoa
import Combine

// MARK: - CoreBrightness bridge

/// Thin wrapper around the private `KeyboardBrightnessClient` class, resolved at runtime.
@MainActor
final class KeyboardBacklight {
    /// CoreBrightness accepts 1 as an alias for the built-in keyboard.
    private static let keyboardID: UInt64 = 1

    // The argument types must match the Objective-C type encodings exactly (f = Float, Q = UInt64).
    private typealias GetFloat = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias GetBool = @convention(c) (AnyObject, Selector, UInt64) -> Bool
    private typealias SetFloat = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
    private typealias SetBool = @convention(c) (AnyObject, Selector, Bool, UInt64) -> Bool

    private static let getBrightness = NSSelectorFromString("brightnessForKeyboard:")
    private static let setBrightness = NSSelectorFromString("setBrightness:forKeyboard:")
    private static let setAuto = NSSelectorFromString("enableAutoBrightness:forKeyboard:")
    private static let getAuto = NSSelectorFromString("isAutoBrightnessEnabledForKeyboard:")
    private static let setIdleSuspended = NSSelectorFromString("suspendIdleDimming:forKeyboard:")
    private static let getIdleSuspended = NSSelectorFromString("isIdleDimmingSuspendedOnKeyboard:")

    private let client: NSObject

    /// Returns nil if the framework, class or selectors are missing, or there is no backlit keyboard.
    init?() {
        let path = "/System/Library/PrivateFrameworks/CoreBrightness.framework"
        guard let bundle = Bundle(path: path), bundle.load(),
              let clientClass = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type
        else { return nil }

        client = clientClass.init()
        let required = [Self.getBrightness, Self.setBrightness, Self.setAuto]
        guard required.allSatisfy(client.responds(to:)), brightness >= 0 else { return nil }
    }

    /// 0...1, or negative if the keyboard is unknown.
    var brightness: Float {
        let function = unsafeBitCast(client.method(for: Self.getBrightness), to: GetFloat.self)
        return function(client, Self.getBrightness, Self.keyboardID)
    }

    func setBrightness(_ value: Float) {
        let function = unsafeBitCast(client.method(for: Self.setBrightness), to: SetFloat.self)
        _ = function(client, Self.setBrightness, min(max(value, 0), 1), Self.keyboardID)
    }

    /// Falls back to true, the system default, if the getter is unavailable.
    var isAutoBrightnessEnabled: Bool {
        guard client.responds(to: Self.getAuto) else { return true }
        let function = unsafeBitCast(client.method(for: Self.getAuto), to: GetBool.self)
        return function(client, Self.getAuto, Self.keyboardID)
    }

    func setAutoBrightness(_ enabled: Bool) {
        let function = unsafeBitCast(client.method(for: Self.setAuto), to: SetBool.self)
        _ = function(client, Self.setAuto, enabled, Self.keyboardID)
    }

    var isIdleDimmingSuspended: Bool {
        guard client.responds(to: Self.getIdleSuspended) else { return false }
        let function = unsafeBitCast(client.method(for: Self.getIdleSuspended), to: GetBool.self)
        return function(client, Self.getIdleSuspended, Self.keyboardID)
    }

    /// In bright light macOS holds the LEDs off even with auto-brightness disabled, and
    /// `setBrightness` still reports success. Suspending idle dimming lifts that block.
    func setIdleDimmingSuspended(_ suspended: Bool) {
        guard client.responds(to: Self.setIdleSuspended) else { return }
        let function = unsafeBitCast(client.method(for: Self.setIdleSuspended), to: SetBool.self)
        _ = function(client, Self.setIdleSuspended, suspended, Self.keyboardID)
    }
}

// MARK: - Controller

/// The only owner of the backlight. It runs one `LightSource` at a time, saves the user's keyboard
/// state before touching it, and restores that state whenever the light is stopped or released.
@MainActor
final class BlinkController: ObservableObject {
    static let intervalRange: ClosedRange<Double> = 0.08...1.5
    static let brightnessRange: ClosedRange<Double> = 0.1...1.0

    /// Whether the selected mode is on.
    @Published private(set) var isRunning = false
    /// A timer alert, which temporarily takes over from the selected mode.
    @Published private(set) var alert: AlertPattern?

    let preferences: PreferencesStore
    let morse: MorsePlayer
    let typing: TypingGlow
    let audio: AudioVisualizer
    let power: PowerStatusLight
    let calls: CallAlertLight

    var isAvailable: Bool { backlight != nil }
    var mode: LightMode { preferences.values.mode }

    /// True when the running mode is waiting for a permission only the user can grant.
    var needsPermission: Bool {
        guard isRunning else { return false }
        switch mode {
        case .typing: return !typing.isTrusted
        case .audio: return audio.state == .permissionNeeded
        default: return false
        }
    }

    private struct SavedState {
        let brightness: Float
        let autoBrightness: Bool
        let idleDimmingSuspended: Bool
    }

    private let backlight = KeyboardBacklight()
    private var saved: SavedState?
    private var activity: NSObjectProtocol?
    private var source: LightSource?
    private var timer: Timer?
    private var autoStopTimer: Timer?
    private var alertTimer: Timer?
    private var lastTick: TimeInterval = 0
    private var nextDelay = LightDelay.seconds(0)

    private var interval: Double { alert?.interval ?? preferences.values.interval }

    init(preferences: PreferencesStore) {
        self.preferences = preferences
        morse = MorsePlayer(text: { preferences.values.morseText },
                            loops: { preferences.values.morseLoops })
        typing = TypingGlow(preferences: preferences)
        audio = AudioVisualizer(preferences: preferences)
        power = PowerStatusLight(preferences: preferences)
        calls = CallAlertLight(preferences: preferences)
    }

    // MARK: Modes

    func toggle() {
        if alert != nil { dismissAlert() } else if isRunning { stop() } else { start() }
    }

    func start() {
        dismissAlert()
        guard !isRunning, isAvailable else { return }
        isRunning = true
        updateActivity()
        scheduleAutoStop()
        run(makeSource(for: mode))
    }

    /// Stops the mode and restores the user's keyboard state. Safe to call repeatedly.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        scheduleAutoStop()
        if alert == nil { run(nil) }
        updateActivity()
    }

    /// Stops everything, including a timer alert.
    func shutDown() {
        stop()
        dismissAlert()
    }

    func preferencesChanged(from old: Preferences) {
        let new = preferences.values
        if new.autoStopMinutes != old.autoStopMinutes { scheduleAutoStop() }
        guard isRunning, alert == nil else { return }
        if new.mode != old.mode {
            scheduleAutoStop()
            run(makeSource(for: new.mode))
        } else if new.mode == .morse && new.morseText != old.morseText {
            restartMode()
        } else if new.mode == .audio && new.audioInput != old.audioInput {
            restartMode()
        } else if new.interval != old.interval, case .intervals = nextDelay {
            scheduleNextTick()
        }
    }

    func restartMode() {
        guard isRunning, alert == nil else { return }
        run(makeSource(for: mode))
    }

    // MARK: Alerts

    /// Flashes `pattern` until dismissed, or for `duration` seconds.
    func showAlert(_ pattern: AlertPattern, duration: TimeInterval?) {
        guard isAvailable else { return }
        alert = pattern
        updateActivity()
        run(pattern.makeSource())
        alertTimer?.invalidate()
        alertTimer = duration.map { after($0) { $0.dismissAlert() } }
    }

    /// Ends the alert and returns to whatever was happening before it.
    func dismissAlert() {
        guard alert != nil else { return }
        alert = nil
        alertTimer?.invalidate()
        alertTimer = nil
        run(isRunning ? makeSource(for: mode) : nil)
        updateActivity()
    }

    // MARK: Running a source

    private func makeSource(for mode: LightMode) -> LightSource {
        switch mode {
        case .blink: return BlinkPattern()
        case .breathe: return BreathePattern()
        case .heartbeat: return HeartbeatPattern()
        case .sos: return MorsePlayer.sos()
        case .candle: return CandlePattern()
        case .lightning: return LightningPattern()
        case .morse: return morse
        case .typing: return typing
        case .audio: return audio
        case .battery: return power
        case .calls: return calls
        }
    }

    /// Fully stops the current source before starting the next. Passing nil releases the keyboard.
    private func run(_ next: LightSource?) {
        timer?.invalidate()
        timer = nil
        source?.wake = nil
        source?.stop()
        source = next
        guard let next else { return releaseBacklight() }
        next.start()
        next.wake = { [weak self] in self?.tick() }
        lastTick = ProcessInfo.processInfo.systemUptime
        tick()
    }

    private func tick() {
        guard let source else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let frame = source.frame(LightTick(time: now, delta: now - lastTick, interval: interval))
        lastTick = now
        switch frame {
        case .level(let level, let delay):
            acquireBacklight()
            backlight?.setBrightness(Float(min(max(level, 0), 1) * preferences.values.peakBrightness))
            nextDelay = delay
            scheduleNextTick()
        case .released(let delay):
            releaseBacklight()
            nextDelay = delay
            scheduleNextTick()
        case .finished:
            if alert != nil { dismissAlert() } else { stop() }
        }
    }

    /// One-shot timers measured from the last tick, so dragging the speed slider never stalls the light.
    private func scheduleNextTick() {
        timer?.invalidate()
        let due = lastTick + nextDelay.seconds(interval: interval)
        timer = after(max(0, due - ProcessInfo.processInfo.systemUptime)) { $0.tick() }
    }

    private func scheduleAutoStop() {
        autoStopTimer?.invalidate()
        autoStopTimer = nil
        let minutes = preferences.values.autoStopMinutes
        guard isRunning, minutes > 0 else { return }
        autoStopTimer = after(TimeInterval(minutes * 60)) { $0.stop() }
    }

    private func after(_ delay: TimeInterval,
                       _ action: @escaping @MainActor (BlinkController) -> Void) -> Timer {
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        // .common keeps the timer firing while a slider is being dragged.
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    // MARK: Keyboard state

    private func acquireBacklight() {
        guard saved == nil, let backlight else { return }
        let autoBrightness = backlight.isAutoBrightnessEnabled
        let idleDimmingSuspended = backlight.isIdleDimmingSuspended
        // Lift the bright-light block before reading: while it is active the brightness reads as 0,
        // and saving that would lose the user's real setting.
        backlight.setIdleDimmingSuspended(true)
        saved = SavedState(brightness: backlight.brightness,
                           autoBrightness: autoBrightness,
                           idleDimmingSuspended: idleDimmingSuspended)
        backlight.setAutoBrightness(false)
    }

    private func releaseBacklight() {
        guard let backlight, let saved else { return }
        backlight.setBrightness(saved.brightness)
        backlight.setAutoBrightness(saved.autoBrightness)
        backlight.setIdleDimmingSuspended(saved.idleDimmingSuspended)
        self.saved = nil
    }

    /// Without this, App Nap throttles the timers once the popover closes.
    private func updateActivity() {
        let needed = isRunning || alert != nil
        if needed, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Animating the keyboard backlight")
        } else if !needed, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }
}

// MARK: - Entry point

@main
enum KeysApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        // NSApplication holds its delegate weakly, so keep it alive for the whole run.
        withExtendedLifetime(delegate) { app.run() }
    }
}
