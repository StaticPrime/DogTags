import Foundation
import Testing
@testable import DogTagsKit

/// What Evolis printers are asked, and what's made of their answers.
struct EvolisStatusTests {
    typealias P = EvolisProbe

    /// A status from answers by question, as text with its end.
    private func status(_ answers: [String: String], _ model: String = "quantum") -> DirectStatus {
        let driver = P.driver(model)
        let asked = driver.questions.map { String(decoding: $0.dropFirst().dropLast(), as: UTF8.self) }
        return driver.status(from: asked.map { answers[$0].map { Data($0.utf8) } })
    }

    /// Every one is a command that reads, going by the guide: "R" and what's read. None moves a card or sets anything. The counter's letter
    /// is a capital i, which looks like a small L in print; and the ribbon, which every model knows, is asked last.
    @Test func onlyQuestionsAreAsked() {
        #expect(P.driver("quantum").questions == [P.say("Rlr"), P.say("Rco;I"), P.say("Rcr"), P.say("Rfv"), P.say("Rr")])
        #expect(P.driver("kiosk").questions == P.driver("quantum").questions && P.driver("new-pebble").questions == P.driver("quantum").questions)
        #expect(P.driver("dualys").questions == [P.say("Rlr"), P.say("Rco;I"), P.say("Rcr"), P.say("Rr")])
        #expect(P.driver("tattoo").questions == [P.say("Rlr"), P.say("Rco;I"), P.say("Rr")])
        for question in P.models.flatMap({ P.driver($0.id).questions }) {
            #expect(question.first == 27 && question.dropFirst().first == UInt8(ascii: "R") && question.last == 13 && question.count <= 7)
        }
    }

    @Test func aPrinterThatsWell() {
        let answers = ["Rlr": "OK\r", "Rr": "ymcko\r", "Rcr": "OK\r", "Rco;I": "57\r", "Rfv": "B12.34\r"]
        #expect(status(answers) == DirectStatus(.ready, ribbon: "Color, black and clear coat (YMCKO)", cardsLeft: 57, firmware: "B12.34"))
        // One that has fewer questions is asked fewer.
        #expect(status(answers, "tattoo") == DirectStatus(.ready, ribbon: "Color, black and clear coat (YMCKO)", cardsLeft: 57))
        #expect(status(["Rlr": "OK\0", "Rr": "Ka\r\n"]) == DirectStatus(.ready, ribbon: "Black wax, for cardboard, polyester and ABS cards"))
        // It asks to be cleaned and goes on.
        #expect(status(["Rlr": "ERR NEED CLEANING\r"]) == DirectStatus(.ready))
        // Set to answer with marks, all it says is that the last command went well.
        #expect(status(["Rlr": "\u{06}"]) == DirectStatus(.ready))
    }

    @Test func aPrinterThatNeedsSomebody() {
        for (said, problem) in [("NO CARD", DirectProblem.noCards), ("ERR CARD", .cardStuck), ("ERR_MAGN", .stripeNotWritten), ("err magn", .stripeNotWritten),
                                ("ERR 12", .other("ERR 12"))] {
            #expect(status(["Rlr": "\(said)\r"]).state == .stopped([problem]), "\(said)")
        }
        for (code, problem) in [("C", DirectProblem.coverOpen), ("K", .stripeNotWritten), ("D", .stripeNotWritten), ("W", .stripeNotWritten),
                                ("F", .other("Feeder error")), ("R", .other("Ribbon error")), ("T", .other("Mechanical error"))] {
            #expect(status(["Rlr": "\u{15}\(code)"]).state == .stopped([problem]), "\(code)")
        }
        // Not taking a command says nothing of how it is.
        #expect(status(["Rlr": "\u{15}Z"]).state == .unknown && status(["Rlr": "\u{15}"]).state == .unknown)
    }

