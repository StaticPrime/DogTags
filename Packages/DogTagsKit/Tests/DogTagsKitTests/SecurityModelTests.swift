import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// What the security layers, looks and signatures keep in a file, and what merging makes of them.
struct SecurityModelTests {
    private static let name = DataField(name: "Full Name"), number = DataField(name: "ID Number"), expires = DataField(name: "Expires", kind: .date)
    private static let photo = DataField(name: "Photo", kind: .picture)
    private static let ana = BadgeRecord(values: [name.id: "Ana Silva", number.id: "A-1042", expires.id: "2027-06-30"])
    private static let key = SigningKeyID(rawValue: "3f2a91c05d7e8b46")

    private func trip<Value: Codable>(_ value: Value) throws -> Value {
        try JSONDecoder().decode(Value.self, from: try JSONEncoder().encode(value))
    }

    private func layer(_ content: LayerContent) -> Layer {
        Layer(name: "Layer", content: content, placement: Placement(x: 5, y: 5, width: 40, height: 20))
    }

    private func design(_ contents: [LayerContent]) -> BadgeDesign {
        var design = BadgeDesign.blank()
        design.data = BadgeData(fields: [Self.name, Self.number, Self.expires, Self.photo], records: [Self.ana])
        design.front.layers = contents.map(layer)
        return design
    }

    // MARK: Files

    @Test(arguments: PatternKind.allCases)
    func patternsAreKept(_ kind: PatternKind) throws {
        let ink = Fill.linearGradient(Gradient(from: .black, to: RGBAColor(red: 1, green: 0.5, blue: 0)))
        let pattern = PatternContent(kind: kind, ink: ink, lineWidth: 0.4, spacing: 1.25, depth: 0.75, repeats: 17, angle: 40, seed: -9, string: "{ID Number} é")
        #expect(try trip(layer(.pattern(pattern))).pattern == pattern)
        #expect(try trip(PatternContent(kind: kind)) == PatternContent(kind: kind))
        #expect(!kind.title.isEmpty && !kind.symbolName.isEmpty)
    }

    @Test(arguments: MicrotextPath.allCases)
    func microtextIsKept(_ path: MicrotextPath) throws {
        let microtext = MicrotextContent(string: "{Full Name}", path: path, font: FontSpec.bold.withSize(2.5), color: RGBAColor(white: 0.3), separator: " / ",
                                         lineSpacing: 1.4, cornerRadius: 3.5, waves: 6)
        #expect(try trip(layer(.microtext(microtext))).microtext == microtext)
    }

    @Test func looksAndHologramsAreKept() throws {
        let look = PictureLook(tone: .tinted, tint: RGBAColor(red: 0.5, green: 0.25, blue: 0), contrast: -0.5, edgeFade: 0.25)
        #expect(try trip(look) == look)
        #expect(PictureLook.plain.isPlain && !PictureLook.ghost.isPlain)
        let placeholder = PlaceholderContent(kind: .photo, field: Self.photo.id, look: look)
        #expect(try trip(layer(.placeholder(placeholder))).placeholder?.look == look)
        for palette in IridescencePalette.allCases {
            for texture in IridescenceTexture.allCases {
                let fill = Fill.iridescent(Iridescence(palette: palette, texture: texture, angle: 75, bands: 4, strength: 0.25, seed: 12))
                #expect(try trip(fill) == fill)
            }
        }
    }

