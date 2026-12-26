import Foundation

/// Reads Magicard jobs back: what a printer would make of them.
///
/// It's written from the two languages' descriptions and shares nothing with what writes the jobs. It's stricter than a printer: words have
/// to be ones it knows, in their usual order, with lengths that are right and ends where they belong. What's odd is said in `problems`,
/// which never repeats what's on a stripe.
///
/// Sides come back lying down, as they are on the printer's page: 1016 dots by 642, or 1013 on the newer printers. A card that was upright is
/// on its side, and a CR79 is in the page's top right corner. Questions and commands are read as jobs with no sides.
enum MagicardJobReader {
    /// `headPosition` is where the older printers' head is set to print from; it isn't in the job.
    static func read(_ data: Data, headPosition: Int = 50) -> (job: JobReading, length: Int)? {
        guard let first = data.first else { return nil }
        let bytes = [UInt8](data)
        switch first {
        case 1, 5:
            var reader = TextReader(bytes: bytes, margin: 65 - min(max(headPosition, 35), 65))
            return reader.read()
        case UInt8(ascii: "<"):
            var reader = XMLReader(bytes: bytes)
            return reader.read()
        default:
            var job = JobReading()
            let length = next(in: bytes, after: 0)
            job.problems.append("\(length) bytes that don’t start a job")
            return (job, length)
        }
    }

    /// Where another job could start, past a place where one can't be read; the end when there's none.
    fileprivate static func next(in bytes: [UInt8], after place: Int) -> Int {
        let guards = [UInt8](repeating: 5, count: 9), xml = [UInt8]("<?xml".utf8)
        var next = max(place, 0) + 1
        while next < bytes.count {
            // The second half of a run of guard bytes doesn't start anything.
            if bytes[next] == 5, bytes[next - 1] != 5, bytes[next...].starts(with: guards) { return next }
            if bytes[next] == xml[0], bytes[next...].starts(with: xml) { return next }
            next += 1
        }
        return bytes.count
    }

    fileprivate static let height = 642

    /// Checks a track's text, marks and all, and puts it in the job without them.
    fileprivate static func take(_ text: [UInt8], for track: StripeTrack, into job: inout JobReading) {
        let name = "track \(track.rawValue)", start = UInt8(ascii: track == .one ? "%" : ";")
        guard text.first == start, text.last == UInt8(ascii: "?"), text.count >= 2 else {
            job.problems.append("\(name) has no start or end mark")
            return
        }
        let inside = text.dropFirst().dropLast(), allowed: ClosedRange<UInt8> = track == .one ? 0x20...0x5F : 0x30...0x3E
        if inside.isEmpty { job.problems.append("\(name) has nothing in it") }
        if !inside.allSatisfy({ allowed.contains($0) && $0 != start && $0 != UInt8(ascii: "?") }) { job.problems.append("\(name) has a character it can’t hold") }
        let most = switch track {
        case .one: 76
        case .two: 37
        case .three: 104
        }
        if inside.count > most { job.problems.append("\(name) is too long") }
        if job.tracks.updateValue(String(decoding: inside, as: UTF8.self), forKey: track) != nil { job.problems.append("\(name) is there twice") }
    }
}

// MARK: - Words

/// The Enduro and Rio Pro families' language.
private struct TextReader {
    let bytes: [UInt8]
    let margin: Int
    var place = 0
    var job = JobReading()

    /// The longest a page's words can be. Real ones are a few hundred bytes.
    private static let longestWords = 8192
    private static let lines = 1016, rowBytes = 96

    /// Every word a page can have, in order. The head's name is the only one that isn't three letters and a value.
    private static let order = ["NOC", "BSO", "VER", "LAN", "TDT", "CR7", "RSP", "COE", "MAG", "KGE", "SLW", "DPX", "BAC", "PAG", "IMF", "XCO", "YCO", "WID", "HGT", "OVR", "NNN",
                                "USF", "HKT", "CKI", "HKM", "TRO", "PCT", "NCT", "ICC", "CPW", "KPW", "OPW", "DDD", "SZB", "SZG", "SZR", "SZK"]

    /// One page, once all of it has come.
    private struct Page {
        var words: [(name: String, value: String)] = []
        var panels: [(letter: UInt8, start: Int, count: Int)] = []
        func value(_ name: String) -> String? { words.first { $0.name == name }?.value }
    }

