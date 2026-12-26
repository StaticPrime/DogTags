import Foundation

/// What an Evolis printer can be asked, in the order it's asked. Every one of these only reads.
///
/// How the last command went is asked first, so it's about the job. The ribbon comes last: every model knows that question, so an answer to
/// one that a printer doesn't know isn't what it has to say of its last command the next time.
enum EvolisQuestion: String, CaseIterable {
    /// How the last command went.
    case lastAnswer = "Rlr"
    /// How many cards the ribbon has left. The guide says it's not exact. It's a capital i, the only capital among the counters' letters.
    case cardsLeft = "Rco;I"
    /// Whether a color ribbon isn't at the mark at its end.
    case ribbonEnd = "Rcr"
    case firmware = "Rfv"
    /// The ribbon it's set to.
    case ribbon = "Rr"

    /// The questions a printer has an answer to, going by the marks beside each in the guide. `dialect` is the catalog's word for it.
    static func known(to dialect: String?) -> [EvolisQuestion] {
        switch dialect {
        case "tattoo": [.lastAnswer, .cardsLeft, .ribbon]
        case "dualys": [.lastAnswer, .cardsLeft, .ribbonEnd, .ribbon]
        default: allCases
        }
    }
}

/// An answer: a line of text, or a mark of its own from a printer that's set to say no more than how a command went.
///
/// The guide gives few of the texts, "OK" and some that start with "ERR", and doesn't say how they end. A line's end or a zero is taken
/// for it, and so is a whole "OK".
enum EvolisAnswer: Equatable {
    case text(String)
    case done
    /// With the guide's letter for what went wrong.
    case refused(UInt8)

    /// Nil when there's nothing in it to go by.
    init?(_ answer: Data) {
        let answer = answer.prefix(Self.longest).drop(while: Self.isEnd)
        guard let first = answer.first else { return nil }
        if first == Self.doneMark {
            self = .done
        } else if first == Self.refusedMark {
            guard let code = answer.dropFirst().first else { return nil }
            self = .refused(code)
        } else {
            let line = answer.prefix { !Self.isEnd($0) }
            guard line.allSatisfy({ (0x20...0x7E).contains($0) }) else { return nil }
            let text = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            self = .text(text)
        }
    }

    static func isWhole(_ answer: Data) -> Bool {
        let answer = answer.drop(while: isEnd)
        guard let first = answer.first else { return false }
        if first == doneMark { return true }
        if first == refusedMark { return answer.count > 1 }
        return answer.contains(where: isEnd) || answer.elementsEqual("OK".utf8) || answer.count >= longest
    }

    /// No answer in the guide is nearly this long, in bytes.
    private static let longest = 200
    private static let doneMark: UInt8 = 0x06, refusedMark: UInt8 = 0x15
    private static func isEnd(_ byte: UInt8) -> Bool { byte == 13 || byte == 10 || byte == 0 }
}

extension EvolisDriver {
    private var asked: [EvolisQuestion] { EvolisQuestion.known(to: use.dialect) }

    var questions: [Data] {
        asked.map { question in
            var commands = EvolisCommands()
            commands.say(question.rawValue)
            return commands.data
        }
    }

    func isWhole(_ answer: Data) -> Bool { EvolisAnswer.isWhole(answer) }

    func status(from answers: [Data?]) -> DirectStatus {
        var said: [EvolisQuestion: EvolisAnswer] = [:]
        for (question, answer) in zip(asked, answers) { said[question] = answer.flatMap { EvolisAnswer($0) } }
        func text(_ question: EvolisQuestion) -> String? {
            guard case let .text(text)? = said[question], !text.uppercased().hasPrefix("ERR") else { return nil }
            return text
        }

        var status = DirectStatus()
        let ribbon = text(.ribbon)?.lowercased()
        status.ribbon = profile.setting(.ribbon)?.choices.first { $0.id.lowercased() == ribbon }?.title
        status.cardsLeft = text(.cardsLeft).flatMap { Int($0) }.flatMap { (0...10_000).contains($0) ? $0 : nil }
        // What an unknown question gets is no version.
        status.firmware = text(.firmware).flatMap { $0 == "OK" || $0.count > 40 ? nil : $0 }
        status.state = Self.state(said[.lastAnswer])
        // Only a color ribbon has the mark.
        if ribbon?.hasPrefix("ymc") == true, case let .text(end)? = said[.ribbonEnd], end.uppercased().hasPrefix("ERR") {
            switch status.state {
            case .ready: status.state = .stopped([.ribbonOut])
            case let .stopped(problems): status.state = .stopped([.ribbonOut] + problems)
            case .busy, .unknown: break
            }
        }
        return status
    }

    /// How the printer is, from how it says its last command went.
    private static func state(_ answer: EvolisAnswer?) -> DirectStatus.State {
        switch answer {
        case nil: return .unknown
        case .done: return .ready
        case let .refused(code):
            switch code {
            case UInt8(ascii: "C"): return .stopped([.coverOpen])
            case UInt8(ascii: "K"), UInt8(ascii: "D"), UInt8(ascii: "W"): return .stopped([.stripeNotWritten])
            case UInt8(ascii: "F"): return .stopped([.other("Feeder error")])
            case UInt8(ascii: "R"): return .stopped([.other("Ribbon error")])
            case UInt8(ascii: "T"): return .stopped([.other("Mechanical error")])
            // A command it didn't take says nothing of how it is.
            default: return .unknown
            }
        case let .text(text)?:
            switch text.uppercased() {
            // It asks for cleaning only when the last command went well.
            case "OK", "ERR NEED CLEANING": return .ready
            case "NO CARD": return .stopped([.noCards])
            case "ERR CARD": return .stopped([.cardStuck])
            case "ERR_MAGN", "ERR MAGN": return .stopped([.stripeNotWritten])
            case let words where words.hasPrefix("ERR"): return .stopped([.other(String(text.prefix(60)))])
            default: return .unknown
            }
        }
    }
}
