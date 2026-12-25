import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// Badges merged with a record, and fields renamed and removed throughout a design.
@Suite struct RecordMergeTests {
    /// A damaged badge's fields can double each other thousands of times over, and its text name one long value as often.
    @Test func endlessMergesAreGivenUpOn() {
        let fields = (0..<5_000).map { place in
            DataField(name: "F\(place)", kind: .computed, formula: .combined(place == 0 ? String(repeating: "x", count: 1_000) : "{F\(place - 1)}{F\(place - 1)}"))
        }
        let reader = RecordReader(FieldIndex(fields), record: BadgeRecord(), context: RecordSamples.context())
        let values = fields.indices.reversed().map { reader.value($0).utf8.count }
        #expect(values.reduce(0, +) <= RecordReader.longestComputed + RecordReader.longestMerge && values.contains(RecordReader.longestMerge))

        let data = RecordSamples.data(["Name"], [[String(repeating: "ana ", count: 25_000)]])
        let text = RecordSamples.text(String(repeating: "{Name|initials}{Name|title}", count: 2_000))
        let seconds = WorkTimer.seconds { _ = BadgeDesign(front: CardSide(layers: [text]), data: data).merged(with: data.records[0], context: RecordSamples.context()) }
        #expect(seconds < 5, "merged in \(seconds) seconds")
    }

    private let context = RecordSamples.context()