    private enum Trouble: Error { case notAllHere, broken }

    mutating func read() -> (job: JobReading, length: Int)? {
        do {
            let guards = countGuards()
            guard guards <= Self.longestWords else { throw broken("guard bytes with no end") }
            guard place < bytes.count else { throw Trouble.notAllHere }
            guard bytes[place] == 1 else { throw broken("no start after the guard bytes") }
            place += 1
            guard place < bytes.count else { throw Trouble.notAllHere }
            // Questions and commands have fewer guard bytes, and no pages.
            if guards < 64 { return try command(guards: guards) }
            if guards > 64 { job.problems.append("\(guards) guard bytes instead of 64") }
            var pages = [try page()]
            if pages[0].value("DPX") == "ON" {
                let guards = countGuards()
                guard place < bytes.count || guards > Self.longestWords else { throw Trouble.notAllHere }
                guard (9...Self.longestWords).contains(guards), bytes[place] == 1 else { throw broken("the back’s page isn’t there") }
                if guards != 64 { job.problems.append("\(guards) guard bytes instead of 64") }
                place += 1
                pages.append(try page())
            }
            // Only now that all of it has come is it worth looking at.
            for (index, page) in pages.enumerated() { check(page, index: index, of: pages) }
            return (job, place)
        } catch Trouble.notAllHere {
            return nil
        } catch {
            return (job, MagicardJobReader.next(in: bytes, after: place))
        }
    }

    private mutating func broken(_ why: String) -> Trouble {
        job.problems.append(why)
        return .broken
    }

    private mutating func countGuards() -> Int {
        let start = place
        while place < bytes.count, bytes[place] == 5 { place += 1 }
        return place - start
    }

    /// "REQ,INF," or "EJT,", then 1C 03.
    private mutating func command(guards: Int) throws -> (job: JobReading, length: Int) {
        guard let end = bytes[place...].prefix(256).firstIndex(of: 0x1C) else {
            if bytes.count - place >= 256 { throw broken("a command with no end") }
            throw Trouble.notAllHere
        }
        guard end + 1 < bytes.count else { throw Trouble.notAllHere }
        let words = bytes[place..<end].split(separator: UInt8(ascii: ",")).map { String(decoding: $0, as: UTF8.self) }
        place = end
        // A job that lost some of its guard bytes shouldn't have its stripe repeated.
        guard bytes[end + 1] == 3, words.count <= 3, let first = words.first, ["REQ", "EJT"].contains(first) else { throw broken("\(guards) guard bytes instead of 64") }
        job.commands = words
        return (job, end + 2)
    }

    // MARK: Taking a page apart

    private mutating func page() throws -> Page {
        guard place < bytes.count else { throw Trouble.notAllHere }
        if bytes[place] == UInt8(ascii: ",") { place += 1 } else { job.problems.append("no comma after the start of a page") }
        var page = Page()
        try readWords(into: &page)
        for (letter, count) in try sizes(of: page) {
            guard bytes.count >= place + count + 3 else { throw Trouble.notAllHere }
            page.panels.append((letter, place, count))
            place += count
            guard Array(bytes[place..<place + 3]) == [0x1C, letter, UInt8(ascii: ":")] else { throw broken("panel \(name(letter)) doesn’t end where it should") }
            place += 3
        }
        guard place < bytes.count else { throw Trouble.notAllHere }
        guard bytes[place] == 3 else { throw broken("the page doesn’t end after its panels") }
        place += 1
        return page
    }

