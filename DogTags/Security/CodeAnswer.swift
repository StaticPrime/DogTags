import DogTagsKit
import Foundation

/// What checking one code found, in words for whoever stands at the door.
nonisolated struct CodeAnswer: Hashable, Sendable {
    /// The better ones first. With several codes in view, the worst is the one that's shown large.
    enum Verdict: Int, Hashable {
        /// It isn't a signed code. Beside one that is, it says nothing either way: plenty of badges have both.
        case notSigned
        case genuine, expired, unreadable
        case unknownKey
        /// The key is on this Mac, or may be, but couldn't be read.
        case keyUnread
        case forged

        var title: String {
            switch self {
            case .notSigned: "Not Signed"
            case .genuine: "Genuine"
            case .expired: "Expired"
            case .unreadable: "Can’t Be Read"
            case .unknownKey: "Signed by an Unknown Key"
            case .keyUnread: "Can’t Be Checked"
            case .forged: "Not Genuine"
            }
        }

        /// A shape of its own for each, so none is told by its color alone.
        var symbol: String {
            switch self {
            case .notSigned: "minus.circle"
            case .genuine: "checkmark.seal.fill"
            case .expired: "calendar.badge.exclamationmark"
            case .unreadable: "questionmark.square.dashed"
            case .unknownKey: "person.fill.questionmark"
            case .keyUnread: "lock.fill"
            case .forged: "xmark.octagon.fill"
            }
        }
    }

    let verdict: Verdict
    /// What it means, in a sentence or two.
    let explanation: String
    /// What the code says, fit to show; nil when it can't be read.
    var value: String?
    /// "Good through June 30, 2027".
    var lastDay: String?
    var keyName: String?
    var keyID: SigningKeyID?

    /// Whether what it says is to be compared with the badge and the person: it's just what was signed.
    var isAsSigned: Bool { verdict == .genuine || verdict == .expired }
    static let compare = "Compare this with the badge and the person."

    /// What goes over the value.
    var valueTitle: String {
        switch verdict {
        case .genuine, .expired, .notSigned: "The code says"
        // Nothing vouches for it.
        case .forged, .unknownKey, .keyUnread, .unreadable: "The code claims"
        }
    }

    /// - Parameter unread: Why a key that's on this Mac couldn't be read, by its number.
    init(_ check: CodeCheck, unread: (SigningKeyID) -> KeyStoreError? = { _ in nil }) {
        switch check {
        case let .genuine(code, key):
            self.init(verdict: .genuine, explanation: "It says just what was signed.", code: code, keyName: key.name)
            lastDay = code.expiry.map { "Good through \(Self.day($0))" } ?? "It doesn’t expire"
        case let .expired(code, key):
            let day = code.expiry.map(Self.day)
            self.init(verdict: .expired, explanation: day.map { "Its last day was \($0)." } ?? "Its last day has passed.", code: code, keyName: key.name)
        case let .forged(code, key):
            self.init(verdict: .forged, explanation: "The code was changed or made up. It names a key that didn’t sign it.", code: code, keyName: key.name)
        case let .unknownKey(code):
            if let error = unread(code.key) {
                self.init(verdict: .keyUnread, explanation: error.localizedDescription, code: code)
            } else {
                self.init(verdict: .unknownKey, explanation: "This Mac doesn’t have the key it was signed with, so there’s no telling whether it’s genuine.", code: code)
            }
        case .unreadable:
            self.init(verdict: .unreadable, explanation: "It starts as a signed code does, but it’s damaged, or part of it is missing, or it’s from a newer version of DogTags.")
        case let .notSigned(text):
            self.init(verdict: .notSigned, explanation: "It has no signature, so there’s nothing to check. Anybody could have made it.")
            value = Self.shown(text)
        }
    }

    private init(verdict: Verdict, explanation: String, code: SignedCode? = nil, keyName: String? = nil) {
        self.verdict = verdict
        self.explanation = explanation
        value = code.map { Self.shown($0.value) }
        keyID = code?.key
        self.keyName = keyName.map { Self.shown($0) }
    }

    /// All of it as VoiceOver says it.
    var spoken: String {
        var parts = [verdict.title + ".", explanation]
        if let value { parts.append("\(valueTitle): \(value).") }
        if let lastDay { parts.append(lastDay + ".") }
        if let keyName, isAsSigned { parts.append("Signed with \(keyName).") }
        if isAsSigned { parts.append(Self.compare) }
        return parts.joined(separator: " ")
    }

    // MARK: Writing

    /// The most characters shown of what a code says.
    static let longestShown = 400

    /// A value fit to show. It can come from anybody: on one line, no longer than there's room for, and with a mark in place of what can't
    /// be seen, or would turn the text around so that it reads as something else.
    static func shown(_ value: String) -> String {
        var text = "", count = 0, isAfterSpace = true
        for character in value {
            guard count < longestShown else { return text + "…" }
            if character.isWhitespace || character.isNewline {
                if !isAfterSpace { text.append(" "); count += 1 }
                isAfterSpace = true
                continue
            }
            isAfterSpace = false
            // Letters in some scripts are joined, or kept apart, by marks that can't be seen. A letter with a hundred accents is nobody's.
            let isPlain = character.unicodeScalars.count <= 12 && character.unicodeScalars.allSatisfy { scalar in
                switch scalar.properties.generalCategory {
                case .control, .surrogate, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator: false
                case .format: scalar.value == 0x200C || scalar.value == 0x200D
                default: true
                }
            }
            text.append(isPlain ? character : "\u{FFFD}")
            count += 1
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// "2027-06-30" as this Mac writes dates.
    static func day(_ stored: String) -> String {
        let parts = stored.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        // At noon, a day is the same day whatever the clocks do.
        guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) else { return stored }
        return date.formatted(date: .long, time: .omitted)
    }
}
