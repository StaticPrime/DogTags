import Foundation
import Testing
@testable import DogTagsKit

/// A magnetic stripe made of each person's values: what's wrong with it, and what to start one from.
@Suite struct StripeRecordTests {
    private let context = RecordSamples.context()

    private func design(_ stripe: MagneticStripe, _ values: [String] = ["Ana Silva", "000123", "2028-12-31"], front: [ZoneKind] = [],
                        back: [ZoneKind]? = [.magneticStripe]) -> BadgeDesign {
        let data = RecordSamples.data([DataField(name: "Full Name"), DataField(name: "ID Number"), DataField(name: "Expires", kind: .date)], [values])
        return BadgeDesign(front: CardSide(zones: front.map { Zone(kind: $0) }), back: back.map { CardSide(zones: $0.map { Zone(kind: $0) }) },
                           data: data, stripe: stripe)
    }

    private func problems(_ design: BadgeDesign, on sides: [SideKind]? = nil) -> [RecordProblem] {
        design.problems(for: design.data.records[0], on: sides, context: context)
    }

    // MARK: Problems

    @Test func aStripeThatCanBeWrittenHasNone() throws {
        let design = design(MagneticStripe(track1: "{Full Name}^{ID Number}", track2: "{ID Number}={Expires|yyyyMMdd}", track3: ""))
        #expect(problems(design).isEmpty)
        let stripe = try #require(design.merged(with: design.data.records[0], context: context).stripe)
        #expect(try StripeTrack.allCases.map { try $0.marked(stripe[$0]) } == ["%ANA SILVA^000123?", ";000123=20281231?", ""])
    }