    /// Files from before looks and signatures have neither, and still open.
    @Test func olderLayersAreAsTheyWere() throws {
        let placeholder = Data(#"{"kind":"photo","scaling":"fill","mask":"none"}"#.utf8)
        #expect(try JSONDecoder().decode(PlaceholderContent.self, from: placeholder).look.isPlain)
        let barcode = Data(#"{"symbology":"qr","value":"A-1042"}"#.utf8)
        #expect(try JSONDecoder().decode(BarcodeContent.self, from: barcode).signing == nil)
    }

    @Test func numbersFromAFileAreKeptInBounds() throws {
        let pattern = try JSONDecoder().decode(PatternContent.self, from: Data(#"{"kind":"rosette","repeats":100000,"depth":9,"lineWidth":-4,"spacing":-1}"#.utf8))
        #expect(pattern.repeats == PatternContent.repeatLimits.upperBound && pattern.depth <= 1 && pattern.lineWidth >= 0 && pattern.spacing >= 0)
        let microtext = try JSONDecoder().decode(MicrotextContent.self, from: Data(#"{"string":"A","waves":-3}"#.utf8))
        #expect(microtext.waves == MicrotextContent.waveLimits.lowerBound)
        let look = try JSONDecoder().decode(PictureLook.self, from: Data(#"{"contrast":50,"edgeFade":3}"#.utf8))
        #expect(look.contrast == 1 && look.edgeFade == 0.5)
        let shine = try JSONDecoder().decode(Iridescence.self, from: Data(#"{"bands":100000,"strength":-1}"#.utf8))
        #expect(shine.bands == Iridescence.bandLimits.upperBound && shine.strength == 0)
    }

    /// What a newer version made isn't passed off as something else.
    @Test func unknownKindsAreNotGuessedAt() {
        #expect(throws: (any Error).self) { try JSONDecoder().decode(PatternContent.self, from: Data(#"{"kind":"spirals"}"#.utf8)) }
        #expect(throws: (any Error).self) { try JSONDecoder().decode(BarcodeContent.self, from: Data(#"{"symbology":"qr","value":"A","signing":{"scheme":2}}"#.utf8)) }
    }

    // MARK: Signing

    @Test func signingIsKeptWithoutThePersonsDay() throws {
        var signing = CodeSigning(key: Self.key, keyName: "Front Desk", expires: Self.expires.id)
        signing.expiry = "2027-06-30"
        let kept = try #require(try trip(layer(.barcode(BarcodeContent(symbology: .qr, value: "{ID Number}", signing: signing)))).barcode?.signing)
        #expect(kept.key == Self.key && kept.keyName == "Front Desk" && kept.expires == Self.expires.id && kept.expiry == nil)
        #expect(Self.key.description == "3f2a 91c0 5d7e 8b46")
    }

    /// A code that's to expire doesn't come out good forever because what says when can't be read.
    @Test func aLastDayThatCantBeReadIsNotPassedOver() throws {
        func read(_ expires: String) throws -> CodeSigning? {
            try JSONDecoder().decode(BarcodeContent.self, from: Data(#"{"symbology":"qr","value":"A","signing":{"key":"3f2a91c05d7e8b46","keyName":"Front Desk"\#(expires)}}"#.utf8)).signing
        }
        for expires in [#"{"field":"\#(Self.expires.id)","after":30}"#, #""soon""#, #""""#, "7", "[]"] {
            #expect(throws: (any Error).self, "\(expires)") { try read(#","expires":\#(expires)"#) }
        }
        #expect(try read(#","expires":"\#(Self.expires.id)""#)?.expires == Self.expires.id)
        for never in [#","expires":null"#, ""] {
            let signing = try #require(try read(never))
            #expect(signing.expires == nil)
        }
    }

    // MARK: Merging

    @Test func wordsNameFieldsWhereverTheyAre() {
        let design = design([.pattern(PatternContent(kind: .words, string: "{Full Name}")), .pattern(PatternContent(kind: .rosette, string: "{Full Name}")),
                             .microtext(MicrotextContent(string: "{Full Name} {ID Number}")),
                             .barcode(BarcodeContent(symbology: .qr, value: "{ID Number}", signing: CodeSigning(key: Self.key, keyName: "", expires: Self.expires.id)))])
        let merged = design.merged(with: Self.ana).front.layers
        #expect(merged[0].pattern?.string == "Ana Silva")
        #expect(merged[2].microtext?.string == "Ana Silva A-1042")
        #expect(merged[3].barcode?.value == "A-1042" && merged[3].barcode?.signing?.expiry == "2027-06-30")
        #expect(design.layerUses(of: Self.name.id).count == 2)
        #expect(design.layerUses(of: Self.expires.id).count == 1)
    }

    @Test func aGhostImageIsThePersonsPhotoToned() throws {
        let picture = RecordPicture(asset: AssetID(rawValue: "a"), pixelWidth: 300, pixelHeight: 400)
        var ana = Self.ana
        ana.pictures[Self.photo.id] = picture
        let design = design([.placeholder(PlaceholderContent(kind: .photo, field: Self.photo.id)),
                             .placeholder(PlaceholderContent(kind: .photo, field: Self.photo.id, look: .ghost))])
        let merged = design.merged(with: ana).front.layers
        #expect(merged[0].image?.asset == merged[1].image?.asset)
        #expect(merged[0].image?.look == .plain && merged[1].image?.look == .ghost)
    }
}
