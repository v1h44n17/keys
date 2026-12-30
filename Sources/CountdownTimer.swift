import Combine
import Foundation

/// Counts down independently of the light, so a focus session can run alongside any mode.
@MainActor
final class CountdownTimer: ObservableObject {
    /// Whole seconds left, or nil when no countdown is running.
    @Published private(set) var remaining: Int?

    var onFinish: (() -> Void)?
    private var end = Date.distantPast
    private var timer: Timer?
    private var activity: NSObjectProtocol?

    static func format(_ seconds: Int) -> String {
        let minutes = seconds / 60
        return minutes >= 60
            ? String(format: "%d:%02d:%02d", minutes / 60, minutes % 60, seconds % 60)
            : String(format: "%02d:%02d", minutes, seconds % 60)
    }

    func start(seconds: Int) {
        cancel()
        // A fixed end date keeps the countdown accurate even if the Mac sleeps.
        end = Date().addingTimeInterval(TimeInterval(seconds))
        remaining = seconds
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Running a countdown")
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        remaining = nil
    }

    private func update() {
        let left = Int(end.timeIntervalSinceNow.rounded(.up))
        if left <= 0 {
            cancel()
            onFinish?()
        } else if left != remaining {
            remaining = left
        }
    }
}
