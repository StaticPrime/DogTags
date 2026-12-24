import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// How a barcode comes out for everyone, and how many people a rule shows a layer for.
struct BarcodeReportTests {
    private let context = ValueContext(date: Date(timeIntervalSince1970: 1_780_000_000), locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)
    private let name = DataField(name: "Full Name"), number = DataField(name: "ID Number"), started = DataField(name: "Started", kind: .date, format: "yyyy")

    private func data(_ people: [(String, String)]) -> BadgeData {
        BadgeData(fields: [name, number, started], records: people.map { BadgeRecord(values: [name.id: $0.0, number.id: $0.1, started.id: "2026-03-05"]) })
    }

    @Test func aBarcodeHoldsWhatTheMergedCardHas() {
        let data = data([("Ana Silva", "000123")])
        var design = BadgeDesign.blank()
        design.data = data
        design.front.layers = [Layer(name: "Code", content: .barcode(BarcodeContent(value: "{ID Number}/{Started}")), placement: Placement(x: 0, y: 0, width: 20, height: 20))]
        let value = data.barcodeValue("{ID Number}/{Started}", for: data.records[0], context: context)
        #expect(value == design.merged(with: data.records[0], context: context).front.layers[0].barcode?.value)
        // A scanner reads the whole date, however the card shows it.
        #expect(value == "000123/2026-03-05")
    }

    @Test func peopleWithoutABarcodeAreCounted() throws {
        let data = data([("Ana Silva", "4006381333931"), ("Bo Chen", "ABC"), ("Chidi Okafor", ""), ("Dana Lind", "4006381333931")])
        let barcode = BarcodeContent(symbology: .ean13, value: "{ID Number}")
        let report = try #require(BarcodeReport(barcode, size: CGSize(width: 40, height: 15), data: data, context: context))
        #expect(report.count == 4)
        #expect(report.failures == 2)
        #expect(report.firstFailure?.title == "Bo Chen")
        #expect(report.firstFailure?.record == data.records[1].id)
        #expect(report.firstFailure?.reason.isEmpty == false)
        #expect(report.fine == 0)
    }

    @Test func theFinestBarsAreFound() throws {
        let data = data([("Ana Silva", "1"), ("Bo Chen", String(repeating: "A1-", count: 12)), ("Chidi Okafor", String(repeating: "A1-", count: 20))])
        let barcode = BarcodeContent(symbology: .code128, value: "{ID Number}"), size = CGSize(width: 50, height: 10)
        let report = try #require(BarcodeReport(barcode, size: size, data: data, context: context))
        #expect(report.failures == 0)
        #expect(report.fine == 2)
        let finest = try #require(report.finest)
        #expect(finest.title == "Chidi Okafor")
        #expect(finest.module < BarcodeContent.finestModule)
        #expect(try finest.module == barcode.moduleWidth(for: String(repeating: "A1-", count: 20), in: size))
    }

    @Test func itStopsWhenAsked() {
        let data = data(Array(repeating: ("Ana Silva", "1"), count: 50))
        var asked = 0
        let report = BarcodeReport(BarcodeContent(symbology: .code128, value: "{ID Number}"), size: CGSize(width: 50, height: 10), data: data, context: context) {
            asked += 1
            return asked > 5
        }
        #expect(report == nil)
        #expect(asked == 6)
        #expect(VisibilityRule(conditions: [RuleCondition(field: name.id)]).count(in: data, context: context) { true } == nil)
    }

    @Test func aRuleCountsWhoItShowsFor() {
        let data = data([("Ana Silva", "1"), ("Bo Chen", "2"), ("ana silva", "3")])
        let rule = VisibilityRule(conditions: [RuleCondition(field: name.id, test: .equals, value: "Ana Silva")])
        #expect(rule.count(in: data, context: context) == 2)
        #expect(rule.count(in: data, context: context) == data.records.filter { rule.isMet(by: $0, in: data, context: context) }.count)
        #expect(VisibilityRule().count(in: data, context: context) == 3)
    }

    @Test func aPictureFieldIsAddedOnce() throws {
        var design = BadgeDesign.blank()
        design.front.layers = [Layer(name: "Photo", content: .placeholder(PlaceholderContent(kind: .photo)), placement: Placement(x: 0, y: 0, width: 20, height: 25))]
        let new = design.addPictureField(for: .newField(.photo))
        let added = try #require(new)
        #expect(design.data.fields.map(\.id) == [added] && design.data.fields[0].kind == .picture)
        // The placeholder that was waiting for a field shows it.
        #expect(design.front.layers[0].placeholder?.field == added)
        let again = design.addPictureField(for: .field(added)), gone = design.addPictureField(for: .field(FieldID()))
        #expect(again == added && gone == nil)
        #expect(design.data.fields.count == 1)
    }
}
