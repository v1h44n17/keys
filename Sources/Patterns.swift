import Foundation

/// Square wave: fully on, then fully off, one interval each.
@MainActor
final class BlinkPattern: LightSource {
    var wake: (() -> Void)?
    private var isLit = false

    func start() { isLit = false }
    func stop() {}

    func frame(_ tick: LightTick) -> LightFrame {
        isLit.toggle()
        return .level(isLit ? 1 : 0, next: .intervals(1))
    }
}

/// Sine wave at about 30 fps.
@MainActor
final class BreathePattern: LightSource {
    /// One full breath lasts this many intervals, so even the fastest pulse stays smooth at 30 fps.
    nonisolated static let intervalsPerBreath = 4.0

    var wake: (() -> Void)?
    private var phase = 0.0

    func start() { phase = 0 }
    func stop() {}

    func frame(_ tick: LightTick) -> LightFrame {
        // Accumulating phase keeps the wave continuous when the speed changes mid-breath.
        phase += tick.delta / (tick.interval * Self.intervalsPerBreath)
        phase.formTruncatingRemainder(dividingBy: 1)
        return .level((1 - cos(phase * 2 * .pi)) / 2, next: .smooth)
    }
}

/// A strong "lub", a softer "dub", then a rest.
@MainActor
final class HeartbeatPattern: LightSource {
    var wake: (() -> Void)?
    private var phase = 0.0

    /// Seconds per heartbeat, capped at 150 bpm so both pulses stay distinct.
    nonisolated static func beat(interval: Double) -> Double { max(0.4, interval * 2) }

    func start() { phase = 0 }
    func stop() {}

    func frame(_ tick: LightTick) -> LightFrame {
        phase += tick.delta / Self.beat(interval: tick.interval)
        phase.formTruncatingRemainder(dividingBy: 1)
        return .level(pulse(at: 0.14, width: 0.05) + 0.65 * pulse(at: 0.38, width: 0.055), next: .fast)
    }

    private func pulse(at center: Double, width: Double) -> Double {
        let distance = (phase - center) / width
        return exp(-distance * distance / 2)
    }
}

/// Drifts towards random targets, with an occasional deeper dip as if caught by a draught.
@MainActor
final class CandlePattern: LightSource {
    var wake: (() -> Void)?
    private var level = 0.7
    private var target = 0.7
    private var untilNextTarget = 0.0

    func start() {
        level = 0.7
        untilNextTarget = 0
    }
    func stop() {}

    func frame(_ tick: LightTick) -> LightFrame {
        untilNextTarget -= tick.delta
        if untilNextTarget <= 0 {
            target = Double.random(in: 0..<1) < 0.12 ? .random(in: 0.2...0.4) : .random(in: 0.55...1)
            untilNextTarget = tick.interval * .random(in: 0.15...0.5)
        }
        level += (target - level) * (1 - exp(-tick.delta / (tick.interval * 0.2)))
        return .level(level, next: .smooth)
    }
}

/// Dark, then a sudden flash with a quick decay and up to two weaker return strokes.
@MainActor
final class LightningPattern: LightSource {
    private static let decay = 0.12

    var wake: (() -> Void)?
    private var level = 0.0
    private var untilNextStroke = 0.0
    private var strokesLeft = 0

    func start() {
        level = 0
        strokesLeft = 0
        untilNextStroke = 0.3
    }
    func stop() {}

    func frame(_ tick: LightTick) -> LightFrame {
        level *= exp(-tick.delta / Self.decay)
        untilNextStroke -= tick.delta
        if untilNextStroke <= 0 {
            if strokesLeft == 0 {
                level = 1
                strokesLeft = .random(in: 0...2)
            } else {
                level = max(level, .random(in: 0.5...0.85))
                strokesLeft -= 1
            }
            // At most three strokes, then at least a second of dark, keeps this under the flash limit.
            untilNextStroke = strokesLeft > 0
                ? .random(in: 0.08...0.2)
                : 1 + tick.interval * .random(in: 1...9)
        }
        return .level(level < 0.005 ? 0 : level, next: .fast)
    }
}
