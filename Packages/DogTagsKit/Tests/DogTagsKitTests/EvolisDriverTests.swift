import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// Evolis jobs against bytes worked out by hand from what the guide says of each command.
struct EvolisDriverTests {
    typealias P = EvolisProbe

    // MARK: Whole jobs

    /// The smallest job there is: a few black dots on a printer that never turns cards over, and that isn't told how to feed them.
    @Test func oneDotInBlack() throws {
        // A landscape card's bottom-left dot is the first one sent, and its top-left dot is the last of the first line.
        let resin = P.dots(.landscape, [(0, 647, 255), (0, 0, 255), (10, 640, 255), (1015, 0, 255)])
        let job = try P.driver("tattoo").job(for: DirectCard(front: P.panels(.landscape, [.resinBlack: resin])), choices: PrinterChoices([.ribbon: "kb"]))
        let expected = P.say("Pr;kb", "Pc;kb;=;10", "Ss") + P.twoLevels("k", [0: 0x80, 80: 0x01, 810: 0x01, 82_295: 0x01]) + P.say("Se") + P.end
        #expect(P.difference(job, expected) == nil)
    }

    @Test func aColorCard() throws {
        let front = P.panels(yellow: P.dots(.landscape, [(0, 647, 255)]), magenta: P.dots(.landscape, [(0, 646, 255)]),
                             cyan: P.dots(.landscape, [(0, 0, 255), (1, 647, 128)]), others: [.resinBlack: P.dots(.landscape, [(1, 647, 255)])])
        let job = try P.driver("new-pebble").job(for: DirectCard(front: front, copies: 3), choices: PrinterChoices())
        // Seven bits a dot from the highest, so the first dot is all but the lowest bit of the first byte. Half of the ink is level 64.
        let expected = P.say("Pr;ymcko", "Pc;y;=;10", "Pc;m;=;10", "Pc;c;=;10", "Pc;o;=;10", "Pmi;B", "Ss")
            + P.color("y", [0: 0b1111_1110]) + P.color("m", [0: 0b0000_0001, 1: 0b1111_1100]) + P.color("c", [566: 0b0111_1111, 567: 0b1000_0000])
            + P.twoLevels("k", [81: 0x80]) + P.twoLevels("o", filled: 0xFF) + P.say("Se", "Sc", "Sc") + P.end
        #expect(P.difference(job, expected) == nil)
    }

    /// Both sides in one go: the back's panels come round after the front's, and the whole card is sent again for a copy.
    @Test func bothSides() throws {
        let front = P.panels(.landscape, [.resinBlack: P.dots(.landscape, [(0, 647, 255)])])
        let back = P.panels(.landscape, [.resinBlack: P.dots(.landscape, [(2, 647, 255)])])
        let driver = P.driver("dualys"), once = P.say("Pr;ymckok", "Pc;y;=;10", "Pc;m;=;10", "Pc;c;=;10", "Pc;o;=;10", "Pmi;B", "Ss", "Sr")
            + P.color("y") + P.color("m") + P.color("c") + P.twoLevels("k", [0: 0x80]) + P.twoLevels("o", filled: 0xFF)
            + P.say("Sv") + P.twoLevels("k", [162: 0x80]) + P.say("Se")
        let choices = PrinterChoices([.ribbon: "ymckok"])
        #expect(try P.difference(driver.job(for: DirectCard(front: front, back: back), choices: choices), once + P.end) == nil)
        #expect(try P.difference(driver.job(for: DirectCard(front: front, back: back, copies: 2), choices: choices), once + once + P.end) == nil)
    }

    /// The only one whose maker's driver has been listened to: it has no stripe and no stations, so cards simply come from the feeder.
    @Test func aBlackOnlyPrinter() throws {
        let job = try P.driver("dualys-3").job(for: DirectCard(front: P.panels(.landscape)), choices: PrinterChoices())
        #expect(P.difference(job, P.say("Pr;k", "Pc;k;=;10", "Pmi;F", "Ss", "Sr") + P.twoLevels("k") + P.say("Se") + P.end) == nil)
    }

