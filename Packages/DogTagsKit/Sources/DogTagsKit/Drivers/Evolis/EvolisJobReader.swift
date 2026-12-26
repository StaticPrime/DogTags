import Foundation

/// Reads Evolis jobs back, going by the maker's programming guide and by what real jobs have been seen to hold. It shares nothing with
/// the code that writes them.
///
/// The bytes are commands: ESC, a word, what it's given with semicolons between, and a CR. ESC can be left out after a CR, and zeros
/// between commands are passed over. Bitmaps are the only commands with bytes of any kind in them, and their length is known before
/// them. A job goes on to `Se`, with the copies that are asked for right after it. Copies asked for with nothing before them, because the
/// rest was read already, are a job with no sides.
///
/// Sides come out as a landscape card is looked at, whichever way the badge was designed: nothing in a job says which that was.
enum EvolisJobReader {
    static func read(_ data: Data) -> (job: JobReading, length: Int)? {
        var scan = EvolisScan(data)
        guard let commands = scan.job() else { return nil }
        var reading = EvolisReading()
        for command in commands { reading.take(command) }
        return (reading.finish(with: scan.problems), scan.place)
    }
}

/// Lines and dots, as the guide has them.
private enum EvolisLines {
    static let dots = 648, count = 1016, bytes = 81

    /// How many bits a dot has at a number of levels.
    static func bits(_ levels: Int) -> Int? { [2: 1, 32: 5, 64: 6, 128: 7][levels] }
}

private struct EvolisCommand {
    var word: String
    var values: [String] = []
    /// A bitmap's bytes, or a track's text.
    var data: Data?
    /// For part of a bitmap: the line it starts on.
    var firstLine = 0
    var isPacked: Bool { word == "Dbc" }

    /// As it was sent, without its data.
    var text: String { ([word] + values).joined(separator: ";") }
}

// MARK: - Finding the commands

/// Goes through the bytes from command to command without looking into bitmaps, so it's quick to start over each time more has come.
private struct EvolisScan {
    private let bytes: [UInt8]
    private(set) var place = 0
    private(set) var problems: [String] = []
    /// Whether a command can start here with no ESC.
    private var isAfterEnd = false

    /// Far more than any card takes. What's longer isn't a job.
    private static let mostBytes = 16 << 20, mostCommands = 2000, longestCommand = 512

    private enum Step { case command(EvolisCommand), partial, nothing }

    init(_ data: Data) { bytes = [UInt8](data.prefix(Self.mostBytes)) }

    /// The commands of the first job; nil when it hasn't all come.
    mutating func job() -> [EvolisCommand]? {
        var commands: [EvolisCommand] = []
        while true {
            switch next() {
            case .partial:
                guard bytes.count >= Self.mostBytes else { return nil }
                problem("The job doesn’t end.")
                place = bytes.count
                return commands
            case .nothing: continue
            case let .command(command):
                commands.append(command)
                if command.word == "Sc", commands.count == 1 {
                    guard takeCopies(into: &commands) else { return nil }
                    return commands
                }
                if commands.count >= Self.mostCommands {
                    problem("There are too many commands.")
                    return commands
                }
                guard command.word == "Se" else { continue }
                guard takeCopies(into: &commands) else { return nil }
                return commands
            }
        }
    }

    /// Notes what's wrong, up to a point: long damaged bytes have the same thing wrong over and over.
    private mutating func problem(_ words: @autoclosure () -> String) {
        guard problems.count < EvolisReading.mostProblems else { return }
        let words = words()
        if problems.last != words { problems.append(words) }
    }

    private mutating func skipZeros() { while place < bytes.count, bytes[place] == 0 { place += 1 } }

    /// Takes the commands after a job's end that ask for the same card again, and the zeros after them. False when one has only partly come.
    private mutating func takeCopies(into commands: inout [EvolisCommand]) -> Bool {
        while commands.count < Self.mostCommands {
            skipZeros()
            let before = self, left = bytes[place...].prefix(4)
            if !left.isEmpty, left.count < 4, [27, 83, 99, 13].starts(with: left) { return false }
            guard case let .command(command) = next(), command.word == "Sc" else {
                self = before
                return true
            }
            commands.append(command)
        }
        return true
    }