    /// Reads up to and past the 1C after the words. The last one has no comma after it when there are panels.
    private mutating func readWords(into page: inout Page) throws {
        let start = place
        guard let end = findEndOfWords() else {
            if bytes.count - start >= Self.longestWords { throw broken("words with no end") }
            throw Trouble.notAllHere
        }
        while place < end {
            if bytes[place...].starts(with: Data("MAG".utf8)) {
                try readTrack(before: end)
                page.words.append(("MAG", ""))
                continue
            }
            let stop = bytes[place..<end].firstIndex(of: UInt8(ascii: ",")) ?? end, word = bytes[place..<stop]
            place = min(stop + 1, end)
            // What isn't letters, digits and a little more isn't a word, and could be anything.
            guard word.count >= 3, word.count <= 40, word.allSatisfy({ (0x2B...0x3A).contains($0) || (0x41...0x5A).contains($0) || $0 == 0x5F || (0x61...0x7A).contains($0) }) else {
                job.problems.append("something that isn’t a word")
                continue
            }
            var name = String(decoding: word.prefix(3), as: UTF8.self), value = String(decoding: word.dropFirst(3), as: UTF8.self)
            if ["KGE2", "KEE1", "KEE4"].contains(name + value) { (name, value) = ("KGE", name + value) }
            // Four numbers belong to one word.
            if name == "PCT" || name == "NCT" {
                for _ in 0..<3 where place < end {
                    let stop = bytes[place..<end].firstIndex(of: UInt8(ascii: ",")) ?? end
                    guard stop - place <= 5 else { break }
                    value += "," + String(decoding: bytes[place..<stop], as: UTF8.self)
                    place = min(stop + 1, end)
                }
            }
            guard Self.order.contains(name) else {
                job.problems.append("a word nobody knows, “\(name)”")
                continue
            }
            page.words.append((name, value))
        }
        place = end + 1
    }

    private func findEndOfWords() -> Int? { bytes[place...].prefix(Self.longestWords).firstIndex(of: 0x1C) }

    /// "MAG1,%…?," with bits a character and an inch before the text when they aren't the standard's. There can be commas in the text.
    private mutating func readTrack(before end: Int) throws {
        place += 3
        guard place + 1 < end, bytes[place + 1] == UInt8(ascii: ","), let track = StripeTrack.allCases.first(where: { $0.rawValue == Int(bytes[place]) - 48 }) else {
            throw broken("a track that isn’t 1, 2 or 3")
        }
        place += 2
        for name in ["MPC", "BPI"] where bytes[place..<end].starts(with: Data(name.utf8)) {
            job.problems.append("track \(track.rawValue) isn’t written the standard way (\(name))")
            place = min((bytes[place..<end].firstIndex(of: UInt8(ascii: ",")) ?? end) + 1, end)
        }
        guard let last = bytes[place..<end].firstIndex(of: UInt8(ascii: "?")) else { throw broken("track \(track.rawValue) has no end mark") }
        let text = Array(bytes[place...last])
        place = last + 1
        guard place < end, bytes[place] == UInt8(ascii: ",") else { throw broken("track \(track.rawValue) goes on after its end mark") }
        place += 1
        MagicardJobReader.take(text, for: track, into: &job)
    }

    /// The panels to come, each with a length that's known to be right.
    private mutating func sizes(of page: Page) throws -> [(letter: UInt8, count: Int)] {
        var sizes: [(UInt8, Int)] = []
        for (word, value) in page.words where word.hasPrefix("SZ") {
            guard let letter = word.utf8.last else { continue }
            let right = letter == UInt8(ascii: "K") ? Self.lines * Self.rowBytes : Self.lines * Self.rowBytes * 6
            guard Int(value) == right else { throw broken("panel \(name(letter)) says it’s \(value.prefix(12)) bytes instead of \(right)") }
            sizes.append((letter, right))
        }
        return sizes
    }

    private func name(_ letter: UInt8) -> String { String(decoding: [letter], as: UTF8.self) }

    // MARK: Checking a page

