import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

struct SettingsTab: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject private var hotKeys = HotKeyCenter.shared

    private static let autoStops = [(0, "Off"), (15, "15 minutes"), (30, "30 minutes"), (60, "1 hour")]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Left-click turns the light on or off", isOn: $store.values.leftClickToggles)
            Text(store.values.leftClickToggles ? "Right-click opens this panel."
                                               : "Left-click opens this panel. Right-click toggles the light.")
                .caption()
        }

        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle("Global shortcut", isOn: $store.values.hotKeyEnabled)
                Spacer()
                HotKeyRecorder(store: store).disabled(!store.values.hotKeyEnabled)
            }
            if let error = hotKeys.error { Text(error).caption() }
        }

        Picker("Auto-stop after", selection: $store.values.autoStopMinutes) {
            ForEach(Self.autoStops, id: \.0) { Text($0.1).tag($0.0) }
        }

        Divider()
        LoginItemToggle()
    }
}

/// Click, then press the new shortcut. Escape cancels.
private struct HotKeyRecorder: View {
    @ObservedObject var store: PreferencesStore
    @State private var monitor: Any?

    var body: some View {
        Button(monitor == nil ? store.values.hotKey.label : "Press shortcut…") {
            if monitor == nil { record() } else { finish() }
        }
        .onDisappear { if monitor != nil { finish() } }
    }

    private func record() {
        // Otherwise pressing the current shortcut would toggle the light instead of being recorded.
        HotKeyCenter.shared.register(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if Int(event.keyCode) == kVK_Escape {
                finish()
            } else if let hotKey = HotKey(event: event) {
                store.values.hotKey = hotKey
                finish()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func finish() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        HotKeyCenter.shared.register(store.values.hotKeyEnabled ? store.values.hotKey : nil)
    }
}

private struct LoginItemToggle: View {
    @State private var status = SMAppService.mainApp.status
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Passing setEnabled directly crashes the Swift 6.3 compiler (Xcode 26).
            Toggle("Launch at login", isOn: Binding(get: { status == .enabled }, set: { setEnabled($0) }))
            if status == .requiresApproval {
                Text("Waiting for your approval in System Settings.").caption()
                Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
            }
            if let error { Text(error).caption() }
        }
        // It can also be changed in System Settings.
        .onAppear { status = SMAppService.mainApp.status }
    }

    private func setEnabled(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        status = SMAppService.mainApp.status
    }
}
