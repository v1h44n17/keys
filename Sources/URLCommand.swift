import Foundation

/// The `keys://` scheme: start?mode=breathe, stop, toggle, morse?text=HELLO
enum URLCommand: Equatable {
    /// Nil keeps the selected mode.
    case start(LightMode?)
    case stop
    case toggle
    case morse(String)

    /// Any web page can open a keys:// link, so keep what it can store bounded.
    private static let maxTextLength = 280

    /// Nil for anything unrecognised, including an unknown mode.
    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "keys",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let command = components.host?.lowercased()
        else { return nil }
        func value(_ name: String) -> String? {
            components.queryItems?.first { $0.name.lowercased() == name }?.value
        }
        switch command {
        case "start":
            guard let name = value("mode") else { self = .start(nil); return }
            guard let mode = LightMode(rawValue: name.lowercased()) else { return nil }
            self = .start(mode)
        case "stop": self = .stop
        case "toggle": self = .toggle
        case "morse":
            let text = String((value("text") ?? "").prefix(Self.maxTextLength))
            guard !MorseCode.steps(for: text).isEmpty else { return nil }
            self = .morse(text)
        default: return nil
        }
    }
}
