import Cocoa
import CoreAudio
import CoreMediaIO

/// Two soft pulses when a call starts or a notification arrives. The keyboard is left alone otherwise.
@MainActor
final class CallAlertLight: LightSource {
    /// A soft pulse lasts this many intervals.
    nonisolated static let intervalsPerPulse = 2.0
    private static let pollInterval = LightDelay.seconds(0.5)

    var wake: (() -> Void)?
    private let preferences: PreferencesStore
    private var wasInCall = false
    private var wasShowingNotification = false
    /// Pulses played so far, from 0 to 2, or nil when idle.
    private var progress: Double?

    init(preferences: PreferencesStore) {
        self.preferences = preferences
    }

    func start() {
        progress = nil
        // Only changes from here on count, not a call that is already in progress.
        wasInCall = DeviceUsage.isMicrophoneInUse || DeviceUsage.isCameraInUse
        wasShowingNotification = NotificationBanner.isVisible
    }

    func stop() {}

    func frame(_ tick: LightTick) -> LightFrame {
        if let progress {
            let next = progress + tick.delta / (tick.interval * Self.intervalsPerPulse)
            self.progress = next < 2 ? next : nil
            return .level(next < 2 ? pow(sin(next * .pi), 2) : 0, next: .smooth)
        }
        guard hasNewAlert() else { return .released(next: Self.pollInterval) }
        progress = 0
        return .level(0, next: .smooth)
    }

    private func hasNewAlert() -> Bool {
        let values = preferences.values
        let inCall = values.alertOnCalls && (DeviceUsage.isMicrophoneInUse || DeviceUsage.isCameraInUse)
        let showing = values.alertOnNotifications && NotificationBanner.isVisible
        defer {
            wasInCall = inCall
            wasShowingNotification = showing
        }
        return (inCall && !wasInCall) || (showing && !wasShowingNotification)
    }
}

/// macOS has no public API for other apps' notifications, but its banners live in a Notification
/// Center window that is only on screen while one is showing. Needs no permission.
@MainActor
enum NotificationBanner {
    private static let bundleID = "com.apple.notificationcenterui"

    static var isVisible: Bool {
        let owners = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .map { Int($0.processIdentifier) }
        guard !owners.isEmpty,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
                as? [[String: Any]]
        else { return false }
        return windows.contains { window in
            guard let owner = window[kCGWindowOwnerPID as String] as? Int else { return false }
            return owners.contains(owner)
        }
    }
}

/// Whether any app is using a microphone or camera.
enum DeviceUsage {
    static var isMicrophoneInUse: Bool {
        let inputs = audioObjects(kAudioHardwarePropertyDevices).filter(hasInput)
        guard inputs.contains(where: { audioFlag($0, kAudioDevicePropertyDeviceIsRunningSomewhere) })
        else { return false }
        // A headset is one device for both directions, so playback alone also marks it as running.
        // macOS 14 and later can tell whether some process is actually recording.
        guard #available(macOS 14.0, *) else { return true }
        return audioObjects(kAudioHardwarePropertyProcessObjectList)
            .contains { audioFlag($0, kAudioProcessPropertyIsRunningInput) }
    }

    static var isCameraInUse: Bool {
        cameras().contains { camera in
            var address = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            var value: UInt32 = 0
            var used: UInt32 = 0
            let size = UInt32(MemoryLayout<UInt32>.size)
            return CMIOObjectGetPropertyData(camera, &address, 0, nil, size, &used, &value) == noErr
                && value != 0
        }
    }

    private static func cameras() -> [CMIOObjectID] {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0
        else { return [] }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &devices) == noErr
        else { return [] }
        return devices
    }

    private static func audioObjects(_ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        var address = globalAddress(selector)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0
        else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr
        else { return [] }
        return objects
    }

    private static func hasInput(_ device: AudioObjectID) -> Bool {
        var address = globalAddress(kAudioDevicePropertyStreams)
        address.mScope = kAudioObjectPropertyScopeInput
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func audioFlag(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool {
        var address = globalAddress(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    private static func globalAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }
}
