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

    /// Microtext and patterns of words name fields too, and microtext has only so much room.
    @Test func microtextAndPatternsAreLookedAt() {
        let data = RecordSamples.data([DataField(name: "Name"), DataField(name: "Title")], [["Ana Silva"], ["Alexandra Montgomery-Whitfield of the Northern Harbors"]])
        let microtext = RecordSamples.layer(.microtext(MicrotextContent(string: "{Name}", path: .wave)), width: 18, height: 4)
        let words = RecordSamples.layer(.pattern(PatternContent(kind: .words, string: "{Title} {Nobody}")))
        let rays = RecordSamples.layer(.pattern(PatternContent(kind: .rays, string: "{Nobody}")))
        #expect(messages([microtext, words, rays], data) == ["Ana Silva’s Title is empty.", "Ana Silva’s badge has “{Nobody}” in it, but there’s no field with that name."])
        let design = BadgeDesign(front: CardSide(layers: [microtext]), data: data)
        let problems = design.problems(for: data.records[1], context: context)
        #expect(problems.map(\.kind) == [.microtextCut])
        #expect(problems.first?.message.hasSuffix("microtext is too long for its line: “Alexandra Montgomery-Whitfield of the N…”.") == true, "\(problems.map(\.message))")
    }

    /// The quick answer is the layout's own.
    @Test func microtextIsCutWhenItsLayoutIs() {
        let strings = ["Ana Silva", "A", String(repeating: "W", count: 60), "ﷺ ﷽ ﷽", "王小明 李小龍", String(repeating: "Valid only with a photo. ", count: 6)]
        var cut = 0
        for string in strings {
            for path in MicrotextPath.allCases {
                for size in [CGSize(width: 85, height: 54), CGSize(width: 20, height: 3), CGSize(width: 3, height: 40), CGSize(width: 12, height: 12), CGSize(width: 0.5, height: 0.5)] {
                    let microtext = MicrotextContent(string: string, path: path)
                    let isCut = CardRenderer.microtextFit(of: microtext, width: size.width, height: size.height).isCut
                    #expect(RenderMicrotext.isCut(microtext, size: size) == isCut, "\(string.prefix(12)) \(path) \(size)")
                    if isCut { cut += 1 }
                }
            }
        }
        #expect(cut > 20 && cut < 100)
        #expect(!RenderMicrotext.isCut(MicrotextContent(string: "A", font: FontSpec.bold.withSize(.nan)), size: CGSize(width: 5, height: 5)))
    }

    /// Short text is cut too where the frame is so low that two sides of a path don't fit in it, whatever its letters need: the quick answer once
    /// said it all fit.
    @Test func microtextIsCutInAFrameThatsTooLow() {
        let faces = [FontSpec.bold.withSize(3), FontSpec(name: "Zapfino", family: "Zapfino", size: 3), FontSpec(name: "Georgia", family: "Georgia", size: 6)]
        var cut = 0
        for font in faces {
            for path in MicrotextPath.allCases {
                for string in ["Ana Silva", "Jygg", "\u{FDFD}"] {
                    for height in stride(from: 0.5, to: 8, by: 0.3) {
                        for width in [4.0, 40] {
                            var microtext = MicrotextContent(string: string, path: path, font: font)
                            microtext.waves = 9
                            let isCut = MicrotextLayout(microtext, size: CGSize(width: width, height: height)).fit.isCut
                            #expect(RenderMicrotext.isCut(microtext, size: CGSize(width: width, height: height)) == isCut, "\(font.name) \(string) \(path) \(width) × \(height)")
                            if isCut { cut += 1 }
                        }
                    }
                }
            }
        }
        #expect(cut > 300)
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

    // MARK: Barcodes that print but don't scan

    private let ana = RecordSamples.data(["Name", "ID"], [["Ana Silva", "000123"]])

    private func code(width: Double = 40, _ change: (inout BarcodeContent) -> Void = { _ in }) -> Layer {
        var barcode = BarcodeContent(symbology: .code128, value: "{ID}")
        change(&barcode)
        return RecordSamples.layer(.barcode(barcode), width: width)
    }

    @Test func barcodesTooFineForThePrinterAreFound() {
        func problems(width: Double, dotsPerInch: Double?, scale: Double = 1) -> [RecordProblem] {
            BadgeDesign(front: CardSide(layers: [code(width: width)]), data: ana)
                .problems(for: ana.records[0], context: context, dotsPerInch: dotsPerInch, scale: scale)
        }
        // The widths are those of `BarcodeFinenessTests`.
        let found = problems(width: 14, dotsPerInch: 300)
        #expect(found.map(\.kind) == [.barcodeTooFine])
        #expect(found.map(\.message) == ["Ana Silva’s Code 128 would print too fine to scan. Make it larger, or its value shorter."])
        #expect(problems(width: 20, dotsPerInch: 300).isEmpty)
        #expect(problems(width: 20, dotsPerInch: 300, scale: 0.6).map(\.kind) == [.barcodeTooFine])
        // With no printer, or none that says its resolution, there's nothing to go by.
        for unknown in [nil, 0, -300, .nan, .infinity] as [Double?] { #expect(problems(width: 14, dotsPerInch: unknown).isEmpty) }
        for scale in [0, -1, .nan, .infinity] { #expect(problems(width: 20, dotsPerInch: 300, scale: scale).isEmpty) }
    }

    /// The person's own value decides: a longer one makes finer bars.
    @Test func onlyThePeopleWhoseCodeIsTooFineAreNamed() {
        var data = ana
        data.records.append(BadgeRecord(values: [data.fields[0].id: "Bo Chen", data.fields[1].id: "EMPLOYEE-000123-LONG"]))
        let design = BadgeDesign(front: CardSide(layers: [code(width: 22)]), data: data)
        let found = data.records.map { design.problems(for: $0, context: context, dotsPerInch: 300).map(\.kind) }
        #expect(found == [[], [.barcodeTooFine]])
    }

    private func lightProblems(_ layers: [Layer], background: Fill = .none) -> [RecordProblem] {
        BadgeDesign(front: CardSide(background: background, layers: layers), data: ana).problems(for: ana.records[0], context: context)
    }

    @Test(arguments: [
        (RGBAColor.white, RGBAColor.black, true), (.black, .white, false), (.black, .black, true), (RGBAColor(white: 0.8), RGBAColor(white: 0.8), true),
        (RGBAColor(white: 0.95), .white, true), (RGBAColor(white: 0.4), .white, false),
        (RGBAColor(red: 0, green: 0, blue: 0.6), .white, false), (RGBAColor(red: 1, green: 1, blue: 0), .white, true),
        (.black, RGBAColor(red: 0, green: 0, blue: 0.5), true), (RGBAColor(white: 0, alpha: 0.05), .white, true)
    ] as [(RGBAColor, RGBAColor, Bool)])
    func barcodesHaveToBeDarkerThanTheirBackground(_ color: RGBAColor, on background: RGBAColor, isFound: Bool) {
        let found = lightProblems([code { $0.color = color; $0.background = background }])
        #expect(found.map(\.kind) == (isFound ? [.barcodeTooLight] : []))
        if isFound {
            #expect(found.map(\.message) == ["Ana Silva’s Code 128 may not scan: it has to be clearly darker than what’s behind it."])
        }
    }

    @Test func whatShowsThroughCounts() {
        let clear = code { $0.background = nil }, white = code { $0.color = .white; $0.background = nil }
        #expect(lightProblems([clear]).isEmpty)
        #expect(lightProblems([clear], background: .solid(.black)).map(\.kind) == [.barcodeTooLight])
        #expect(lightProblems([white]).map(\.kind) == [.barcodeTooLight])
        #expect(lightProblems([white], background: .solid(.black)).map(\.kind) == [.barcodeTooLight])
        var faded = code()
        faded.opacity = 0.05
        #expect(lightProblems([faded]).map(\.kind) == [.barcodeTooLight])
        faded.opacity = 0.8
        #expect(lightProblems([faded]).isEmpty)
    }

    /// No warning about what can't be told, and none about what's never scanned.
    @Test func nothingIsSaidOfWhatIsntKnown() {
        let clear = code { $0.background = nil }
        let panel = RecordSamples.layer(.shape(ShapeContent(kind: .rectangle, fill: .solid(.white))))
        #expect(lightProblems([panel, clear], background: .solid(.black)).isEmpty)
        #expect(lightProblems([RecordSamples.layer(.group(GroupContent(layers: [panel]))), clear], background: .solid(.black)).isEmpty)
        #expect(lightProblems([clear], background: .linearGradient(Gradient(from: .black, to: .white))).isEmpty)
        // Drawn over the code, not under it, or somewhere else.
        #expect(lightProblems([clear, panel], background: .solid(.black)).map(\.kind) == [.barcodeTooLight])
        var aside = panel
        aside.placement.y = 40
        #expect(lightProblems([aside, clear], background: .solid(.black)).map(\.kind) == [.barcodeTooLight])
        for channel in [PrintChannel.resinBlack, .uv, .overlayMask, .metallic, .previewOnly] {
            var layer = code { $0.color = .white; $0.background = .black }
            layer.channel = channel
            #expect(lightProblems([layer]).isEmpty, "\(channel)")
        }
        // Each side has its own background, and one's layers aren't under the other's.
        let design = BadgeDesign(front: CardSide(layers: [panel]), back: CardSide(background: .solid(.black), layers: [clear]), data: ana)
        #expect(design.problems(for: ana.records[0], context: context).map(\.side) == [.back])
    }

    @Test func theTemplatesHaveNoBarcodeProblems() {
        for template in BadgeTemplates.all {
            let design = template.design
            let record = design.data.records.first ?? BadgeRecord()
            let kinds = design.problems(for: record, context: context, dotsPerInch: 300).map(\.kind)
            #expect(!kinds.contains(.barcodeTooFine) && !kinds.contains(.barcodeTooLight), "\(template.name)")
        }
    }
}
