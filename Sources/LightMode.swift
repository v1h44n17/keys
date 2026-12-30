import Foundation

/// Every selectable mode. Raw values are the names used by `keys://start?mode=`.
enum LightMode: String, CaseIterable, Codable, Sendable {
    case blink, breathe, heartbeat, sos, candle, lightning, morse
    case typing, audio, battery, calls

    static let patterns: [LightMode] = [.blink, .breathe, .heartbeat, .sos, .candle, .lightning, .morse]
    static let reactive: [LightMode] = [.typing, .audio, .battery, .calls]

    var isReactive: Bool { Self.reactive.contains(self) }

    var title: String {
        switch self {
        case .blink: return "Blink"
        case .breathe: return "Breathe"
        case .heartbeat: return "Heartbeat"
        case .sos: return "SOS"
        case .candle: return "Candle"
        case .lightning: return "Lightning"
        case .morse: return "Morse"
        case .typing: return "Typing"
        case .audio: return "Audio"
        case .battery: return "Battery"
        case .calls: return "Alerts"
        }
    }

    var symbol: String {
        switch self {
        case .blink: return "lightbulb"
        case .breathe: return "wind"
        case .heartbeat: return "heart"
        case .sos: return "lifepreserver"
        case .candle: return "flame"
        case .lightning: return "bolt"
        case .morse: return "ellipsis.message"
        case .typing: return "keyboard"
        case .audio: return "waveform"
        case .battery: return "battery.75"
        case .calls: return "phone.badge.waveform"
        }
    }

    var defaultInterval: Double {
        switch self {
        case .sos, .morse: return 0.2
        case .battery: return 1.0
        case .calls: return 0.35
        default: return 0.5
        }
    }

    /// Typing and audio have their own decay and sensitivity controls instead.
    var usesSpeed: Bool { self != .typing && self != .audio }

    func speedReadout(_ interval: Double) -> String {
        switch self {
        case .heartbeat: return "\(Int((60 / HeartbeatPattern.beat(interval: interval)).rounded())) bpm"
        case .sos, .morse: return String(format: "%.1f wpm", MorseCode.wordsPerMinute(unit: interval))
        case .candle, .lightning: return String(format: "%.1f×", defaultInterval / interval)
        default: return String(format: "%.2f s", interval)
        }
    }

    /// The fastest regular flash rate this mode produces, used for the photosensitivity warning.
    func flashesPerSecond(interval: Double) -> Double {
        switch self {
        case .blink, .sos, .morse: return 1 / (2 * interval)
        case .breathe, .battery: return 1 / (BreathePattern.intervalsPerBreath * interval)
        case .heartbeat: return 2 / HeartbeatPattern.beat(interval: interval)
        case .calls: return 1 / (CallAlertLight.intervalsPerPulse * interval)
        // Lightning is limited to three flashes a second; the rest have no fixed rate.
        case .candle, .lightning, .typing, .audio: return 0
        }
    }
}

/// More than three flashes a second is the widely used photosensitive epilepsy threshold.
enum FlashSafety {
    static let limit = 3.0
    static func isRisky(_ flashesPerSecond: Double) -> Bool { flashesPerSecond > limit }
}

/// What the timer flashes when it finishes.
enum AlertPattern: String, CaseIterable, Codable {
    case sos, strobe, heartbeat, breathe

    var title: String {
        switch self {
        case .sos: return "SOS"
        case .strobe: return "Rapid Strobe"
        case .heartbeat: return "Heartbeat"
        case .breathe: return "Gentle Pulse"
        }
    }

    var interval: Double {
        switch self {
        case .sos: return 0.2
        case .strobe: return 0.1
        case .heartbeat: return 0.4
        case .breathe: return 0.5
        }
    }

    private var mode: LightMode {
        switch self {
        case .sos: return .sos
        case .strobe: return .blink
        case .heartbeat: return .heartbeat
        case .breathe: return .breathe
        }
    }

    var flashesPerSecond: Double { mode.flashesPerSecond(interval: interval) }

    @MainActor
    func makeSource() -> LightSource {
        switch self {
        case .sos: return MorsePlayer.sos()
        case .strobe: return BlinkPattern()
        case .heartbeat: return HeartbeatPattern()
        case .breathe: return BreathePattern()
        }
    }
}

// MARK: - Light sources

struct LightTick {
    let time: TimeInterval
    let delta: TimeInterval
    /// The speed slider's current value.
    let interval: Double
}

/// How long to wait before the next frame. `.intervals` follows the speed slider as it moves.
enum LightDelay {
    case seconds(TimeInterval)
    case intervals(Double)

    static let smooth = LightDelay.seconds(0.03)
    static let fast = LightDelay.seconds(1.0 / 60)

    func seconds(interval: Double) -> TimeInterval {
        switch self {
        case .seconds(let value): return value
        case .intervals(let count): return count * interval
        }
    }
}

enum LightFrame {
    /// 0...1, before the peak brightness cap.
    case level(Double, next: LightDelay)
    /// Nothing to show: the keyboard goes back to the user's own settings until the next frame.
    case released(next: LightDelay)
    case finished
}

@MainActor
protocol LightSource: AnyObject {
    /// Set by the controller. Call it to request a frame now instead of at the next scheduled time.
    var wake: (() -> Void)? { get set }
    func start()
    /// Must release every monitor, tap and timer the source holds.
    func stop()
    func frame(_ tick: LightTick) -> LightFrame
}
