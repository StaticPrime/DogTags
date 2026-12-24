import Foundation
import Testing
@testable import DogTagsKit

/// Codes whose bars, codewords or check digits are published, made here and compared.
@Suite struct BarcodeReferenceTests {
    private func symbol(_ value: String, _ symbology: Symbology) throws -> BarcodeSymbol {
        try BarcodeEncoder.encode(value, as: symbology)
    }

    // MARK: Code 128

    @Test func code128PatternsAreWhatTheStandardSays() {
        // Every character is three bars and three spaces over eleven modules, its bars an even number of them, and no two alike.
        #expect(Code128.patterns.count == 106)
        #expect(Code128.patterns.allSatisfy { $0.count == 6 && $0.reduce(0, +) == 11 && ($0[0] + $0[2] + $0[4]).isMultiple(of: 2) })
        #expect(Set(Code128.patterns).count == 106)
        #expect(Code128.stop.reduce(0, +) == 13)
    }

    @Test func code128CheckCharacter() {
        // "PJJ123C" from start character A has check character 54.
        #expect(Code128.checkCharacter([103, 48, 42, 42, 17, 18, 19, 35]) == 54)
        #expect(BarRowText.bits(Code128.patterns[54]) == "11101011000")
        #expect(BarRowText.bits(Code128.patterns[103]) == "11010000100")
    }

    @Test(arguments: [
        ("AIM1234", [104, 33, 41, 45, 99, 12, 34]),
        // Digits alone are pairs from the start.
        ("000123", [105, 0, 1, 23]),
        ("42184020500123456789", [105, 42, 18, 40, 20, 50, 1, 23, 45, 67, 89]),
        // An odd count leaves one digit to another set.
        ("12345", [104, 17, 99, 23, 45]),
        // Two digits between letters aren't worth changing for.
        ("A12B", [104, 33, 17, 18, 34]),
        // Control characters are in set A, small letters in B; one alone is borrowed.
        ("AB\tCD", [103, 33, 34, 73, 35, 36]),
        ("ab\tcd", [104, 65, 66, 98, 73, 67, 68]),
        ("\u{1}\u{2}ab", [103, 65, 66, 100, 65, 66]),
        ("\0", [103, 64]),
    ])
    func code128ChangesSetsWhereItsShortest(value: String, expected: [Int]) {
        #expect(Code128.values(for: Array(value.utf8)) == expected)
    }

    @Test func code128IsStartDataCheckAndStop() throws {
        let code = try symbol("AIM1234", .code128)
        let values = [104, 33, 41, 45, 99, 12, 34]
        let expected = (values + [Code128.checkCharacter(values)]).flatMap { Code128.patterns[$0] } + [2, 3, 3, 1, 1, 1, 2]
        #expect(BarcodeProbe.widths(code) == expected)
        #expect(code.quietZone == .init(left: 10, right: 10))
        #expect(code.text.map(\.string) == ["AIM1234"])
    }

    // MARK: Code 39 and Code 93

    @Test func code39() throws {
        // The asterisk, narrow and wide: n W n n W n W n n.
        let code = try symbol("A1", .code39)
        let star = [1, 3, 1, 1, 3, 1, 3, 1, 1], a = [3, 1, 1, 1, 1, 3, 1, 1, 3], one = [3, 1, 1, 3, 1, 1, 1, 1, 3]
        #expect(BarcodeProbe.widths(code) == star + [1] + a + [1] + one + [1] + star)
        #expect(code.text.map(\.string) == ["A1"])
        // Three wide of nine, and no two alike.
        #expect(Code39.patterns.count == 44 && Set(Code39.patterns).count == 44)
        #expect(Code39.patterns.allSatisfy { $0.count == 9 && $0.filter { $0 == 3 }.count == 3 })
    }

