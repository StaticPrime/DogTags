import DogTagsKit
import Foundation

/// How long a password would keep out somebody who has the file it locks and can try as many as they like. It's a guess from how the password
/// is put together, on the careful side: nobody can tell how a password was thought of.
nonisolated enum PasswordStrength: Hashable, Sendable {
    case tooShort, weak, fair, strong

    init(_ password: String) {
        guard password.count >= KeyFile.shortestPassword else {
            self = .tooShort
            return
        }
        let bits = Self.bits(in: password)
        self = bits < 36 ? .weak : bits < 50 ? .fair : .strong
    }

    var isEnough: Bool { self != .tooShort }

    /// In plain words.
    var words: String {
        switch self {
        case .tooShort: "Too short: it needs at least \(KeyFile.shortestPassword) characters."
        case .weak: "Easy to guess. Four or more words that have nothing to do with each other make a better one."
        case .fair: "Fair. A longer one would be harder to guess."
        case .strong: "Hard to guess, if you don’t use it for anything else."
        }
    }

    // MARK: Guessing

    /// How many times the guesses double, roughly. Words, years and runs like "1234" are among the first things tried, so they count for
    /// far less than as many characters picked at random.
    static func bits(in password: String) -> Double {
        let characters = Array(password.prefix(200))
        var bits = 0.0, seen: Set<String> = [], start = 0
        while start < characters.count {
            let kind = Kind(characters[start])
            var end = start + 1
            while end < characters.count, Kind(characters[end]) == kind { end += 1 }
            let run = String(characters[start..<end])
            // The same thing again adds next to nothing.
            bits += seen.insert(run.lowercased()).inserted ? kind.bits(in: run) : 1
            start = end
        }
        return bits
    }

    private enum Kind {
        case letters, digits, others

        init(_ character: Character) {
            self = character.isLetter ? .letters : character.isWholeNumber ? .digits : .others
        }

        func bits(in run: String) -> Double {
            let length = Double(run.count), isPlain = PasswordStrength.isPlain(run.lowercased())
            switch self {
            case .letters:
                if isPlain { return 3 }
                // Capitals here and there aren't how words are written.
                let capitals = run.dropFirst().filter(\.isUppercase).count
                if capitals > 0, capitals < run.count - 1 { return length * 5.2 }
                return min(length * 4.7, 12 + max(length - 5, 0))
            case .digits:
                if isPlain { return 3 }
                if run.count == 4, run.hasPrefix("19") || run.hasPrefix("20") { return 6 }
                return length * 3.3
            case .others:
                return Set(run).count == 1 ? 2 + length * 0.5 : length * 4.5
            }
        }
    }

    /// Whether it's one of the first things anybody would try: a word everybody uses, one character over and over, or a row of keys.
    private static func isPlain(_ run: String) -> Bool {
        guard run.count > 2 else { return false }
        if Set(run).count == 1 || usual.contains(run) { return true }
        return rows.contains { $0.contains(run) || $0.contains(String(run.reversed())) }
    }

    private static let rows = ["abcdefghijklmnopqrstuvwxyz", "qwertyuiop", "asdfghjkl", "zxcvbnm", "01234567890", "qwertzuiop", "azertyuiop"]
    private static let usual: Set<String> = ["password", "passwort", "passwd", "pass", "letmein", "welcome", "admin", "administrator", "login", "secret", "master", "dragon",
                                             "monkey", "football", "baseball", "sunshine", "princess", "iloveyou", "trustno", "changeme", "default", "guest", "test", "badge",
                                             "badges", "dogtags", "dogtag", "signing", "key", "backup", "contraseña", "senha", "motdepasse"]
}
