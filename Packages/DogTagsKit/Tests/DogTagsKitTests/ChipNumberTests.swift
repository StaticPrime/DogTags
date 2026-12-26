import Foundation
import Testing
@testable import DogTagsKit

/// A chip's number as door systems write it, and as people's records keep it.
@Suite struct ChipNumberTests {
    private func all(_ bytes: [UInt8]) -> [String] { ChipNumberFormat.allCases.map { $0.text(for: Data(bytes)) } }

    @Test func itsWrittenFourWays() {
        #expect(ChipNumberFormat.allCases == [.hex, .hexReversed, .decimal, .decimalReversed])
        #expect(all([0x04, 0xA2, 0xB3, 0xC4]) == ["04A2B3C4", "C4B3A204", "77771716", "3300106756"])
        #expect(all([0x04, 0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6]) == ["04A1B2C3D4E5F6", "F6E5D4C3B2A104", "1303689068602870", "69495546249912580"])
        #expect(all([0, 0, 1]) == ["000001", "010000", "1", "65536"])
        #expect(all([]) == ["", "", "", ""] && all([0, 0]) == ["0000", "0000", "0", "0"])
    }

    /// Longer than any number a Mac counts with.
    @Test func itCanBeAnyLength() {
        #expect(all([UInt8](repeating: 0xFF, count: 10))[2] == "1208925819614629174706175")
        #expect(all([1] + [UInt8](repeating: 0, count: 16))[2] == "340282366920938463463374607431768211456")
        #expect(all([UInt8](repeating: 0xFF, count: 4_000))[2].count == 9_633)
        // In the middle of a number, zeros stay.
        #expect(ChipNumberFormat.decimal.text(for: Data([0x3B, 0x9A, 0xCA, 0x07])) == "1000000007")
        // Bytes from the middle of others.
        #expect(ChipNumberFormat.hexReversed.text(for: Data([9, 9, 1, 2]).dropFirst(2)) == "0201")
    }

    private func design(_ kind: FieldKind = .text, _ values: [String] = ["", ""], format: ChipNumberFormat = .hex) -> BadgeDesign {
        let fields = [DataField(name: "Name"), DataField(name: "Card", kind: kind)]
        return BadgeDesign(data: RecordSamples.data(fields, zip(["Ana", "Bo"], values).map { [$0, $1] }), chip: ChipRecipe(numberField: fields[1].id, numberFormat: format))
    }

    @Test func itGoesInItsFieldAsText() throws {
        let reading = ChipReading(kind: .ntag213, number: ChipSamples.number)
        for kind in [FieldKind.text, .number, .serial] {
            let design = design(kind, format: .decimal), (field, value) = try #require(design.chipNumber(from: reading))
            #expect(field == design.data.fields[1].id && value == "1303689068602870" && design.chipNumberField == design.data.fields[1])
            var filled = design
            filled.data.records[0][field] = value
            #expect(filled.data.value(of: filled.data.fields[1], in: filled.data.records[0]) == value)
        }
        for kind in [FieldKind.computed, .picture] { #expect(design(kind).chipNumber(from: reading) == nil && design(kind).chipNumberField == nil) }
        #expect(design().chipNumber(from: ChipReading(kind: .other(nil), number: nil)) == nil && BadgeDesign().chipNumber(from: reading) == nil)
        var gone = design()
        gone.data.fields.removeLast()
        #expect(gone.chipNumber(from: reading) == nil && gone.records(withNumberFrom: reading).isEmpty)
    }

    /// The same card put down for two people.
    @Test func whoHasACardIsFound() {
        let design = design(.text, ["04a1b2c3d4e5f6", ""]), reading = ChipReading(kind: .ntag213, number: ChipSamples.number)
        #expect(design.records(withNumberFrom: reading) == [design.data.records[0].id])
        #expect(design.records(withNumberFrom: ChipReading(kind: .classic1K, number: ChipSamples.shortNumber)).isEmpty)
        #expect(design.records(withNumberFrom: ChipReading(kind: .other(nil), number: nil)).isEmpty)
    }
}