    @Test func code93() throws {
        // "TEST93" has check characters + and 6.
        let values = "TEST93".utf8.flatMap(Code93.values)
        #expect(values == [29, 14, 28, 29, 9, 3])
        #expect(Code93.checkCharacters(values) == [41, 6])
        let code = try symbol("TEST93", .code93)
        #expect(BarcodeProbe.bits(code) == "101011110" + "110100110" + "110010010" + "110101100" + "110100110" + "100001010"
            + "101000010" + "101110110" + "100100010" + "101011110" + "1")
        #expect(Code93.patterns.count == 47 && Set(Code93.patterns).count == 47)
        #expect(Code93.patterns.allSatisfy { $0.count == 6 && $0.reduce(0, +) == 9 })
    }

    // MARK: Codabar and Interleaved 2 of 5

    @Test func codabar() throws {
        let a = [1, 1, 3, 3, 1, 3, 1], one = [1, 1, 1, 1, 3, 3, 1], b = [1, 3, 1, 3, 1, 1, 3]
        #expect(BarcodeProbe.widths(try symbol("1", .codabar)) == a + [1] + one + [1] + a)
        #expect(BarcodeProbe.widths(try symbol("A1B", .codabar)) == a + [1] + one + [1] + b)
        #expect(try symbol("A1A", .codabar).modules == symbol("1", .codabar).modules)
    }

    @Test func interleaved2of5() throws {
        // Start; 0 and 1 (nnWWn in the bars, WnnnW in the spaces); stop.
        let code = try symbol("01", .interleaved2of5)
        #expect(BarcodeProbe.widths(code) == [1, 1, 1, 1] + [1, 3, 1, 1, 3, 1, 3, 1, 1, 3] + [3, 1, 1])
        #expect(try symbol("1", .interleaved2of5) == code)
        #expect(try symbol("12345", .interleaved2of5).text.map(\.string) == ["012345"])
    }

    // MARK: EAN and UPC

    @Test func ean13() throws {
        let code = try symbol("4006381333931", .ean13)
        #expect(BarcodeProbe.bits(code) == "101" + "0001101" + "0100111" + "0101111" + "0111101" + "0001001" + "0110011" + "01010"
            + "1000010" + "1000010" + "1000010" + "1110100" + "1000010" + "1100110" + "101")
        #expect(code.quietZone == .init(left: 11, right: 7))
        #expect(code.text.map(\.string) == ["4", "006381", "333931"])
        #expect(code.tallColumns == [0..<3, 45..<50, 92..<95])
        // The first digit is written in the quiet zone.
        #expect(code.text[0].columns.lowerBound >= -11 && code.text[0].columns.upperBound <= 0)
        #expect(try symbol("400638133393", .ean13) == code)
        #expect(BarcodeProbe.error("4006381333932", as: .ean13) == .wrongCheckDigit(expected: "1", .ean13))
    }

    @Test func ean8() throws {
        let code = try symbol("96385074", .ean8)
        #expect(BarcodeProbe.bits(code) == "101" + "0001011" + "0101111" + "0111101" + "0110111" + "01010"
            + "1001110" + "1110010" + "1000100" + "1011100" + "101")
        #expect(code.text.map(\.string) == ["9638", "5074"])
        #expect(try symbol("9638507", .ean8) == code)
        #expect(BarcodeProbe.error("96385070", as: .ean8) == .wrongCheckDigit(expected: "4", .ean8))
    }

    @Test func upcA() throws {
        let code = try symbol("036000291452", .upcA)
        #expect(BarcodeProbe.bits(code) == "101" + "0001101" + "0111101" + "0101111" + "0001101" + "0001101" + "0001101" + "01010"
            + "1101100" + "1110100" + "1100110" + "1011100" + "1001110" + "1101100" + "101")
        #expect(code.text.map(\.string) == ["0", "36000", "29145", "2"])
        // The same bars as an EAN-13 code with a zero in front.
        #expect(try code.modules == symbol("0036000291452", .ean13).modules)
        #expect(try symbol("03600029145", .upcA) == code)
        #expect(BarcodeProbe.error("036000291450", as: .upcA) == .wrongCheckDigit(expected: "2", .upcA))
    }

    @Test func upcE() throws {
        // 654321 stands for 0 65100 00432 7, so its check digit is 7, and its digits alternate between the two sets.
        #expect(RetailCodes.expandedUPCE([0, 6, 5, 4, 3, 2, 1]) == [0, 6, 5, 1, 0, 0, 0, 0, 4, 3, 2])
        let code = try symbol("06543217", .upcE)
        #expect(BarcodeProbe.bits(code) == "101" + "0000101" + "0110001" + "0011101" + "0111101" + "0011011" + "0011001" + "010101")
        #expect(code.text.map(\.string) == ["0", "654321", "7"])
        #expect(try symbol("654321", .upcE) == code)
        #expect(try symbol("0654321", .upcE) == code)
        #expect(BarcodeProbe.error("06543210", as: .upcE) == .wrongCheckDigit(expected: "7", .upcE))
        // Each way zeros can be left out.
        #expect(RetailCodes.expandedUPCE([0, 1, 2, 3, 4, 5, 3]) == [0, 1, 2, 3, 0, 0, 0, 0, 0, 4, 5])
        #expect(RetailCodes.expandedUPCE([0, 1, 2, 3, 4, 5, 4]) == [0, 1, 2, 3, 4, 0, 0, 0, 0, 0, 5])
        #expect(RetailCodes.expandedUPCE([0, 1, 2, 3, 4, 5, 6]) == [0, 1, 2, 3, 4, 5, 0, 0, 0, 0, 6])
        // Starting with 1, the sets are the other way round.
        let one = try symbol("1654321", .upcE)
        #expect(one.text.map(\.string).first == "1" && one.modules != code.modules)
    }

    // MARK: Data Matrix

    @Test func dataMatrixCorrection() {
        #expect(ReedSolomon256.correction(for: [142, 164, 186], count: 5) == [114, 25, 5, 88, 102])
        #expect(ReedSolomon256.correction(for: [66, 129, 70], count: 5) == [138, 234, 82, 82, 95])
    }

    @Test func dataMatrixPlacement() {
        // "AIMAIM" with its correction, and where a 12 × 12 data region is known to have its modules.
        let codewords: [UInt8] = [66, 74, 78, 66, 74, 78, 129, 56, 35, 102, 192, 96, 226, 100, 156, 1, 107, 221]
        let placed = DataMatrix.placement(of: codewords, side: 12).map { $0 ? "1" : "0" }.joined()
        #expect(placed == "011100001111" + "001010101000" + "010001010100" + "001010100010" + "000111000100" + "011000010100"
            + "000100001101" + "011000010000" + "001100001101" + "100010010111" + "011101011010" + "001011001010")
    }

    @Test(arguments: [
        // Digits go in pairs.
        ("123456", [142, 164, 186]),
        // One pad is written plainly, and the rest are scrambled.
        ("AIMAI", [66, 74, 78, 66, 74]),
        ("AIMAI-", [66, 74, 78, 66, 74, 46, 129, 56]),
        // Six capitals fill a size exactly in C40, so nothing says it ends.
        ("AIMAIM", [230, 91, 11, 91, 11]),
        // Nine capitals: three to two codewords, in C40.
        ("AIMAIMAIM", [230, 91, 11, 91, 11, 91, 11, 254]),
        // The same in small letters, in Text.
        ("aimaimaim", [239, 91, 11, 91, 11, 91, 11, 254]),
        // Accented letters as bytes, scrambled, after how many there are.
        ("\u{AB}äöüé\u{BB}", [231, 50, 108, 59, 226, 126, 1, 104]),
    ])
    func dataMatrixCodewords(value: String, expected: [UInt8]) throws {
        let latin = try #require(BarcodeText.latin1(value))
        #expect(try #require(DataMatrixText.codewords(for: latin)).codewords == expected)
    }

    @Test func dataMatrixSizes() throws {
        // Every size holds what it should: its regions' modules are its codewords' bits, and four left over in some.
        #expect(DataMatrix.sizes.map(\.modules) == [10, 12, 14, 16, 18, 20, 22, 24, 26, 32, 36, 40, 44, 48, 52, 64, 72, 80, 88, 96, 104,
                                                    120, 132, 144])
        for size in DataMatrix.sizes {
            let spare = size.dataModules * size.dataModules - (size.dataCodewords + size.correctionCodewords) * 8
            #expect(spare == 0 || spare == 4, "\(size.modules)")
            let most = String(repeating: "7", count: size.dataCodewords * 2)
            #expect(try symbol(most, .dataMatrix).columns == size.modules)
        }
        #expect(BarcodeProbe.error(String(repeating: "7", count: 3117), as: .dataMatrix) == .tooLong(.dataMatrix))
    }

    // MARK: PDF417

    @Test(arguments: ["000123", "Ana Silva;Example Works;000123", "日本語 Привет", String(repeating: "Name: Ana Silva; ", count: 30),
                      String(repeating: "日本語 ", count: 60)])
    func pdf417IsAStripOfStackedRows(value: String) throws {
        let code = try symbol(value, .pdf417)
        #expect(code.moduleHeight == 3 && code.rows >= 3 && code.rows <= 90)
        // Start and stop patterns and row numbers take 69 modules, and each column of codewords 17.
        let columns = (code.columns - 69) / 17
        #expect(code.columns == columns * 17 + 69 && columns >= 1)
        // As near three to one as whole columns come: one more or fewer changes little in a large code and a lot in a small one.
        let shape = Double(code.columns) / (Double(code.rows) * 3)
        #expect(shape > 1.9 && shape < 5, "\(shape)")
        // Every row starts and stops with the same bars, and no two rows next to each other are alike.
        for row in 0..<code.rows {
            let modules = (0..<code.columns).map { code[$0, row] ? "1" : "0" }.joined()
            #expect(modules.hasPrefix("11111111010101000") && modules.hasSuffix("111111101000101001"))
        }
        #expect((1..<code.rows).allSatisfy { row in (0..<code.columns).contains { code[$0, row] != code[$0, row - 1] } })
    }

    @Test func pdf417Correction() {
        // A published worked example: "PDF417" at level 1.
        #expect(PDF417Text.correction(for: [5, 453, 178, 121, 239], level: 1) == [452, 327, 657, 619])
    }
}

/// Widths as modules.
enum BarRowText {
    static func bits(_ widths: [Int]) -> String {
        var row = BarRow()
        row.append(widths)
        return String(row.modules.map { $0 ? "1" : "0" })
    }
}
