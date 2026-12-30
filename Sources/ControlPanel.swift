import SwiftUI

struct ControlPanel: View {
    enum Tab: String, CaseIterable {
        case patterns = "Patterns", reactive = "Reactive", timer = "Timer", settings = "Settings"
    }

    private let model: AppModel
    @ObservedObject private var controller: BlinkController
    @ObservedObject private var store: PreferencesStore
    @ObservedObject private var countdown: CountdownTimer
    @State private var tab: Tab

    init(model: AppModel, tab: Tab? = nil) {
        self.model = model
        controller = model.controller
        store = model.preferences
        countdown = model.countdown
        _tab = State(initialValue: tab ?? (model.preferences.values.mode.isReactive ? .reactive : .patterns))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("keys").font(.headline)
                Spacer()
                Text(status).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }

            if !controller.isAvailable {
                Notice(symbol: "exclamationmark.triangle", text: "No controllable keyboard backlight found.")
            }

            Button(action: controller.toggle) {
                Label(buttonTitle, systemImage: isActive ? "stop.fill" : "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("b", modifiers: .command)
            .disabled(!controller.isAvailable)

            Picker("Section", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if FlashSafety.isRisky(flashRate) { FlashWarning() }

            switch tab {
            case .patterns: PatternsTab(store: store, morse: controller.morse)
            case .reactive: ReactiveTab(store: store, controller: controller)
            case .timer: TimerTab(store: store, countdown: countdown)
            case .settings: SettingsTab(store: store)
            }

            Divider()

            Button("Quit") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(16)
        .frame(width: 320)
    }

    private var isActive: Bool { controller.isRunning || controller.alert != nil }

    private var buttonTitle: String {
        if controller.alert != nil { return "Dismiss Alert" }
        return controller.isRunning ? "Stop" : "Start"
    }

    private var status: String {
        if controller.alert != nil { return "Time's up" }
        let mode = store.values.mode.title
        guard let remaining = countdown.remaining else { return mode }
        return "\(mode) · \(CountdownTimer.format(remaining))"
    }

    /// Whichever is fastest: what is flashing now, or what is selected on this tab.
    private var flashRate: Double {
        let values = store.values
        let mode = values.mode.flashesPerSecond(interval: values.interval)
        return max(mode, controller.alert?.flashesPerSecond ?? 0,
                   tab == .timer ? values.timerAlert.flashesPerSecond : 0)
    }
}

// MARK: - Shared pieces

struct ModeGrid: View {
    let modes: [LightMode]
    @Binding var selection: LightMode

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(modes, id: \.self) { mode in
                let isSelected = mode == selection
                Button { selection = mode } label: {
                    VStack(spacing: 4) {
                        Image(systemName: mode.symbol).font(.system(size: 15)).frame(height: 18)
                        Text(mode.title).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .foregroundStyle(isSelected ? Color.accentColor : .primary)
                    .background(isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

struct LabeledSlider: View {
    let title: String
    let readout: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(readout).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range) { Text(title) }
                .labelsHidden()
        }
    }
}

/// The selected mode's speed. The left end is fastest.
struct SpeedSlider: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        LabeledSlider(title: "Speed",
                      readout: store.values.mode.speedReadout(store.values.interval),
                      value: $store.values.interval,
                      range: BlinkController.intervalRange)
    }
}

struct PeakSlider: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        LabeledSlider(title: "Peak Brightness",
                      readout: "\(Int((store.values.peakBrightness * 100).rounded()))%",
                      value: $store.values.peakBrightness,
                      range: BlinkController.brightnessRange)
    }
}

struct Notice: View {
    let symbol: String
    let text: String
    var buttonTitle: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: symbol)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if let buttonTitle { Button(buttonTitle, action: action) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct FlashWarning: View {
    var body: some View {
        Label("Flashes more than 3 times a second. This may trigger seizures in people with photosensitive epilepsy.",
              systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(Color.yellow.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
    }
}

extension View {
    func caption() -> some View {
        font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
