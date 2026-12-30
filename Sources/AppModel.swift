import Foundation

/// Shared state, reached by the menu bar UI, the hotkey, keys:// links and App Intents alike.
@MainActor
final class AppModel {
    static let shared = AppModel(preferences: PreferencesStore())

    let preferences: PreferencesStore
    let controller: BlinkController
    let countdown = CountdownTimer()

    init(preferences: PreferencesStore) {
        self.preferences = preferences
        controller = BlinkController(preferences: preferences)
        preferences.onChange = { [unowned self] old in
            controller.preferencesChanged(from: old)
            let new = preferences.values
            if new.hotKey != old.hotKey || new.hotKeyEnabled != old.hotKeyEnabled { registerHotKey() }
        }
        countdown.onFinish = { [unowned self] in
            let values = preferences.values
            let seconds = values.timerAlertSeconds
            controller.showAlert(values.timerAlert, duration: seconds > 0 ? TimeInterval(seconds) : nil)
        }
    }

    func registerHotKey() {
        let values = preferences.values
        HotKeyCenter.shared.register(values.hotKeyEnabled ? values.hotKey : nil)
    }

    /// Starts the light, switching to `mode` first if one is given.
    func start(_ mode: LightMode?) {
        if let mode { preferences.values.mode = mode }
        controller.start()
    }

    func stop() {
        controller.shutDown()
    }

    func perform(_ command: URLCommand) {
        switch command {
        case .start(let mode): start(mode)
        case .stop: stop()
        case .toggle: controller.toggle()
        case .morse(let text):
            preferences.values.morseText = text
            start(.morse)
        }
    }
}
