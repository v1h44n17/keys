import AVFoundation
import Combine
import CoreGraphics

/// Drives the keyboard from system audio or the microphone.
@MainActor
final class AudioVisualizer: ObservableObject, LightSource {
    enum State: Equatable {
        case idle, starting, listening, permissionNeeded
        case failed(String)
    }

    @Published private(set) var state = State.idle

    var wake: (() -> Void)?
    private let preferences: PreferencesStore
    private var capture: AudioCapture?
    private var meter = AudioLevelMeter()
    private var envelope: AudioEnvelope
    /// Identifies the latest start(), so a slow start that was since cancelled shuts itself down.
    private var session = 0
    private var hasRequestedScreenAccess = false

    init(preferences: PreferencesStore) {
        self.preferences = preferences
        envelope = AudioEnvelope(input: preferences.values.audioInput)
    }

    func start() {
        stop()
        guard hasPermission else {
            state = .permissionNeeded
            requestPermission()
            return
        }
        state = .starting
        meter = AudioLevelMeter()
        envelope = AudioEnvelope(input: preferences.values.audioInput)
        let capture = makeCapture(session: session)
        Task { [session] in
            do {
                try await capture.start()
                guard session == self.session else { return await capture.stop() }
                self.capture = capture
                state = .listening
                wake?()
            } catch {
                await capture.stop()
                fail(error.localizedDescription, session: session)
            }
        }
    }

    func stop() {
        session += 1
        state = .idle
        guard let capture else { return }
        self.capture = nil
        Task { await capture.stop() }
    }

    func frame(_ tick: LightTick) -> LightFrame {
        switch state {
        case .listening:
            let level = envelope.update(meter.take(), delta: tick.delta,
                                        sensitivity: preferences.values.audioSensitivity)
            return .level(level, next: .fast)
        case .permissionNeeded:
            if hasPermission { start() }
            return .released(next: .seconds(1))
        case .idle, .starting, .failed:
            return .released(next: .seconds(1))
        }
    }

    func openPrivacySettings() {
        let pane: PrivacyPane = preferences.values.audioInput == .system ? .screenRecording : .microphone
        pane.open()
    }

    private var hasPermission: Bool {
        switch preferences.values.audioInput {
        case .system: return CGPreflightScreenCaptureAccess()
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        }
    }

    private func requestPermission() {
        switch preferences.values.audioInput {
        case .system:
            // Asking again in the same launch does nothing useful; the panel links to Settings instead.
            guard !hasRequestedScreenAccess else { return }
            hasRequestedScreenAccess = true
            CGRequestScreenCaptureAccess()
        case .microphone:
            // frame() notices the answer. Once denied, macOS never asks again.
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { return }
            Task { _ = await AVCaptureDevice.requestAccess(for: .audio) }
        }
    }

    private func makeCapture(session: Int) -> AudioCapture {
        switch preferences.values.audioInput {
        case .system:
            return SystemAudioCapture(meter: meter) { [weak self] message in
                self?.fail(message, session: session)
            }
        case .microphone:
            return MicrophoneCapture(meter: meter) { [weak self] in
                guard let self, session == self.session else { return }
                start()
            }
        }
    }

    private func fail(_ message: String, session: Int) {
        guard session == self.session else { return }
        stop()
        state = .failed(message)
        wake?()
    }
}
