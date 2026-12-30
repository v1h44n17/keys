import SwiftUI

struct TimerTab: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var countdown: CountdownTimer

    private static let presets = [5, 15, 25]
    private static let durations = [(30, "30 seconds"), (60, "1 minute"), (300, "5 minutes"), (0, "Until dismissed")]

    var body: some View {
        Text(CountdownTimer.format(countdown.remaining ?? store.values.timerMinutes * 60))
            .font(.system(size: 40, weight: .light).monospacedDigit())
            .foregroundStyle(countdown.remaining == nil ? .secondary : .primary)
            .frame(maxWidth: .infinity)

        HStack(spacing: 6) {
            ForEach(Self.presets, id: \.self) { minutes in
                Button("\(minutes)m") { start(minutes) }
            }
            Spacer()
            TextField("Minutes", value: minutes, format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 48)
            Stepper("Minutes", value: minutes, in: Preferences.timerRange).labelsHidden()
            Text("min").foregroundStyle(.secondary)
        }

        if countdown.remaining == nil {
            Button { start(store.values.timerMinutes) } label: {
                Text("Start Countdown").frame(maxWidth: .infinity)
            }
        } else {
            Button(action: countdown.cancel) {
                Text("Cancel Countdown").frame(maxWidth: .infinity)
            }
        }

        Picker("When done", selection: $store.values.timerAlert) {
            ForEach(AlertPattern.allCases, id: \.self) { Text($0.title) }
        }
        Picker("Flash for", selection: $store.values.timerAlertSeconds) {
            ForEach(Self.durations, id: \.0) { Text($0.1).tag($0.0) }
        }
    }

    /// Typed values are clamped here, since a text field has no range of its own.
    private var minutes: Binding<Int> {
        Binding(get: { store.values.timerMinutes },
                set: { store.values.timerMinutes = min(max($0, Preferences.timerRange.lowerBound),
                                                       Preferences.timerRange.upperBound) })
    }

    private func start(_ minutes: Int) {
        store.values.timerMinutes = minutes
        countdown.start(seconds: minutes * 60)
    }
}
