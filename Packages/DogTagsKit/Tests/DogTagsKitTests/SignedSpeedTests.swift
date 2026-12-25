import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// How long 1,000 signed badges take. Debug builds are many times slower, so only release builds are timed.
@Suite(.serialized) struct SignedSpeedTests {
    #if DEBUG
    private static let count = 50, isTimed = false
    #else
    private static let count = 1_000, isTimed = true
    #endif

    private func time(_ name: String, under limit: Double, _ work: () throws -> Void) rethrows {
        let seconds = try WorkTimer.seconds(work)
        guard Self.isTimed else { return }
        print("SignedSpeed: \(name) \((seconds * 10_000).rounded() / 10) ms")
        #expect(seconds < limit, "\(name) took \(seconds) seconds")
    }

    @Test(arguments: [Symbology.qr, .aztec, .dataMatrix, .pdf417]) func preparingAndPrinting(_ symbology: Symbology) throws {
        let keyring = try SigningSamples.keyring(), context = RecordSamples.context()
        let name = DataField(name: "Full Name"), number = DataField(name: "ID Number"), expires = DataField(name: "Expires", kind: .date)
        let people = (0..<Self.count).map { BadgeRecord(values: [name.id: "Ana Silva", number.id: "E-\(100_000 + $0)", expires.id: "2027-06-30"]) }
        let barcode = BarcodeContent(symbology: symbology, value: "{ID Number}", signing: CodeSigning(key: SigningSamples.id, keyName: "Front Desk", expires: expires.id))
        var design = BadgeDesign.blank()
        design.data = BadgeData(fields: [name, number, expires], records: people)
        design.front.layers = [Layer(name: "Code", content: .barcode(barcode), placement: Placement(x: 5, y: 5, width: symbology == .pdf417 ? 74 : 24, height: 24))]

        try time("\(symbology), signing", under: 0.5) { for person in people { _ = try design.data.barcode(barcode, for: person, context: context).encodedValue(with: keyring) } }
        #expect(keyring.signedCount == Self.count)
        time("\(symbology), looking for problems", under: 2) {
            #expect(people.allSatisfy { design.problems(for: $0, context: context, dotsPerInch: 300, keyring: keyring).isEmpty })
        }
        var options = RenderOptions.print
        options.keyring = keyring
        time("\(symbology), drawing at 300 dpi", under: 4) {
            for person in people { _ = CardRenderer.image(of: .front, in: design.merged(with: person, context: context), assets: AssetStore(), dpi: 300, options: options) }
        }
        let shown = design.merged(with: people[0], context: context)
        options = .screen
        options.keyring = keyring
        time("\(symbology), drawing one again", under: 4) { for _ in people { _ = CardRenderer.image(of: .front, in: shown, assets: AssetStore(), dpi: 300, options: options) } }
        #expect(keyring.signedCount == Self.count, "each was signed once")
    }
}