    /// The guide's word for each ribbon's strength. The clear coat has its own; wax has none.
    @Test func eachRibbonIsSetUp() throws {
        let card = DirectCard(front: P.panels(.landscape))
        let others = ["kb", "kw", "kr", "kbl", "kgr", "kgo", "ksi", "ksc"].map { ($0, [$0]) }
        for (ribbon, strengths) in [("ko", ["kb", "o"]), ("Ka", [])] + others {
            let job = try P.driver("tattoo").job(for: card, choices: PrinterChoices([.ribbon: ribbon]))
            let start = strengths.reduce(P.say("Pr;\(ribbon)")) { $0 + P.say("Pc;\($1);=;10") } + P.say("Ss")
            let end = (ribbon == "ko" ? P.twoLevels("o", filled: 0xFF) : Data()) + P.say("Se") + P.end
            #expect(P.difference(job, start + P.twoLevels("k") + end) == nil, "\(ribbon)")
        }
    }

    @Test func theSameCardGivesTheSameBytes() throws {
        let front = P.panels(.portrait, [.resinBlack: P.pattern(.portrait, 1, isResin: true)])
        let card = DirectCard(front: front, stripe: MagneticStripe(track1: "A", track2: "1", track3: "2"))
        let choices = PrinterChoices([.ribbon: "ko"])
        #expect(try P.driver("quantum").job(for: card, choices: choices) == P.driver("quantum").job(for: card, choices: choices))
    }

    // MARK: How a card lies