    private mutating func check(_ page: Page, index: Int, of pages: [Page]) {
        let words = page.words, isDuplex = pages.count > 1
        // Any word can be there once, but for tracks, and places left bare.
        var last = -1
        for (name, _) in words {
            guard let rank = Self.order.firstIndex(of: name) else { continue }
            if rank < last { job.problems.append("“\(name)” is out of order") }
            if rank == last, name != "MAG", name != "NCT" { job.problems.append("“\(name)” is there twice") }
            last = max(last, rank)
        }
        func problem(_ text: String) { job.problems.append(text) }
        func need(_ name: String, _ allowed: (String) -> Bool) {
            guard let value = page.value(name) else { return problem("“\(name)” is missing") }
            if !allowed(value) { problem("“\(name)” can’t be “\(value)”") }
        }
        func may(_ name: String, _ allowed: (String) -> Bool) { if page.value(name) != nil { need(name, allowed) } }
        func number(in range: ClosedRange<Int>) -> (String) -> Bool { { Int($0).map(range.contains) ?? false } }
        let onOff = { ["ON", "OFF"].contains($0) }

        need("NOC", number(in: 1...99_999))
        if index == 0 {
            job.copies = page.value("NOC").flatMap(Int.init) ?? 1
            need("VER") { !$0.isEmpty }
            need("LAN") { ["ENG", "ITA", "POR", "FRA", "DEU", "ESP", "SCH"].contains($0) }
            need("TDT") { !$0.isEmpty && $0.count <= 8 && UInt32($0, radix: 16) != nil }
            may("BSO", \.isEmpty)
            may("CR7") { $0 == "9" }
            may("RSP") { ["DEF", "FAST", "HQ"].contains($0) }
            may("COE") { ["H", "L"].contains($0) }
            job.coercivity = page.value("COE").map { $0 == "L" ? .low : .high }
            if !job.tracks.isEmpty, job.coercivity == nil { problem("a stripe with no strength") }
        } else {
            for name in ["BSO", "VER", "LAN", "TDT", "CR7", "RSP", "COE", "MAG"] where page.value(name) != nil { problem("“\(name)” is on the back’s page") }
        }
        need("KGE") { ["KGE2", "KEE1", "KEE4"].contains($0) }
        for (name, value) in words where !["NOC", "COE", "MAG", "SZB", "SZG", "SZR", "SZK"].contains(name) { job.commands.append(name == "KGE" ? value : name + value) }
        // A page can stop there, when only the stripe's written.
        if index == 0, words.last?.name == "KGE" {
            if job.tracks.isEmpty { problem("a page with nothing on it") }
            return
        }

        may("SLW", onOff)
        need("DPX") { $0 == (isDuplex ? "ON" : "OFF") }
        need("PAG") { $0 == "\(index + 1)" }
        need("IMF") { ["BGRK", "BGR", "K"].contains($0) }
        need("XCO") { $0 == "0" }
        need("YCO") { $0 == "0" }
        need("WID") { $0 == "1016" }
        need("HGT") { $0 == "642" }
        need("ICC", number(in: 0...6))
        for name in ["CPW", "KPW", "OPW", "DDD"] { may(name, number(in: 0...100)) }
        may("BAC") { ["CKO", "CK", "CO", "C", "KO", "K", "O"].contains($0) }

        var side = JobReading.Side(index == 1 || page.value("BSO") != nil ? .back : .front)
        side.overlay = coat(of: page)

        // Panels, and what was said of them.
        let format = page.value("IMF") ?? ""
        for panel in page.panels {
            let isBlack = panel.letter == UInt8(ascii: "K")
            if !format.utf8.contains(panel.letter) { problem("panel \(name(panel.letter)) isn’t one the page says it has") }
            let dots = self.dots(of: panel.start, bits: isBlack ? 1 : 6)
            switch panel.letter {
            case UInt8(ascii: "B"): side.yellow = dots
            case UInt8(ascii: "G"): side.magenta = dots
            case UInt8(ascii: "R"): side.cyan = dots
            default: side.resinBlack = dots
            }
        }
        // The words then end with a comma, which the printer can fail at, with a stripe to write or without.
        if page.panels.isEmpty { problem("a page with no panels") }

        if isDuplex, index == 0 {
            // The front says what's on the back.
            let back = pages[1], hasCoat = back.value("OVR") == "ON"
            let isEmpty = back.panels.allSatisfy { !bytes[$0.start..<$0.start + $0.count].contains { $0 != 0 } }
            let expected = (isEmpty ? "" : (back.value("IMF") ?? "").replacingOccurrences(of: "BGR", with: "C")) + (hasCoat ? "O" : "")
            if (page.value("BAC") ?? "") != expected { problem("the front says the back is “\(page.value("BAC") ?? "")”, and it’s “\(expected)”") }
        } else if page.value("BAC") != nil {
            problem("“BAC” is on a page with no back after it")
        }
        job.sides.append(side)
    }