    @Test func aTrackThatCantBeWrittenIsFound() {
        let found = problems(design(MagneticStripe(track1: "{Full Name}", track2: "{ID Number}"), ["José Costa", "E-0001"]))
        #expect(found.map(\.kind) == [.stripe(.characterNotAllowed("é", .one)), .stripe(.characterNotAllowed("E", .two))])
        #expect(found.map(\.message) == ["José Costa’s magnetic stripe can’t be written. Track 1 takes plain letters, digits and most punctuation, not “é”.",
                                         "José Costa’s magnetic stripe can’t be written. Track 2 takes only digits and : < = >, not “E”."])
        #expect(found.allSatisfy { $0.layer == nil && $0.side == .back })
        let long = problems(design(MagneticStripe(track2: "{ID Number}{ID Number}"), ["Ana Silva", String(repeating: "7", count: 20)]))
        #expect(long.map(\.kind) == [.stripe(.tooLong(.two, count: 40, most: 37))])
        // A date as it's kept has dashes, which track 2 hasn't.
        #expect(problems(design(MagneticStripe(track2: "{Expires}"))).map(\.kind) == [.stripe(.characterNotAllowed("-", .two))])
    }

    /// As on the card: names in braces that aren't fields', and fields that are empty.
    @Test func whatsInBracesIsChecked() {
        let stray = problems(design(MagneticStripe(track1: "{Full Nmae}")))
        #expect(stray.map(\.kind) == [.unknownField("Full Nmae"), .stripe(.characterNotAllowed("{", .one))])
        #expect(stray.first?.message == "Ana Silva’s badge has “{Full Nmae}” in it, but there’s no field with that name.")
        let empty = design(MagneticStripe(track2: "{ID Number}={Expires|yyyyMMdd}"), ["Ana Silva", "", "2028-12-31"])
        #expect(problems(empty).map(\.message) == ["Ana Silva’s ID Number is empty."] && problems(empty).allSatisfy { $0.layer == nil })
        #expect(problems(design(MagneticStripe())).isEmpty)
    }

    /// The stripe is written as the card goes through, whichever sides are printed.
    @Test func itsOnTheStripesSideAndMattersToBoth() {
        let stripe = MagneticStripe(track2: "{Full Name}")
        #expect(problems(design(stripe, front: [.magneticStripeTwoTrack], back: nil)).map(\.side) == [.front])
        #expect(problems(design(stripe, front: [.magneticStripe], back: [])).map(\.side) == [.front])
        #expect(problems(design(stripe, front: [.slotPunch], back: [.magneticStripeTwoTrack])).map(\.side) == [.back])
        // Cards have theirs on the back, printed or not.
        #expect(problems(design(stripe, back: nil)).map(\.side) == [.back] && design(stripe, back: nil).stripeSide == .back)
        for sides in [[SideKind.front], [.back], [.front, .back]] {
            let found = problems(design(stripe), on: sides)
            #expect(found.count == 1 && found.allSatisfy { $0.matters(on: sides) })
        }
        #expect(problems(design(stripe), on: []).isEmpty)
        let layer = RecordProblem(record: UUID(), side: .back, layer: UUID(), kind: .textOverflows, message: "")
        #expect(layer.matters(on: [.back]) && !layer.matters(on: [.front]) && !problems(design(stripe))[0].matters(on: []))
    }

    // MARK: Samples

    private func samples(_ fields: [DataField], _ rows: [[String]] = []) -> [StripeSample] {
        StripeSamples.samples(for: RecordSamples.data(fields, rows), context: context)
    }

    @Test func samplesAreMadeOfTheBadgesFields() {
        let name = DataField(name: "Full Name"), number = DataField(name: "Member No.")
        let offered = samples([DataField(name: "Title"), name, number], [["Ms", "Ana Silva", "000123"]])
        #expect(offered.map(\.title) == ["ID Number on Track 2", "Name and ID Number on Track 1", "Name and ID Number on Track 1, ID Number on Track 2"])
        #expect(offered.map(\.stripe) == [MagneticStripe(track2: "{Member No.}"), MagneticStripe(track1: "{Full Name}^{Member No.}"),
                                          MagneticStripe(track1: "{Full Name}^{Member No.}", track2: "{Member No.}")])
        #expect(samples([name]).map(\.stripe) == [MagneticStripe(track1: "{Full Name}")])
        #expect(samples([number]).map(\.stripe) == [MagneticStripe(track2: "{Member No.}")])
        #expect(samples([]).isEmpty && samples([DataField(name: "Color"), DataField(name: "Photo", kind: .picture)]).isEmpty)
        let parts = samples([DataField(name: "First Name"), DataField(name: "Last Name")])
        #expect(parts.map(\.stripe.track1) == ["{First Name} {Last Name}"])
    }

    /// A number with letters in it goes on the track that takes letters.
    @Test func samplesPutNumbersWhereTheyFit() {
        let name = DataField(name: "Name"), id = DataField(name: "ID")
        let offered = samples([name, id], [["Ana Silva", "E-0001"]])
        #expect(offered.map(\.title) == ["ID Number on Track 1", "Name and ID Number on Track 1"])
        #expect(offered.map(\.stripe) == [MagneticStripe(track1: "{ID}"), MagneticStripe(track1: "{Name}^{ID}")])
        // A serial number says what it'll be, and the field with digits is chosen of two.
        let serial = DataField(name: "Badge", kind: .serial, serial: SerialFormat(prefix: "B-")), plain = DataField(name: "Staff ID")
        #expect(samples([serial]).map(\.stripe) == [MagneticStripe(track1: "{Badge}")])
        #expect(samples([serial, plain], [["B-0001", "42"]]).map(\.stripe) == [MagneticStripe(track2: "{Staff ID}")])
    }

    /// Every template's samples can be written for the person it's pictured with.
    @Test func samplesWorkForTheTemplates() {
        var offered = 0
        for template in BadgeTemplates.all {
            var design = template.design
            for sample in StripeSamples.samples(for: design.data, context: context) {
                design.stripe = sample.stripe
                let found = design.problems(for: design.data.exampleRecord(context: context), context: context)
                #expect(!found.contains { if case .stripe = $0.kind { true } else { false } }, "\(template.name): \(found.map(\.message))")
                offered += 1
            }
        }
        #expect(offered > 10)
    }
}
