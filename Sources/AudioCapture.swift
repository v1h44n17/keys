import AVFoundation
import os
import ScreenCaptureKit

/// Loudness of the latest audio. Written from audio threads, read from the main thread.
final class AudioLevelMeter: Sendable {
    struct Reading {
        var rms: Float
        var bass: Float
    }

    private struct State {
        // Two one-pole low-pass filters in series, to isolate kick and bass.
        var low1: Float = 0
        var low2: Float = 0
        var reading: Reading?
    }

    private static let bassCutoff = 150.0
    private let state = OSAllocatedUnfairLock(initialState: State())

    func process(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double) {
        guard !samples.isEmpty, sampleRate > 0 else { return }
        let coefficient = Float(1 - exp(-2 * .pi * Self.bassCutoff / sampleRate))
        state.withLockUnchecked { state in
            var total: Float = 0
            var bassTotal: Float = 0
            for sample in samples {
                state.low1 += coefficient * (sample - state.low1)
                state.low2 += coefficient * (state.low1 - state.low2)
                total += sample * sample
                bassTotal += state.low2 * state.low2
            }
            let count = Float(samples.count)
            let new = Reading(rms: (total / count).squareRoot(), bass: (bassTotal / count).squareRoot())
            // Keep the loudest buffer since the last read, so short beats are never missed.
            state.reading = Reading(rms: max(new.rms, state.reading?.rms ?? 0),
                                    bass: max(new.bass, state.reading?.bass ?? 0))
        }
    }

    /// The loudest reading since the last call, or nil if no audio has arrived.
    func take() -> Reading? {
        state.withLock { state in
            defer { state.reading = nil }
            return state.reading
        }
    }
}

/// Turns loudness into brightness: fast attack, smooth release, scaled to the recent peak volume.
struct AudioEnvelope {
    private static let attack = 0.012
    private static let release = 0.16
    private static let peakMemory = 6.0
    private static let silence = 0.001
    /// Bridges the gaps between audio buffers, which arrive slightly slower than frames.
    private static let holdTime = 0.15

    /// The quietest sound that can reach full brightness. Anything below it is dimmed, not amplified.
    private let minimumPeak: Double
    private var level = 0.0
    private var target = 0.0
    private var peak: Double
    private var sinceReading = 0.0

    init(input: AudioInput) {
        // A microphone always picks up some room noise, while system audio is silent between sounds.
        minimumPeak = input == .microphone ? 0.025 : 0.01
        peak = minimumPeak
    }

    mutating func update(_ reading: AudioLevelMeter.Reading?, delta: Double, sensitivity: Double) -> Double {
        peak = max(minimumPeak, peak * exp(-delta / Self.peakMemory))
        if let reading {
            sinceReading = 0
            let energy = 0.4 * Double(reading.rms) + Double(reading.bass)
            peak = max(peak, energy)
            // Dropping the quietest fifth makes beats stand out from sustained sound.
            let relative = energy < Self.silence ? 0 : max(0, energy / peak - 0.2) / 0.8
            target = min(1, pow(relative, 1.5) * sensitivity)
        } else {
            sinceReading += delta
            if sinceReading > Self.holdTime { target = 0 }
        }
        level += (target - level) * (1 - exp(-delta / (target > level ? Self.attack : Self.release)))
        return level < 0.004 ? 0 : level
    }
}

protocol AudioCapture: Sendable {
    func start() async throws
    func stop() async
}

struct AudioCaptureError: LocalizedError {
    let errorDescription: String?
}

/// Captures what the Mac is playing. The video ScreenCaptureKit insists on is tiny and discarded.
final class SystemAudioCapture: NSObject, AudioCapture, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private static let sampleRate = 48_000

    private let meter: AudioLevelMeter
    private let onFailure: @MainActor @Sendable (String) -> Void
    private let queue = DispatchQueue(label: "local.keys.audio", qos: .userInteractive)
    /// Only touched by start() and stop(), which the visualizer never overlaps.
    private var stream: SCStream?

    init(meter: AudioLevelMeter, onFailure: @escaping @MainActor @Sendable (String) -> Void) {
        self.meter = meter
        self.onFailure = onFailure
    }

    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else {
            throw AudioCaptureError(errorDescription: "No display is available to capture audio from.")
        }
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = Self.sampleRate
        configuration.channelCount = 1
        configuration.width = 2
        configuration.height = 2
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        configuration.showsCursor = false

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        // Without a screen output the system logs an error for every dropped frame.
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        try? await stream?.stopCapture()
        stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        try? buffer.withAudioBufferList { list, _ in
            guard let first = list.first else { return }
            meter.process(UnsafeBufferPointer(first), sampleRate: Double(Self.sampleRate))
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor [onFailure] in onFailure(message) }
    }
}

/// Listens to the default microphone.
final class MicrophoneCapture: AudioCapture, @unchecked Sendable {
    private let meter: AudioLevelMeter
    private let onDeviceChange: @MainActor @Sendable () -> Void
    private let engine = AVAudioEngine()
    private var observer: NSObjectProtocol?

    init(meter: AudioLevelMeter, onDeviceChange: @escaping @MainActor @Sendable () -> Void) {
        self.meter = meter
        self.onDeviceChange = onDeviceChange
    }

    func start() async throws {
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw AudioCaptureError(errorDescription: "No microphone is connected.")
        }
        // A sink node gets small real-time buffers; a tap would lag the music by about 100 ms.
        let sink = AVAudioSinkNode { [meter] _, _, list in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
            if let first = buffers.first {
                meter.process(UnsafeBufferPointer(first), sampleRate: format.sampleRate)
            }
            return noErr
        }
        engine.attach(sink)
        engine.connect(engine.inputNode, to: sink, format: format)
        // The engine stops itself when the input device changes.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [onDeviceChange] _ in
            MainActor.assumeIsolated { onDeviceChange() }
        }
        try engine.start()
    }

    func stop() async {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.stop()
    }
}
