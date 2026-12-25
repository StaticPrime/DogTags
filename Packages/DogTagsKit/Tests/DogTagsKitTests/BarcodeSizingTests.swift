import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

struct BarcodeSizingTests {
    @Test(arguments: Symbology.allCases)
    func newBarcodesScanAndFitTheCard(_ symbology: Symbology) throws {
        let content = BarcodeContent(symbology: symbology), space = CGSize(width: 79.6, height: 47.98)
        for value in [BarcodeEncoder.sample(for: symbology), "not for \(symbology.title)?"] {
            let size = content.usualSize(for: value, within: space)
            #expect(size.width > 0 && size.width <= space.width && size.height > 0 && size.height <= space.height, "\(size)")
            let module = try content.moduleWidth(for: BarcodeEncoder.sample(for: symbology), in: size)
            #expect(module >= BarcodeContent.finestModule, "\(symbology.title): \(module) mm in \(size)")
        }
        // A little room gives a little barcode, not one off the card.
        let little = content.usualSize(for: BarcodeEncoder.sample(for: symbology), within: CGSize(width: 12, height: 8))
        #expect(little.width <= 12 && little.height <= 8)
    }

    @Test func barsAreMeasuredAsTheyreDrawn() throws {
        let code = BarcodeContent(symbology: .code128)
        // The clear space on each side counts.
        let symbol = try BarcodeEncoder.encode("A", as: .code128)
        let wide = try code.moduleWidth(for: "A", in: CGSize(width: 50, height: 10))
        #expect(abs(wide - 50 / Double(symbol.columns + symbol.quietZone.left + symbol.quietZone.right)) < 1e-9)
        #expect(try code.moduleWidth(for: String(repeating: "Long value ", count: 6), in: CGSize(width: 50, height: 10)) < BarcodeContent.finestModule)
        #expect(throws: BarcodeError.self) { try BarcodeContent(symbology: .ean13).moduleWidth(for: "12", in: CGSize(width: 50, height: 10)) }
        let square = try BarcodeContent(symbology: .qr).moduleWidth(for: "A", in: CGSize(width: 50, height: 14.5))
        #expect(abs(square - 0.5) < 1e-9)
    }

    @Test func aNewBarcodeHoldsTheBadgesNumberWhenItCan() {
        let name = DataField(name: "Full Name"), typed = DataField(name: "Badge No.")
        let serial = DataField(name: "Ticket", kind: .serial, serial: SerialFormat(prefix: "E-", digits: 4, next: 7))
        var data = BadgeData(fields: [name, typed])
        #expect(data.usualBarcodeValue(for: .qr) == "{Badge No.}")
        #expect(data.usualBarcodeValue(for: .codabar) == BarcodeEncoder.sample(for: .codabar))
        data.fields.append(serial)
        #expect(data.usualBarcodeValue(for: .code39) == "{Ticket}")
        #expect(data.usualBarcodeValue(for: .interleaved2of5) == BarcodeEncoder.sample(for: .interleaved2of5))
        // What people have counts, not only what the next will get.
        data.records = [BadgeRecord(values: [serial.id: "Ä1", typed.id: "42"]), BadgeRecord(values: [typed.id: "43"])]
        #expect(data.usualBarcodeValue(for: .code39) == "{Badge No.}")
        #expect(data.usualBarcodeValue(for: .interleaved2of5) == "{Badge No.}")
        #expect(data.usualBarcodeValue(for: .ean13) == BarcodeEncoder.sample(for: .ean13))
        #expect(BadgeData(fields: [name]).usualBarcodeValue(for: .qr) == "000123")
    }

    @Test func aBadgesExpiryDateIsTheDayASignedCodeEndsOn() {
        let name = DataField(name: "Full Name"), issued = DataField(name: "Issued", kind: .date), expires = DataField(name: "Expires", kind: .date)
        #expect(BadgeData(fields: [name, issued, expires]).usualExpiryField == expires.id)
        #expect(BadgeData(fields: [name, issued]).usualExpiryField == nil)
        // Words aren't a day, whatever the field is called.
        #expect(BadgeData(fields: [DataField(name: "Expires")]).usualExpiryField == nil)
        #expect(BadgeData().usualExpiryField == nil)
    }
}