    /// Where the coat goes: all of `PCT` but what's in an `NCT`. Both count from the card's bottom left corner.
    private mutating func coat(of page: Page) -> PanelDots? {
        let extras = ["NNN", "USF", "HKT", "CKI", "HKM", "TRO", "PCT", "NCT"]
        guard page.value("OVR") == "ON" else {
            if page.value("OVR") != "OFF" { job.problems.append("“OVR” isn’t on or off") }
            for name in extras where page.value(name) != nil { job.problems.append("“\(name)” with no coat") }
            return PanelDots(width: Self.lines, height: MagicardJobReader.height)
        }
        let isMarked = page.value("USF") == "ON"
        for name in extras.dropLast() where page.value(name) == nil && (isMarked || ["NNN", "USF", "PCT"].contains(name)) { job.problems.append("“\(name)” is missing") }
        for name in ["HKT", "CKI", "HKM", "TRO"] where !isMarked && page.value(name) != nil { job.problems.append("“\(name)” with no watermark") }
        if isMarked, !(page.value("HKT").flatMap(Int.init).map((1...255).contains) ?? false) { job.problems.append("a watermark with no number") }

        var ink = [UInt8](repeating: 0, count: Self.lines * MagicardJobReader.height)
        for (name, value) in page.words where name == "PCT" || name == "NCT" {
            let numbers = value.split(separator: ",", omittingEmptySubsequences: false).map { Int($0) ?? -1 }
            guard numbers.count == 4, numbers.allSatisfy((0...1100).contains), numbers[0] < numbers[2], numbers[1] < numbers[3] else {
                job.problems.append("“\(name)” isn’t a place on the card")
                continue
            }
            for y in max(MagicardJobReader.height - 1 - numbers[3], 0)...max(MagicardJobReader.height - 1 - numbers[1], 0) {
                for x in min(numbers[0], Self.lines - 1)...min(numbers[2], Self.lines - 1) { ink[y * Self.lines + x] = name == "PCT" ? 255 : 0 }
            }
        }
        return PanelDots(width: Self.lines, height: MagicardJobReader.height, values: ink)
    }

    /// The picture in a panel. Each row is a line of dots across the card, its left edge first, printed at once by a head of 672 dots; the
    /// card's bottom edge is `margin` dots along it. In a row's 768 places, the odd ones are the head's dots from 288 on, and the even ones
    /// from 192 on are its first 288. The even ones before that aren't used.
    private mutating func dots(of start: Int, bits: Int) -> PanelDots? {
        let width = Self.lines, height = MagicardJobReader.height
        // Which of the card's dots each place is; −1 for places past its edges, −2 for ones that aren't used.
        let rows = (0..<Self.rowBytes * 8).map { place in
            guard !place.isMultiple(of: 2) || place >= 192 else { return -2 }
            let along = (place.isMultiple(of: 2) ? (place - 192) / 2 : 288 + place / 2) - margin
            return (0..<height).contains(along) ? height - 1 - along : -1
        }
        var ink = [UInt8](repeating: 0, count: width * height), hasStray = false, isOff = false
        bytes.withUnsafeBufferPointer { bytes in
            ink.withUnsafeMutableBufferPointer { ink in
                rows.withUnsafeBufferPointer { rows in
                    for x in 0..<width {
                        for bit in 0..<bits {
                            let row = start + (x * bits + bit) * Self.rowBytes
                            for index in 0..<Self.rowBytes {
                                var rest = bytes[row + index]
                                while rest != 0 {
                                    let first = rest.leadingZeroBitCount, y = rows[index * 8 + first]
                                    rest &= ~(0x80 >> UInt8(first))
                                    if y >= 0 { ink[y * width + x] |= 1 << UInt8(bit) } else if y == -1 { isOff = true } else { hasStray = true }
                                }
                            }
                        }
                    }
                    for index in 0..<ink.count {
                        let value = ink[index]
                        ink[index] = bits == 1 ? value * 255 : value << 2 | value >> 4
                    }
                }
            }
        }
        if hasStray { job.problems.append("ink in places the head doesn’t have") }
        if isOff { job.problems.append("ink past the card’s edge") }
        return PanelDots(width: width, height: height, values: ink)
    }
}

// MARK: - XML

/// The 100, 300, 360 and 600 families' language.
private struct XMLReader {
    let bytes: [UInt8]
    var job = JobReading()

    private static let width = 1013
    private static let longestXML = 32_768

    /// A part of the XML: its text, or the parts in it.
    private final class Part {
        let name: String, attribute: String?
        var text = "", parts: [Part] = []
        init(_ name: String, _ attribute: String?) { (self.name, self.attribute) = (name, attribute) }
        subscript(name: String) -> Part? { parts.first { $0.name == name } }
        func number(_ name: String) -> Int? { self[name].flatMap { Int($0.text) } }
    }