    /// Only a color ribbon has a mark at its end, so only then is not finding it news.
    @Test func aRibbonThatsUsedUp() {
        #expect(status(["Rlr": "OK\r", "Rr": "ymckok\r", "Rcr": "ERR\r"]).state == .stopped([.ribbonOut]))
        #expect(status(["Rlr": "NO CARD\r", "Rr": "ymcko\r", "Rcr": "ERR\r"]).state == .stopped([.ribbonOut, .noCards]))
        #expect(status(["Rlr": "OK\r", "Rr": "kb\r", "Rcr": "ERR\r"]).state == .ready && status(["Rlr": "OK\r", "Rcr": "ERR\r"]).state == .ready)
        #expect(status(["Rr": "ymcko\r", "Rcr": "ERR\r"]).state == .unknown)
    }

    @Test func whatCantBeReadIsUnknown() {
        #expect(status([:]) == DirectStatus() && P.driver("quantum").status(from: []) == DirectStatus())
        for said in ["", "\r", "\0\0", "HELLO\r", "é\r", "\u{1B}Rlr\r", "O\u{01}K\r"] {
            #expect(status(["Rlr": said, "Rr": said, "Rcr": said, "Rco;I": said]) == DirectStatus(), "\(said.debugDescription)")
        }
        // A number that isn't one, or that no ribbon has.
        for said in ["-1\r", "99999999999999999999\r", "10001\r", "5.5\r", "ERR\r"] { #expect(status(["Rco;I": said]).cardsLeft == nil, "\(said.debugDescription)") }
        #expect(status(["Rco;I": "0\r"]).cardsLeft == 0)
        for said in ["OK\r", "ERR\r", String(repeating: "A", count: 41) + "\r"] { #expect(status(["Rfv": said]).firmware == nil, "\(said.debugDescription)") }
        // Something long is cut short before anybody sees it.
        #expect(status(["Rlr": "ERR " + String(repeating: "A", count: 5000) + "\r"]).state == .stopped([.other("ERR " + String(repeating: "A", count: 56))]))
    }

    @Test func answersComeInPieces() {
        let driver = P.driver("quantum")
        for whole in ["OK\r", "OK", "ymcko\r", "ymcko\n", "\r\nOK\r", "57\0", "\u{06}", "\u{15}C", String(repeating: "A", count: 200)] {
            let bytes = Data(whole.utf8)
            #expect(driver.isWhole(bytes) && driver.isWhole((Data([1]) + bytes).dropFirst()), "\(whole.debugDescription)")
        }
        for part in ["", "\r", "\r\n", "O", "OKAY", "ymck", "ERR", "\u{15}"] { #expect(!driver.isWhole(Data(part.utf8)), "\(part.debugDescription)") }
    }

    @Test func answersCanBeAnything() {
        var numbers = SeededNumbers(state: 23)
        let words = ["OK", "ERR", "NO CARD", "ymcko", "\r", "\0", "\u{06}", "\u{15}", "9", "-"].map { Data($0.utf8) }
        for model in P.models {
            let driver = P.driver(model.id)
            for _ in 0..<500 {
                let answers: [Data?] = (0..<Int.random(in: 0...7, using: &numbers)).map { _ in
                    switch Int.random(in: 0..<4, using: &numbers) {
                    case 0: nil
                    case 1: Data((0..<Int.random(in: 0...300, using: &numbers)).map { _ in UInt8.random(in: 0...255, using: &numbers) })
                    default: (0..<Int.random(in: 0...5, using: &numbers)).reduce(into: Data()) { data, _ in data += words.randomElement(using: &numbers)! }
                    }
                }
                for answer in answers.compactMap(\.self) { _ = driver.isWhole(answer) }
                let status = driver.status(from: answers)
                #expect((status.cardsLeft ?? 0) >= 0 && (status.firmware?.count ?? 0) <= 40)
                if case let .stopped(problems) = status.state { #expect(!problems.isEmpty && problems.allSatisfy { $0.words.count < 120 }) }
            }
        }
    }
}
