import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// Numbers that come out the same on every run.
struct SeededNumbers: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

@Suite struct BarcodeRobustnessTests {
    /// Whether a symbol holds together: as many modules as it says, and text and tall columns in place.
    private func isSound(_ symbol: BarcodeSymbol) -> Bool {
        symbol.columns > 0 && symbol.rows > 0 && symbol.modules.count == symbol.columns * symbol.rows && symbol.modules.contains(true)
            && symbol.modules.contains(false) && symbol.moduleHeight >= 1
            && symbol.tallColumns.allSatisfy { $0.lowerBound >= 0 && $0.upperBound <= symbol.columns }
            && symbol.text.allSatisfy { !$0.string.isEmpty && $0.columns.lowerBound >= -symbol.quietZone.left
                && $0.columns.upperBound <= symbol.columns + symbol.quietZone.right }
    }

    @Test(arguments: Symbology.allCases) func oddValuesNeverTrap(symbology: Symbology) {
        let values = ["", " ", "\0", "\n", "\r\n", "\u{7F}", "😀", "👨‍👩‍👧‍👦", "e\u{301}", "\u{FEFF}", "\u{202E}abc", "*", "**", "A", "AA", "ABBA", "A1", "1A",
                      "٣٤٥", "１２３４５６７", "-1", "0", "00", "000000", "20000000", "99999999", "0000000000000", "9999999999999", "+1234567",
                      String(repeating: "\u{301}", count: 5000), "a" + String(repeating: "\u{301}", count: 300)]
        for value in values {
            if let symbol = try? BarcodeEncoder.encode(value, as: symbology) {
                #expect(isSound(symbol), "\(value.debugDescription)")
            } else {
                let error = BarcodeProbe.error(value, as: symbology)
                #expect(error != nil, "\(value.debugDescription)")
                #expect(error?.localizedDescription.isEmpty == false && error?.localizedDescription.contains("\n") == false)
                #expect(error.map { $0.localizedDescription.count < 120 } == true)
            }
        }
        #expect(BarcodeProbe.error("", as: symbology) == .empty)
    }

    @Test(arguments: Symbology.allCases) func hugeValuesAreRefused(symbology: Symbology) {
        for unit in ["7", "A", "é", "😀", " ", "\u{301}"] {
            #expect(BarcodeProbe.error(String(repeating: unit, count: 100_000), as: symbology) != nil)
        }
    }

    @Test(arguments: Symbology.allCases) func randomValuesNeverTrap(symbology: Symbology) {
        var numbers = SeededNumbers(state: 0xB4C0DE)
        let digits = Array("0123456789"), plain = Array("ABCXYZ0189-. $/+%"), ascii = (0..<128).map { Character(Unicode.Scalar(UInt8($0))) }
        let wide = Array("éÿ\u{80}\u{FF}Łя日😀\u{301}\u{10FFFF}")
        for round in 0..<250 {
            let alphabet = [digits, plain, ascii, ascii + wide, wide][round % 5]
            let count = Int.random(in: 1...(round % 10 == 0 ? 400 : 24), using: &numbers)
            let value = String((0..<count).compactMap { _ in alphabet.randomElement(using: &numbers) })
            let correction = ErrorCorrection.allCases.randomElement(using: &numbers) ?? .medium
            do {
                #expect(isSound(try BarcodeEncoder.encode(value, as: symbology, correction: correction)), "\(value.debugDescription)")
            } catch {
                #expect(error is BarcodeError)
            }
        }
    }

    @Test func randomBarcodesAreDrawnWithoutTrapping() {
        var numbers = SeededNumbers(state: 7)
        let sizes: [Double] = [0, -5, 0.001, 0.4, 3, 12, 40, 85.6, 5000, .infinity, .nan, 1e300]
        for _ in 0..<400 {
            let kind = Symbology.allCases.randomElement(using: &numbers) ?? .qr
            let value = Bool.random(using: &numbers) ? BarcodeEncoder.sample(for: kind) : ["", "{ID}", "é", "x"].randomElement(using: &numbers) ?? ""
            let barcode = BarcodeContent(symbology: kind, value: value, background: Bool.random(using: &numbers) ? .white : nil,
                                         showsText: Bool.random(using: &numbers), includesQuietZone: Bool.random(using: &numbers))
            let frame = CGRect(x: 1, y: 1, width: sizes.randomElement(using: &numbers) ?? 1, height: sizes.randomElement(using: &numbers) ?? 1)
            var options = RenderOptions(showsPlaceholders: Bool.random(using: &numbers))
            options.dotsPerInch = [nil, 300, 72, 0, -1, .nan, .infinity, 1e9, 1e-9].randomElement(using: &numbers) ?? nil
            let design = BarcodeProbe.design(barcode, frame, rotation: [0, 90, 33].randomElement(using: &numbers) ?? 0)
            #expect(CardRenderer.image(of: .front, in: design, assets: AssetStore(), dpi: 100, options: options) != nil)
        }
    }