    mutating func read() -> (job: JobReading, length: Int)? {
        guard let end = bytes.prefix(Self.longestXML).firstIndex(of: 0) else {
            return bytes.count < Self.longestXML ? nil : broken("XML with no end", at: 0)
        }
        guard let prn = parse(bytes[..<end]), prn.name == "prn" else { return broken("XML that can’t be read", at: 0) }
        let card = prn["card"] ?? Part("card", nil)
        expect(prn, ["card", "binary-size", "time"], needed: ["card", "binary-size", "time"])
        expect(card, ["card-options", "side-options", "side-options", "mag-options"], needed: ["card-options"])

        // How much there is after the XML, which has to be what its parts take.
        let sides = card.parts.filter { $0.name == "side-options" }, tracks = card["mag-options"]?.parts.filter { $0.name == "track-options" } ?? []
        let trackBits = tracks.map { $0.number("num-bits") ?? 0 }
        guard trackBits.allSatisfy((1...2048).contains) else { return broken("a track with no length, or too much of one", at: end) }
        let panels = sides.map { side in side.parts.compactMap(\.attribute).filter { ["y", "m", "c", "k"].contains($0) } }
        guard panels.count <= 2, panels.allSatisfy({ Set($0).count == $0.count }), tracks.count <= 3 else { return broken("more parts than a card has", at: end) }
        let size = trackBits.reduce(0) { $0 + ($1 + 7) / 8 } + panels.joined().count * Self.width * MagicardJobReader.height
        guard prn.number("binary-size") == size else { return broken("the size it gives isn’t what its parts take, \(size) bytes", at: end) }
        let start = end + 1, check = start + size
        guard bytes.count >= check + 4 else { return nil }

        if (0..<4).reduce(UInt32(0), { $0 | UInt32(bytes[check + $1]) << UInt32($1 * 8) }) != Self.check(bytes[..<check]) { job.problems.append("the check at its end is wrong") }
        if UInt32(prn["time"]?.text ?? "") == nil { job.problems.append("no time") }
        read(card["card-options"], hasSides: !sides.isEmpty)
        var place = start
        if let stripe = card["mag-options"] { read(stripe, tracks, trackBits, from: &place) }
        if sides.isEmpty, tracks.isEmpty { job.problems.append("a card with nothing on it") }
        for side in sides { read(side, from: &place) }
        if sides.count == 2, sides[0].attribute != "0" || sides[1].attribute != "1" { job.problems.append("the sides aren’t a front and a back") }
        return (job, check + 4)
    }

    private mutating func broken(_ why: String, at place: Int) -> (job: JobReading, length: Int) {
        job.problems.append(why)
        return (job, MagicardJobReader.next(in: bytes, after: place))
    }

    /// Says which of a part's own are missing, unknown or out of order.
    private mutating func expect(_ part: Part, _ order: [String], needed: Set<String>) {
        var next = 0
        for inner in part.parts {
            if let index = order[next...].firstIndex(of: inner.name) { next = index + 1 } else { job.problems.append("“\(inner.name)” isn’t expected in “\(part.name)”") }
        }
        for name in order where needed.contains(name) && part[name] == nil { job.problems.append("“\(part.name)” has no “\(name)”") }
        if !part.text.isEmpty { job.problems.append("“\(part.name)” has loose text") }
    }

    // MARK: Its parts

    private mutating func read(_ options: Part?, hasSides: Bool) {
        guard let options else { return }
        guard hasSides else {
            if !options.parts.isEmpty { job.problems.append("“card-options” for a card that isn’t printed") }
            return
        }
        expect(options, ["num-copies", "width", "height"], needed: ["num-copies", "width", "height"])
        if let copies = options.number("num-copies"), copies >= 1 { job.copies = copies } else { job.problems.append("no number of copies") }
        if options.number("width") != Self.width || options.number("height") != MagicardJobReader.height { job.problems.append("the card isn’t 1013 by 642 dots") }
    }

