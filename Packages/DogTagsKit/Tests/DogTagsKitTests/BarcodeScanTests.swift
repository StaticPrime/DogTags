import CoreGraphics
import Foundation
import Testing
import Vision
@testable import DogTagsKit

/// Barcodes drawn on cards at a card printer's 300 dpi and read back by a scanner that isn't DogTags' own. Scanning takes far
/// longer than drawing, so several share a card.
@Suite(.serialized) struct BarcodeScanTests {
    /// A code on a card: what it holds, where it is, and what a scanner should read if that's not the value itself.
    struct Item {
        var symbology: Symbology
        var value: String
        var frame: CGRect
        var read: String?
        var correction = ErrorCorrection.medium
        var rotation = 0.0

        init(_ symbology: Symbology, _ value: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double, read: String? = nil,
             correction: ErrorCorrection = .medium, rotation: Double = 0) {
            self.symbology = symbology
            self.value = value
            frame = CGRect(x: x, y: y, width: width, height: height)
            self.read = read
            self.correction = correction
            self.rotation = rotation
        }
    }

    /// Draws the codes on one card and checks each is read.
    private func check(_ items: [Item], dpi: Double = 300, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let layers = items.map { item in
            Layer(name: item.symbology.title,
                  content: .barcode(BarcodeContent(symbology: item.symbology, value: item.value, correction: item.correction)),
                  placement: Placement(frame: item.frame, rotation: item.rotation))
        }
        let image = try #require(BarcodeProbe.image(RenderProbe.design(layers), dpi: dpi))
        for (item, layer) in zip(items, layers) {
            let read = BarcodeProbe.scan(image, near: layer.placement.boundingBox, dpi: dpi, for: item.symbology.visionKind)
            #expect(read == item.read ?? item.value, "\(item.symbology.title)", sourceLocation: sourceLocation)
        }
    }

    /// Checks a code drawn plainly from its modules is read.
    private func check(_ value: String, as symbology: Symbology, scale: Int = 4, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let symbol = try BarcodeEncoder.encode(value, as: symbology)
        let image = try #require(BarcodeProbe.image(of: symbol, scale: scale, rowHeight: symbol.rows == 1 ? scale * 30 : nil))
        let area = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let read = BarcodeProbe.scan(image, near: area, dpi: Units.millimetersPerInch, for: symbology.visionKind)
        #expect(read == value, "\(symbology.title), \(symbol.columns) modules", sourceLocation: sourceLocation)
    }

    // MARK: Small codes, as a card has them

    @Test func squareCodesAtCardSizes() throws {
        try check([
            Item(.qr, "000123", 4, 4, 10, 10), Item(.dataMatrix, "000123", 20, 4, 6, 6), Item(.aztec, "000123", 32, 4, 8, 8),
            Item(.pdf417, "000123", 46, 4, 35, 10), Item(.qr, "https://example.org/id/000123", 4, 22, 15, 15),
            Item(.dataMatrix, "https://example.org/id/000123", 25, 22, 10, 10), Item(.aztec, "https://example.org/id/000123", 42, 22, 12, 12),
            Item(.qr, "ID:000123;Ana Silva", 62, 22, 14, 14, correction: .highest),
        ])
    }

    @Test func barsAtCardSizes() throws {
        try check([
            Item(.code128, "000123", 4, 3, 25, 9), Item(.code39, "000123", 34, 3, 40, 9), Item(.code93, "000123", 4, 16, 25, 9),
            Item(.codabar, "123456", 34, 16, 40, 9, read: "A123456A"), Item(.interleaved2of5, "123456", 4, 29, 25, 9),
            Item(.ean8, "96385074", 34, 29, 25, 12), Item(.upcE, "01234565", 62, 29, 20, 12),
        ])
    }

    @Test func productCodesAtCardSizes() throws {
        try check([
            Item(.ean13, "4006381333931", 4, 4, 36, 18), Item(.upcA, "036000291452", 45, 4, 36, 18, read: "0036000291452"),
            Item(.ean13, "400638133393", 4, 28, 36, 14, read: "4006381333931"), Item(.upcE, "654321", 46, 28, 22, 14, read: "06543217"),
        ])
    }

    // MARK: Payloads

    @Test func textInEveryScriptIsReadBack() throws {
        for (index, value) in ["José Müller", "日本語 Привет", "a😀b", "Łódź 000123"].enumerated() {
            let size = 16 + Double(index % 2) * 2
            try check([
                Item(.qr, value, 4, 4, size, size), Item(.dataMatrix, value, 28, 4, size, size), Item(.aztec, value, 54, 4, size, size),
                Item(.pdf417, value, 4, 30, 60, 18),
            ])
        }
    }

    @Test func everyCharacterCode128Holds() throws {
        // All but the null character, which ends a string for some readers.
        for part in Self.parts(of: 1..<128) { try check(part, as: .code128) }
    }

    @Test func everyCharacterCode93Holds() throws {
        for part in Self.parts(of: 1..<128) { try check(part, as: .code93) }
    }

