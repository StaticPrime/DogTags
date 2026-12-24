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
                                            "Ana Silva’s Title is empty.",
                                            "Ana Silva’s badge has “{Nobody}” in it, but there’s no field with that name.",
                                            "Ana Silva’s text doesn’t fit: “Ana Silva Ana Silva Ana Silva”."])
        #expect(problems.map(\.kind) == [.missingPicture, .missingPicture, .barcode(.empty), .emptyField(data.fields[2].id), .unknownField("Nobody"),
                                         .textOverflows])
        #expect(problems.map(\.layer) == [0, 1, 2, 3, 3, 4].map { layers[$0].id } && problems.map(\.side) == [.front, .back, .back, .back, .back, .back])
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

    /// A picture whose file is gone prints as nothing, like no picture at all.
    @Test func aPictureTheBadgeHasLostIsFound() {
        var assets = AssetStore()
        let photo = DataField(name: "Photo", kind: .picture), kept = assets.add(Data("photo".utf8), fileExtension: "jpg")
        var data = RecordSamples.data([DataField(name: "Name"), photo], [["Ana Silva"]])
        data.records[0].pictures[photo.id] = RecordSamples.picture()
        let layer = RecordSamples.layer(.placeholder(PlaceholderContent(field: photo.id)))
        func problems(_ assets: AssetStore?) -> [RecordProblem] {
            BadgeDesign(front: CardSide(layers: [layer]), data: data).problems(for: data.records[0], context: context, assets: assets)
        }
        #expect(problems(nil).isEmpty && problems(assets).map(\.message) == ["Ana Silva’s photo is missing from the badge’s file."])
        #expect(problems(assets).map(\.kind) == [.missingPicture])
        data.records[0].pictures[photo.id]?.asset = kept
        #expect(problems(assets).isEmpty)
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

    /// "E-{ID}" is "E-" for everyone without an ID, but a name without its middle part is still a name.
    @Test func computedFieldsWithOnlyTheirOwnTextAreEmpty() {
        func found(_ formula: String, _ values: [String]) -> [String] {
            let code = DataField(name: "Code", kind: .computed, formula: .combined(formula))
            let outer = DataField(name: "Outer", kind: .computed, formula: .combined("<{Code}>"))
            let data = RecordSamples.data([DataField(name: "Name"), DataField(name: "ID"), DataField(name: "Middle"), code, outer], [values])
            return messages([RecordSamples.text("{Code}"), RecordSamples.code("{Code}"), RecordSamples.text("{Outer}")], data)
        }
        #expect(found("E-{ID}", ["Ana Silva"]) == ["Ana Silva’s Code is empty.", "Ana Silva’s Code is empty.", "Ana Silva’s Outer is empty."])
        #expect(found("E-{ID}", ["Ana Silva", "7"]).isEmpty && found("{Name} {Middle}", ["Ana Silva"]).isEmpty && found("Visitor", ["Ana Silva"]).isEmpty)
    }

    /// Such a code scans, but not as anybody's.
    @Test func aBarcodeWithAnEmptyFieldAmongItsTextIsFound() throws {
        let data = RecordSamples.data(["Name", "ID", "Site"], [["Ana Silva", "", "4"]])
        #expect(messages([RecordSamples.code("EMP-{ID}")], data) == ["Ana Silva’s ID is empty."])
        #expect(messages([RecordSamples.code("{Site}/{ID|0000}/{ID}", .qr)], data) == ["Ana Silva’s ID is empty."])
        #expect(messages([RecordSamples.code("{Site}")], data).isEmpty)
        // Once for one that can't be made at all.
        #expect(messages([RecordSamples.code("{ID}")], data) == ["Ana Silva’s Code 128 has no value."])
        #expect(messages([RecordSamples.code("12{ID}", .ean13)], data).count == 1)
    }

    /// A name in braces that no field has prints as it's typed, on every card.
    @Test func namesThatArentFieldsAreFound() {
        let label = DataField(name: "Label", kind: .computed, formula: .combined("{Name}, {Titel}"))
        let data = RecordSamples.data([DataField(name: "Name"), DataField(name: "ID"), label], [["Ana Silva", "7"]])
        func stray(_ name: String) -> String { "Ana Silva’s badge has “{\(name)}” in it, but there’s no field with that name." }
        #expect(messages([RecordSamples.text("{Nmae} {nmae|upper} {ID}")], data) == [stray("Nmae")])
        #expect(messages([RecordSamples.code("{Badge ID}", .qr)], data) == [stray("Badge ID")])
        #expect(messages([RecordSamples.code("{Badge ID}", .ean13)], data).count == 2)
        #expect(messages([RecordSamples.text("{Label}")], data) == [stray("Titel")])
        // Data for a machine has braces of its own.
        #expect(messages([RecordSamples.code("{\"id\":\"{ID}\",\"site\":{\"n\":4}}", .qr), RecordSamples.text("{} {ID} }{")], data).isEmpty)
    }
}