    // MARK: Errors

    @Test func errorsSayWhatsWrong() {
        #expect(BarcodeProbe.error("abcA*b", as: .code39) == .unsupportedCharacters("abc*", .code39))
        #expect(BarcodeProbe.error("Zoë", as: .code128) == .unsupportedCharacters("ë", .code128))
        #expect(BarcodeProbe.error("12-34", as: .interleaved2of5) == .unsupportedCharacters("-", .interleaved2of5))
        #expect(BarcodeProbe.error("A12", as: .codabar) == .unsupportedCharacters("A", .codabar))
        #expect(BarcodeProbe.error("12B3", as: .codabar) == .unsupportedCharacters("B", .codabar))
        #expect(BarcodeProbe.error("AB", as: .codabar) == .empty)
        #expect(BarcodeProbe.error("123", as: .ean13) == .wrongLength(expected: "12 or 13 digits", .ean13))
        #expect(BarcodeProbe.error("123", as: .ean8) == .wrongLength(expected: "7 or 8 digits", .ean8))
        #expect(BarcodeProbe.error("123", as: .upcA) == .wrongLength(expected: "11 or 12 digits", .upcA))
        #expect(BarcodeProbe.error("123", as: .upcE) == .wrongLength(expected: "6, 7 or 8 digits", .upcE))
        #expect(BarcodeProbe.error("2123456", as: .upcE)?.localizedDescription == "UPC-E needs a first digit of 0 or 1.")
        #expect(BarcodeProbe.error(String(repeating: "A", count: 257), as: .code128) == .tooLong(.code128))
        #expect(BarcodeProbe.error("", as: .qr)?.localizedDescription == "There’s no value to encode.")
    }

    @Test func errorsNameTheCharactersThatCantBeEncoded() {
        func message(_ value: String, _ symbology: Symbology) -> String? { BarcodeProbe.error(value, as: symbology)?.localizedDescription }
        #expect(message("n", .code39) == "Code 39 can’t encode “n”.")
        // Not as a word, or as letters with spaces between.
        #expect(message("Bin nail v", .code39) == "Code 39 can’t encode “i”, “n”, “a”, “l” or “v”.")
        #expect(message("lower case text", .code39) == "Code 39 can’t encode “l”, “o”, “w”, “e”, “r” or 5 more.")
        #expect(message("Åsa", .code39) == "Code 39 can’t encode “Å”, “s” or “a”.")
    }

    @Test func errorsNameWhatCantBeSeen() {
        func message(_ value: String, _ symbology: Symbology) -> String? { BarcodeProbe.error(value, as: symbology)?.localizedDescription }
        #expect(message("4006 381", .ean8) == "EAN-8 can’t encode spaces.")
        #expect(message("a\nb", .code39) == "Code 39 can’t encode “a”, line breaks or “b”.")
        #expect(message("A\r\nB\nC\u{2028}D", .code39) == "Code 39 can’t encode line breaks.")
        #expect(message("A\tB\u{7}", .code39) == "Code 39 can’t encode tabs or control characters.")
        // Code 128 has the ordinary space, so it isn't what's wrong.
        #expect(message("A B\u{A0}C", .code128) == "Code 128 can’t encode nonbreaking spaces.")
        #expect(message("A\u{2009}B\u{3000}C", .code128) == "Code 128 can’t encode special spaces.")
        #expect(message("A\u{200B}B\u{FEFF}C\u{AD}D\u{202E}", .code128) == "Code 128 can’t encode invisible characters.")
        // It joins the letter before it, which is fine by itself.
        #expect(message("A\u{200D}B", .code128) == "Code 128 can’t encode invisible characters.")
        #expect(message("A" + String(repeating: "\u{301}", count: 40), .code39) == "Code 39 can’t encode “\u{FFFD}”.")
    }