    private mutating func next() -> Step {
        skipZeros()
        let start = place
        guard start < bytes.count else { return .partial }
        let word = bytes[start] == 27 ? start + 1 : start
        guard word > start || isAfterEnd else { return stray(from: start) }
        var end = word
        while end < bytes.count, end - word <= 6, Self.isLetter(bytes[end]) { end += 1 }
        guard end < bytes.count else { return .partial }
        let separator: UInt8 = 59, stop: UInt8 = 13
        guard (2...5).contains(end - word), bytes[end] == separator || bytes[end] == stop else { return stray(from: start) }

        var command = EvolisCommand(word: String(decoding: bytes[word..<end], as: UTF8.self))
        if command.word == "Db" || command.word == "Dbc" { return bitmap(command, from: end) }
        guard let last = bytes[end...].prefix(Self.longestCommand).firstIndex(of: stop) else {
            if bytes.count - end < Self.longestCommand { return .partial }
            return stray(from: start)
        }
        place = last + 1
        isAfterEnd = true
        guard end < last else { return .command(command) }
        let rest = bytes[(end + 1)..<last]
        if command.word == "Dm" {
            // A track's text isn't said with the rest: it's somebody's.
            let parts = rest.split(separator: separator, maxSplits: 1, omittingEmptySubsequences: false), isNumbered = parts.count == 2 && parts[0].count == 1
            command.values = isNumbered ? [Self.text(parts[0])] : []
            command.data = Data(isNumbered ? parts[1] : rest)
        } else {
            command.values = rest.split(separator: separator, omittingEmptySubsequences: false).map(Self.text)
        }
        return .command(command)
    }

    /// `Db;panel;levels;` and the dots, or `Dbc;panel;levels;[first line;]bytes;` and the packed dots.
    private mutating func bitmap(_ command: EvolisCommand, from end: Int) -> Step {
        var command = command, place = end
        /// What's up to the next semicolon; nil when it isn't there within a few bytes.
        func value() -> (text: String?, isPartial: Bool) {
            guard place < bytes.count, bytes[place] == 59 else { return (nil, place >= bytes.count) }
            let from = place + 1, part = bytes[from...].prefix(8)
            guard let stop = part.firstIndex(of: 59) else { return (nil, part.count < 8 && part.allSatisfy(Self.isPlain)) }
            guard part[..<stop].allSatisfy(Self.isPlain) else { return (nil, false) }
            place = stop
            return (String(decoding: part[..<stop], as: UTF8.self), false)
        }

        for _ in 0..<2 {
            let (text, isPartial) = value()
            guard let text else { return isPartial ? .partial : unreadable(command) }
            command.values.append(text)
        }
        guard let levels = Int(command.values[1]), let bits = EvolisLines.bits(levels) else { return unreadable(command) }
        var length = EvolisLines.dots * EvolisLines.count * bits / 8
        if command.isPacked {
            let (text, isPartial) = value()
            guard let text else { return isPartial ? .partial : unreadable(command) }
            guard let number = Int(text), number >= 0 else { return unreadable(command) }
            command.values.append(text)
            length = number
            // The guide has two forms. Every line takes a byte at least, so a number lower than the lines there are is the first line.
            if number < EvolisLines.count {
                let (text, isPartial) = value()
                guard let text else { return isPartial ? .partial : unreadable(command) }
                guard let count = Int(text), count >= 0 else { return unreadable(command) }
                command.values.append(text)
                (command.firstLine, length) = (number, count)
            }
            guard length <= Self.mostBytes / 2 else { return unreadable(command) }
        }
        let from = place + 1
        guard bytes.count - from > length else { return .partial }
        command.data = Data(bytes[from..<from + length])
        self.place = from + length
        isAfterEnd = bytes[self.place] == 13
        if isAfterEnd { self.place += 1 } else { problem("“\(command.text)” isn’t followed by the end of a command.") }
        return .command(command)
    }

