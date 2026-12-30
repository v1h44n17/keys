import Carbon.HIToolbox
import Cocoa
import Combine

struct HotKey: Codable, Equatable {
    static let standard = HotKey(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | shiftKey), key: "K")

    var keyCode: UInt32
    /// Carbon modifier flags.
    var modifiers: UInt32
    /// The key's name when it was recorded, for display.
    var key: String

    init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    /// Nil unless the event includes Command, Control or Option, so plain typing can't be hijacked.
    init?(event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(modifiers), key: Self.name(of: event))
    }

    var label: String {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }

    private static func name(of event: NSEvent) -> String {
        let named = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
                     kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→",
                     kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘",
                     kVK_PageUp: "⇞", kVK_PageDown: "⇟",
                     kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
                     kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
        if let name = named[Int(event.keyCode)] { return name }
        let characters = event.characters(byApplyingModifiers: []) ?? ""
        return characters.isEmpty ? "Key \(event.keyCode)" : characters.uppercased()
    }
}

/// Registers one system-wide hotkey. Needs no permission.
@MainActor
final class HotKeyCenter: ObservableObject {
    static let shared = HotKeyCenter()

    /// Set when macOS refuses the shortcut.
    @Published private(set) var error: String?

    var onPress: (() -> Void)?
    private var registration: EventHotKeyRef?
    private var isHandlerInstalled = false

    private init() {}

    /// Replaces the current hotkey. Nil turns it off.
    func register(_ hotKey: HotKey?) {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
        error = nil
        guard let hotKey else { return }
        installHandler()
        let id = EventHotKeyID(signature: 0x6B65_7973, id: 1) // "keys"
        let status = RegisterEventHotKey(hotKey.keyCode, hotKey.modifiers, id,
                                         GetApplicationEventTarget(), 0, &registration)
        if status != noErr { error = "\(hotKey.label) is unavailable. Try another shortcut." }
    }

    private func installHandler() {
        guard !isHandlerInstalled else { return }
        isHandlerInstalled = true
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { HotKeyCenter.shared.onPress?() }
            return noErr
        }, 1, &type, nil, nil)
    }
}