    @Test(arguments: Symbology.allCases) func samplesCanBeEncoded(symbology: Symbology) {
        #expect(BarcodeProbe.error(BarcodeEncoder.sample(for: symbology), as: symbology) == nil)
    }

    // MARK: Data Matrix, read back

    @Test func dataMatrixCodewordsSayWhatTheyWereGiven() throws {
        var numbers = SeededNumbers(state: 42)
        let alphabets: [[UInt8]] = [Array(48...57), Array(65...90), Array(97...122), Array("ABC 0123".utf8), Array("abcXYZ019 .-;:".utf8),
                                    Array(0...127), Array(128...255), Array(0...255)]
        for round in 0..<3000 {
            // Stretches from different alphabets, so it has reason to change its encodation.
            var bytes: [UInt8] = []
            for _ in 0..<Int.random(in: 1...4, using: &numbers) {
                let alphabet = alphabets.randomElement(using: &numbers) ?? alphabets[0]
                let count = Int.random(in: 1...(round % 40 == 0 ? 300 : 14), using: &numbers)
                bytes += (0..<count).compactMap { _ in alphabet.randomElement(using: &numbers) }
            }
            guard let encoded = DataMatrixText.codewords(for: bytes) else {
                #expect(bytes.count > 700)
                continue
            }
            #expect(encoded.codewords.count == encoded.size.dataCodewords)
            #expect(Self.read(encoded.codewords) == bytes)
            // Never more than plain ASCII would take.
            var plain = 0, index = 0
            while index < bytes.count {
                let isPair = index + 1 < bytes.count && (48...57).contains(bytes[index]) && (48...57).contains(bytes[index + 1])
                plain += bytes[index] < 128 ? 1 : 2
                index += isPair ? 2 : 1
            }
            if let ascii = DataMatrix.sizes.first(where: { $0.dataCodewords >= plain }) {
                #expect(encoded.size.modules <= ascii.modules)
            }
        }
    }

    /// Data Matrix codewords read as a scanner does, by the standard and not by how they were written.
    private static func read(_ codewords: [UInt8]) -> [UInt8]? {
        var result: [UInt8] = [], index = 0, upper = false
        func put(_ value: Int) -> Bool {
            guard let byte = UInt8(exactly: value + (upper ? 128 : 0)) else { return false }
            result.append(byte)
            upper = false
            return true
        }
        while index < codewords.count {
            let codeword = Int(codewords[index])
            index += 1
            switch codeword {
            case 1...128: guard put(codeword - 1) else { return nil }
            case 129: return result
            case 130...229:
                result.append(UInt8((codeword - 130) / 10 + 48))
                result.append(UInt8((codeword - 130) % 10 + 48))
            case 235: upper = true
            case 230, 239:
                var shift = 0
                // A last codeword on its own is ASCII.
                while index + 1 < codewords.count, codewords[index] != 254 {
                    let packed = Int(codewords[index]) * 256 + Int(codewords[index + 1]) - 1
                    index += 2
                    for value in [packed / 1600, packed / 40 % 40, packed % 40] {
                        switch shift {
                        case 0:
                            switch value {
                            case 0...2: shift = value + 1
                            case 3: guard put(32) else { return nil }
                            case 4...13: guard put(value + 44) else { return nil }
                            default: guard put(value + (codeword == 230 ? 51 : 83)) else { return nil }
                            }
                        case 1:
                            guard put(value) else { return nil }
                            shift = 0
                        case 2:
                            if value == 30 {
                                upper = true
                            } else {
                                guard put(value < 15 ? value + 33 : value < 22 ? value + 43 : value + 69) else { return nil }
                            }
                            shift = 0
                        default:
                            let isLetter = (1...26).contains(value)
                            guard put(codeword == 239 && isLetter ? value + 64 : value + 96) else { return nil }
                            shift = 0
                        }
                    }
                }
                if index < codewords.count, codewords[index] == 254 { index += 1 }
            case 231:
                func plain() -> Int {
                    index += 1
                    let value = Int(codewords[index - 1]) - (149 * index % 255 + 1)
                    return value < 0 ? value + 256 : value
                }
                var count = plain()
                if count >= 250 { count = (count - 249) * 250 + plain() }
                guard index + count <= codewords.count else { return nil }
                for _ in 0..<count { result.append(UInt8(plain())) }
            default: return nil
            }
        }
        return result
    }
}
