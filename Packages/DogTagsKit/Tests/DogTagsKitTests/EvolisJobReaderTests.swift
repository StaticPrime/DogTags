import Foundation
import Testing
@testable import DogTagsKit

/// Reading Evolis jobs back: ones written by hand, by the driver, and by nobody.
struct EvolisJobReaderTests {
    typealias P = EvolisProbe

    private func read(_ data: Data) throws -> JobReading { try #require(JobReading.read(data, as: .evolis)).job }

    // MARK: By hand

    /// The first dot that's sent is a landscape card's bottom-left one, and the first line its left edge.
    @Test func dotsAreWhereTheyShouldBe() throws {
        let job = P.say("Pr;ymcko", "Ss") + P.color("y", [0: 0b1111_1110]) + P.color("m", [0: 0b0000_0001, 1: 0b0000_0000]) + P.color("c", [566: 0b0100_0000])
            + P.twoLevels("k", [81: 0b0100_0000]) + P.twoLevels("o", filled: 0xFF, [82_295: 0xFE]) + P.say("Se")
        let read = try read(job), side = try #require(read.sides.first)
        #expect(read.problems == [] && read.sides.count == 1 && side.side == .front && read.copies == 1 && read.tracks.isEmpty && read.coercivity == nil)
        #expect(side.yellow?.width == 1016 && side.yellow?.height == 648)
        func inked(_ dots: PanelDots?) -> [Int: UInt8] {
            Dictionary(uniqueKeysWithValues: (dots?.values ?? []).enumerated().filter { $0.element != 0 }.map { ($0.offset, $0.element) })
        }
        #expect(inked(side.yellow) == [647 * 1016: 255])
        // The first bit of the second dot's seven is the highest: level 64 of 127. The last dot of the line has it too.
        #expect(inked(side.magenta) == [646 * 1016: 129] && inked(side.cyan) == [0: 129])
        #expect(inked(side.resinBlack) == [646 * 1016 + 1: 255])
        #expect(side.overlay?.values.firstIndex(of: 0) == 1015 && side.overlay?.values.count { $0 == 0 } == 1)
    }

    /// Fewer levels take fewer bits: five for 32 and six for 64.
    @Test(arguments: [(32, 411_480, UInt8(0b1111_1100), UInt8(132)), (64, 493_776, UInt8(0b1111_1110), UInt8(130))])
    func fewerLevels(levels: Int, bytes: Int, first: UInt8, second: UInt8) throws {
        let panels = ["y", "m", "c"].reduce(into: Data()) { $0 += P.bitmap("Db;\($1);\(levels)", count: bytes, [0: first]) }
        let read = try read(P.say("Pr;ymcko", "Ss") + panels + P.twoLevels("k") + P.say("Se"))
        let side = try #require(read.sides.first)
        for dye in [side.yellow, side.magenta, side.cyan] { #expect(dye?[0, 647] == 255 && dye?[0, 646] == second && dye?[0, 645] == 0) }
        #expect(read.problems == [] && side.resinBlack?.isEmpty == true && side.overlay?.isEmpty == true)
    }

    /// A line of black that's packed: bare, full, or its first bytes. The guide has the command both with a first line and without.
    @Test func packedBlack() throws {
        let start: [UInt8] = [0, 255, 2, 0x80, 0x01, 81] + [UInt8](repeating: 0x10, count: 81)
        let whole = Data(start + [UInt8](repeating: 0, count: 1012)), late = Data(start + [UInt8](repeating: 255, count: 12))
        for (command, packed, line) in [("Dbc;k;2;\(whole.count);", whole, 0), ("Dbc;k;2;1000;\(late.count);", late, 1000)] {
            let bitmap = [27] + Data(command.utf8) + packed + [13]
            let read = try read(P.say("Pr;kb", "Ss") + bitmap + P.say("Se")), black = try #require(read.sides.first?.resinBlack)
            #expect(read.problems == [])
            #expect((0..<648).allSatisfy { black[line, $0] == 0 && black[line + 1, $0] == 255 })
            #expect((0..<648).filter { black[line + 2, 647 - $0] != 0 } == [0, 15])
            #expect((0..<648).filter { black[line + 3, 647 - $0] != 0 } == Array(stride(from: 3, to: 648, by: 8)))
            #expect(black[line + 4, 0] == (line == 0 ? 0 : 255) && black[line == 0 ? 1015 : 999, 5] == 0)
        }
    }

    /// Colors that are packed: a dot a byte, or a level and how many dots have it, where none is the rest of the line left bare.
    @Test func packedColor() throws {
        let bare = [UInt8]([0x80, 0])
        func panel(_ letter: String, _ levels: Int, _ line: [UInt8]) -> Data {
            let bytes = line + (1..<1016).flatMap { _ in bare }
            return [27] + Data("Dbc;\(letter);\(levels);\(bytes.count);".utf8) + bytes + [13]
        }
        // 300 dots at level 31 of 32 is 256 and 44, with one of the bits it doesn't need.
        let panels = panel("y", 128, [127, 64, 0x80 | 127, 10] + bare) + panel("m", 32, [31, 0x80 | 0x20 | 31, 44] + bare) + panel("c", 64, [0, 63] + bare)
        let read = try read(P.say("Pr;ymcko", "Ss") + panels + P.say("Se")), side = try #require(read.sides.first)
        #expect(read.problems == [] && read.bitmaps.hasPrefix("y;128;"))
        func line(_ dots: PanelDots?) -> [UInt8] { (0..<648).map { dots?[0, 647 - $0] ?? 1 } }
        #expect(line(side.yellow) == [255, 129] + [UInt8](repeating: 255, count: 10) + [UInt8](repeating: 0, count: 636))
        #expect(line(side.magenta) == [UInt8](repeating: 255, count: 301) + [UInt8](repeating: 0, count: 347))
        #expect(line(side.cyan) == [0, 255] + [UInt8](repeating: 0, count: 646))
        #expect((0..<648).allSatisfy { side.yellow?[1, $0] == 0 })
    }

    @Test func aStripe() throws {
        let read = try read(P.say("Pr;kb", "Pmc;l", "Pmt;1;1", "Ss", "Dm;1;ANA^1", "Dm;3;12=;4", "Si", "Smw") + P.twoLevels("k") + P.say("Se"))
        #expect(read.tracks == [.one: "ANA^1", .three: "12=;4"] && read.coercivity == .low && read.sides.count == 1)
        // What's on somebody's card isn't in what's said of the job.
        #expect(read.commands == ["Pr;kb", "Pmc;l", "Pmt;1;1", "Ss", "Dm;1", "Dm;3", "Si", "Smw", "Db;k;2", "Se"])
        #expect(read.problems == ["Track 3 has a character in it that it can’t hold."])
        let odd = try self.read(P.say("Ss", "Dm;ANA SILVA", "Dm;12;ANA SILVA", "Dm;9;ANA SILVA", "Smw", "Se"))
        #expect(odd.tracks.isEmpty && !(odd.commands + odd.problems).contains { $0.contains("ANA") })
    }

    /// A stripe alone is a job too.
    @Test func aStripeAlone() throws {
        let read = try read(P.say("Ss", "Dm;2;12", "Smw", "Se"))
        #expect(read.tracks == [.two: "12"] && read.sides.isEmpty && read.problems == [])
    }

    // MARK: Where a job ends

    @Test func nothingIsReadUntilItsAllThere() throws {
        let start = P.say("Pr;kb", "Ss"), job = start + P.twoLevels("k", [5: 27, 6: 83, 7: 101, 8: 13]) + P.say("Se")
        for length in Array(0..<start.count + 20) + [40_000, job.count - 6, job.count - 5, job.count - 4, job.count - 3, job.count - 2, job.count - 1] {
            #expect(JobReading.read(job.prefix(length), as: .evolis) == nil, "\(length)")
        }
        // What's in a bitmap ends nothing.
        let read = try #require(JobReading.read(job, as: .evolis))
        #expect(read.length == job.count && read.job.problems == [])
    }

    @Test func copiesAndTheNextJob() throws {
        let one = P.say("Pr;kb", "Ss") + P.twoLevels("k") + P.say("Se"), jobs = one + P.say("Sc", "Sc") + P.end + one + P.end
        let first = try #require(JobReading.read(jobs, as: .evolis))
        #expect(first.job.copies == 3 && first.job.problems == [] && first.length == one.count + 8 + 64)
        // A piece of other data is read from its own start.
        let second = try #require(JobReading.read(jobs.dropFirst(first.length), as: .evolis))
        #expect(second.job.copies == 1 && second.length == one.count + 64 && first.length + second.length == jobs.count)
        // Half of a copy's command isn't the end.
        for part in 1...3 { #expect(JobReading.read(one + P.say("Sc") + P.say("Sc").prefix(part), as: .evolis) == nil) }
        // Copies that come once the rest was read are for the same card.
        let late = try #require(JobReading.read(P.say("Sc", "Sc") + P.end, as: .evolis))
        #expect(late.job.copies == 2 && late.job.sides.isEmpty && late.job.problems == [] && late.length == 72)
        #expect(JobReading.read(P.end, as: .evolis) == nil && JobReading.read(Data(), as: .evolis) == nil)
    }

    /// ESC can be left out after a command's end, and not anywhere else.
    @Test func commandsWithNoEscape() throws {
        let read = try read(P.say("Pr;kb") + Data("Ss\r".utf8) + P.twoLevels("k").dropFirst() + Data("Se\r".utf8))
        #expect(read.commands == ["Pr;kb", "Ss", "Db;k;2", "Se"] && read.problems == [])
    }

    /// A card taken to a station, and then the job that prints on it.
    @Test func aCardAtAStation() throws {
        let read = try read(P.say("Pmi;B", "Sic", "Pr;kb", "Pmi;B", "Ss") + P.twoLevels("k") + P.say("Se"))
        #expect(read.problems == [] && read.sides.count == 1)
        #expect(try self.read(P.say("Pmi;B", "Sic", "Se")).problems == [])
        #expect(try self.read(P.say("Sic", "Ss", "Si") + P.twoLevels("k") + P.say("Se")).problems == ["It feeds a second card."])
    }

    // MARK: What's wrong with it

    @Test func mistakesAreFound() throws {
        let black = P.twoLevels("k"), coat = P.twoLevels("o"), end = P.say("Se")
        func problems(_ job: Data) throws -> [String] { try read(job).problems }
        #expect(try problems(P.say("Pr;kx", "Ss") + black + end) == ["“Pr;kx” isn’t a ribbon in the guide."])
        #expect(try problems(P.say("Ss", "Pr;kb") + black + end) == ["The ribbon is chosen after the start."])
        #expect(try problems(P.say("Pr;kb", "Ss", "Ss") + black + end) == ["It starts twice."])
        #expect(try problems(P.say("Pr;kb") + black + end) == ["A side comes before the start.", "It ends without a start."])
        #expect(try problems(P.say("Pr;kb", "Ss") + end) == ["It prints nothing."])
        #expect(try problems(P.say("Pr;kb", "Ss") + black + black + end)
            == ["“k” comes twice on a side.", "The front’s panels aren’t in the ribbon’s order."])
        #expect(try problems(P.say("Pr;kb", "Ss") + black + coat + end) == ["The front has a panel that the ribbon doesn’t."])
        #expect(try problems(P.say("Pr;ko", "Ss") + coat + black + end) == ["The front’s panels aren’t in the ribbon’s order."])
        #expect(try problems(P.say("Pr;ymcko", "Ss") + P.color("y") + black + end) == ["The front has only some of the colors."])
        #expect(try problems(P.say("Pr;ymckok", "Ss", "Sr") + black + P.say("Sv") + coat + end) == ["The back has a panel that the ribbon doesn’t."])
        #expect(try problems(P.say("Pr;kb", "Ss", "Sv") + black + P.say("Sr") + black + end) == ["The front comes after the back."])
        #expect(try problems(P.say("Pr;kb", "Ss", "Sr") + black + P.say("Sv") + end) == ["The back has no panels."])
        #expect(try problems(P.say("Pr;kb", "Ss") + P.color("k") + end) == ["“Db;k;128” has the wrong number of levels for its panel."])
        #expect(try problems(P.say("Pr;kb", "Ss") + P.twoLevels("x") + end) == ["“x” isn’t a panel.", "The front has no panels."])
        #expect(try problems(P.say("Pr;kb", "Pmc;x", "Pmi;Z", "Pmt;1", "Ss") + black + end)
            == ["“Pmc;x” isn’t a strength for a stripe.", "“Pmi;Z” isn’t a way to feed cards.", "“Pmt;1” isn’t a track and its format."])
        #expect(try problems(P.say("Pr;kb", "Sc", "Ss") + black + end) == ["It asks for a copy before there’s a card."])
    }

    @Test func mistakesOnTheStripeAreFound() throws {
        func problems(_ commands: Data) throws -> [String] { try read(P.say("Ss") + commands + P.say("Se")).problems }
        #expect(try problems(P.say("Dm;2;12")) == ["It has text for a stripe, and nothing writes it."])
        #expect(try problems(P.say("Smw", "Dm;2;12")) == ["It writes a stripe with nothing to write.", "Track 2 comes after the stripe was written."])
        #expect(try problems(P.say("Dm;2;12", "Dm;2;12", "Smw", "Smw")) == ["Track 2 comes twice.", "It writes the stripe twice."])
        // The printer would add a second set of marks around these.
        #expect(try problems(P.say("Dm;1;%A?", "Dm;2;;12?", "Smw"))
            == ["Track 1 has marks of its own, and the printer adds them.", "Track 2 has marks of its own, and the printer adds them."])
        #expect(try problems(P.say("Dm;1;Ana", "Dm;2;1A", "Dm;3;\(String(repeating: "1", count: 105))", "Smw"))
            == ["Track 1 has a character in it that it can’t hold.", "Track 2 has a character in it that it can’t hold.", "Track 3 is too long."])
        #expect(try problems(P.say("Pmt;2;1", "Dm;2;12", "Smw")) == ["Track 2 is written in another track’s format."])
    }

    @Test func whatIsntACommandIsPassedOver() throws {
        let job = P.say("Pr;kb", "Ss") + P.twoLevels("k") + P.say("Se"), stray = "There’s something in it that isn’t a command."
        #expect(try read(Data("%PDF-1.4 hello".utf8) + job).problems == [stray])
        #expect(try read(P.say("Pr;kb") + [200, 201] + P.say("Ss") + P.twoLevels("k") + P.say("Se")).problems == [stray])
        // A bitmap that's a byte short takes the next command's first byte with it, and it's noticed.
        let start = P.say("Pr;kb", "Ss")
        #expect(try read(start + P.bitmap("Db;k;2", count: 82_295) + P.say("Se", "Se")).problems.first == "“Db;k;2” isn’t followed by the end of a command.")
        #expect(try read(start + P.bitmap("Db;k;9", count: 3) + P.say("Se")).problems == ["“Db;k;9” can’t be read.", stray, "It prints nothing."])
        // A packed one with less in it than a card's lines.
        #expect(try read(start + P.bitmap("Dbc;k;2;0;10", count: 10) + P.say("Se")).problems == ["“Dbc;k;2;0;10” doesn’t hold as many dots as it should."])
    }

    // MARK: What the driver writes

    /// How much ink a dot has once it's one of 128 levels, from none to all.
    private static let seen = (0...255).map { ink in UInt8(((Double(ink) * 127 / 255).rounded() * 255 / 127).rounded()) }

    private struct Trip: CustomStringConvertible {
        var model: String
        var choices: PrinterChoices
        var orientation: Orientation
        var sides: [SideKind]
        var copies: Int
        var stripe: MagneticStripe?
        var description: String {
            "\(model) \(choices.values.map { "\($0.key.rawValue) \($0.value)" }.sorted()) \(orientation) \(sides) ×\(copies)\(stripe == nil ? "" : ", stripe")"
        }
    }

    /// Every ribbon with every way to print black, both ways up and each side, and every other choice with some of them.
    private static let trips: [Trip] = {
        var trips: [Trip] = [], turn = 0
        let coats = ["whole", "stripe", "chip", "none"]
        let stripes = [nil, MagneticStripe(track1: "ANA SILVA^12"), MagneticStripe(track2: "0012=34", track3: "9:<=>", coercivity: .low),
                       MagneticStripe(track1: "A", track2: "1", track3: "2"), MagneticStripe()]
        for ribbon in EvolisProbe.profile("quantum").setting(.ribbon)!.choices.map(\.id) {
            for black in ribbon.hasPrefix("y") ? ["over", "only", "color"] : ["over"] {
                for orientation in Orientation.allCases {
                    for sides in [[SideKind.front], [.back], [.front, .back]] {
                        turn += 1
                        let choices = PrinterChoices([.ribbon: ribbon, .black: black, .frontCoat: coats[turn % 4], .backCoat: coats[turn / 4 % 4]],
                                                     turnsCards: true)
                        trips.append(Trip(model: turn.isMultiple(of: 2) ? "quantum" : "dualys", choices: choices, orientation: orientation, sides: sides,
                                          copies: 1 + turn % 3, stripe: stripes[turn % 5]))
                    }
                }
            }
        }
        #if DEBUG
        // Unoptimized, going through all these dots takes long. A seventh of them still has every ribbon, side and way up.
        return trips.enumerated().filter { $0.offset % 7 == 0 }.map(\.element)
        #else
        return trips
        #endif
    }()

    /// What goes in comes out: every dot of every panel, the right way round, and nothing else.
    @Test(arguments: 0..<4) func jobsComeBack(part: Int) throws {
        for (_, trip) in Self.trips.enumerated().filter({ $0.offset % 4 == part }) {
            let driver = P.driver(trip.model), plan = try #require(driver.profile.plan(for: trip.choices, sides: trip.sides)), name = "\(trip)"
            let inks: [SideKind: [PanelDots]] = Dictionary(uniqueKeysWithValues: trip.sides.map { side in
                (side, (0..<4).map { P.pattern(trip.orientation, $0 + (side == .back ? 10 : 0), isResin: $0 == 3) })
            })
            func panels(_ side: SideKind) -> CardPanels? {
                let hasResin = plan.panels(on: side).contains(.resinBlack)
                return inks[side].map { P.panels(yellow: $0[0], magenta: $0[1], cyan: $0[2], others: hasResin ? [.resinBlack: $0[3]] : [:]) }
            }
            var data = try driver.job(for: DirectCard(front: panels(.front), back: panels(.back), stripe: trip.stripe, copies: trip.copies), choices: trip.choices)

            var cards = 0
            while cards < trip.copies {
                let (job, length) = try #require(JobReading.read(data, as: .evolis), "\(name)")
                data = data.dropFirst(length)
                cards += job.copies
                #expect(job.problems == [], "\(name)")
                // A back that's printed by itself is on the side the printer calls the front.
                try #require(job.sides.map(\.side) == (trip.sides.count == 2 ? [.front, .back] : [.front]), "\(name)")
                let tracks = StripeTrack.allCases.filter { trip.stripe?[$0].isEmpty == false }
                #expect(job.tracks == Dictionary(uniqueKeysWithValues: tracks.map { ($0, trip.stripe![$0]) }), "\(name)")
                #expect(job.coercivity == (tracks.isEmpty ? nil : trip.stripe?.coercivity), "\(name)")
                for (side, read) in zip(trip.sides, job.sides) {
                    let printed = plan.panels(on: side), ink = inks[side]!
                    let quarters = trip.orientation == .landscape ? 0 : job.sides.count == 2 && side == .back ? 1 : 3
                    let resin = printed.contains(.resinBlack) ? ink[3] : nil, hasColor = printed.contains(.color)
                    for (dye, asked) in zip([read.yellow, read.magenta, read.cyan], ink) {
                        var expected = asked.mapped { Self.seen[Int($0)] }
                        if trip.choices[.black] == "only", let resin {
                            let values = zip(expected.values, resin.values).map { $1 == 255 ? 0 : $0 }
                            expected = PanelDots(width: expected.width, height: expected.height, values: values)!
                        }
                        #expect((dye == expected.turned(quarters: quarters)) == hasColor && (dye == nil) == !hasColor, "\(name), \(side)")
                    }
                    #expect((read.resinBlack == resin?.turned(quarters: quarters)) as Bool, "\(name), \(side)")
                    let hasCoat = ["ymcko", "ko"].contains(trip.choices[.ribbon]) || trip.choices[.ribbon] == "ymckok" && read.side == .front
                    #expect(read.overlay?.isEmpty == (hasCoat ? trip.choices[side == .front ? .frontCoat : .backCoat] == "none" : nil), "\(name), \(side)")
                }
            }
            #expect(cards == trip.copies && data.isEmpty, "\(name)")
        }
    }

    /// Grays have as much of every dye, at every shade, so they come out neither warm nor cold.
    @Test func graysStayGray() throws {
        let gray = P.dots(.landscape, (0...255).map { ($0, 300, UInt8($0)) })
        let job = try P.driver("tattoo").job(for: DirectCard(front: P.panels(yellow: gray, magenta: gray, cyan: gray)), choices: PrinterChoices())
        let side = try #require(try read(job).sides.first)
        #expect((side.yellow == side.magenta && side.magenta == side.cyan) as Bool)
        let shades = (0...255).map { side.cyan?[$0, 300] ?? 0 }
        #expect(shades == Self.seen && zip(shades, shades.dropFirst()).allSatisfy { $0 <= $1 })
        #expect(shades.enumerated().allSatisfy { abs(Int($0.element) - $0.offset) <= 1 })
    }

    // MARK: Anything at all

    #if DEBUG
    private static let tries = 40
    #else
    private static let tries = 600
    #endif

    private func check(_ data: Data, _ name: String) {
        guard let (job, length) = JobReading.read(data, as: .evolis) else { return }
        #expect(length > 0 && length <= data.count && job.problems.count <= 150 && job.sides.count <= 2 && job.copies >= 1, "\(name)")
        #expect(job.sides.allSatisfy { side in
            [side.yellow, side.magenta, side.cyan, side.resinBlack, side.overlay].allSatisfy { $0 == nil || $0?.width == 1016 && $0?.height == 648 }
        }, "\(name)")
    }

    @Test func damagedJobsDoNoHarm() throws {
        var numbers = SeededNumbers(state: 1866)
        let packed = [27] + Data("Dbc;k;2;0;1016;".utf8) + Data(repeating: 0, count: 1016) + [13]
        let good = P.say("Pr;kb", "Pmi;B", "Pmc;h", "Ss", "Dm;1;ANA", "Dm;2;12", "Si", "Smw", "Sr") + packed + P.say("Sv") + packed + P.say("Se", "Sc") + P.end
        #expect(try read(good).problems == [])
        for attempt in 0..<Self.tries {
            var bytes = [UInt8](good)
            for _ in 0..<Int.random(in: 1...6, using: &numbers) {
                // Most of what matters is outside the bitmaps.
                let isBitmap = Int.random(in: 0..<4, using: &numbers) == 0, words = bytes.indices.filter { bytes[$0] != 0 }
                guard let place = isBitmap ? bytes.indices.randomElement(using: &numbers) : words.randomElement(using: &numbers) else { break }
                let byte = [27, 13, 59, 0, 255, 128, 48, 57, UInt8.random(in: 0...255, using: &numbers)].randomElement(using: &numbers)!
                switch Int.random(in: 0..<5, using: &numbers) {
                case 0: bytes[place] = byte
                case 1: bytes.insert(byte, at: place)
                case 2: bytes.remove(at: place)
                case 3: bytes.removeSubrange(place..<min(place + Int.random(in: 1...300, using: &numbers), bytes.count))
                default: bytes.insert(contentsOf: bytes[place..<min(place + Int.random(in: 1...60, using: &numbers), bytes.count)], at: place)
                }
            }
            check(Data(bytes), "\(attempt)")
        }
    }

    /// Words of the language in any order, with any numbers.
    @Test func nonsenseDoesNoHarm() {
        var numbers = SeededNumbers(state: 41)
        let pieces = ["\u{1B}", "\r", ";", "Pr", "Ss", "Se", "Sc", "Sr", "Sv", "Db", "Dbc", "Dm", "Smw", "Si", "Sis", "Pmi", "Pmt", "Pmc", "ymcko", "kb", "k", "y", "o",
                      "2", "32", "64", "128", "0", "1015", "1016", "99999999", "-1", "9223372036854775807", "99999999999999999999", "é", "\0", "\n", " "]
            .map { Data($0.utf8) }
        for attempt in 0..<Self.tries * 5 {
            var data = Data()
            for _ in 0..<Int.random(in: 1...80, using: &numbers) {
                if Bool.random(using: &numbers) { data.append(27) }
                for _ in 0..<Int.random(in: 1...6, using: &numbers) { data += pieces.randomElement(using: &numbers)! }
                data.append(Bool.random(using: &numbers) ? 13 : 59)
            }
            check(data + P.say("Se"), "\(attempt)")
        }
    }

    /// Bytes that go on forever are given up on, and soon.
    @Test func endlessBytes() throws {
        let size = 17 << 20
        func endless(_ bytes: Data) -> Data {
            var data = bytes
            while data.count < size { data += data }
            return data
        }
        let quick = [("commands", P.say("Dm;1;A", "Sr", "Pr;kb")), ("letters", Data([65]))]
        #if DEBUG
        let pieces = quick
        #else
        let pieces = quick + [("starts", Data([27, 27, 65])), ("bitmaps", Data("\u{1B}Db;k;9;".utf8)), ("escapes", Data([27]))]
        #endif
        for (name, piece) in pieces {
            let data = endless(piece)
            var read: (job: JobReading, length: Int)?
            let seconds = WorkTimer.seconds { read = JobReading.read(data, as: .evolis) }
            #expect(read.map { !$0.job.problems.isEmpty && $0.job.problems.count <= 101 && $0.length > 0 && $0.length <= data.count } == true, "\(name)")
            #if DEBUG
            #expect(seconds < 10, "\(name): \(seconds)")
            #else
            #expect(seconds < 1, "\(name): \(seconds)")
            #endif
        }
        #expect(JobReading.read(Data(count: size), as: .evolis)?.job.sides.isEmpty != false)
    }

    // MARK: Speed

    /// Both sides of a color card, from its pictures to its bytes, in less time than anyone notices; and back again.
    @Test func aCardTakesNoTime() throws {
        func panels(_ number: Int) -> CardPanels {
            P.panels(yellow: P.pattern(.landscape, number), magenta: P.pattern(.landscape, number + 1), cyan: P.pattern(.landscape, number + 2),
                     others: [.resinBlack: P.pattern(.landscape, number + 3, isResin: true)])
        }
        let driver = P.driver("quantum"), choices = PrinterChoices([.black: "only"], turnsCards: true)
        let card = DirectCard(front: panels(0), back: panels(5), stripe: MagneticStripe(track2: "12"))
        var job = Data(), sides = 0
        #if DEBUG
        let times = 1, writing = 20.0, reading = 20.0
        #else
        let times = 3, writing = 0.3, reading = 0.3
        #endif
        let wrote = (0..<times).map { _ in WorkTimer.seconds { job = (try? driver.job(for: card, choices: choices)) ?? Data() } }.min()!
        #expect(wrote < writing, "written in \(wrote) s")
        let read = (0..<times).map { _ in WorkTimer.seconds { sides = JobReading.read(job, as: .evolis)?.job.sides.count ?? 0 } }.min()!
        #expect(sides == 2 && read < reading, "read in \(read) s")
        // Most of a job is its bitmaps: three colors of seven bits a dot, and two of one bit, twice.
        #expect(job.count > 3_785_616 && job.count < 3_786_000)
    }
}