    /// A portrait card lies as it's designed. When a printer turns it end for end, its back starts from the bottom.
    @Test func aPortraitCard() throws {
        let front = P.panels(.portrait, [.resinBlack: P.dots(.portrait, [(0, 0, 255), (9, 2, 255)])])
        let back = P.panels(.portrait, [.resinBlack: P.dots(.portrait, [(0, 0, 255), (640, 1013, 255)])])
        let choices = PrinterChoices([.ribbon: "kb"]), start = P.say("Pr;kb", "Pc;kb;=;10", "Pmi;B", "Ss", "Sr"), lying = P.twoLevels("k", [0: 0x80, 163: 0x40])
        #expect(try P.difference(P.driver("dualys").job(for: DirectCard(front: front, back: back), choices: choices),
                                 start + lying + P.say("Sv") + P.twoLevels("k", [82_295: 0x01, 162: 0x01]) + P.say("Se") + P.end) == nil)
        // By itself, a back is just a side that's printed.
        #expect(try P.difference(P.driver("dualys").job(for: DirectCard(back: front), choices: choices), start + lying + P.say("Se") + P.end) == nil)
    }

    @Test func theDotsReachPastTheCard() throws {
        let driver = P.driver("quantum")
        let wide = try driver.raster(for: CGSize(width: 85.6, height: 53.98)), tall = try driver.raster(for: CGSize(width: 53.98, height: 85.6))
        #expect(wide.width == 1016 && wide.height == 648 && wide.dotsPerInch == 300 && tall.width == 648 && tall.height == 1016)
        // The card is 1011.0 × 637.6 dots, and starts on a whole one: 2 and 5 from the edges.
        #expect(abs(wide.origin.x - 2 * 25.4 / 300) < 1e-9 && abs(wide.origin.y - 5 * 25.4 / 300) < 1e-9)
        #expect(tall.origin == CGPoint(x: wide.origin.y, y: wide.origin.x))
        #expect(try driver.raster(for: CGSize(width: 85.7, height: 54)).width == 1016)
        let sizes: [(Double, Double)] = [(79, 49), (100, 70), (0, 0), (.nan, 54), (.infinity, 54)]
        for (width, height) in sizes {
            #expect(throws: DirectError.cardSize) { try driver.raster(for: CGSize(width: width, height: height)) }
        }
    }

    // MARK: Ink

    /// Eight dots in seven bytes: 1111111 0000000 1000000 0000001 0000010 0000100 0001000 0010000, with nothing between them.
    @Test func dotsArePacked() throws {
        let levels = (0...255).map { UInt8($0 & 0x7F) }, dots = try #require(PanelDots(width: 8, height: 1, values: [127, 0, 64, 1, 2, 4, 8, 16]))
        let packed: [UInt8] = [0b1111_1110, 0b0000_0010, 0b0000_0000, 0b0001_0000, 0b0100_0001, 0b0000_0100, 0b0001_0000]
        #expect(Array(EvolisSheet.packed(dots, levels: levels)) == packed)
        // Under resin, the third and the last go bare, and nothing beside them changes.
        let resin = try #require(PanelDots(width: 8, height: 1, values: [0, 0, 255, 0, 0, 0, 0, 128]))
        let bare: [UInt8] = [0b1111_1110, 0b0000_0000, 0b0000_0000, 0b0001_0000, 0b0100_0001, 0b0000_0100, 0b0000_0000]
        #expect(Array(EvolisSheet.packed(dots, levels: levels, bareUnder: resin)) == bare)
    }

    @Test func shadesAreEven() {
        let tone = EvolisTone.plain
        #expect(tone.yellow == tone.magenta && tone.magenta == tone.cyan)
        #expect(tone.cyan[0] == 0 && tone.cyan[1] == 0 && tone.cyan[2] == 1 && tone.cyan[128] == 64 && tone.cyan[253] == 126 && tone.cyan[255] == 127)
        #expect(zip(tone.cyan, tone.cyan.dropFirst()).allSatisfy { $1 == $0 || $1 == $0 + 1 })
    }

    /// What a badge's own drawing comes to: color under black type, no color under it, or black made of colors.
    @Test func whatBlackPrintsWith() throws {
        let design = RenderProbe.design([CardProbe.box(RGBAColor(red: 1, green: 0, blue: 0), CGRect(x: 0, y: 0, width: 60, height: 54), .color),
                                         CardProbe.box(.black, CGRect(x: 20, y: 20, width: 20, height: 20))])
        let driver = P.driver("new-pebble"), raster = try driver.raster(for: design.size)
        /// The inks in the middle of the black box and of the red beside it: yellow, magenta, cyan and resin.
        func inks(_ black: String) throws -> [[UInt8?]] {
            let choices = PrinterChoices([.black: black]), plan = try #require(driver.profile.plan(for: choices, sides: [.front]))
            let panels = try #require(CardComposer.panels(.front, of: design, assets: AssetStore(), plan: plan, raster: raster))
            let read = try #require(JobReading.read(driver.job(for: DirectCard(front: panels), choices: choices), as: .evolis)?.job)
            let side = try #require(read.sides.first)
            #expect(read.problems == [])
            return [(354, 354), (120, 354), (900, 354)].map { x, y in [side.yellow?[x, y], side.magenta?[x, y], side.cyan?[x, y], side.resinBlack?[x, y]] }
        }
        #expect(try inks("over") == [[255, 255, 0, 255], [255, 255, 0, 0], [0, 0, 0, 0]])
        #expect(try inks("only") == [[0, 0, 0, 255], [255, 255, 0, 0], [0, 0, 0, 0]])
        #expect(try inks("color") == [[255, 255, 255, nil], [255, 255, 0, nil], [0, 0, 0, nil]])
    }

    /// Black made of colors leaves the ribbon's black alone, and says so to nobody.
    @Test func panelsThatArentUsedArentSent() throws {
        let choices = PrinterChoices([.black: "color", .frontCoat: "none"])
        let job = try P.driver("new-pebble").job(for: DirectCard(front: P.panels(.landscape)), choices: choices)
        let start = P.say("Pr;ymcko", "Pc;y;=;10", "Pc;m;=;10", "Pc;c;=;10", "Pmi;B", "Ss")
        #expect(P.difference(job, start + P.color("y") + P.color("m") + P.color("c") + P.say("Se") + P.end) == nil)
    }

    // MARK: Clear coat

    /// The coat's dots on a black and clear coat card, as the card is designed.
    private func coat(_ orientation: Orientation, front: String = "whole", back: String = "whole", art: PanelDots? = nil,
                      sides: [SideKind] = [.front, .back]) throws -> [PanelDots] {
        var panels = P.panels(orientation)
        if let art { panels = P.panels(orientation, [.overlay: art]) }
        let card = DirectCard(front: sides.contains(.front) ? panels : nil, back: sides.contains(.back) ? panels : nil)
        let job = try P.driver("dualys").job(for: card, choices: PrinterChoices([.ribbon: "ko", .frontCoat: front, .backCoat: back]))
        let read = try #require(JobReading.read(job, as: .evolis)?.job)
        #expect(read.problems == [])
        return read.sides.enumerated().compactMap { index, side in side.overlay?.turned(quarters: orientation == .landscape ? 0 : index == 0 ? 1 : 3) }
    }

    /// Which rows and columns of the dots have none of the coat on them, as the smallest rectangle around them.
    private func bare(_ dots: PanelDots) -> CGRect? {
        let bare = dots.values.indices.filter { dots.values[$0] == 0 }
        guard !bare.isEmpty else { return nil }
        let columns = bare.map { $0 % dots.width }, rows = bare.map { $0 / dots.width }
        let frame = CGRect(x: columns.min()!, y: rows.min()!, width: columns.max()! - columns.min()! + 1, height: rows.max()! - rows.min()! + 1)
        // Nothing else is bare, and all of it is.
        return Int(frame.width * frame.height) == bare.count ? frame : .null
    }

    @Test func theStripeIsLeftBare() throws {
        // 15.82 mm in from the card's edge is 186.9 dots, and the dots start 5 before it. Nothing's left of the coat outside the card.
        let landscape = CGRect(x: 0, y: 0, width: 1016, height: 192)
        #expect(try coat(.landscape, front: "stripe", back: "stripe").map(bare) == [landscape, landscape])
        // On a portrait card it's down the right side of the front, from 450.7 dots in, and down the left of the back.
        let portrait = [CGRect(x: 455, y: 0, width: 193, height: 1016), CGRect(x: 0, y: 0, width: 192, height: 1016)]
        #expect(try coat(.portrait, front: "stripe", back: "stripe").map(bare) == portrait)
        #expect(try coat(.landscape, front: "whole", back: "stripe").map(bare) == [nil, landscape])
        // A back by itself has its own coat, though the printer takes it for the front.
        #expect(try coat(.landscape, front: "whole", back: "stripe", sides: [.back]).map(bare) == [landscape])
    }

    @Test func theChipIsLeftBare() throws {
        // The contacts are 10.25 to 19.87 mm across and 19.23 to 28.55 mm down, and 1.5875 mm around them stays bare: 102.3 to 253.4 dots by
        // 208.4 to 356.0, on whole dots. The back has it at the other end, behind the contacts.
        let landscape = [CGRect(x: 104, y: 213, width: 152, height: 148), CGRect(x: 759, y: 213, width: 152, height: 148)]
        #expect(try coat(.landscape, front: "chip", back: "chip").map(bare) == landscape)
        // A portrait card has its left edge at the top.
        let portrait = [CGRect(x: 286, y: 104, width: 149, height: 152), CGRect(x: 213, y: 104, width: 148, height: 152)]
        #expect(try coat(.portrait, front: "chip", back: "chip").map(bare) == portrait)
    }

    /// Drawn on the badge, the coat goes where it's drawn, and still not on the stripe.
    @Test func aCoatThatsDrawn() throws {
        let art = P.dots(.landscape, (0..<1016).flatMap { x in [100, 300].map { (x, $0, 255) } } + [(5, 400, 127), (6, 400, 128)])
        let drawn = try #require(try coat(.landscape, art: art, sides: [.front]).first)
        #expect(drawn.values.count { $0 == 255 } == 2033 && drawn[9, 100] == 255 && drawn[9, 300] == 255 && drawn[5, 400] == 0 && drawn[6, 400] == 255)
        let cut = try #require(try coat(.landscape, front: "stripe", art: art, sides: [.front]).first)
        #expect(cut.values.count { $0 == 255 } == 1017 && cut[9, 100] == 0 && cut[9, 300] == 255)
    }

    /// With none, the panel isn't printed at all, on that side alone.
    @Test func noCoat() throws {
        let card = DirectCard(front: P.panels(.landscape), back: P.panels(.landscape))
        let read = try #require(JobReading.read(P.driver("dualys").job(for: card, choices: PrinterChoices([.ribbon: "ko", .frontCoat: "none"])), as: .evolis)?.job)
        #expect(read.commands == ["Pr;ko", "Pc;kb;=;10", "Pc;o;=;10", "Pmi;B", "Ss", "Sr", "Db;k;2", "Sv", "Db;k;2", "Db;o;2", "Se"])
        #expect(read.problems == [] && read.sides[0].overlay?.isEmpty == true && read.sides[1].overlay?.isEmpty == false)
    }

    // MARK: Magnetic stripe

    /// The text goes alone: the printer adds a track's marks and its check character. The stripe is written before anything prints.
    @Test func aStripe() throws {
        let stripe = MagneticStripe(track1: "Ana Silva^12", track2: "0012=5", track3: "", coercivity: .high), choices = PrinterChoices([.ribbon: "kb"])
        let job = try P.driver("quantum").job(for: DirectCard(front: P.panels(.landscape), stripe: stripe), choices: choices)
        let expected = P.say("Pr;kb", "Pc;kb;=;10", "Pmi;B", "Pmc;h", "Pmt;1;1", "Pmt;2;2", "Ss", "Dm;1;ANA SILVA^12", "Dm;2;0012=5", "Si", "Smw", "Sr")
            + P.twoLevels("k") + P.say("Se") + P.end
        #expect(P.difference(job, expected) == nil)

        let low = DirectCard(front: P.panels(.landscape), stripe: MagneticStripe(track3: "7", coercivity: .low))
        let start = P.say("Pr;kb", "Pc;kb;=;10", "Pmc;l", "Pmt;3;3", "Ss", "Dm;3;7", "Si", "Smw")
        #expect(try P.difference(P.driver("tattoo").job(for: low, choices: choices), start + P.twoLevels("k") + P.say("Se") + P.end) == nil)
    }

    @Test func anEmptyStripeIsLeftAlone() throws {
        let plain = DirectCard(front: P.panels(.landscape)), empty = DirectCard(front: P.panels(.landscape), stripe: MagneticStripe())
        let choices = PrinterChoices([.ribbon: "kb"])
        // It's no trouble for a printer that can't write one, either.
        for driver in [P.driver("quantum"), P.driver("dualys-3")] { #expect(try driver.job(for: empty, choices: choices) == driver.job(for: plain, choices: choices)) }
    }

    /// Nothing that could end a command early, or start another, gets into one.
    @Test func whatATrackCantHold() throws {
        let side = P.panels(.landscape)
        func error(_ stripe: MagneticStripe, _ model: String = "quantum") -> DirectError? {
            #expect(throws: DirectError.self) { try P.driver(model).job(for: DirectCard(front: side, stripe: stripe), choices: PrinterChoices()) }
        }
        #expect(error(MagneticStripe(track1: "A;B")) == .stripe(.characterNotAllowed(";", .one)))
        #expect(error(MagneticStripe(track1: "A%")) == .stripe(.characterNotAllowed("%", .one)))
        #expect(error(MagneticStripe(track1: "A\rSe")) == .stripe(.characterNotAllowed("\r", .one)))
        #expect(error(MagneticStripe(track1: "\u{1B}Se")) == .stripe(.characterNotAllowed("\u{1B}", .one)))
        #expect(error(MagneticStripe(track2: "12;3")) == .stripe(.characterNotAllowed(";", .two)))
        #expect(error(MagneticStripe(track2: "12A")) == .stripe(.characterNotAllowed("A", .two)))
        #expect(error(MagneticStripe(track3: String(repeating: "1", count: 105))) == .stripe(.tooLong(.three, count: 105, most: 104)))
        #expect(error(MagneticStripe(track2: "1"), "dualys-3") == .noStripe)
        // What it says is about the track, with none of its text but the character that's in the way.
        #expect(error(MagneticStripe(track1: "SECRET;NAME"))?.localizedDescription.contains("SECRET") == false)
    }

    // MARK: What can't be printed

    @Test func whatCantBePrinted() throws {
        func error(_ card: DirectCard, _ model: String = "quantum", _ choices: PrinterChoices = PrinterChoices()) -> DirectError? {
            #expect(throws: DirectError.self) { try P.driver(model).job(for: card, choices: choices) }
        }
        let side = P.panels(.landscape), both = DirectCard(front: side, back: side)
        #expect(error(DirectCard()) == .nothingToPrint && error(DirectCard(stripe: MagneticStripe(track2: "1"))) == .nothingToPrint)
        // It's sold both ways, and nobody has said it turns cards over.
        #expect(error(both) == .wrongDots && error(both, "quantum", PrinterChoices(turnsCards: false)) == .wrongDots)
        #expect(error(both, "kiosk", PrinterChoices(turnsCards: true)) == .wrongDots)
        #expect(throws: Never.self) { try P.driver("quantum").job(for: both, choices: PrinterChoices([.ribbon: "kb"], turnsCards: true)) }
        // Pictures of another size, or of two sizes.
        let small = PanelDots(width: 101, height: 64)!, odd = EvolisProbe.panels(yellow: small, magenta: small, cyan: small)
        #expect(error(DirectCard(front: odd)) == .wrongDots)
        #expect(error(DirectCard(front: P.panels(.landscape, [.resinBlack: P.dots(.portrait, [])]))) == .wrongDots)
        #expect(error(DirectCard(front: P.panels(.landscape, [.overlay: small]))) == .wrongDots)
    }

    /// Choices from an older file, or meant for another printer, fall back to what the printer starts with.
    @Test func choicesThatArentThere() throws {
        let card = DirectCard(front: P.panels(.landscape), copies: -4)
        let choices = PrinterChoices([.ribbon: "Pr;x\r", .black: "?", .frontCoat: "", .quality: "High"], turnsCards: true)
        let job = try P.driver("tattoo").job(for: card, choices: choices)
        #expect(job == (try P.driver("tattoo").job(for: DirectCard(front: P.panels(.landscape)), choices: PrinterChoices())))
    }

    // MARK: Chips

    @Test func cardsForTheStations() {
        #expect(P.driver("quantum").takingCard(to: .contact) == P.say("Pmi;B", "Sis") && P.driver("kiosk").takingCard(to: .contactless) == P.say("Pmi;B", "Sic"))
        #expect(P.driver("dualys").takingCard(to: .contact) == nil && P.driver("dualys").takingCard(to: .contactless) == P.say("Pmi;B", "Sic"))
        for model in ["tattoo", "dualys-3"] { for station in ChipStation.allCases { #expect(P.driver(model).takingCard(to: station) == nil) } }
        for model in P.models { #expect(P.driver(model.id).ejecting == P.say("Se")) }
    }

    /// A printer that can have a card in it already never takes a second one for the job.
    @Test func aWaitingCardIsUsed() throws {
        let card = DirectCard(front: P.panels(.landscape))
        for model in P.models {
            let job = try P.driver(model.id).job(for: card, choices: PrinterChoices([.ribbon: "kb"])), use = try #require(model.direct)
            let commands = try #require(JobReading.read(job, as: .evolis)?.job.commands)
            let feeding = use.dialect == "tattoo" ? [] : use.writesStripe || !use.stations.isEmpty ? ["Pmi;B"] : ["Pmi;F"]
            #expect(commands.filter { $0.hasPrefix("Pmi") } == feeding, "\(model.id)")
        }
    }
}
