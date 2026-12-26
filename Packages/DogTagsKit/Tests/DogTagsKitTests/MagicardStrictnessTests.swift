import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// The job reader finds what's wrong with a job, waits for the rest of one, and takes any bytes at all. What printers say is taken as warily.
struct MagicardStrictnessTests {
    /// A small job: one side with nothing on it but a black dot.
    private static func job(_ model: String, stripe: MagneticStripe? = nil, back: Bool = false) throws -> Data {
        let side = MagicardProbe.panels(model == "enduro" ? 1016 : 1013, 642, black: { $0 == 500 && $1 == 300 })
        let choices = PrinterChoices([.ribbon: "black"], turnsCards: true)
        return try MagicardProbe.driver(model).job(for: DirectCard(front: side, back: back ? side : nil, stripe: stripe), choices: choices)
    }

    private static func replacing(_ old: String, _ new: String, in job: Data, last: Bool = false) throws -> Data {
        var job = job
        let place = try #require(job.range(of: Data(old.utf8), options: last ? .backwards : []))
        job.replaceSubrange(place, with: Data(new.utf8))
        return job
    }

    private static func problems(_ job: Data) throws -> [String] { try #require(JobReading.read(job, as: .magicard)).job.problems }

    /// Each change to a good job, and what's said of it.
    private static let words: [(String, String, String)] = [
        ("NOC1,", "", "“NOC” is missing"), ("NOC1,", "NOC0,", "“NOC” can’t be “0”"), ("LANENG,", "LANXYZ,", "“LAN” can’t be “XYZ”"),
        ("RSPDEF,COEH,", "COEH,RSPDEF,", "“RSP” is out of order"), ("COEH,", "COEH,COEH,", "“COE” is there twice"), ("KGE2,", "KGE5,", "“KGE” can’t be “5”"),
        ("DPXOFF,", "", "“DPX” is missing"), ("PAG1,", "PAG2,", "“PAG” can’t be “2”"), ("IMFK,", "IMFBGR,", "panel K isn’t one the page says it has"),
        ("WID1016,", "WID1000,", "“WID” can’t be “1000”"), ("OVROFF,", "OVROFF,HKT3,", "“HKT” with no coat"), ("OVROFF,", "OVRON,", "“PCT” is missing"),
        ("OVROFF,", "OVRON,NNNOFF,USFON,PCT0,0,1015,641,", "“HKT” is missing"), ("OVROFF,", "OVRON,NNNOFF,USFOFF,PCT0,0,1015,641,NCT5,5,1,1,", "“NCT” isn’t a place on the card"),
        ("DDD50,", "DDD50,CLN,", "a word nobody knows, “CLN”"), ("DDD50,", "DDD50,\u{7}\u{7}\u{7},", "something that isn’t a word"), ("DPXOFF,", "DPXOFF,BACK,", "“BAC” is on a page with no back after it"),
        ("SZK97536", "SZK97535", "panel K says it’s 97535 bytes instead of 97536"), ("SZK97536", "SZK99999999999999999999", "panel K says it’s 999999999999 bytes instead of 97536"),
        ("K:", "R:", "panel K doesn’t end where it should"), ("K:\u{3}", "K:\u{4}", "the page doesn’t end after its panels"), ("\u{5}\u{1},", "\u{1},", "63 guard bytes instead of 64"),
    ]

    @Test(arguments: words.indices) func wordsThatArentRight(index: Int) throws {
        let (old, new, problem) = Self.words[index]
        #expect(try Self.problems(Self.replacing(old, new, in: Self.job("enduro"), last: old.hasPrefix("K:"))).contains(problem))
    }

    private static let parts: [(String, String, String)] = [
        ("<num-copies>1</num-copies>", "", "“card-options” has no “num-copies”"), ("<width>1013", "<width>1016", "the card isn’t 1013 by 642 dots"),
        ("<power-adjust>0</power-adjust>", "", "“panel-options” has no “power-adjust”"), ("side=\"0\"", "side=\"4\"", "a side that isn’t 0 or 1"),
        ("panel=\"k\"", "panel=\"q\"", "the size it gives isn’t what its parts take, 0 bytes"), ("<binary-size>650346", "<binary-size>650345", "the size it gives isn’t what its parts take, 650346 bytes"),
        ("</card>", "</cart>", "XML that can’t be read"), ("<prn>", "<!DOCTYPE a><prn>", "XML that can’t be read"), ("<prn>", "<prn>&lt;", "XML that can’t be read"),
        ("</card>", "<card-options></card-options></card>", "“card-options” isn’t expected in “card”"), ("</side-options>", "</side-options>hello", "XML that can’t be read"),
        ("<time>", "<time>x", "no time"),
    ]

    @Test(arguments: parts.indices) func partsThatArentRight(index: Int) throws {
        let (old, new, problem) = Self.parts[index]
        #expect(try Self.problems(Self.replacing(old, new, in: Self.job("magicard-600"))).contains { $0.hasPrefix(problem) })
    }

    /// Every bit of an XML job is under the check at its end, and the words' panels say where a dot can't be.
    @Test func dotsThatArentRight() throws {
        var xml = try Self.job("magicard-600")
        xml[xml.count - 5] ^= 255
        #expect(try Self.problems(xml) == ["the check at its end is wrong"])
        xml[xml.count - 5] = 9
        #expect(try Self.problems(xml).contains("black that’s neither on nor off"))
        var words = try Self.job("enduro")
        let start = try #require(words.firstIndex(of: 0x1C)) + 1
        // The head has nothing in the first even places, and its first 15 dots are past the card.
        words[start] = 0x80
        #expect(try Self.problems(words) == ["ink in places the head doesn’t have"])
        words[start] = 0
        words[start + 24] = 0x80
        #expect(try Self.problems(words) == ["ink past the card’s edge"])
    }

    /// Without a panel, a page's words end with a comma, whether or not there's a stripe to write.
    @Test func aPageNeedsAPanel() throws {
        for stripe in [nil, MagneticStripe(track2: "8675309")] {
            let words = try Self.job("enduro", stripe: stripe), end = try #require(words.firstIndex(of: 0x1C)), sizes = try #require(words.range(of: Data("SZ".utf8)))
            #expect(try Self.problems(words[..<sizes.lowerBound] + [0x1C, 3]).contains("a page with no panels") && words[end - 1] != UInt8(ascii: ","))
        }
    }

    /// Stripes are checked for what they can hold, and nothing said about one repeats what's on it.
    @Test func stripesThatArentRight() throws {
        // DogTags sends no commas in a track, but the maker's driver does.
        let words = try Self.replacing("CHEN/BO 77", "CHEN/BO, 7", in: Self.job("enduro", stripe: MagneticStripe(track1: "CHEN/BO 77", track2: "8675309")))
        #expect(try #require(JobReading.read(words, as: .magicard)).job.tracks == [.one: "CHEN/BO, 7", .two: "8675309"])
        for (old, new, problem) in [("%CHEN", "CHEN", "track 1 has no start or end mark"), ("8675309?", "8675309", "track 2 has no end mark"), ("8675309?,", "8675309?8675309,", "track 2 goes on after its end mark"),
                                    ("8675309", "86A5309", "track 2 has a character it can’t hold"), ("8675309", String(repeating: "8675309", count: 6), "track 2 is too long"), ("8675309", "", "track 2 has nothing in it"),
                                    ("MAG2,", "MAG1,", "track 1 has no start or end mark"), ("MAG2,", "MAG7,", "a track that isn’t 1, 2 or 3"), ("MAG2,", "MAG2,BPI210,", "track 2 isn’t written the standard way (BPI)")] {
            let (job, _) = try #require(JobReading.read(Self.replacing(old, new, in: words), as: .magicard))
            #expect(job.problems.contains(problem))
            #expect(!(job.problems + job.commands).contains { $0.contains("CHEN") || $0.contains("8675") || $0.contains("5309") })
        }
        // One bit of the newer printers' stripe.
        var xml = try Self.job("magicard-600", stripe: MagneticStripe(track2: "8675309"))
        xml[try #require(xml.firstIndex(of: 0)) + 2] ^= 0x10
        #expect(try Self.problems(xml).filter { $0.hasPrefix("track 2") } == ["track 2 has a character with the wrong parity", "track 2 has the wrong check character"]
            || Self.problems(xml).contains("track 2 has a character with the wrong parity"))
    }

    @Test func waitsForTheRest() throws {
        for model in ["enduro", "magicard-600"] {
            let whole = try Self.job(model, stripe: MagneticStripe(track2: "1"), back: true)
            var random = SeededRandom(3)
            for count in [0, 1, 2, 63, 64, 65, 66, 67, 100, 400, whole.count / 2, whole.count - 5, whole.count - 1] + (0..<8).map({ _ in Int.random(in: 0..<whole.count, using: &random) }) {
                #expect(JobReading.read(whole.prefix(count), as: .magicard) == nil, "\(model), \(count) bytes")
            }
            // Another job after it is left alone, and garbage before one is said and passed over.
            let two = whole + whole
            let first = try #require(JobReading.read(two, as: .magicard)), second = try #require(JobReading.read(two.dropFirst(first.length), as: .magicard))
            #expect(first.length == whole.count && second.length == whole.count && first.job == second.job && first.job.problems == [])
            let late = Data("hello".utf8) + whole, garbage = try #require(JobReading.read(late, as: .magicard))
            #expect(garbage.length == 5 && garbage.job.problems == ["5 bytes that don’t start a job"] && garbage.job.sides.isEmpty)
        }
    }

    /// Nothing is waited for without end.
    @Test func givesUpOnWhatNeverEnds() throws {
        let start = Data(repeating: 5, count: 64) + Data("\u{1},".utf8)
        for endless in [Data(repeating: 5, count: 10_000), start + Data(repeating: 65, count: 10_000), Data(repeating: 60, count: 40_000), Data([1]) + Data(repeating: 65, count: 300), Data(repeating: 0, count: 10)] {
            let (job, length) = try #require(JobReading.read(endless, as: .magicard))
            #expect(!job.problems.isEmpty && length > 0 && length <= endless.count)
        }
        let many = try Self.replacing("<panel-options panel=\"k\">", String(repeating: "<panel-options panel=\"k\"></panel-options>", count: 99) + "<panel-options panel=\"k\">", in: Self.job("magicard-600"))
        #expect(try Self.problems(many) == ["more parts than a card has"])
    }

    /// Jobs with bytes changed, taken out, put in and cut off.
    @Test(arguments: ["enduro", "magicard-600"]) func takesAnything(model: String) throws {
        let whole = try Self.job(model, stripe: MagneticStripe(track1: "BO CHEN", track2: "12", track3: "3"), back: true)
        let end = try #require(whole.firstIndex(of: model == "enduro" ? 0x1C : 0))
        var random = SeededRandom(11)
        #if DEBUG
        let tries = 40
        #else
        let tries = 400
        #endif
        for _ in 0..<tries {
            var job = whole
            for _ in 0..<Int.random(in: 1...4, using: &random) {
                // Mostly in the words, where it matters.
                let place = Int.random(in: 0..<(Int.random(in: 0..<8, using: &random) == 0 ? job.count : min(end + 40, job.count)), using: &random)
                switch Int.random(in: 0..<6, using: &random) {
                case 0: job.remove(at: place)
                case 1: job.insert(UInt8.random(in: 0...255, using: &random), at: place)
                case 2: job.removeSubrange(place..<min(place + Int.random(in: 1...60, using: &random), job.count))
                case 3: job.insert(contentsOf: whole[Int.random(in: 0..<end, using: &random)...].prefix(40), at: place)
                case 4: job[place] = [0, 1, 3, 5, 0x1C, 44, 48, 60, 62, 63, 255].randomElement(using: &random)!
                default: job[place] = UInt8.random(in: 0...255, using: &random)
                }
            }
            // Whatever it makes of it, it gets to the end.
            var rest = job, steps = 0
            while let (_, length) = JobReading.read(rest, as: .magicard) {
                guard length > 0, length <= rest.count else {
                    Issue.record("took \(length) of \(rest.count) bytes")
                    break
                }
                rest = Data(rest.dropFirst(length))
                steps += 1
                if steps > 200 { break }
            }
            #expect(steps <= 200)
        }
        for _ in 0..<tries {
            let bytes = Data((0..<Int.random(in: 0...300, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) })
            for start in [Data(), whole.prefix(66), Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>".utf8), Data([1])] {
                if let (_, length) = JobReading.read(start + bytes, as: .magicard) { #expect(length > 0 && length <= start.count + bytes.count) }
            }
        }
    }

    // MARK: What printers say

    /// An answer with all 35 fields, written out from the maker's filter: model, name, head, three serial numbers, firmware, and so on.
    private static func answer(head: String = "0", position: String = "47", major: String = "0", minor: String = "0", film: String = "250", used: String = "63", kind: String = "LC1/x", firmware: String = "2.13") -> Data {
        Data(("\u{1}STA$$22:Enduro+:\(head):SERIAL1:SERIAL2:SERIAL3:\(firmware):3-50:0:1204:1204:4816:3:12:12:500:\(position):50:50:\(major):\(minor):TAG:\(film):\(used):\(kind):1:2:3:0:0:0:0:0:0:0,\u{3}").utf8)
    }

    @Test func whatAPrinterSays() {
        let driver = MagicardProbe.driver("enduro-plus")
        #expect(driver.questions == [Data([1, 44, 82, 69, 81, 44, 73, 78, 70, 44, 0x1C, 3])])
        let status = driver.status(from: [Self.answer()])
        #expect(status == DirectStatus(.ready, ribbon: "Color, black and clear coat (YMCKO)", cardsLeft: 187, firmware: "2.13", setup: ["head": "KGE2", "head-position": "47", "firmware": "2.13"]))
        let other = driver.status(from: [Self.answer(head: "2", film: "0", used: "0", kind: "LC9")])
        #expect(other.setup["head"] == "KEE4" && other.cardsLeft == nil && other.ribbon == nil && other.state == .ready)
        // A head's position of 0 is one it hasn't been given, which is the middle.
        #expect(driver.status(from: [Self.answer(position: "0")]).setup["head-position"] == "50")
        // It's in no source what an error's number means.
        #expect(driver.status(from: [Self.answer(major: "5", minor: "1")]).state == .unknown)
        #expect(!"\(status)".contains("SERIAL"))
    }

    @Test func whatAPrinterShouldntSay() {
        let driver = MagicardProbe.driver("rio-pro"), good = Self.answer()
        for bad in [Data(), Data([3]), Data([1, 3]), Data("\u{1}STA$$\u{3}".utf8), Data("\u{1}STA$$:::::::::::::::::::::::::\u{3}".utf8), good.dropLast(), good.prefix(40) + Data([3]), Data(repeating: 58, count: 70_000), Data(repeating: 255, count: 300) + Data([3])] {
            #expect(driver.status(from: [bad]) == DirectStatus())
        }
        #expect(driver.status(from: []) == DirectStatus() && driver.status(from: [nil]) == DirectStatus())
        // Numbers that are far too big, or aren't numbers, are left out.
        let odd = driver.status(from: [Self.answer(head: "9", position: "99999999999999999999", film: "-5", used: "x", firmware: "2,REJON\u{7}")])
        #expect(odd.setup["head"] ?? "KGE2" == "KGE2" && odd.cardsLeft == nil)
        #expect(driver.isWhole(good) && !driver.isWhole(good.dropLast()) && !driver.isWhole(Data()) && !driver.isWhole(Data([3])))
        // A piece of other data is read from its own start.
        #expect(driver.status(from: [(Data([7, 7]) + good).dropFirst(2)]).state == .ready)
        var random = SeededRandom(5)
        for _ in 0..<2000 {
            var answer = good
            for _ in 0..<Int.random(in: 1...6, using: &random) { answer[Int.random(in: 0..<answer.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            let status = driver.status(from: [answer])
            #expect(status.cardsLeft.map { $0 >= 0 } ?? true && (status.firmware?.count ?? 0) <= 24)
        }
    }

    /// The newer printers aren't asked, since what they answer isn't known.
    @Test func whoIsAsked() {
        let xml = MagicardProbe.driver("magicard-300"), words = MagicardProbe.driver("enduro")
        #expect(xml.questions.isEmpty && xml.ejecting == nil && xml.status(from: []) == DirectStatus() && xml.status(from: [Self.answer()]) == DirectStatus())
        #expect(words.ejecting == Data([5, 5, 5, 5, 5, 5, 5, 5, 5, 1, 69, 74, 84, 44, 0x1C, 3]))
        for station in ChipStation.allCases { #expect(xml.takingCard(to: station) == nil && words.takingCard(to: station) == nil) }
        // Both are read as jobs with no sides, for a stand-in printer to answer.
        #expect(JobReading.read(words.questions[0], as: .magicard)?.job.commands == ["REQ", "INF"] && JobReading.read(words.questions[0], as: .magicard)?.length == 12)
        #expect(words.ejecting.flatMap { JobReading.read($0, as: .magicard) }?.job.commands == ["EJT"])
    }

    // MARK: The catalog

    @Test func theCatalogsDrivers() throws {
        let maker = MagicardProbe.maker, used = Set(maker.models.compactMap(\.direct?.driver))
        #expect(Set(maker.direct.map(\.id)) == used && maker.direct.count == used.count)
        for model in maker.models {
            guard let use = model.direct else { continue }
            let profile = try #require(PrinterProfile.direct(model, of: maker)), driver = try #require(profile.directDriver as? MagicardDriver)
            #expect(use.dialect == nil || MagicardDriver.Dialect(rawValue: use.dialect!) != nil, "\(model.id)")
            #expect(use.evidence == .driver && use.stations.isEmpty && model.method == .dyeSublimation, "\(model.id)")
            #expect(use.driver.hasPrefix("slots") == (use.dialect == "360") && use.driver.hasPrefix("rio-pro") == (use.dialect == "rio-pro"), "\(model.id)")
            #expect((model.driver == "ultra-360") == (use.dialect == "360") || ["alphacard-pro-550", "ppc-id-3000", "ppc-id-4000"].contains(model.id), "\(model.id)")
            #expect(throws: Never.self) { try driver.raster(for: CGSize(width: 85.6, height: 53.98)) }
            for role in [SettingRole.ribbon, .backColors, .black, .frontCoat, .backCoat, .quality] { #expect(profile.setting(role)?.choices.isEmpty == false, "\(model.id)") }
        }
        // Names that were given to printers of both families, and the retransfer ones, aren't DogTags' to print to.
        for id in ["pronto", "pronto-neo", "alphacard-pilot", "alphacard-pro-100", "alphacard-pro-700", "idville-id-maker-value", "titan-t5", "screencheck-sc6500", "helix", "ultima", "prima"] {
            #expect(MagicardProbe.model(id).direct == nil, "\(id)")
        }
        for driver in maker.direct {
            #expect(driver.language == .magicard && driver.evidence == .driver)
            #expect(driver.notes.allSatisfy { $0.count <= 110 && $0.hasSuffix(".") && !$0.contains(". ") })
            #expect(Set(driver.settings.map(\.role)).count == driver.settings.count && Set(driver.settings.map(\.keyword)).count == driver.settings.count)
            for setting in driver.settings { #expect(Set(setting.choices.map(\.id)).count == setting.choices.count) }
        }
    }

    // MARK: Speed

    /// A card with photos on both sides is ready to send in well under the time a printer takes to feed one.
    @Test(arguments: ["enduro", "magicard-600"]) func aCardIsQuick(model: String) throws {
        let side = MagicardProbe.panels(model == "enduro" ? 1016 : 1013, 642, black: { x, y in x / 40 % 3 == 0 && y < 300 }) { x, y in (UInt8(truncatingIfNeeded: x), UInt8(truncatingIfNeeded: y), UInt8(truncatingIfNeeded: x + y)) }
        let driver = MagicardProbe.driver(model), card = DirectCard(front: side, back: side), choices = PrinterChoices([.backColors: "color"], turnsCards: true)
        var best = Double.infinity
        for _ in 0..<3 { best = min(best, try WorkTimer.seconds { _ = try driver.job(for: card, choices: choices) }) }
        print("MagicardSpeed: \(model) \((best * 10_000).rounded() / 10) ms")
        #if !DEBUG
        #expect(best < 0.3, "\(best) seconds")
        #endif
    }
}
