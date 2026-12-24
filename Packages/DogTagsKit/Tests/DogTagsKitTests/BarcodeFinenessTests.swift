import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct BarcodeFinenessTests {
    private static let samples: [(Symbology, String)] = [
        (.qr, "https://example.org/id/000123"), (.dataMatrix, "AB-000123"), (.pdf417, "Ana Silva 000123"), (.code128, "AB-000123"), (.ean13, "4006381333931"),
    ]

    @Test func countsThePrintersDots() throws {
        // "000123" in Code 128 is 88 modules across with its quiet zone: at 300 dpi, 40 mm is 5.4 dots each and 20 mm 2.7.
        let barcode = BarcodeContent(symbology: .code128, value: "000123")
        let large = try barcode.fineness(in: CGSize(width: 40, height: 10), dotsPerInch: 300)
        #expect(large.dotsPerModule == 5 && abs(large.moduleWidth - 5 * 25.4 / 300) < 1e-9 && !large.isTooFine)
        let small = try barcode.fineness(in: CGSize(width: 20, height: 10), dotsPerInch: 300)
        #expect(small.dotsPerModule == 2 && !small.isTooFine)
        let single = try barcode.fineness(in: CGSize(width: 14, height: 10), dotsPerInch: 300)
        #expect(single.dotsPerModule == 1 && single.isTooFine)
        let none = try barcode.fineness(in: CGSize(width: 6, height: 10), dotsPerInch: 300)
        #expect(none.dotsPerModule == 0 && none.isTooFine && abs(none.moduleWidth - 6.0 / 88) < 1e-9)
        // A finer printer has the dots, but its bars can still be too fine to read.
        let fine = try barcode.fineness(in: CGSize(width: 14, height: 10), dotsPerInch: 600)
        #expect(fine.dotsPerModule == 3 && fine.isTooFine)
        #expect(try barcode.fineness(in: CGSize(width: 20, height: 10), dotsPerInch: 600).isTooFine == false)
    }

    @Test func aShrunkCardsCodesAreFiner() throws {
        let barcode = BarcodeContent(symbology: .qr, value: "https://example.org/id/000123"), size = CGSize(width: 7, height: 7)
        let whole = try barcode.fineness(in: size, dotsPerInch: 300), shrunk = try barcode.fineness(in: size, dotsPerInch: 300, scale: 0.8)
        #expect(whole.dotsPerModule == 2 && !whole.isTooFine)
        #expect(shrunk.dotsPerModule == 1 && shrunk.isTooFine && abs(shrunk.moduleWidth - 25.4 / 300) < 1e-9)
    }

    /// Never more than is drawn, wherever the layer falls on the dots, and at most one less.
    @Test func neverPromisesMoreThanIsDrawn() throws {
        for (kind, value) in Self.samples {
            let symbol = try BarcodeEncoder.encode(value, as: kind)
            for step in 0..<400 {
                let size = CGSize(width: 4 + Double(step) * 0.137, height: 3 + Double(step % 90) * 0.31), dot = 25.4 / 300
                let promised = BarcodeContent(symbology: kind, value: value).fineness(of: symbol, in: size, dotsPerInch: 300).dotsPerModule
                for place in 0..<20 {
                    let dots = RenderDots(x: Double(place) / 20 * dot, y: Double(place * 7 % 20) / 20 * dot, width: dot, height: dot, isAligned: true)
                    let layout = RenderBarcodeLayout(symbol, size: size, showsText: true, includesQuietZone: true, captionWidths: [], dots: dots)
                    let drawn = layout.isOnDots ? Int((layout.moduleWidth / dot).rounded()) : 0
                    #expect(promised == drawn || promised == drawn - 1, "\(kind) \(size) at \(place): \(promised) for \(drawn)")
                }
            }
        }
    }

    @Test func oddNumbersAndValuesNeverTrap() throws {
        let barcode = BarcodeContent(symbology: .qr, value: "000123")
        for size in [CGSize(width: 0, height: 5), CGSize(width: -3, height: 5), CGSize(width: CGFloat.nan, height: 5), CGSize(width: CGFloat.infinity, height: 5),
                     CGSize(width: 1e300, height: 1e300), CGSize(width: 1e-300, height: 1e-300)] {
            for dpi in [300, 0, -300, .nan, .infinity, 1e300, 1e-300] {
                for scale in [1, 0, -1, .nan, .infinity, 1e-300] { _ = try barcode.fineness(in: size, dotsPerInch: dpi, scale: scale) }
            }
        }
        #expect(throws: BarcodeError.empty) { try BarcodeContent(symbology: .qr, value: "").fineness(in: CGSize(width: 9, height: 9), dotsPerInch: 300) }
    }
}