    /// A bitmap whose length can't be known: nothing after it can be found for sure.
    private mutating func unreadable(_ command: EvolisCommand) -> Step {
        problem("“\(command.text)” can’t be read.")
        place += 1
        isAfterEnd = false
        return .nothing
    }

    /// Passes over what isn't a command, to the next ESC.
    private mutating func stray(from start: Int) -> Step {
        let next = bytes[(start + 1)...].firstIndex(of: 27) ?? bytes.count
        problem("There’s something in it that isn’t a command.")
        place = next
        isAfterEnd = false
        return .nothing
    }

    private static func isLetter(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) }
    private static func isPlain(_ byte: UInt8) -> Bool { isLetter(byte) || (48...57).contains(byte) }
    /// What a command is given, with anything that can't be shown left out.
    private static func text(_ bytes: ArraySlice<UInt8>) -> String { String(decoding: bytes.filter { (0x20...0x7E).contains($0) }, as: UTF8.self) }
}

// MARK: - What they mean

/// What a printer would do with the commands, one after another.
private struct EvolisReading {
    static let mostProblems = 50

    private var job = JobReading()
    private var ribbon: String?
    private var formats: [String: String] = [:]
    private var hasStarted = false, hasEnded = false
    /// Whether a card was fed by a command of its own, and whether one is fed only when there's none in the printer.
    private var hasCard = false, feedsWhenEmpty = false
    private var isStripeWritten = false
    /// The panels each side has had, in order.
    private var panels: [[String]] = []

    /// The panels of each ribbon, in the order they come round.
    private static let ribbons: [String: (front: [String], back: [String])] = {
        let color = ["y", "m", "c", "k", "o"], black = ["k"]
        var ribbons = ["ymcko": (color, color), "ymckos": (color, color), "ymckok": (color, black), "ko": (["k", "o"], ["k", "o"])]
        for word in ["k", "kb", "kw", "kr", "kbl", "kgr", "kgo", "ksi", "ksc", "ktc", "ktp", "ka", "h", "ho"] { ribbons[word] = (black, black) }
        return ribbons
    }()

    mutating func take(_ command: EvolisCommand) {
        job.commands.append(command.text)
        switch command.word {
        case "Pr": takeRibbon(command)
        case "Pmc": takeCoercivity(command)
        case "Pmi":
            if !["F", "M", "B"].contains(command.values.first) { problem("“\(command.text)” isn’t a way to feed cards.") }
            feedsWhenEmpty = command.values.first == "B"
        case "Pmt":
            guard command.values.count == 2 else { return problem("“\(command.text)” isn’t a track and its format.") }
            formats[command.values[0]] = command.values[1]
        case "Ss":
            if hasStarted { problem("It starts twice.") }
            hasStarted = true
        case "Si", "Sib", "Sis", "Sic":
            if hasCard, !feedsWhenEmpty { problem("It feeds a second card.") }
            hasCard = true
        case "Sr": startSide(.front)
        case "Sv": startSide(.back)
        case "Db", "Dbc": takeBitmap(command)
        case "Dm": takeTrack(command)
        case "Smw":
            if job.tracks.isEmpty { problem("It writes a stripe with nothing to write.") }
            if isStripeWritten { problem("It writes the stripe twice.") }
            isStripeWritten = true
        case "Se": hasEnded = true
        case "Sc":
            if hasEnded { job.copies += 1 } else if job.commands.allSatisfy({ $0.hasPrefix("Sc") }) { job.copies = job.commands.count } else {
                problem("It asks for a copy before there’s a card.")
            }
        default: break
        }
    }

    mutating func finish(with problems: [String]) -> JobReading {
        if hasEnded, !hasStarted, !hasCard { problem("It ends without a start.") }
        if hasStarted, job.sides.isEmpty, job.tracks.isEmpty { problem("It prints nothing.") }
        if !job.tracks.isEmpty, !isStripeWritten { problem("It has text for a stripe, and nothing writes it.") }
        for (side, panels) in zip(job.sides, panels) { check(panels, on: side.side) }
        job.problems = problems + job.problems
        return job
    }

    private mutating func problem(_ words: String) {
        if job.problems.count < Self.mostProblems, job.problems.last != words { job.problems.append(words) }
    }

