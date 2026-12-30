import SwiftUI

struct PatternsTab: View {
    @ObservedObject var store: PreferencesStore
    let morse: MorsePlayer

    var body: some View {
        ModeGrid(modes: LightMode.patterns, selection: $store.values.mode)
        if store.values.mode == .morse { MorseControls(store: store, player: morse) }
        if !store.values.mode.isReactive { SpeedSlider(store: store) }
        PeakSlider(store: store)
    }
}

struct MorseControls: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var player: MorsePlayer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Message", text: $store.values.morseText)
                .textFieldStyle(.roundedBorder)
            Toggle("Loop message", isOn: $store.values.morseLoops)
            HStack(spacing: 10) {
                Circle()
                    .fill(player.current?.isOn == true ? Color.accentColor : Color.primary.opacity(0.15))
                    .frame(width: 10, height: 10)
                Text(character).font(.title3.bold()).frame(minWidth: 18)
                Text(symbols).font(.title3.monospaced().bold())
                Spacer()
                if let step = player.current {
                    Text("\(step.character + 1) of \(store.values.morseText.count)").caption()
                }
            }
            .frame(height: 22)
            .accessibilityElement(children: .combine)
        }
    }

    private var playing: (character: Character, step: MorseStep)? {
        let text = store.values.morseText
        guard let step = player.current, step.character < text.count else { return nil }
        return (text[text.index(text.startIndex, offsetBy: step.character)], step)
    }

    private var character: String { playing.map { String($0.character).uppercased() } ?? "–" }

    /// The character's code, with the symbol that is flashing now picked out.
    private var symbols: AttributedString {
        guard let playing, let code = MorseCode.symbols(for: playing.character) else {
            var idle = AttributedString("not playing")
            idle.font = .callout
            idle.foregroundColor = .secondary
            return idle
        }
        var result = AttributedString()
        for (index, symbol) in code.enumerated() {
            var piece = AttributedString(symbol == "-" ? "– " : "• ")
            let isCurrent = index == playing.step.symbol && playing.step.isOn
            piece.foregroundColor = isCurrent ? .accentColor : .secondary
            result += piece
        }
        return result
    }
}

struct ReactiveTab: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: BlinkController

    var body: some View {
        ModeGrid(modes: LightMode.reactive, selection: $store.values.mode)
        switch store.values.mode {
        case .typing: TypingControls(store: store, typing: controller.typing)
        case .audio: AudioControls(store: store, controller: controller, audio: controller.audio)
        case .battery: BatteryControls(store: store, power: controller.power)
        case .calls: AlertControls(store: store)
        default: Text("Pick a mode to make the keyboard react to what you're doing.").caption()
        }
        if store.values.mode.isReactive && store.values.mode.usesSpeed { SpeedSlider(store: store) }
        PeakSlider(store: store)
    }
}

private struct TypingControls: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var typing: TypingGlow

    var body: some View {
        Group {
            if typing.isTrusted {
                Text("Lights up as you type, in any app. keys never sees which keys you press.").caption()
            } else {
                Notice(symbol: "hand.raised",
                       text: "To react to typing in other apps, keys needs Accessibility access.",
                       buttonTitle: "Open System Settings", action: typing.requestPermission)
            }
        }
        .task {
            // Picks up the change as soon as access is switched on in System Settings.
            while !Task.isCancelled {
                typing.refreshPermission()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        LabeledSlider(title: "Fade Time",
                      readout: String(format: "%.1f s", store.values.typingDecay),
                      value: $store.values.typingDecay,
                      range: Preferences.decayRange)
    }
}

private struct AudioControls: View {
    @ObservedObject var store: PreferencesStore
    let controller: BlinkController
    @ObservedObject var audio: AudioVisualizer

    private var isSystem: Bool { store.values.audioInput == .system }

    var body: some View {
        Picker("Source", selection: $store.values.audioInput) {
            Text("System Audio").tag(AudioInput.system)
            Text("Microphone").tag(AudioInput.microphone)
        }
        switch audio.state {
        case .permissionNeeded:
            Notice(symbol: "hand.raised",
                   text: isSystem
                    ? "macOS treats system audio as Screen Recording. Allow keys there, then reopen it if asked. Nothing is recorded or saved."
                    : "keys needs Microphone access. Nothing is recorded or saved.",
                   buttonTitle: "Open System Settings", action: audio.openPrivacySettings)
        case .failed(let message):
            Notice(symbol: "exclamationmark.triangle", text: message,
                   buttonTitle: "Try Again", action: controller.restartMode)
        case .starting: Text("Connecting…").caption()
        case .listening: Text("Listening.").caption()
        case .idle: Text("Pulses with the beat of whatever is playing.").caption()
        }
        LabeledSlider(title: "Sensitivity",
                      readout: String(format: "%.1f×", store.values.audioSensitivity),
                      value: $store.values.audioSensitivity,
                      range: Preferences.sensitivityRange)
    }
}

private struct BatteryControls: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var power: PowerStatusLight

    var body: some View {
        Text("Now: \(power.state.summary)").caption()
            .onAppear(perform: power.refresh)
        LabeledSlider(title: "Low Battery Warning",
                      readout: "\(Int(store.values.batteryThreshold))%",
                      value: $store.values.batteryThreshold,
                      range: Preferences.thresholdRange)
    }
}

private struct AlertControls: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        Toggle("Calls (microphone or camera in use)", isOn: $store.values.alertOnCalls)
        Toggle("Notification banners", isOn: $store.values.alertOnNotifications)
        Text("Pulses twice, then leaves the keyboard as it was. Opening Notification Center also counts.").caption()
    }
}