    private mutating func read(_ stripe: Part, _ tracks: [Part], _ bits: [Int], from place: inout Int) {
        expect(stripe, ["direction", "verify-attempts", "coercivity"] + tracks.map(\.name), needed: ["direction", "verify-attempts", "coercivity", "track-options"])
        if stripe["direction"]?.text != "forwards" { job.problems.append("the stripe isn’t written forwards") }
        switch stripe["coercivity"]?.text {
        case "high": job.coercivity = .high
        case "low": job.coercivity = .low
        default: job.problems.append("the stripe’s strength isn’t high or low")
        }
        var last = 0
        for (part, count) in zip(tracks, bits) {
            let data = bytes[place..<place + (count + 7) / 8]
            place = data.endIndex
            guard let track = part.attribute.flatMap(Int.init).flatMap(StripeTrack.init) else {
                job.problems.append("a track that isn’t 1, 2 or 3")
                continue
            }
            if track.rawValue <= last { job.problems.append("the tracks are out of order") }
            last = track.rawValue
            expect(part, ["bpi", "num-bits"], needed: ["bpi", "num-bits"])
            if part.number("bpi") != (track == .two ? 75 : 210) { job.problems.append("track \(track.rawValue) isn’t written the standard way") }
            if let text = text(in: Array(data), count: count, track) { MagicardJobReader.take(text, for: track, into: &job) }
        }
    }

    /// A track's characters: each lowest bit first, with a bit that makes its ones odd. The last is a check, which makes the ones in every place
    /// even.
    private mutating func text(in data: [UInt8], count: Int, _ track: StripeTrack) -> [UInt8]? {
        let size = track == .one ? 7 : 5, name = "track \(track.rawValue)"
        let bits = data.flatMap { byte in (0..<8).map { byte >> (7 - $0) & 1 } }
        if bits[count...].contains(1) { job.problems.append("\(name) goes on past its end") }
        guard count.isMultiple(of: size), count >= size * 3 else {
            job.problems.append("\(name) isn’t whole characters")
            return nil
        }
        var characters: [UInt8] = [], check: UInt8 = 0, isOdd = true
        for start in stride(from: 0, to: count, by: size) {
            let character = bits[start..<start + size - 1].reversed().reduce(0) { $0 << 1 | $1 }
            if bits[start..<start + size].reduce(0, +).isMultiple(of: 2) { isOdd = false }
            check ^= character
            characters.append(character + (track == .one ? 0x20 : 0x30))
        }
        if !isOdd { job.problems.append("\(name) has a character with the wrong parity") }
        if check != 0 { job.problems.append("\(name) has the wrong check character") }
        return characters.dropLast()
    }

    private mutating func read(_ part: Part, from place: inout Int) {
        let number = part.attribute ?? ""
        if number != "0", number != "1" { job.problems.append("a side that isn’t 0 or 1") }
        var side = JobReading.Side(number == "1" ? .back : .front)
        side.overlay = PanelDots(width: Self.width, height: MagicardJobReader.height)
        let order = ["y", "m", "c", "k", "o"], names = part.parts.map { $0.attribute ?? "" }
        if part.parts.contains(where: { $0.name != "panel-options" }) || names != order.filter(names.contains) { job.problems.append("a side’s panels are out of order, or there twice") }
        if !names.contains(where: { $0 != "o" }) { job.problems.append("a side with no panels") }
        for panel in part.parts {
            let name = panel.attribute ?? ""
            for option in panel.parts where option.name != "hole" { job.commands.append("\(number)\(name) \(option.name) \(option.text)") }
            if panel.number("power-adjust").map({ abs($0) > 32_768 }) ?? true { job.problems.append("panel \(name) has no power") }
            if name == "o" {
                expect(panel, ["x-adjust", "y-adjust", "power-adjust", "watermark-index", "hole"], needed: ["x-adjust", "y-adjust", "power-adjust"])
                if panel["watermark-index"] != nil, !(1...10).contains(panel.number("watermark-index") ?? 0) { job.problems.append("a watermark that isn’t 1 to 10") }
                side.overlay = coat(without: panel["hole"])
                continue
            }
            guard order.contains(name) else { continue }
            expect(panel, ["power-adjust", "print-quality"], needed: ["power-adjust"])
            if let quality = panel["print-quality"]?.text, quality != "enhanced" { job.problems.append("panel \(name) has a quality nobody knows") }
            let dots = dots(from: place)
            place += Self.width * MagicardJobReader.height
            switch name {
            case "y": side.yellow = dots
            case "m": side.magenta = dots
            case "c": side.cyan = dots
            default:
                side.resinBlack = dots
                if dots?.values.contains(where: { $0 != 0 && $0 != 255 }) == true { job.problems.append("black that’s neither on nor off") }
            }
        }
        job.sides.append(side)
    }