    // MARK: Ribbon and stripe

    private mutating func takeRibbon(_ command: EvolisCommand) {
        if hasStarted { problem("The ribbon is chosen after the start.") }
        guard let word = command.values.first?.lowercased(), Self.ribbons[word] != nil else {
            return problem("“\(command.text)” isn’t a ribbon in the guide.")
        }
        ribbon = word
    }

    private mutating func takeCoercivity(_ command: EvolisCommand) {
        switch command.values {
        case ["h"]: job.coercivity = .high
        case ["l"]: job.coercivity = .low
        default: problem("“\(command.text)” isn’t a strength for a stripe.")
        }
    }

    private mutating func takeTrack(_ command: EvolisCommand) {
        guard let number = command.values.first.flatMap({ Int($0) }), let track = StripeTrack(rawValue: number), let data = command.data else {
            return problem("“\(command.text)” isn’t a track.")
        }
        if isStripeWritten { problem("Track \(number) comes after the stripe was written.") }
        if job.tracks[track] != nil { problem("Track \(number) comes twice.") }
        if let format = formats["\(number)"], format != "\(number)" { problem("Track \(number) is written in another track’s format.") }
        let text = String(decoding: data, as: UTF8.self)
        if text.isEmpty { problem("Track \(number) is empty.") }
        // The printer puts the marks there itself. Its text is somebody's, and isn't said.
        if text.first == track.startMark || text.last == StripeTrack.endMark {
            problem("Track \(number) has marks of its own, and the printer adds them.")
        } else if !text.allSatisfy(track.allows) || track.changesLetters(of: text) {
            problem("Track \(number) has a character in it that it can’t hold.")
        }
        if text.count > track.capacity { problem("Track \(number) is too long.") }
        job.tracks[track] = text
    }

    // MARK: Sides

    private mutating func startSide(_ side: SideKind) {
        if !hasStarted { problem("A side comes before the start.") }
        if job.sides.contains(where: { $0.side == side }) { return problem("It prints the \(side == .front ? "front" : "back") twice.") }
        if side == .front, !job.sides.isEmpty { problem("The front comes after the back.") }
        job.sides.append(JobReading.Side(side))
        panels.append([])
    }

    private mutating func takeBitmap(_ command: EvolisCommand) {
        guard let data = command.data, command.values.count >= 2, let levels = Int(command.values[1]), let bits = EvolisLines.bits(levels) else { return }
        // A printer that never turns cards over isn't told which side it is.
        if job.sides.isEmpty { startSide(.front) }
        let panel = command.values[0], last = job.sides.count - 1
        let isDye = ["y", "m", "c"].contains(panel)
        guard isDye || panel == "k" || panel == "o" else { return problem("“\(panel)” isn’t a panel.") }
        if isDye == (levels == 2) { problem("“\(command.text)” has the wrong number of levels for its panel.") }
        if panels[last].contains(panel) { problem("“\(panel)” comes twice on a side.") }
        panels[last].append(panel)

        let inks: [UInt8]
        if command.isPacked {
            let (found, isWhole) = levels == 2 ? Self.unpackBits(data, from: command.firstLine) : Self.unpackLevels(data, bits: bits, from: command.firstLine)
            if !isWhole { problem("“\(command.text)” doesn’t hold as many dots as it should.") }
            inks = found
        } else {
            inks = Self.inks(data, bits: bits)
        }
        // Lying as it's sent, a landscape card has its left edge at the top.
        guard let dots = PanelDots(width: EvolisLines.dots, height: EvolisLines.count, values: inks)?.turned(quarters: 3) else { return }
        switch panel {
        case "y": job.sides[last].yellow = dots
        case "m": job.sides[last].magenta = dots
        case "c": job.sides[last].cyan = dots
        case "k": job.sides[last].resinBlack = dots
        default: job.sides[last].overlay = dots
        }
    }

