import Foundation
import Testing
@testable import DogTagsKit

/// What would print wrong for a record.
@Suite struct RecordProblemTests {
    private let context = RecordSamples.context()

    private func messages(_ layers: [Layer], _ data: BadgeData) -> [String] {
        BadgeDesign(front: CardSide(layers: layers), data: data).problems(for: data.records[0], context: context).map(\.message)
    }

    @Test func aCompleteRecordHasNone() {
        let photo = DataField(name: "Photo", kind: .picture)
        var data = RecordSamples.data([DataField(name: "Name"), DataField(name: "ID"), photo], [["Ana Silva", "7"]])
        data.records[0].pictures[photo.id] = RecordSamples.picture()
        let place = RecordSamples.layer(.placeholder(PlaceholderContent(field: photo.id)))
        #expect(messages([RecordSamples.text("{Name}"), RecordSamples.code("{ID}"), place], data).isEmpty)
    }

    @Test func eachKindIsFound() throws {
        let photo = DataField(name: "Photo", kind: .picture), sign = DataField(name: "Sign", kind: .picture)
        let data = RecordSamples.data([DataField(name: "Name"), DataField(name: "ID"), DataField(name: "Title"), photo, sign], [["Ana Silva"]])
        let layers = [RecordSamples.layer(.placeholder(PlaceholderContent(field: photo.id))),
                      RecordSamples.layer(.placeholder(PlaceholderContent(kind: .signature, field: sign.id))),
                      RecordSamples.code("{ID}", .qr), RecordSamples.text("{Name} {Title} {title|upper} {Nobody} {Photo}"),
                      RecordSamples.layer(.text(TextContent(string: "{Name} {Name} {Name}")), width: 3, height: 2)]
        let design = BadgeDesign(front: CardSide(layers: [layers[0]]), back: CardSide(layers: Array(layers.dropFirst())), data: data)
        let problems = design.problems(for: data.records[0], context: context)
        #expect(problems.map(\.message) == ["Ana Silva has no photo.", "Ana Silva has no signature.", "Ana Silva’s QR Code has no value.",
                                            "Ana Silva’s Title is empty.", "Ana Silva’s text doesn’t fit: “Ana Silva Ana Silva Ana Silva”."])
        #expect(problems.map(\.kind) == [.missingPicture, .missingPicture, .barcode(.empty), .emptyField(data.fields[2].id), .textOverflows])
        #expect(problems.map(\.layer) == layers.map(\.id) && problems.map(\.side) == [.front, .back, .back, .back, .back])
        #expect(problems.allSatisfy { $0.record == data.records[0].id })
        #expect(design.problems(for: data.records[0], on: [.front], context: context).count == 1)
        #expect(design.problems(for: data.records[0], on: [], context: context).isEmpty)
    }

    @Test func layersThatDontPrintArePassedOver() {
        let name = DataField(name: "Name"), data = RecordSamples.data([name], [[""]])
        let never = VisibilityRule(conditions: [RuleCondition(field: name.id, test: .isNotEmpty)])
        var hidden = RecordSamples.text("{Name}"), note = RecordSamples.code("")
        hidden.isHidden = true
        note.channel = .previewOnly
        let group = RecordSamples.layer(.group(GroupContent(layers: [RecordSamples.text("{Name}")])), rule: never)
        #expect(messages([hidden, note, group, RecordSamples.text("{Name}", rule: never)], data).isEmpty)
        #expect(messages([RecordSamples.layer(.group(GroupContent(layers: [RecordSamples.text("{Name}")])))], data) == ["Record 1’s Name is empty."])
    }

    @Test func aPlaceholderWithNoFieldSaysSo() {
        let data = RecordSamples.data(["Name"], [["Ana Silva"]])
        let expected = ["Ana Silva’s photo can’t show: no field is chosen for it."]
        #expect(messages([RecordSamples.layer(.placeholder(PlaceholderContent()))], data) == expected)
        #expect(messages([RecordSamples.layer(.placeholder(PlaceholderContent(field: data.fields[0].id)))], data) == expected)
    }

    @Test func textThatShrinksToFitIsFine() {
        let data = RecordSamples.data(["Name"], [["Alexandrina Montgomery-Wellington"]])
        func problems(_ fit: TextFit, minimum: Double) -> Int {
            let text = TextContent(string: "{Name}", font: FontSpec.default.withSize(40), fit: fit, minimumFontSize: minimum)
            return messages([RecordSamples.layer(.text(text))], data).count
        }
        #expect(problems(.shrinkToFit, minimum: 4) == 0 && problems(.shrinkToFit, minimum: 30) == 1 && problems(.none, minimum: 4) == 1)
        let damaged = RecordSamples.layer(.text(TextContent(string: "{Name}")), width: .nan, height: .infinity)
        #expect(messages([damaged], data).count == 1)
    }

    /// Text is said not to fit exactly when the renderer can't make it.
    @Test func textFitsAsItsDrawn() {
        var random = SeededRandom(3)
        var fitting = 0
        for _ in 0..<300 {
            let words = (0..<Int.random(in: 1...4, using: &random)).map { _ in RecordSamples.lastNames.randomElement(using: &random)! }
            let text = TextContent(string: words.joined(separator: " "), font: FontSpec.default.withSize(Double.random(in: 4...40, using: &random)),
                                   fit: Bool.random(using: &random) ? .shrinkToFit : .none, minimumFontSize: Double.random(in: 1...30, using: &random))
            let placement = Placement(x: 0, y: 0, width: Double.random(in: 0...60, using: &random), height: Double.random(in: 0...20, using: &random))
            let size = CGSize(width: placement.width, height: placement.height)
            let isDrawnWhole = RenderText.layout(text, size: size).fits(height: placement.height * Units.pointsPerMillimeter)
            #expect(ProblemFinder.fits(text, in: placement) == isDrawnWhole, "\(text) in \(size)")
            if isDrawnWhole { fitting += 1 }
        }
        #expect((50...250).contains(fitting))
    }

    @Test func computedFieldsWithNothingAreEmpty() {
        let label = DataField(name: "Label", kind: .computed, formula: .combined("{Name} "))
        let data = RecordSamples.data([DataField(name: "Name"), label], [[""]])
        #expect(messages([RecordSamples.text("{Label}")], data) == ["Record 1’s Label is empty."])
    }
}