    /// Everywhere but the hole, which counts from the card's top left corner.
    private mutating func coat(without hole: Part?) -> PanelDots? {
        let height = MagicardJobReader.height
        var ink = [UInt8](repeating: 255, count: Self.width * height)
        if let hole {
            expect(hole, ["x", "y", "width", "height"], needed: ["x", "y", "width", "height"])
            let numbers = ["x", "y", "width", "height"].map { hole.number($0) ?? -1 }
            if numbers.allSatisfy((0...Self.width).contains), numbers[0] + numbers[2] <= Self.width, numbers[1] + numbers[3] <= height {
                for y in numbers[1]..<numbers[1] + numbers[3] {
                    for x in numbers[0]..<numbers[0] + numbers[2] { ink[y * Self.width + x] = 0 }
                }
            } else {
                job.problems.append("a hole that isn’t on the card")
            }
        }
        return PanelDots(width: Self.width, height: height, values: ink)
    }

    /// A byte a dot, line by line across the card from its left edge, each from the top.
    private func dots(from start: Int) -> PanelDots? {
        let width = Self.width, height = MagicardJobReader.height
        var ink = [UInt8](repeating: 0, count: width * height)
        bytes.withUnsafeBufferPointer { bytes in
            ink.withUnsafeMutableBufferPointer { ink in
                for y in 0..<height {
                    for x in 0..<width { ink[y * width + x] = bytes[start + x * height + y] }
                }
            }
        }
        return PanelDots(width: width, height: height, values: ink)
    }

    // MARK: Reading XML

    /// Only what a job has: names, one attribute at most, and plain text. No entities, comments or declarations but the first line's.
    private func parse(_ text: ArraySlice<UInt8>) -> Part? {
        guard let line = String(bytes: text, encoding: .utf8), line.hasPrefix(#"<?xml version="1.0" encoding="UTF-8"?>"#) else { return nil }
        var rest = line.dropFirst(38), open: [Part] = [], root: Part?
        while let tag = rest.firstIndex(of: "<") {
            let loose = rest[..<tag].trimmingCharacters(in: .whitespacesAndNewlines)
            if !loose.isEmpty {
                guard let part = open.last, !loose.contains("&") else { return nil }
                part.text += loose
            }
            guard let end = rest[tag...].firstIndex(of: ">") else { return nil }
            var words = rest[rest.index(after: tag)..<end]
            rest = rest[rest.index(after: end)...]
            if words.first == "/" {
                guard let part = open.popLast(), part.name == words.dropFirst() else { return nil }
                // A part has text or other parts, not both.
                guard part.text.isEmpty || part.parts.isEmpty else { return nil }
                continue
            }
            let isEmpty = words.last == "/"
            if isEmpty { words = words.dropLast() }
            let pieces = words.split(separator: " ", omittingEmptySubsequences: true)
            guard let name = pieces.first, !name.isEmpty, name.allSatisfy({ $0.isASCII && ($0.isLowercase || $0 == "-") }), pieces.count <= 2, root == nil || !open.isEmpty,
                  open.count < 8 else { return nil }
            var attribute: String?
            if pieces.count == 2 {
                let halves = pieces[1].split(separator: "=", maxSplits: 1)
                let expected = ["side-options": "side", "panel-options": "panel", "track-options": "track"][String(name)]
                guard halves.count == 2, String(halves[0]) == expected, halves[1].count >= 2, halves[1].first == "\"", halves[1].last == "\"" else { return nil }
                attribute = String(halves[1].dropFirst().dropLast())
            }
            let part = Part(String(name), attribute)
            if let outer = open.last { outer.parts.append(part) } else { root = part }
            if !isEmpty { open.append(part) }
        }
        guard open.isEmpty, rest.allSatisfy(\.isWhitespace) else { return nil }
        return root
    }

    /// CRC-32 as Ethernet has it but with each byte's highest bit first, a byte at a time.
    private static func check(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for byte in 1..<256 {
            var rest = UInt32(byte) << 24
            for _ in 0..<8 { rest = rest & 0x8000_0000 == 0 ? rest &<< 1 : rest &<< 1 ^ 0x04C1_1DB7 }
            table[byte] = rest
        }
        var check: UInt32 = 0xFFFF_FFFF
        bytes.withUnsafeBufferPointer { bytes in
            table.withUnsafeBufferPointer { table in
                for byte in bytes { check = check &<< 8 ^ table[Int(UInt8(truncatingIfNeeded: check >> 24) ^ byte)] }
            }
        }
        return check ^ 0xFFFF_FFFF
    }
}