    @Test func layersShowTheRecord() throws {
        let photo = DataField(name: "Photo", kind: .picture), name = DataField(name: "Name"), id = DataField(name: "ID")
        var data = RecordSamples.data([name, id, photo], [["Ana Silva", "E-7", ""]])
        data.records[0].pictures[photo.id] = RecordSamples.picture()
        let placeholder = RecordSamples.layer(.placeholder(PlaceholderContent(field: photo.id, scaling: .fit, mask: .roundedRectangle, maskCornerRadius: 1.5)))
        let empty = RecordSamples.layer(.placeholder(PlaceholderContent(kind: .signature)))
        var group = RecordSamples.layer(.group(GroupContent(layers: [RecordSamples.text("{Name}"), placeholder])), name: "Group")
        group.refreshGroupBounds()
        let design = BadgeDesign(front: CardSide(layers: [group, RecordSamples.code("ID:{ID}"), empty]),
                                 back: CardSide(layers: [RecordSamples.text("Back of {ID}")]), data: data)
        let merged = design.merged(with: data.records[0], context: context)

        #expect(merged.front.layers[0].children[0].text?.string == "Ana Silva")
        let image = try #require(merged.front.layers[0].children[1].image)
        #expect(image == ImageContent(asset: AssetID(rawValue: "ana.jpg"), pixelWidth: 600, pixelHeight: 800, scaling: .fit,
                                      crop: Rect(x: 0.1, y: 0.2, width: 0.5, height: 0.6), mask: .roundedRectangle, maskCornerRadius: 1.5,
                                      originalName: "ana-original.jpg"))
        #expect(merged.front.layers[1].barcode?.value == "ID:E-7" && merged.front.layers[2] == empty)
        #expect(merged.back?.layers[0].text?.string == "Back of E-7")
        #expect(merged.data == BadgeData(fields: data.fields))
        // Everything but the contents stays.
        #expect(merged.front.allLayers.map(\.id) == design.front.allLayers.map(\.id))
        #expect(merged.front.allLayers.map(\.placement) == design.front.allLayers.map(\.placement))
        #expect(merged.stock == design.stock && merged.guides == design.guides && merged.margins == design.margins)
        #expect(design.back == nil || BadgeDesign(data: data).merged(with: data.records[0]).back == nil)
    }

    @Test func aPersonWithNoPictureKeepsThePlaceholder() {
        let photo = DataField(name: "Photo", kind: .picture), notes = DataField(name: "Notes")
        var data = RecordSamples.data([photo, notes], [["", ""]])
        // A picture left by a field that has since become text isn't shown.
        data.records[0].pictures[notes.id] = RecordSamples.picture()
        for field in [photo.id, notes.id, UUID(), nil] {
            let layer = RecordSamples.layer(.placeholder(PlaceholderContent(field: field)))
            #expect(BadgeDesign(front: CardSide(layers: [layer]), data: data).merged(with: data.records[0]).front.layers == [layer])
        }
    }

    @Test func rulesHideLayers() {
        let department = DataField(name: "Department"), data = RecordSamples.data([department], [["Security"], ["Sales"]])
        let rule = VisibilityRule(conditions: [RuleCondition(field: department.id, test: .equals, value: "security")])
        let inner = RecordSamples.text("Inner", rule: rule)
        var hidden = RecordSamples.text("Hidden", rule: rule)
        hidden.isHidden = true
        var group = RecordSamples.layer(.group(GroupContent(layers: [inner, RecordSamples.text("Always")])), rule: rule)
        group.refreshGroupBounds()
        let design = BadgeDesign(front: CardSide(layers: [group, hidden, inner]), data: data)
        let shown = design.merged(with: data.records[0]).front, not = design.merged(with: data.records[1]).front
        #expect(shown.layers.map(\.isHidden) == [false, true, false] && shown.layers[0].children.map(\.isHidden) == [false, false])
        #expect(not.layers.map(\.isHidden) == [true, true, true] && not.layers[0].children.map(\.isHidden) == [true, false])
    }

    /// The same badge makes the same barcode on every Mac, whatever its language, region and calendar.
    @Test(arguments: ["en_US", "de_DE", "ar_EG", "th_TH", "tr_TR", "fa_IR", "ja_JP@calendar=japanese"]) func barcodesDontDependOnTheLocale(_ locale: String) {
        let expires = DataField(name: "Expires", kind: .date), price = DataField(name: "Price", kind: .number), id = DataField(name: "ID")
        let both = DataField(name: "Both", kind: .computed, formula: .combined("{ID|upper}/{Expires}"))
        let data = RecordSamples.data([expires, price, id, both], [["2026-12-24", "1250.5", "i7"]])
        let layer = RecordSamples.code("{Expires}|{Expires|yyyyMMdd}|{Expires|MMM}|{Price|#,##0.00}|{Price}|{ID|upper}|{ID|0000}|{Both}")
        let merged = BadgeDesign(front: CardSide(layers: [layer]), data: data).merged(with: data.records[0], context: RecordSamples.context(locale))
        #expect(merged.front.layers[0].barcode?.value == "2026-12-24|20261224|Dec|1,250.50|1250.5|I7|i7|I7/2026-12-24")
        // And the same magnetic stripe.
        let stripe = MagneticStripe(track1: "{Both}^{Expires|MMM yyyy}", track2: "{Expires|yyMM}={ID|0000}", track3: "{Price}", coercivity: .low)
        let written = BadgeDesign(data: data, stripe: stripe).merged(with: data.records[0], context: RecordSamples.context(locale)).stripe
        #expect(written == MagneticStripe(track1: "I7/2026-12-24^Dec 2026", track2: "2612=i7", track3: "1250.5", coercivity: .low))
        // A little over one, not over a thousand.
        let small = RecordSamples.data([DataField(name: "Price", kind: .number)], [["1.234"]])
        let codes = BadgeDesign(front: CardSide(layers: [RecordSamples.code("{Price|0000}"), RecordSamples.code("{Price|0.0}")]), data: small)
        #expect(codes.merged(with: small.records[0], context: RecordSamples.context(locale)).front.layers.map { $0.barcode?.value } == ["1.234", "1.2"])
    }

    @Test func aMergedBadgeDrawsWithoutTokens() throws {
        let data = RecordSamples.data(["Name"], [["Ana Silva"]])
        let design = BadgeDesign(front: CardSide(layers: [RecordSamples.text("{Name}")]), data: data)
        var typed = design
        typed.front.layers[0].text?.string = "Ana Silva"
        let merged = try #require(CardRenderer.pngData(of: .front, in: design.merged(with: data.records[0]), assets: AssetStore(), dpi: 100))
        #expect(merged == CardRenderer.pngData(of: .front, in: typed, assets: AssetStore(), dpi: 100))
        #expect(merged != CardRenderer.pngData(of: .front, in: design, assets: AssetStore(), dpi: 100))
    }

    // MARK: Fields in use

    @Test func usedFieldsAreFoundEverywhere() {
        let names = ["Unused", "Text", "Code", "Photo", "Rule", "Base", "Computed", "Deep", "Back", "Hidden", "Grouped", "Track"]
        var fields = names.map { DataField(name: $0, kind: $0 == "Photo" ? .picture : .text) }
        fields[5].kind = .date
        fields[6] = DataField(name: "Computed", kind: .computed, formula: .combined("{Deep}"))
        fields[7] = DataField(name: "Deep", kind: .computed, formula: .dateAfter(field: fields[5].id, years: 1, months: 0, days: 0))
        var hidden = RecordSamples.text("{Hidden}")
        hidden.isHidden = true
        let rule = VisibilityRule(conditions: [RuleCondition(field: fields[4].id), RuleCondition(field: UUID())])
        let front = [RecordSamples.text("{text|upper}{Nobody}", rule: rule), RecordSamples.code("{Code}"), hidden, RecordSamples.text("{Computed}"),
                     RecordSamples.layer(.group(GroupContent(layers: [RecordSamples.text("{Grouped}"),
                                                                       RecordSamples.layer(.placeholder(PlaceholderContent(field: fields[3].id)))])))]
        let design = BadgeDesign(front: CardSide(layers: front), back: CardSide(layers: [RecordSamples.text("{Back}")]), data: BadgeData(fields: fields),
                                 stripe: MagneticStripe(track3: "{track}={Nobody}"))
        #expect(design.usedFields.map(\.name) == Array(names.dropFirst()))
        #expect(BadgeDesign(data: BadgeData(fields: fields)).usedFields.isEmpty)
    }

    // MARK: Renaming and removing

    /// A design that uses a field called ID in every way there is.
    private func everyUse() -> (design: BadgeDesign, id: FieldID, other: FieldID) {
        let id = DataField(name: "ID"), other = DataField(name: "Name")
        let label = DataField(name: "Label", kind: .computed, formula: .combined("{ID}: {Name}"))
        let after = DataField(name: "After", kind: .computed, formula: .dateAfter(field: id.id, years: 1, months: 0, days: 0))
        var data = RecordSamples.data([id, other, label, after], [["7", "Ana"]])
        data.records[0].pictures[id.id] = RecordSamples.picture()
        data.source = LinkedSource(fileName: "Staff.csv", options: ImportOptions(columns: [ColumnMapping(column: 0, header: "ID", field: id.id),
                                                                                           ColumnMapping(column: 1, header: "Name", field: other.id)]))
        let rule = VisibilityRule(conditions: [RuleCondition(field: id.id), RuleCondition(field: other.id)])
        let only = VisibilityRule(match: .any, conditions: [RuleCondition(field: id.id)])
        let inside = [RecordSamples.text("{id|0000} {Name}", rule: only), RecordSamples.code("{ID}")]
        let group = RecordSamples.layer(.group(GroupContent(layers: inside)), rule: rule)
        let back = [RecordSamples.text("ID {ID}"), RecordSamples.layer(.placeholder(PlaceholderContent(field: id.id)))]
        let stripe = MagneticStripe(track1: "{Name}^{Label}", track2: "{id|0000}")
        return (BadgeDesign(front: CardSide(layers: [group]), back: CardSide(layers: back), data: data, stripe: stripe), id.id, other.id)
    }

    @Test func renamingAFieldRenamesItsTokens() {
        let (design, id, _) = everyUse()
        let renamed = design.renamingField(id, to: " Badge No. ")
        #expect(renamed.data.fields.map(\.name) == ["Badge No.", "Name", "Label", "After"])
        #expect(renamed.data.fields[2].formula == .combined("{Badge No.}: {Name}") && renamed.data.fields[3] == design.data.fields[3])
        #expect(renamed.front.layers[0].children[0].text?.string == "{Badge No.|0000} {Name}")
        #expect(renamed.front.layers[0].children[1].barcode?.value == "{Badge No.}")
        #expect(renamed.back?.layers[0].text?.string == "ID {Badge No.}")
        #expect(renamed.stripe == MagneticStripe(track1: "{Name}^{Label}", track2: "{Badge No.|0000}"))
        #expect(renamed.data.records == design.data.records && renamed.data.source == design.data.source)
        // It looks the same, whatever the field is called.
        let record = design.data.records[0], before = design.merged(with: record, context: context), after = renamed.merged(with: record, context: context)
        #expect(after.stripe == before.stripe && after.stripe == MagneticStripe(track1: "Ana^7: Ana", track2: "0007"))
        #expect(after.front == before.front && after.back == before.back && after.front.layers[0].children[0].text?.string == "0007 Ana")
        // Another case of its own name is still its own.
        #expect(design.renamingField(id, to: "id").data.fields[0].name == "id")
    }

    /// A pattern that's made another kind for a while still has its words, and they still name the field.
    @Test func renamingAFieldReachesWordsThatArentShown() {
        var (design, id, _) = everyUse()
        design.front.layers = PatternKind.allCases.map { RecordSamples.layer(.pattern(PatternContent(kind: $0, string: "{Name} {ID}"))) }
        let renamed = design.renamingField(id, to: "Number")
        #expect(renamed.front.layers.allSatisfy { $0.pattern?.string == "{Name} {Number}" })
    }

    @Test func namesThatCantBeUsedChangeNothing() {
        let (design, id, _) = everyUse()
        for name in ["name", " LABEL ", "", " ", "a|b", "{ID}", "a\nb"] { #expect(design.renamingField(id, to: name) == design, "\(name)") }
        #expect(design.renamingField(UUID(), to: "New") == design)
    }

    @Test func removingAFieldLetsGoOfIt() {
        let (design, id, other) = everyUse()
        let removed = design.removingField(id)
        #expect(removed.data.fields.map(\.name) == ["Name", "Label", "After"])
        #expect(removed.data.records[0].values == [other: "Ana"] && removed.data.records[0].pictures.isEmpty)
        #expect(removed.front.layers[0].rule?.conditions.map(\.field) == [other] && removed.front.layers[0].children[0].rule == nil)
        #expect(removed.back?.layers[1].placeholder?.field == nil)
        #expect(removed.data.source?.options.columns.map(\.field) == [other])
        // Tokens stay as they were typed, and a date counted from it isn't counted from today instead.
        let merged = removed.merged(with: removed.data.records[0], context: context)
        #expect(merged.front.layers[0].children[0].text?.string == "{id|0000} Ana" && merged.back?.layers[0].text?.string == "ID {ID}")
        #expect(merged.stripe == MagneticStripe(track1: "Ana^{ID}: Ana", track2: "{id|0000}"))
        #expect(removed.data.value(of: removed.data.fields[2], in: removed.data.records[0], context: context).isEmpty)
        #expect(design.removingField(UUID()) == design)
    }

    @Test func aLinkThatCantFindItsRecordsGoes() {
        var (design, id, other) = everyUse()
        design.data.source?.options.mode = .update(matching: id, removesMissing: true)
        #expect(design.removingField(id).data.source == nil)
        #expect(design.removingField(other).data.source?.options.columns.count == 1)
        design.data.source?.options.mode = .replace
        #expect(design.removingField(id).removingField(other).data.source == nil)
    }
}