    private static func parts(of codes: Range<UInt8>) -> [String] {
        stride(from: Int(codes.lowerBound), to: Int(codes.upperBound), by: 16).map { start in
            String(String.UnicodeScalarView((start..<min(start + 16, Int(codes.upperBound))).compactMap { Unicode.Scalar(UInt8($0)) }))
        }
    }

    @Test func everyCharacterCode39AndCodabarHold() throws {
        for part in ["0123456789ABCDEF", "GHIJKLMNOPQRSTUV", "WXYZ-. $/+%"] { try check(part, as: .code39) }
        for part in ["A0123456789B", "C-$:/.+D"] { try check(part, as: .codabar) }
    }

    @Test func everyFirstAndCheckDigit() throws {
        // Ten EAN-13 codes, one for each way the first digit is hidden in the others, and ten UPC-E, one for each check digit.
        for first in stride(from: 0, to: 10, by: 5) {
            let codes = (first..<first + 5).map { "\($0)12345678901" }
            let read = codes.map { code in code + String(RetailCodes.checkDigit(code.compactMap(\.wholeNumberValue))) }
            try check(codes.enumerated().map { index, code in
                Item(.ean13, code, index.isMultiple(of: 2) ? 3 : 44, 2 + Double(index / 2) * 17, 38, 14, read: read[index])
            })
        }
        var byCheck: [Int: String] = [:]
        for number in 0..<200 where byCheck.count < 10 {
            let digits = [number.isMultiple(of: 2) ? 0 : 1] + String(format: "%06d", 104_729 + number * 7919).compactMap(\.wholeNumberValue)
            byCheck[RetailCodes.checkDigit(RetailCodes.expandedUPCE(digits))] = digits.map(String.init).joined()
        }
        #expect(byCheck.count == 10)
        let codes = byCheck.sorted { $0.key < $1.key }.map { ($0.value, $0.value + String($0.key)) }
        for start in stride(from: 0, to: 10, by: 5) {
            try check(codes[start..<start + 5].enumerated().map { index, code in
                Item(.upcE, code.0, index.isMultiple(of: 2) ? 4 : 44, 2 + Double(index / 2) * 17, 30, 14, read: code.1)
            })
        }
    }

    @Test func everyDataMatrixSize() throws {
        // From the smallest to the largest, whose correction is dealt out its own way.
        for size in DataMatrix.sizes {
            let value = String((0..<size.dataCodewords * 2).map { Character(String(($0 * 7 + $0 / 10) % 10)) })
            #expect(try BarcodeEncoder.encode(value, as: .dataMatrix).columns == size.modules)
            try check(value, as: .dataMatrix, scale: 5)
        }
    }

    @Test func dataMatrixMixesItsEncodations() throws {
        for value in ["AIMAIM", "ABCDEFG", "ABC123456789DEF", "abcdefghijKLMNOPQRST0123456789", "Name: ANA SILVA; Dept: SECURITY; id=000123",
                      "éééééééé ABCDEFGHIJKL 0123", String(repeating: "Zoë 12 ", count: 45)] {
            try check(value, as: .dataMatrix, scale: 6)
        }
    }

    @Test(arguments: ErrorCorrection.allCases) func everyCorrectionLevel(correction: ErrorCorrection) throws {
        try check([
            Item(.qr, "ID 000123", 4, 4, 18, 18, correction: correction), Item(.aztec, "ID 000123", 30, 4, 18, 18, correction: correction),
            Item(.pdf417, "ID 000123", 4, 28, 70, 20, correction: correction),
            Item(.aztec, "ID 日本", 56, 4, 18, 18, correction: correction),
        ])
    }

    @Test func longTextInSquareCodes() throws {
        let text = "Name: Ana Silva; Company: Example Works; Number: 000123; "
        let long = String(repeating: text, count: 6), wide = String(repeating: "日本語 Привет ", count: 12)
        for (kind, value) in [(Symbology.qr, long), (.aztec, long), (.aztec, wide), (.pdf417, long), (.pdf417, wide)] {
            try check(value, as: kind)
        }
    }

    // MARK: Placing

    @Test func turnedCodesAreReadBack() throws {
        try check([
            Item(.code128, "AB-000123", 4, 10, 30, 10, rotation: 90), Item(.qr, "000123", 40, 8, 14, 14, rotation: 90),
            Item(.ean13, "4006381333931", 38, 32, 40, 15, rotation: 180), Item(.dataMatrix, "000123", 64, 8, 12, 12, rotation: 30),
        ])
        try check([Item(.code128, "AB-000123", 20, 20, 44, 12, rotation: 17)], dpi: 600)
    }

    @Test func codesAreReadAtAFinePrintersResolution() throws {
        try check([
            Item(.qr, "000123", 4, 4, 7, 7), Item(.dataMatrix, "000123", 16, 4, 4, 4), Item(.code128, "AB-000123", 26, 4, 24, 8),
            Item(.ean13, "4006381333931", 4, 20, 30, 14), Item(.pdf417, "Ana Silva 000123", 40, 20, 34, 12),
        ], dpi: 600)
    }
}
