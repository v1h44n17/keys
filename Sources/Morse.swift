import Foundation

struct MorseStep: Equatable {
    let isOn: Bool
    /// Length in dot units.
    let units: Double
    /// Index into the message's characters.
    let character: Int
    /// Index into that character's dots and dashes.
    let symbol: Int
}

enum MorseCode {
    private static let table: [Character: String] = [
        "A": ".-", "B": "-...", "C": "-.-.", "D": "-..", "E": ".", "F": "..-.", "G": "--.",
        "H": "....", "I": "..", "J": ".---", "K": "-.-", "L": ".-..", "M": "--", "N": "-.",
        "O": "---", "P": ".--.", "Q": "--.-", "R": ".-.", "S": "...", "T": "-", "U": "..-",
        "V": "...-", "W": ".--", "X": "-..-", "Y": "-.--", "Z": "--..",
        "0": "-----", "1": ".----", "2": "..---", "3": "...--", "4": "....-",
        "5": ".....", "6": "-....", "7": "--...", "8": "---..", "9": "----.",
        ".": ".-.-.-", ",": "--..--", "?": "..--..", "'": ".----.", "!": "-.-.--", "/": "-..-.",
        "(": "-.--.", ")": "-.--.-", "&": ".-...", ":": "---...", ";": "-.-.-.", "=": "-...-",
        "+": ".-.-.", "-": "-....-", "_": "..--.-", "\"": ".-..-.", "$": "...-..-", "@": ".--.-."
    ]

    /// Standard timing is defined by the word PARIS, which is 50 units long.
    static func wordsPerMinute(unit: Double) -> Double { 60 / (50 * unit) }

    /// Dots and dashes for a character, ignoring case and accents. Nil if Morse has no code for it.
    static func symbols(for character: Character) -> String? {
        let plain = String(character)
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            .uppercased()
        return plain.count == 1 ? plain.first.flatMap { table[$0] } : nil
    }

    /// Dot 1, dash 3, gaps of 1 between symbols, 3 between letters and 7 between words.
    /// Ends with a word gap so that looping messages stay readable. Unknown characters are skipped.
    static func steps(for text: String) -> [MorseStep] {
        var steps: [MorseStep] = []
        func setGap(_ units: Double) {
            guard let last = steps.last, !last.isOn, last.units < units else { return }
            steps[steps.count - 1] = MorseStep(isOn: false, units: units,
                                               character: last.character, symbol: last.symbol)
        }
        for (index, character) in text.enumerated() {
            if character.isWhitespace { setGap(7) }
            guard let symbols = symbols(for: character) else { continue }
            for (position, symbol) in symbols.enumerated() {
                steps.append(MorseStep(isOn: true, units: symbol == "-" ? 3 : 1,
                                       character: index, symbol: position))
                steps.append(MorseStep(isOn: false, units: 1, character: index, symbol: position))
            }
            setGap(3)
        }
        setGap(7)
        return steps
    }
}

/// Flashes a message in Morse and publishes which symbol is currently playing.
@MainActor
final class MorsePlayer: ObservableObject, LightSource {
    @Published private(set) var current: MorseStep?

    var wake: (() -> Void)?
    private let text: () -> String
    private let loops: () -> Bool
    private var steps: [MorseStep] = []
    private var index = 0

    init(text: @escaping () -> String, loops: @escaping () -> Bool) {
        self.text = text
        self.loops = loops
    }

    static func sos() -> MorsePlayer { MorsePlayer(text: { "SOS" }, loops: { true }) }

    func start() {
        steps = MorseCode.steps(for: text())
        index = 0
    }

    func stop() { current = nil }

    func frame(_ tick: LightTick) -> LightFrame {
        guard !steps.isEmpty else { return .released(next: .seconds(1)) }
        // The last step is the gap before repeating.
        if index == steps.count - 1 && !loops() { return .finished }
        let step = steps[index]
        index = (index + 1) % steps.count
        current = step
        return .level(step.isOn ? 1 : 0, next: .intervals(step.units))
    }
}
