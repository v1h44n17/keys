import AppIntents

extension LightMode: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Keyboard Light Mode"

    // App Intents metadata is extracted at build time, so these must be literals.
    static let caseDisplayRepresentations: [LightMode: DisplayRepresentation] = [
        .blink: "Blink",
        .breathe: "Breathe",
        .heartbeat: "Heartbeat",
        .sos: "SOS",
        .candle: "Candle Flicker",
        .lightning: "Lightning",
        .morse: "Morse Code",
        .typing: "Typing Glow",
        .audio: "Audio Visualizer",
        .battery: "Battery Status",
        .calls: "Call and Notification Alerts"
    ]
}

enum KeyboardLightError: Error, CustomLocalizedStringResourceConvertible {
    case unavailable

    var localizedStringResource: LocalizedStringResource {
        "No controllable keyboard backlight was found on this Mac."
    }
}

struct StartKeyboardPulseIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Keyboard Pulse"
    static let description = IntentDescription("Starts animating the keyboard backlight.")

    @Parameter(title: "Mode", description: "Leave empty to use the last selected mode.")
    var mode: LightMode?

    static var parameterSummary: some ParameterSummary {
        Summary("Start keyboard pulse in \(\.$mode) mode")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard AppModel.shared.controller.isAvailable else { throw KeyboardLightError.unavailable }
        AppModel.shared.start(mode)
        return .result()
    }
}

struct StopKeyboardPulseIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Keyboard Pulse"
    static let description = IntentDescription("Stops the animation and restores the keyboard's normal brightness.")

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.stop()
        return .result()
    }
}

struct ToggleKeyboardPulseIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Keyboard Pulse"
    static let description = IntentDescription("Turns the keyboard animation on or off.")

    @MainActor
    func perform() async throws -> some IntentResult {
        guard AppModel.shared.controller.isAvailable else { throw KeyboardLightError.unavailable }
        AppModel.shared.controller.toggle()
        return .result()
    }
}

struct KeysShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartKeyboardPulseIntent(),
                    phrases: ["Start \(.applicationName)", "Start keyboard pulse with \(.applicationName)"],
                    shortTitle: "Start Pulse", systemImageName: "keyboard.fill")
        AppShortcut(intent: StopKeyboardPulseIntent(),
                    phrases: ["Stop \(.applicationName)", "Stop keyboard pulse with \(.applicationName)"],
                    shortTitle: "Stop Pulse", systemImageName: "stop.fill")
        AppShortcut(intent: ToggleKeyboardPulseIntent(),
                    phrases: ["Toggle \(.applicationName)", "Toggle keyboard pulse with \(.applicationName)"],
                    shortTitle: "Toggle Pulse", systemImageName: "keyboard")
    }
}
