import Combine
import Foundation

enum AudioInput: String, CaseIterable, Codable {
    case system, microphone
}

struct Preferences: Codable, Equatable {
    static let decayRange: ClosedRange<Double> = 0.1...3
    static let sensitivityRange: ClosedRange<Double> = 0.5...3
    static let thresholdRange: ClosedRange<Double> = 5...50
    static let timerRange = 1...600

    var mode = LightMode.blink
    var peakBrightness = 1.0
    /// Each mode remembers its own speed, keyed by raw value.
    var speeds: [String: Double] = [:]

    var morseText = "HELLO"
    var morseLoops = true
    var typingDecay = 0.6
    var audioInput = AudioInput.system
    var audioSensitivity = 1.0
    var batteryThreshold = 15.0
    var alertOnCalls = true
    var alertOnNotifications = true

    var timerMinutes = 25
    var timerAlert = AlertPattern.sos
    /// Zero means until dismissed.
    var timerAlertSeconds = 60

    var leftClickToggles = true
    var hotKeyEnabled = true
    var hotKey = HotKey.standard
    /// Zero means off.
    var autoStopMinutes = 0

    /// The selected mode's speed.
    var interval: Double {
        get { speeds[mode.rawValue] ?? mode.defaultInterval }
        set { speeds[mode.rawValue] = newValue }
    }
}

@MainActor
final class PreferencesStore: ObservableObject {
    private static let key = "preferences"

    @Published var values: Preferences {
        didSet {
            guard values != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(values), forKey: Self.key)
            onChange?(oldValue)
        }
    }

    /// Called with the previous values, after `values` has been updated.
    var onChange: ((Preferences) -> Void)?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        values = Self.load(from: defaults) ?? Preferences()
    }

    /// Lays saved values over the defaults, so settings added in a later version don't reset the rest.
    private static func load(from defaults: UserDefaults) -> Preferences? {
        guard let data = defaults.data(forKey: key),
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? JSONEncoder().encode(Preferences()),
              var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any]
        else { return nil }
        merged.merge(saved) { _, new in new }
        guard let json = try? JSONSerialization.data(withJSONObject: merged) else { return nil }
        return try? JSONDecoder().decode(Preferences.self, from: json)
    }
}
