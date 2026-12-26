import DogTagsKit
import Foundation

/// What the printer is asked to be, from the command line.
struct ToolOptions {
    struct Mistake: Error { var words: String }

    /// Something wrong with the printer, to see how DogTags takes it.
    enum Trouble: String, CaseIterable {
        /// Takes jobs as it should.
        case none
        /// Takes a little of a job and then no more, as one that's out of cards does.
        case stall
        /// Answers a byte at a time.
        case dribble
        /// Hangs up partway through a job.
        case hangUp = "hang-up"
        /// Hangs up after every job and every answer.
        case shortTempered = "hang-up-after"
        /// Never answers.
        case silent
        /// Answers every question with ten megabytes of nothing.
        case flood
    }

    var language = DirectLanguage.magicard
    var port: UInt16 = PrinterAddress.usualPort
    var folder: URL?
    var condition = VirtualPrinter.Condition.ready
    var ending = VirtualPrinter.Ending.line
    var isSlow = false
    var showsTracks = false
    var isOnNetwork = false
    var trouble = Trouble.none
    /// A printer for each kind of trouble, on ports next to each other.
    var hasEveryTrouble = false
    var showsHelp = false

    static let usage = """
        Stands in for a card printer on the network, for trying DogTags' own drivers without one.

          virtual-card-printer --language magicard|evolis [--port 9100] [--folder path] [--say \(VirtualPrinter.Condition.allCases.map(\.rawValue).joined(separator: "|"))]
                               [--ends \(VirtualPrinter.Ending.allCases.map(\.rawValue).joined(separator: "|"))] [--slow] [--show-tracks] [--network] [--trouble \(Trouble.allCases.map(\.rawValue).joined(separator: "|"))|all]

          --language     what it's spoken to in
          --port         the port it listens on, 9100 unless it's given
          --folder       where it saves a picture of each side it prints, as PNG files; it saves none without this
          --say          how it says it is when it's asked
          --ends         how an Evolis ends its answers, which its maker doesn't say: with a line's end, a zero, or nothing after "OK"
          --slow         takes a job at about the speed of a real printer
          --show-tracks  shows what a job writes to the magnetic stripe, which is left out otherwise
          --network      lets other computers reach it; without this, only this Mac can
          --trouble      goes wrong in some way; "all" has a printer for each way, on ports next to each other

        In DogTags, choose File > Print Directly, then Add by Address, and type 127.0.0.1 (with the port, if it isn't 9100).
        """

    init(_ arguments: some Sequence<String>) throws {
        var arguments = arguments.makeIterator(), hasLanguage = false
        while let argument = arguments.next() {
            func value() throws -> String {
                guard let value = arguments.next() else { throw Mistake(words: "\(argument) needs something after it.") }
                return value
            }
            func one<Choice: RawRepresentable & CaseIterable>(of: Choice.Type) throws -> Choice where Choice.RawValue == String {
                let text = try value()
                guard let choice = Choice(rawValue: text) else {
                    throw Mistake(words: "\(argument) can be \(Choice.allCases.map(\.rawValue).joined(separator: ", ")), not “\(text)”.")
                }
                return choice
            }
            switch argument {
            case "--language": (language, hasLanguage) = (try one(of: DirectLanguage.self), true)
            case "--port":
                let text = try value()
                guard let number = UInt16(text), number > 0 else { throw Mistake(words: "--port is a number from 1 to 65535, not “\(text)”.") }
                port = number
            case "--folder": folder = URL(fileURLWithPath: try value(), isDirectory: true)
            case "--say": condition = try one(of: VirtualPrinter.Condition.self)
            case "--ends": ending = try one(of: VirtualPrinter.Ending.self)
            case "--slow": isSlow = true
            case "--show-tracks": showsTracks = true
            case "--network": isOnNetwork = true
            case "--trouble":
                let text = try value()
                if text == "all" {
                    hasEveryTrouble = true
                } else if let trouble = Trouble(rawValue: text) {
                    self.trouble = trouble
                } else {
                    throw Mistake(words: "--trouble can be \(Trouble.allCases.map(\.rawValue).joined(separator: ", ")) or all, not “\(text)”.")
                }
            case "--help", "-h": showsHelp = true
            default: throw Mistake(words: "“\(argument)” isn’t something it knows.")
            }
        }
        guard hasLanguage || showsHelp else { throw Mistake(words: "Say what it’s spoken to in: --language magicard or --language evolis.") }
        guard !hasEveryTrouble || Int(port) + Trouble.allCases.count - 1 <= 65535 else { throw Mistake(words: "There aren’t enough ports after \(port).") }
    }
}