    /// Whether a side's panels are the ribbon's, in its order.
    private mutating func check(_ panels: [String], on side: SideKind) {
        guard let ribbon, let known = Self.ribbons[ribbon] else { return }
        let order = side == .front ? known.front : known.back, name = side == .front ? "front" : "back"
        if panels.isEmpty { problem("The \(name) has no panels.") }
        if panels.contains(where: { !order.contains($0) }) { return problem("The \(name) has a panel that the ribbon doesn’t.") }
        if panels != order.filter(panels.contains) { problem("The \(name)’s panels aren’t in the ribbon’s order.") }
        let dyes = panels.filter { "ymc".contains($0) }
        if !dyes.isEmpty, dyes.count != 3 { problem("The \(name) has only some of the colors.") }
        // A ribbon with a clear coat that isn't told where it goes leaves the side without one.
        if order.contains("o"), !panels.contains("o"), let place = job.sides.firstIndex(where: { $0.side == side }) {
            job.sides[place].overlay = PanelDots(width: EvolisLines.count, height: EvolisLines.dots)
        }
    }

    // MARK: Dots

    /// Dots that follow each other bit after bit, each as many bits as it has: how much ink, from 0 to 255.
    private static func inks(_ data: Data, bits: Int) -> [UInt8] {
        let most = 1 << bits - 1, shades = (0...most).map { UInt8(($0 * 255 + most / 2) / most) }
        var inks: [UInt8] = [], held = 0, count = 0
        inks.reserveCapacity(EvolisLines.dots * EvolisLines.count)
        for byte in data {
            held = held << 8 | Int(byte)
            count += 8
            while count >= bits {
                count -= bits
                inks.append(shades[held >> count & most])
            }
            held &= 1 << count - 1
        }
        return inks
    }

    /// Black and white lines: 0 for one with no ink and 255 for one that's all ink, or else how many bytes of it follow.
    private static func unpackBits(_ data: Data, from firstLine: Int) -> (inks: [UInt8], isWhole: Bool) {
        let bytes = [UInt8](data)
        var lines = [UInt8](repeating: 0, count: firstLine * EvolisLines.bytes), place = 0, line = firstLine, isWhole = true
        while place < bytes.count, line < EvolisLines.count {
            let kind = Int(bytes[place])
            place += 1
            line += 1
            if kind == 255 || kind == 0 {
                lines += [UInt8](repeating: UInt8(kind), count: EvolisLines.bytes)
            } else {
                let count = min(kind, EvolisLines.bytes, bytes.count - place)
                if count < kind { isWhole = false }
                lines += bytes[place..<place + count]
                lines += [UInt8](repeating: 0, count: EvolisLines.bytes - count)
                place += count
            }
        }
        if place < bytes.count || line < EvolisLines.count { isWhole = false }
        lines += [UInt8](repeating: 0, count: (EvolisLines.count - line) * EvolisLines.bytes)
        return (inks(Data(lines), bits: 1), isWhole)
    }

    /// Lines of levels: a byte a dot, or with its highest bit set, a level and how often it's repeated, where 0 leaves the rest of the line
    /// bare. Bits that a level doesn't need add 256 each to the count.
    private static func unpackLevels(_ data: Data, bits: Int, from firstLine: Int) -> (inks: [UInt8], isWhole: Bool) {
        let most = 1 << bits - 1, total = EvolisLines.dots * EvolisLines.count, bytes = [UInt8](data)
        var inks = [UInt8](repeating: 0, count: total), dot = firstLine * EvolisLines.dots, place = 0, isWhole = true
        while place < bytes.count, dot < total {
            let byte = Int(bytes[place]), ink = UInt8(((byte & most) * 255 + most / 2) / most)
            place += 1
            guard byte & 0x80 != 0 else {
                inks[dot] = ink
                dot += 1
                continue
            }
            guard place < bytes.count else {
                isWhole = false
                break
            }
            let count = Int(bytes[place]) + ((byte & 0x7F) >> bits).nonzeroBitCount * 256, left = EvolisLines.dots - dot % EvolisLines.dots
            place += 1
            if count > left { isWhole = false }
            for index in dot..<dot + min(count == 0 ? 0 : count, left) { inks[index] = ink }
            dot += count == 0 ? left : min(count, left)
        }
        if place < bytes.count || dot < total { isWhole = false }
        return (inks, isWhole)
    }
}
