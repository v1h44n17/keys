import Cocoa
import Combine

/// Lights up on every key press and fades out. It only learns that a key was pressed, never which one.
@MainActor
final class TypingGlow: ObservableObject, LightSource {
    @Published private(set) var isTrusted = AXIsProcessTrusted()

    var wake: (() -> Void)?
    private let preferences: PreferencesStore
    private var monitors: [Any] = []
    private var lastPress = -Double.infinity

    init(preferences: PreferencesStore) {
        self.preferences = preferences
    }

    func start() {
        lastPress = -.infinity
        refreshPermission()
        installMonitors()
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    func frame(_ tick: LightTick) -> LightFrame {
        refreshPermission()
        guard isTrusted else {
            stop()
            return .released(next: .seconds(1))
        }
        // A monitor added before access was granted never receives events, so install on grant.
        if monitors.isEmpty { installMonitors() }

        let remaining = 1 - (tick.time - lastPress) / preferences.values.typingDecay
        // Fully faded: sleep until the next key press wakes us.
        guard remaining > 0 else { return .level(0, next: .seconds(1)) }
        return .level(remaining * remaining * (3 - 2 * remaining), next: .fast)
    }

    func keyPressed() {
        lastPress = ProcessInfo.processInfo.systemUptime
        wake?()
    }

    func refreshPermission() {
        let trusted = AXIsProcessTrusted()
        if trusted != isTrusted { isTrusted = trusted }
    }

    /// Adds keys to the Accessibility list, then opens that list so the user can switch it on.
    func requestPermission() {
        // The literal value of kAXTrustedCheckOptionPrompt, a global that Swift 6 rejects as unsafe.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        PrivacyPane.accessibility.open()
    }

    private func installMonitors() {
        guard isTrusted, monitors.isEmpty else { return }
        // Global monitors miss events sent to this app, so typing in the popover needs a local one.
        let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            self?.keyPressed()
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.keyPressed()
            return event
        }
        monitors = [global, local].compactMap { $0 }
    }
}

enum PrivacyPane: String {
    case accessibility = "Privacy_Accessibility"
    case screenRecording = "Privacy_ScreenCapture"
    case microphone = "Privacy_Microphone"

    func open() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(rawValue)")
        else { return }
        NSWorkspace.shared.open(url)
    }
}
