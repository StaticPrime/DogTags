import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// The jobs Magicard printers are sent, byte by byte. What's expected is written out by hand from Magicard's own CUPS filter, not from what
/// the driver gives.
struct MagicardJobTests {
    private let blank = MagicardProbe.panels(1016, 642)
    private let color = MagicardProbe.corner(1016, 642)
    private let sizes = "SZB585216,SZG585216,SZR585216,SZK97536"

    // MARK: Words

    @Test func anEndurosWords() throws {
        let job = try MagicardProbe.driver("enduro").job(for: DirectCard(front: color), choices: PrinterChoices())
        #expect(Array(job.prefix(66)) == [UInt8](repeating: 5, count: 64) + [1, 44])
        #expect(MagicardProbe.words(job) == "NOC1,VER1.4.0-,LANENG,TDT*,RSPDEF,COEH,KGE2,DPXOFF,PAG1,IMFBGRK,XCO0,YCO0,WID1016,HGT642,"
            + "OVRON,NNNOFF,USFOFF,PCT0,0,1015,641,ICC0,DDD50," + sizes)
        // Each panel ends with 1C and its letter, and the page with 03.
        let words = try #require(job.firstIndex(of: 0x1C)), ends = [(585_216, "B"), (585_216, "G"), (585_216, "R"), (97_536, "K")]
        var place = words + 1
        for (count, letter) in ends {
            place += count
            #expect(Array(job[place..<place + 3]) == [0x1C, UInt8(ascii: letter.unicodeScalars.first!), 0x3A])
            place += 3
        }
        #expect(job.count == place + 1 && job.last == 3)
    }

    @Test func everythingAtOnce() throws {
        let driver = MagicardProbe.driver("enduro-plus")
        let choices = PrinterChoices([.backColors: "color", .frontCoat: "chip", .backCoat: "wide-stripe", .watermark: "waves", .quality: "best"], turnsCards: true)
        let stripe = MagneticStripe(track1: "SILVA/ANA", track2: "1234567", track3: "42", coercivity: .low)
        let card = DirectCard(front: color, back: color, stripe: stripe, copies: 3, setup: ["head": "KEE4", "head-position": "50", "firmware": "2.13"])
        let job = try driver.job(for: card, choices: choices)
        #expect(MagicardProbe.words(job) == "NOC3,VER1.4.0-2.13,LANENG,TDT*,RSPHQ,COEL,MAG1,%SILVA/ANA?,MAG2,;1234567?,MAG3,;42?,KEE4,DPXON,BACCKO,PAG1,IMFBGRK,"
            + "XCO0,YCO0,WID1016,HGT642,OVRON,NNNOFF,USFON,HKT4,CKION,HKMFFFFFF,TRO0,PCT0,0,1015,641,NCT90,295,260,450,ICC0,DDD50," + sizes)
        #expect(MagicardProbe.words(job, page: 1) == "NOC3,KEE4,DPXON,PAG2,IMFBGRK,XCO0,YCO0,WID1016,HGT642,"
            + "OVRON,NNNOFF,USFON,HKT4,CKION,HKMFFFFFF,TRO0,PCT0,0,1015,641,NCT0,400,1025,610,ICC0,DDD50," + sizes)
    }

    /// The Rio Pros are told how slowly to print in other words, and nothing of a stripe there isn't.
    @Test func aRioProsWords() throws {
        let driver = MagicardProbe.driver("rio-pro")
        var choices = PrinterChoices([.black: "color", .frontCoat: "none", .watermark: "key"])
        let colorOnly = MagicardProbe.panels(1016, 642, dyes: { x, _ in x == 0 ? (0, 0, 255) : (0, 0, 0) })
        #expect(MagicardProbe.words(try driver.job(for: DirectCard(front: colorOnly), choices: choices))
            == "NOC1,VER1.4.0-,LANENG,TDT*,KGE2,SLWON,DPXOFF,PAG1,IMFBGR,XCO0,YCO0,WID1016,HGT642,OVROFF,ICC0,DDD50,SZR585216")
        (choices[.quality], choices[.black]) = ("fast", nil)
        let small = MagicardProbe.panels(991, 615, black: { x, _ in x == 0 })
        #expect(MagicardProbe.words(try driver.job(for: DirectCard(front: small, stripe: MagneticStripe(track2: "1")), choices: choices))
            == "NOC1,VER1.4.0-,LANENG,TDT*,CR79,COEH,MAG2,;1?,KGE2,SLWOFF,DPXOFF,PAG1,IMFBGRK,XCO0,YCO0,WID1016,HGT642,OVROFF,ICC0,DDD50,SZK97536")
    }

    /// The front says what's coming on the back.
    @Test(arguments: [("black", "none", "K"), ("black", "whole", "K"), ("black-coat", "whole", "KO"), ("color", "none", "CK"), ("color", "stripe", "CKO")])
    func whatTheFrontSaysOfTheBack(colors: String, coat: String, format: String) throws {
        let job = try MagicardProbe.driver("nova").job(for: DirectCard(front: blank, back: color), choices: PrinterChoices([.backColors: colors, .backCoat: coat], turnsCards: true))
        #expect(MagicardProbe.words(job).contains(",DPXON,BAC\(format),PAG1,IMFK,"))
        #expect(MagicardProbe.words(job, page: 1).contains(",OVR\(format.hasSuffix("O") ? "ON" : "OFF"),"))
        // A back with nothing on it only has its coat.
        let empty = try MagicardProbe.driver("nova").job(for: DirectCard(front: color, back: blank), choices: PrinterChoices([.backColors: colors, .backCoat: coat], turnsCards: true))
        #expect(MagicardProbe.words(empty).contains(format.hasSuffix("O") ? ",DPXON,BACO,PAG1,IMFBGRK," : ",DPXON,PAG1,IMFBGRK,"))
        #expect(MagicardProbe.words(empty, page: 1).hasSuffix(",SZK97536"))
    }

    @Test func aBackAlone() throws {
        let card = DirectCard(back: color)
        let turned = MagicardProbe.words(try MagicardProbe.driver("enduro").job(for: card, choices: PrinterChoices([.backCoat: "stripe"], turnsCards: true)))
        #expect(turned.hasPrefix("NOC1,BSO,VER1.4.0-,") && turned.contains(",DPXOFF,PAG1,IMFBGRK,") && turned.contains(",NCT0,420,1025,590,"))
        // A printer that doesn't turn cards prints it like any front.
        let plain = MagicardProbe.words(try MagicardProbe.driver("enduro").job(for: card, choices: PrinterChoices([.backCoat: "stripe"])))
        #expect(!plain.contains("BSO") && plain.contains(",NCT0,420,1025,590,"))
    }

    @Test func cardsWithNothingToPrint() throws {
        let driver = MagicardProbe.driver("enduro"), stripe = MagneticStripe(track2: "123")
        // An empty black panel has the card come through.
        let empty = try driver.job(for: DirectCard(front: blank), choices: PrinterChoices([.frontCoat: "none"]))
        #expect(MagicardProbe.words(empty).hasSuffix(",PAG1,IMFK,XCO0,YCO0,WID1016,HGT642,OVROFF,ICC0,DDD50,SZK97536"))
        #expect(empty.suffix(97_540) == Data(count: 97_536) + [0x1C, 0x4B, 0x3A, 3])
        // So does one with a stripe. Without a panel the words would end with a comma, which the printer can fail at.
        let written = try driver.job(for: DirectCard(front: blank, stripe: stripe), choices: PrinterChoices([.frontCoat: "none"]))
        #expect(MagicardProbe.words(written).hasSuffix(",MAG2,;123?,KGE2,DPXOFF,PAG1,IMFK,XCO0,YCO0,WID1016,HGT642,OVROFF,ICC0,DDD50,SZK97536"))
        #expect(written.suffix(97_540) == Data(count: 97_536) + [0x1C, 0x4B, 0x3A, 3])
        for (front, back) in [(color, blank), (blank, color), (blank, blank)] {
            let both = try driver.job(for: DirectCard(front: front, back: back, stripe: stripe), choices: PrinterChoices(turnsCards: true))
            #expect(!MagicardProbe.words(both).hasSuffix(",") && !MagicardProbe.words(both, page: 1).hasSuffix(","))
        }
        // With no sides, the job stops at the head's name.
        let alone = try driver.job(for: DirectCard(stripe: stripe, copies: 2), choices: PrinterChoices())
        #expect(MagicardProbe.words(alone) == "NOC2,VER1.4.0-,LANENG,TDT*,RSPDEF,COEH,MAG2,;123?,KGE2" && alone.suffix(2) == Data([0x1C, 3]))
        #expect(throws: DirectError.nothingToPrint) { try driver.job(for: DirectCard(), choices: PrinterChoices()) }
        #expect(throws: DirectError.nothingToPrint) { try driver.job(for: DirectCard(stripe: MagneticStripe()), choices: PrinterChoices()) }
    }

    /// Nothing a printer says of itself can put a word in a job.
    @Test func aStrangeSetup() throws {
        let card = DirectCard(front: blank, setup: ["head": "KGE2,REJON", "head-position": "900", "firmware": "1.0,REJON\u{1C}\u{3}é"])
        let words = MagicardProbe.words(try MagicardProbe.driver("enduro").job(for: card, choices: PrinterChoices()))
        #expect(words.hasPrefix("NOC1,VER1.4.0-1.0REJON,LANENG,") && words.contains(",KGE2,DPXOFF,"))
    }

    // MARK: Dots

    /// One dot of each panel, in the card's top left corner: the first row, 641 dots along the card from its bottom edge, and 656 along the head.
    /// From its 288th dot on, the head has them in the odd places: 2 × (656 − 288) + 1 = 737, the second bit of byte 92.
    @Test func whereADotGoes() throws {
        let front = MagicardProbe.panels(1016, 642, black: { x, y in x == 1015 && y == 641 }) { x, y in
            // 160 is 40 of 63, which is 101000.
            x == 0 && y == 0 ? (160, 0, 0) : x == 1 && y == 641 ? (0, 255, 0) : (0, 0, 0)
        }
        let job = try MagicardProbe.driver("enduro").job(for: DirectCard(front: front), choices: PrinterChoices())
        #expect(MagicardProbe.words(job).hasSuffix(",DDD50,SZB585216,SZG585216,SZK97536"))
        let yellow = try #require(job.firstIndex(of: 0x1C)) + 1, magenta = yellow + 585_216 + 3, black = magenta + 585_216 + 3
        func inked(_ start: Int, _ count: Int) -> [Int: UInt8] {
            Dictionary(uniqueKeysWithValues: job[start..<start + count].enumerated().filter { $1 != 0 }.map { ($0, $1) })
        }
        // The fourth and sixth bits of its shade, in the rows of 96 bytes for them.
        #expect(inked(yellow, 585_216) == [96 * 3 + 92: 0x40, 96 * 5 + 92: 0x40])
        // The bottom edge is the head's dot 15, at 192 + 2 × 15 = 222: the seventh bit of byte 27. All six bits, in the second line.
        #expect(inked(magenta, 585_216) == Dictionary(uniqueKeysWithValues: (0..<6).map { (576 + 96 * $0 + 27, 0x02) }))
        #expect(inked(black, 97_536) == [96 * 1015 + 27: 0x02])
    }

    /// A printer whose head is set off the middle gets the card moved the same way. 0 is one that doesn't say.
    @Test func theHeadsPosition() throws {
        let front = MagicardProbe.panels(1016, 642, black: { x, y in x == 0 && y == 641 })
        for (position, byte, bit) in [("65", 24, 0x80), ("50", 27, 0x02), ("35", 31, 0x08), ("1", 31, 0x08), ("100", 24, 0x80), ("0", 27, 0x02)] as [(String, Int, UInt8)] {
            let job = try MagicardProbe.driver("enduro").job(for: DirectCard(front: front, setup: ["head-position": position]), choices: PrinterChoices())
            let start = try #require(job.firstIndex(of: 0x1C)) + 1
            #expect(job[start + byte] == bit, "\(position)")
        }
    }

    // MARK: The newer printers

    @Test func anXMLJob() throws {
        let choices = PrinterChoices([.backColors: "black-coat", .frontCoat: "stripe", .backCoat: "none", .watermark: "slot-3"], turnsCards: true)
        let back = MagicardProbe.panels(1013, 642, black: { x, y in x == 0 && y == 1 })
        let front = MagicardProbe.panels(1013, 642, black: { x, y in x == 1 && y == 0 }) { x, y in x == 0 && y == 2 ? (77, 0, 0) : (0, 0, 0) }
        let card = DirectCard(front: front, back: back, stripe: MagneticStripe(track2: "1"), copies: 2)
        let job = try MagicardProbe.driver("magicard-600").job(for: card, choices: choices)
        let end = try #require(job.firstIndex(of: 0)), size = 650_346
        let xml = String(decoding: job[..<end], as: UTF8.self).replacing(/<time>[0-9]+</, with: "<time>*<")
        #expect(xml == """
        <?xml version="1.0" encoding="UTF-8"?>
        <prn>
        \t<card>
        \t\t<card-options>
        \t\t\t<num-copies>2</num-copies>
        \t\t\t<width>1013</width>
        \t\t\t<height>642</height>
        \t\t</card-options>
        \t\t<side-options side="0">
        \t\t\t<panel-options panel="y">
        \t\t\t\t<power-adjust>0</power-adjust>
        \t\t\t\t<print-quality>enhanced</print-quality>
        \t\t\t</panel-options>
        \t\t\t<panel-options panel="k">
        \t\t\t\t<power-adjust>0</power-adjust>
        \t\t\t</panel-options>
        \t\t\t<panel-options panel="o">
        \t\t\t\t<x-adjust>0</x-adjust>
        \t\t\t\t<y-adjust>0</y-adjust>
        \t\t\t\t<power-adjust>0</power-adjust>
        \t\t\t\t<watermark-index>3</watermark-index>
        \t\t\t\t<hole>
        \t\t\t\t\t<x>0</x>
        \t\t\t\t\t<y>52</y>
        \t\t\t\t\t<width>1012</width>
        \t\t\t\t\t<height>170</height>
        \t\t\t\t</hole>
        \t\t\t</panel-options>
        \t\t</side-options>
        \t\t<side-options side="1">
        \t\t\t<panel-options panel="k">
        \t\t\t\t<power-adjust>0</power-adjust>
        \t\t\t</panel-options>
        \t\t</side-options>
        \t\t<mag-options>
        \t\t\t<direction>forwards</direction>
        \t\t\t<verify-attempts>0</verify-attempts>
        \t\t\t<coercivity>high</coercivity>
        \t\t\t<track-options track="2">
        \t\t\t\t<bpi>75</bpi>
        \t\t\t\t<num-bits>20</num-bits>
        \t\t\t</track-options>
        \t\t</mag-options>
        \t</card>
        \t<binary-size>\(size * 3 + 3)</binary-size>
        \t<time>*</time>
        </prn>

        """)
        // The stripe first: ; is 1011, 1 is 0001 and ? is 1111, each lowest bit first with a bit that makes its ones odd, then 0101, which makes
        // every place even. 11010 10000 11111 10101, and zeros to a whole byte.
        #expect(Array(job[end + 1..<end + 4]) == [0b1101_0100, 0b0011_1111, 0b0101_0000])
        // Then the panels, a byte a dot, down each line from the left edge.
        let panels = job[(end + 4)...]
        #expect(job.count == end + 4 + size * 3 + 4)
        let inked = panels.dropLast(4).enumerated().filter { $1 != 0 }.map { [$0, Int($1)] }
        #expect(inked == [[2, 77], [size + 642, 255], [size * 2 + 1, 255]])
        // The check over all of that, its lowest byte first.
        let check = Magicard360Job.check(job.dropLast(4))
        #expect(Array(job.suffix(4)) == (0..<4).map { UInt8(truncatingIfNeeded: check >> ($0 * 8)) })
    }

    /// The check that's known for this kind of CRC, whatever the length.
    @Test func theCheckAtTheEnd() {
        #expect(Magicard360Job.check(Data("123456789".utf8)) == 0xFC89_1918)
        #expect(Magicard360Job.check(Data()) == 0)
        // From the start of a piece of other data too.
        #expect(Magicard360Job.check(Data("0123456789".utf8).dropFirst()) == 0xFC89_1918)
    }

    @Test func anXMLCardWithNoSides() throws {
        let job = try MagicardProbe.driver("magicard-300").job(for: DirectCard(stripe: MagneticStripe(track2: "1", coercivity: .low)), choices: PrinterChoices())
        let xml = String(decoding: try job.prefix(upTo: #require(job.firstIndex(of: 0))), as: UTF8.self)
        #expect(xml.contains("<card-options />") && !xml.contains("side-options") && xml.contains("<coercivity>low<") && xml.contains("<binary-size>3<"))
        let empty = try MagicardProbe.driver("magicard-300").job(for: DirectCard(front: MagicardProbe.panels(1013, 642)), choices: PrinterChoices())
        #expect(String(decoding: empty.prefix(1000), as: UTF8.self).contains("<panel-options panel=\"k\">"))
    }

    // MARK: What can't be sent

    @Test func aStripeThatCantBeWritten() throws {
        let driver = MagicardProbe.driver("enduro")
        #expect(throws: DirectError.stripe(.characterNotAllowed("A", .two))) { try driver.job(for: DirectCard(front: blank, stripe: MagneticStripe(track2: "12A")), choices: PrinterChoices()) }
        #expect(throws: DirectError.stripe(.characterNotAllowed("?", .one))) { try driver.job(for: DirectCard(front: blank, stripe: MagneticStripe(track1: "A?,REJON")), choices: PrinterChoices()) }
        // The printers whose words have commas between them can't have one in a track; those that take XML can.
        for text in ["SILVA, ANA", "A,CPS99", ","] {
            #expect(throws: DirectError.stripe(.characterNotAllowed(",", .one))) { try driver.job(for: DirectCard(front: blank, stripe: MagneticStripe(track1: text)), choices: PrinterChoices()) }
            #expect(throws: Never.self) { try MagicardProbe.driver("magicard-300").job(for: DirectCard(stripe: MagneticStripe(track1: text)), choices: PrinterChoices()) }
        }
        var use = driver.use
        use.writesStripe = false
        let without = MagicardDriver(model: driver.model, use: use, profile: driver.profile)
        #expect(throws: DirectError.noStripe) { try without.job(for: DirectCard(front: blank, stripe: MagneticStripe(track2: "12")), choices: PrinterChoices()) }
        #expect(throws: Never.self) { try without.job(for: DirectCard(front: blank, stripe: MagneticStripe()), choices: PrinterChoices()) }
    }

    @Test func cardsOfOtherSizes() throws {
        let driver = MagicardProbe.driver("enduro")
        for card in [CGSize(width: 98.5, height: 67), CGSize(width: 85.6, height: 60), .zero, CGSize(width: Double.nan, height: 54), CGSize(width: Double.infinity, height: 54)] {
            #expect(throws: DirectError.cardSize) { try driver.raster(for: card) }
        }
        #expect(throws: DirectError.cardSize) { try MagicardProbe.driver("magicard-e-plus").raster(for: CGSize(width: 83.9, height: 52.1)) }
        #expect(throws: DirectError.wrongDots) { try driver.job(for: DirectCard(front: MagicardProbe.panels(1013, 642)), choices: PrinterChoices()) }
        #expect(throws: DirectError.wrongDots) { try driver.job(for: DirectCard(front: blank, back: MagicardProbe.panels(991, 615)), choices: PrinterChoices(turnsCards: true)) }
        // Both sides at once, on a printer that doesn't turn cards.
        #expect(throws: DirectError.wrongDots) { try driver.job(for: DirectCard(front: blank, back: blank), choices: PrinterChoices()) }
    }

    @Test func rastersFitTheHead() throws {
        for (id, long) in [("enduro", 1016), ("rio-pro", 1016), ("magicard-600", 1013)] {
            let driver = MagicardProbe.driver(id), lying = try driver.raster(for: CGSize(width: 85.6, height: 53.98)), upright = try driver.raster(for: CGSize(width: 53.98, height: 85.6))
            #expect(lying.width == long && lying.height == 642 && upright.width == 642 && upright.height == long && lying.dotsPerInch == 300)
            let small = try driver.raster(for: CGSize(width: 83.9, height: 52.1))
            #expect(small.width == 991 && small.height == 615)
            // The card's middle is the page's, within half a dot.
            let dot = 25.4 / 300
            #expect(abs(lying.origin.x * 2 + 85.6 - Double(long) * dot) <= dot && abs(lying.origin.y * 2 + 53.98 - 642 * dot) <= dot)
        }
    }

    /// The same card gives the same bytes, and another one another time.
    @Test func theTimeIsMadeUp() throws {
        let driver = MagicardProbe.driver("enduro")
        let first = try driver.job(for: DirectCard(front: color), choices: PrinterChoices()), again = try driver.job(for: DirectCard(front: color), choices: PrinterChoices())
        let other = try driver.job(for: DirectCard(front: blank), choices: PrinterChoices())
        #expect(first == again && first.prefix(110) != other.prefix(110))
    }
}
