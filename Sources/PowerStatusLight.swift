import Combine
import Foundation
import IOKit.ps

enum PowerState: Equatable {
    case charging(Int)
    /// On AC and not charging: full, or held at a charge limit.
    case pluggedIn(Int)
    case onBattery(Int)
    case low(Int)
    case noBattery

    init(percent: Int, isPluggedIn: Bool, isCharging: Bool, threshold: Int) {
        if isPluggedIn {
            self = isCharging && percent < 100 ? .charging(percent) : .pluggedIn(percent)
        } else {
            self = percent <= threshold ? .low(percent) : .onBattery(percent)
        }
    }

    var summary: String {
        switch self {
        case .charging(let percent): return "\(percent)%, charging: slow pulse"
        case .pluggedIn(let percent): return "\(percent)%, plugged in: steady glow"
        case .onBattery(let percent): return "\(percent)%, on battery: keyboard as normal"
        case .low(let percent): return "\(percent)%, low battery: double blink"
        case .noBattery: return "No battery found"
        }
    }
}

/// Shows charging, full and low battery states. Leaves the keyboard alone the rest of the time.
@MainActor
final class PowerStatusLight: ObservableObject, LightSource {
    /// Seconds on, off, on, off.
    private static let doubleBlink = [0.12, 0.14, 0.12, 0.9]

    @Published private(set) var state = PowerState.noBattery

    var wake: (() -> Void)?
    private let preferences: PreferencesStore
    private let breathe = BreathePattern()
    private var blinkStep = 0
    private var changes: CFRunLoopSource?

    init(preferences: PreferencesStore) {
        self.preferences = preferences
        refresh()
    }

    func start() {
        blinkStep = 0
        breathe.start()
        refresh()
        // The source is removed in stop(), so the unretained pointer never outlives this object.
        let context = Unmanaged.passUnretained(self).toOpaque()
        changes = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let light = Unmanaged<PowerStatusLight>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { light.powerChanged() }
        }, context)?.takeRetainedValue()
        if let changes { CFRunLoopAddSource(CFRunLoopGetMain(), changes, .commonModes) }
    }

    func stop() {
        if let changes { CFRunLoopRemoveSource(CFRunLoopGetMain(), changes, .commonModes) }
        changes = nil
    }

    func frame(_ tick: LightTick) -> LightFrame {
        switch state {
        case .charging:
            return breathe.frame(tick)
        case .pluggedIn:
            refresh()
            return .level(1, next: .seconds(5))
        case .low:
            let step = blinkStep
            blinkStep = (blinkStep + 1) % Self.doubleBlink.count
            if step == 0 { refresh() }
            return .level(step % 2 == 0 ? 1 : 0, next: .seconds(Self.doubleBlink[step]))
        case .onBattery, .noBattery:
            // Also catches threshold changes, which don't come with a power notification.
            refresh()
            return .released(next: .seconds(2))
        }
    }

    func refresh() {
        let new = Self.read(threshold: Int(preferences.values.batteryThreshold))
        if new != state { state = new }
    }

    private func powerChanged() {
        let old = state
        refresh()
        if state != old { wake?() }
    }

    private static func read(threshold: Int) -> PowerState {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return .noBattery }
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?
                    .takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = details[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = details[kIOPSMaxCapacityKey] as? Int, maximum > 0
            else { continue }
            return PowerState(percent: current * 100 / maximum,
                              isPluggedIn: details[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                              isCharging: details[kIOPSIsChargingKey] as? Bool ?? false,
                              threshold: threshold)
        }
        return .noBattery
    }
}
