import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// Signed barcodes on badges, from the design to a scanner, and what happens to one that can't be signed.
struct SignedBarcodeTests {
    private static let name = DataField(name: "Full Name"), number = DataField(name: "ID Number"), expires = DataField(name: "Expires", kind: .date)
    private static let ana = BadgeRecord(values: [name.id: "Ana Silva", number.id: "A-1042", expires.id: "2027-06-30"])
    private static let bo = BadgeRecord(values: [name.id: "Bo Chen", number.id: "A-1043"])
    private static let chidi = BadgeRecord(values: [name.id: "Chidi Okafor", expires.id: "2027-06-30"])
    private static let data = BadgeData(fields: [name, number, expires], records: [ana, bo, chidi])
    private static let frame = CGRect(x: 5, y: 5, width: 24, height: 24)

    private let context = RecordSamples.context()

    private func barcode(_ symbology: Symbology = .qr, _ value: String = "{ID Number}", key: SigningKeyID = SigningSamples.id, named keyName: String = "Front Desk",
                         expires: FieldID? = nil, correction: ErrorCorrection = .medium) -> BarcodeContent {
        BarcodeContent(symbology: symbology, value: value, correction: correction, signing: CodeSigning(key: key, keyName: keyName, expires: expires))
    }

    private func design(_ barcode: BarcodeContent, in frame: CGRect = frame, channel: PrintChannel = .color) -> BadgeDesign {
        var design = BadgeDesign.blank()
        design.data = Self.data
        design.front.layers = [Layer(name: "Code", content: .barcode(barcode), placement: Placement(frame: frame), channel: channel)]
        return design
    }

    private func image(_ design: BadgeDesign, _ keyring: SigningKeyring, onScreen: Bool = false) throws -> CGImage {
        var options = onScreen ? RenderOptions.screen : .print
        options.keyring = keyring
        return try #require(BarcodeProbe.image(design, options: options))
    }

    private func scan(_ image: CGImage, _ symbology: Symbology = .qr, near frame: CGRect = frame) -> String? {
        BarcodeProbe.scan(image, near: frame, dpi: 300, for: symbology.visionKind)
    }

    /// What's found by scanning a design as it prints, and checking it on another Mac that has only the public key.
    private func found(_ design: BadgeDesign, _ keyring: SigningKeyring, _ symbology: Symbology = .qr, near frame: CGRect = frame, on date: Date = SigningSamples.today) throws -> String {
        let checks = SigningKeyring()
        for key in keyring.keys { try checks.add(publicKey: key.publicKey, name: key.name) }
        guard let text = scan(try image(design, keyring), symbology, near: frame) else { return "nothing" }
        return checks.check(text, on: date, in: SigningSamples.greenwich).summary
    }

    // MARK: From the design to a scanner

    @Test(arguments: [Symbology.qr, .aztec, .dataMatrix, .pdf417]) func aSignedBadgeIsGenuine(_ symbology: Symbology) throws {
        let keyring = try SigningSamples.keyring(), frame = symbology == .pdf417 ? CGRect(x: 5, y: 5, width: 74, height: 24) : Self.frame
        let everlasting = design(barcode(symbology), in: frame).merged(with: Self.ana, context: context)
        #expect(try found(everlasting, keyring, symbology, near: frame) == "genuine A-1042 -")
        let expiring = design(barcode(symbology, "{ID Number};{Full Name} é", expires: Self.expires.id), in: frame).merged(with: Self.ana, context: context)
        #expect(try found(expiring, keyring, symbology, near: frame) == "genuine A-1042;Ana Silva é 2027-06-30")
        #expect(try found(expiring, keyring, symbology, near: frame, on: try Date("2027-07-01T00:00:00Z", strategy: .iso8601)) == "expired A-1042;Ana Silva é 2027-06-30")
        // Told apart from a code that anyone could make, and from one signed with a key nobody here knows.
        var plain = everlasting
        plain.front.layers[0].barcode?.signing = nil
        #expect(try found(plain, keyring, symbology, near: frame) == "not signed A-1042")
        #expect(SigningKeyring().check(try #require(scan(try image(expiring, keyring), symbology, near: frame))).summary == "unknown A-1042;Ana Silva é 2027-06-30")
    }

    @Test(arguments: ErrorCorrection.allCases) func everyCorrectionScans(_ correction: ErrorCorrection) throws {
        let keyring = try SigningSamples.keyring()
        #expect(try found(design(barcode(correction: correction)).merged(with: Self.ana, context: context), keyring) == "genuine A-1042 -")
    }

    /// A code someone changed prints and scans like any other, and doesn't pass.
    @Test func aChangedCodeIsForged() throws {
        let keyring = try SigningSamples.keyring()
        let bytes = try #require(Base45.decode(SigningSamples.numberText.utf8.dropFirst(4)))
        let changed = try SignedCode(key: SigningSamples.id, value: "A-1043", expiry: "2027-06-30").unsignedBytes()
        let forged = BarcodeContent(symbology: .qr, value: SignedCode.text(changed, signature: bytes.suffix(64)))
        #expect(try found(design(forged), keyring) == "forged A-1043 2027-06-30")
        #expect(try found(design(BarcodeContent(symbology: .qr, value: "DT1:NOT A CODE")), keyring) == "unreadable")
    }

    /// The page a card printer is sent, its bars in resin black.
    @Test func codesOnTheResinPanelAreSignedToo() throws {
        // Pages are drawn with the keyring everything shares, so the key is there for as long as this takes.
        let key = SigningKeyring.shared.makeKey(named: "For a test")
        defer { SigningKeyring.shared.remove(key.id) }
        for channel in [PrintChannel.resinBlack, .color] {
            let merged = design(barcode(key: key.id, expires: Self.expires.id), channel: channel).merged(with: Self.ana, context: context)
            let raster = CardRaster(card: merged.size, dotsPerInch: 300), plan = CardPlan(dotsPerInch: 300, front: [.color, .resinBlack, .overlay], back: [.resinBlack])
            let page = try #require(CardComposer.page(.front, of: merged, assets: AssetStore(), plan: plan, raster: raster))
            #expect(SigningKeyring.shared.check(try #require(scan(page)), on: SigningSamples.today).summary == "genuine A-1042 2027-06-30")
            // Without the key, nothing at all is printed there, not even the background.
            var missing = merged
            missing.front.layers[0].barcode?.signing?.key = SigningSamples.id
            missing.front.background = .solid(RGBAColor(red: 0.5, green: 0.8, blue: 0.5))
            var blank = missing
            blank.front.layers = []
            let empty = try #require(CardComposer.page(.front, of: missing, assets: AssetStore(), plan: plan, raster: raster))
            let background = try #require(CardComposer.page(.front, of: blank, assets: AssetStore(), plan: plan, raster: raster))
            #expect(empty.dataProvider?.data == background.dataProvider?.data)
        }
    }

    // MARK: What a barcode holds

    @Test func whatABarcodeHolds() throws {
        let keyring = try SigningSamples.keyring()
        #expect(try BarcodeContent(symbology: .code128, value: "A-1042").encodedValue(with: keyring) == "A-1042")
        #expect(try BarcodeContent(symbology: .qr, value: "").encodedValue(with: keyring) == "")
        let signed = barcode(value: "A-1042"), text = try signed.encodedValue(with: keyring)
        #expect(keyring.check(text).summary == "genuine A-1042 -")
        #expect(try signed.encodedValue(with: keyring) == text, "the same however often it's asked")
        for symbology in Symbology.allCases {
            #expect(symbology.canBeSigned == [.qr, .aztec, .pdf417, .dataMatrix].contains(symbology))
            let barcode = barcode(symbology, "A-1042")
            if symbology.canBeSigned {
                #expect(try barcode.encodedValue(with: keyring) == text)
            } else {
                #expect(throws: BarcodeError.cannotSign(.kind(symbology))) { try barcode.encodedValue(with: keyring) }
            }
        }
        #expect(throws: BarcodeError.empty) { try barcode(value: "").encodedValue(with: keyring) }
        #expect(throws: BarcodeError.empty) { try barcode(value: "").encodedValue(with: SigningKeyring()) }
        #expect(throws: BarcodeError.tooLong(.aztec)) { try barcode(.aztec, String(repeating: "é", count: 1_400)).encodedValue(with: keyring) }
    }

    private func barcode(value: String) -> BarcodeContent { barcode(.qr, value) }

    @Test func theDayACodeExpires() throws {
        let keyring = try SigningSamples.keyring(), template = barcode(expires: Self.expires.id)
        func held(_ record: BadgeRecord) throws -> String { keyring.check(try Self.data.barcode(template, for: record, context: context).encodedValue(with: keyring), on: SigningSamples.today).summary }
        #expect(try held(Self.ana) == "genuine A-1042 2027-06-30")
        // Never a code that's good forever for someone whose day isn't there.
        #expect(throws: BarcodeError.cannotSign(.noExpiry)) { try held(Self.bo) }
        var wrong = Self.ana
        wrong[Self.expires.id] = "1987-06-30"
        #expect(throws: BarcodeError.cannotSign(.expiryOutOfRange("1987-06-30"))) { try held(wrong) }
        // Nor when the field is gone, or was never one for dates.
        let removed = design(template).removingField(Self.expires.id).merged(with: Self.ana, context: context)
        #expect(removed.front.layers[0].barcode?.signing?.expiry == "")
        #expect(throws: BarcodeError.cannotSign(.noExpiry)) { try #require(removed.front.layers[0].barcode).encodedValue(with: keyring) }
        #expect(throws: BarcodeError.cannotSign(.noExpiry)) { try Self.data.barcode(barcode(expires: Self.name.id), for: Self.ana, context: context).encodedValue(with: keyring) }
        // The design itself has nobody's day yet, and its code is no good, but as long as theirs.
        let unmerged = try barcode(.qr, "A-1042", expires: Self.expires.id).encodedValue(with: keyring)
        #expect(keyring.check(unmerged).summary == "expired A-1042 2000-01-02")
        #expect(try unmerged.count == Self.data.barcode(template, for: Self.ana, context: context).encodedValue(with: keyring).count)
        // The same as on the merged card.
        #expect(Self.data.barcode(template, for: Self.ana, context: context) == design(template).merged(with: Self.ana, context: context).front.layers[0].barcode)
    }

    // MARK: Codes that can't be signed

    @Test func theBareValueIsNeverDrawn() throws {
        let checks = SigningKeyring()
        try checks.add(publicKey: SigningSamples.publicKey, name: "Front Desk")
        let signs = try SigningSamples.keyring()
        let cases: [(BarcodeContent, BadgeRecord, SigningKeyring)] = [
            (barcode(), Self.ana, SigningKeyring()), (barcode(), Self.ana, checks), (barcode(.qr, "A-1042"), Self.ana, SigningKeyring()),
            (barcode(expires: Self.expires.id), Self.bo, signs), (barcode(), Self.chidi, signs), (barcode(key: SigningKeyID(rawValue: "")), Self.ana, signs),
        ]
        for (barcode, record, keyring) in cases {
            let merged = design(barcode).merged(with: record, context: context)
            let printed = try image(merged, keyring)
            #expect(scan(printed) == nil)
            var blank = merged
            blank.front.layers = []
            #expect(printed.dataProvider?.data == (try image(blank, keyring)).dataProvider?.data, "its place is left empty")
            // On screen there's the mark of a code that can't be made, and not an empty place.
            let shown = try image(merged, keyring, onScreen: true)
            #expect(scan(shown) == nil && shown.dataProvider?.data != printed.dataProvider?.data)
        }
        // A row of bars, which has no room for a signature.
        let bars = design(barcode(.code128), in: CGRect(x: 5, y: 5, width: 50, height: 12)).merged(with: Self.ana, context: context)
        #expect(scan(try image(bars, signs), .code128, near: bars.front.layers[0].placement.frame) == nil)
        #expect(scan(try image(bars, signs, onScreen: true), .code128, near: bars.front.layers[0].placement.frame) == nil)
    }

    /// A design on screen shows what its codes will look like, without a genuine code for a number that could be somebody's.
    @Test func aDesignShowsASample() throws {
        let keyring = try SigningSamples.keyring(), template = design(barcode(expires: Self.expires.id))
        #expect(keyring.check(try #require(scan(try image(template, keyring, onScreen: true)))).summary == "expired Sample 2000-01-02")
        #expect(keyring.check(try #require(scan(try image(design(barcode()), keyring, onScreen: true)))).summary == "genuine Sample -")
        #expect(scan(try image(template, SigningKeyring(), onScreen: true)) == nil)
        let unsigned = design(BarcodeContent(symbology: .qr, value: "{ID Number}"))
        #expect(scan(try image(unsigned, keyring, onScreen: true)) == BarcodeEncoder.sample(for: .qr))
        // With nothing to fill in, it's the code itself. One that should expire would be good forever, so it's past its day in a picture of
        // the design, and isn't printed by itself.
        #expect(keyring.check(try #require(scan(try image(design(barcode(.qr, "Visitor")), keyring, onScreen: true)))).summary == "genuine Visitor -")
        let fixed = design(barcode(.qr, "Visitor", expires: Self.expires.id))
        #expect(keyring.check(try #require(scan(try image(fixed, keyring, onScreen: true)))).summary == "expired Visitor 2000-01-02")
        #expect(scan(try image(fixed, keyring)) == nil)
        #expect(scan(try image(design(barcode(.qr, "Visitor")), keyring)).map { keyring.check($0).summary } == "genuine Visitor -")
    }

    @Test func drawingAgainSignsNothingNew() throws {
        let keyring = try SigningSamples.keyring(), merged = design(barcode(expires: Self.expires.id)).merged(with: Self.ana, context: context)
        let first = try image(merged, keyring)
        for _ in 0..<5 { #expect(try image(merged, keyring).dataProvider?.data == first.dataProvider?.data) }
        _ = merged.problems(for: Self.ana, context: context, dotsPerInch: 300, keyring: keyring)
        #expect(keyring.signedCount == 1)
        #expect(scan(first) == scan(try image(merged, keyring, onScreen: true)), "the screen, the check and the card have the same code")
    }

    @Test func manyThreadsDrawTheSameCard() async throws {
        let keyring = try SigningSamples.keyring(), design = design(barcode(expires: Self.expires.id))
        let people = (0..<24).map { BadgeRecord(values: [Self.number.id: "E-\($0)", Self.expires.id: "2027-06-30"]) }, context = context
        @Sendable func draw() -> [Data?] {
            var options = RenderOptions.print
            options.keyring = keyring
            return people.map { CardRenderer.pngData(of: .front, in: design.merged(with: $0, context: context), assets: AssetStore(), dpi: 300, options: options) }
        }
        let runs = await withTaskGroup(of: [Data?].self) { group in
            for _ in 0..<8 { group.addTask { draw() } }
            return await group.reduce(into: Set<[Data?]>()) { $0.insert($1) }
        }
        #expect(runs.count == 1 && runs.first?.contains(nil) == false && Set(runs.first ?? []).count == 24 && keyring.signedCount == 24)
    }

    // MARK: Being told

    private func messages(_ barcode: BarcodeContent, _ record: BadgeRecord, _ keyring: SigningKeyring) -> [String] {
        design(barcode).problems(for: record, context: context, keyring: keyring).map(\.message)
    }

    @Test func problemsSayWhatToDo() throws {
        let signs = try SigningSamples.keyring(), checks = SigningKeyring(), day = Self.expires.id
        try checks.add(publicKey: SigningSamples.publicKey, name: "Reception")
        #expect(messages(barcode(expires: day), Self.ana, signs) == [])
        let start = "Ana Silva’s QR Code can’t be signed, so it’s left off the badge.", restore = "Restore the key from its backup in File ▸ Signing Keys, or choose another for the barcode."
        #expect(messages(barcode(), Self.ana, SigningKeyring()) == ["\(start) This Mac can’t sign with the key “Front Desk”. \(restore)"])
        #expect(messages(barcode(), Self.ana, checks) == ["\(start) This Mac can’t sign with the key “Reception”. \(restore)"], "by what it's called here")
        #expect(messages(barcode(named: ""), Self.ana, SigningKeyring()) == ["\(start) This Mac can’t sign with the key it’s set to use. \(restore)"])
        #expect(messages(barcode(expires: day), Self.bo, signs) == ["Bo Chen’s QR Code can’t be signed, so it’s left off the badge. There’s no date in Expires for it to expire. Put the date right, or let the code be good forever."])
        #expect(messages(barcode(expires: FieldID()), Self.ana, signs) == ["\(start) The field with the day it expires isn’t in the badge any more. Choose another for the barcode, or let the code be good forever."])
        #expect(messages(barcode(.code39), Self.ana, signs) == ["Ana Silva’s Code 39 can’t be signed, so it’s left off the badge. Code 39 has no room for a signature. Make it a QR Code, or don’t sign it."])
        var old = Self.ana
        old[day] = "1987-06-30"
        #expect(messages(barcode(expires: day), old, signs) == ["\(start) It can’t expire on 1987-06-30: a signed code’s last day is from 2000-01-02 to 2179-06-06. Put the date right, or let the code be good forever."])
        // Without a value there's no more to say than for any barcode.
        let none = messages(barcode(expires: day), Self.chidi, signs)
        #expect(none == ["Chidi Okafor’s QR Code has no value."])
        let kinds = design(barcode()).problems(for: Self.ana, context: context, keyring: SigningKeyring()).map(\.kind)
        #expect(kinds == [.barcode(.cannotSign(.noKey("Front Desk")))])
    }

    @Test func aSignedCodeTooFineToScanIsFound() throws {
        let keyring = try SigningSamples.keyring(), small = CGRect(x: 5, y: 5, width: 8, height: 8)
        func kinds(_ barcode: BarcodeContent, in frame: CGRect) -> [RecordProblem.Kind] {
            design(barcode, in: frame).problems(for: Self.ana, context: context, dotsPerInch: 300, keyring: keyring).map(\.kind)
        }
        // The value by itself would do.
        #expect(kinds(BarcodeContent(symbology: .qr, value: "{ID Number}"), in: small) == [])
        #expect(kinds(barcode(), in: small) == [.barcodeTooFine])
        #expect(kinds(barcode(), in: Self.frame) == [])
    }

    @Test func aPrinterIsAdvisedOnWhatItWillGet() throws {
        let keyring = try SigningSamples.keyring(), profile = PrinterProfile(name: "Any Printer")
        func advice(_ design: BadgeDesign, _ keyring: SigningKeyring) -> [String] {
            design.advice(for: profile, plan: CardPlan(dotsPerInch: 300, front: [.color, .resinBlack, .overlay], back: []), turnsCards: true, keyring: keyring)
                .filter { $0.kind == .cannotSign || $0.kind == .tooFine }.map(\.message)
        }
        let merged = design(barcode(expires: Self.expires.id)).merged(with: Self.ana, context: context)
        #expect(advice(merged, keyring) == [])
        #expect(advice(merged, SigningKeyring()) == ["“Code” can’t be signed, so its place is left empty. This Mac can’t sign with the key “Front Desk”. Restore the key from its backup in File ▸ Signing Keys, or choose another for the barcode."])
        // The design printed by itself.
        #expect(advice(design(barcode(expires: Self.expires.id)), keyring) == ["“Code” can’t be signed, so its place is left empty. The day it expires comes from a person’s record, and the design by itself has none."])
        #expect(advice(design(barcode(.qr, "Visitor")), keyring) == [])
        // Which is also said without a printer in mind.
        #expect(design(barcode(expires: Self.expires.id)).unsignedCodes(keyring: keyring).map(\.message) == advice(design(barcode(expires: Self.expires.id)), keyring))
        #expect(design(barcode()).unsignedCodes(on: [.front], keyring: SigningKeyring()).count == 1 && design(barcode()).unsignedCodes(on: [.back], keyring: SigningKeyring()).isEmpty)
        #expect(design(barcode()).unsignedCodes(keyring: keyring).isEmpty)
        // And not of a layer that isn't printed.
        var hidden = design(barcode())
        hidden.front.layers[0].isHidden = true
        #expect(hidden.unsignedCodes(keyring: SigningKeyring()).isEmpty)
        let fine = advice(design(barcode(.qr, "Visitor"), in: CGRect(x: 5, y: 5, width: 8, height: 8)), keyring)
        #expect(fine.count == 1 && fine[0].contains("too fine"))
        #expect(advice(design(BarcodeContent(symbology: .qr, value: "Visitor"), in: CGRect(x: 5, y: 5, width: 8, height: 8)), keyring) == [])
    }

    /// A design printed or exported by itself is asked about first when a code on it that's to be signed won't be there, whatever the reason. A
    /// value can fit in the symbol by itself and not with its signature.
    @Test func aSignedCodeThatCantBeMadeIsSaidOfTheDesignItself() throws {
        let keyring = try SigningSamples.keyring(), profile = PrinterProfile(name: "Any Printer")
        func said(_ barcode: BarcodeContent) -> [String] {
            let design = design(barcode), codes = design.unsignedCodes(keyring: keyring)
            let advice = design.advice(for: profile, plan: CardPlan(dotsPerInch: 300, front: [.color, .resinBlack, .overlay], back: []), turnsCards: true, keyring: keyring)
            #expect(codes.allSatisfy { $0.kind == .cannotSign && $0.side == .front && $0.layer == design.front.layers[0].id })
            #expect(advice.filter { $0.kind == .cannotSign } == codes)
            // It's said just when the place is left empty.
            var options = RenderOptions.print
            options.keyring = keyring
            let drawn = RenderProbe.render(design, options: options), blank = RenderProbe.render(BadgeDesign(stock: design.stock, orientation: design.orientation), options: options)
            let isEmpty = drawn?.darkPixels(in: Self.frame) == blank?.darkPixels(in: Self.frame)
            #expect(isEmpty == !codes.isEmpty, "\(barcode.symbology)")
            return codes.map(\.message)
        }
        for (symbology, count) in [(Symbology.dataMatrix, 1_700), (.pdf417, 1_000), (.aztec, 2_100)] {
            let value = String(String(repeating: "Valid at the North Gate until 17:30, with a photo. ", count: 50).prefix(count))
            #expect(throws: Never.self) { try BarcodeEncoder.encode(value, as: symbology) }
            #expect(said(barcode(symbology, value)) == ["“Code” can’t be made, so its place is left empty. The value is too long for \(symbology.title)."])
            #expect(said(barcode(symbology, "Visitor")) == [])
        }
        #expect(said(barcode(.qr, String(repeating: "A", count: 5_000))) == ["“Code” can’t be made, so its place is left empty. The value is too long for QR Code."])
        #expect(said(barcode(.qr, "")) == ["“Code” has no value, so its place is left empty."])
        #expect(said(barcode(.code39, "Visitor")) == ["“Code” can’t be signed, so its place is left empty. Code 39 has no room for a signature. Make it a QR Code, or don’t sign it."])
    }

    // MARK: Size and everyone's

    @Test func aNewSignedCodeIsSizedForItsSignature() throws {
        let keyring = try SigningSamples.keyring(), space = CGSize(width: 80, height: 48)
        for symbology in Symbology.allCases where symbology.canBeSigned {
            let signed = barcode(symbology), size = signed.usualSize(for: "A-1042", within: space, keyring: keyring)
            let plain = BarcodeContent(symbology: symbology).usualSize(for: "A-1042", within: space)
            // An Aztec code this long still fits the size that small codes are given.
            #expect(size.width > plain.width || symbology == .aztec && size == plain, "\(symbology)")
            #expect(try signed.moduleWidth(for: "A-1042", in: size, keyring: keyring) >= BarcodeContent.finestModule, "\(symbology)")
            // Without the key it's given the same room, or nearly.
            let unsigned = signed.usualSize(for: "A-1042", within: space, keyring: SigningKeyring())
            #expect(abs(unsigned.width - size.width) <= size.width * 0.15, "\(symbology)")
        }
        #expect(throws: BarcodeError.cannotSign(.noKey("Front Desk"))) { try barcode().moduleWidth(for: "A-1042", in: space, keyring: SigningKeyring()) }
        // A kind that can't be signed is sized as it always was.
        #expect(barcode(.code128).usualSize(for: "A-1042", within: space, keyring: keyring).height == 12)
    }

    @Test func aReportCountsWhoseCantBeSigned() throws {
        let keyring = try SigningSamples.keyring(), size = Self.frame.size
        let report = try #require(BarcodeReport(barcode(expires: Self.expires.id), size: size, data: Self.data, context: context, keyring: keyring))
        #expect(report.count == 3 && report.failures == 2 && report.fine == 0)
        #expect(report.firstFailure?.title == "Bo Chen" && report.firstFailure?.reason == "There’s no date for it to expire.")
        let locked = try #require(BarcodeReport(barcode(), size: size, data: Self.data, context: context, keyring: SigningKeyring()))
        #expect(locked.failures == 3 && locked.firstFailure?.reason == "This Mac can’t sign with the key “Front Desk”.")
        // Two people with one number, only one of whom has a day.
        var same = Self.data
        same.records[1][Self.number.id] = "A-1042"
        #expect(BarcodeReport(barcode(expires: Self.expires.id), size: size, data: same, context: context, keyring: keyring)?.failures == 2)
        #expect(BarcodeReport(barcode(), size: CGSize(width: 8, height: 8), data: Self.data, context: context, keyring: keyring)?.fine == 2)
    }

    // MARK: Secrets

    @Test func aBadgesFileHasNothingOfTheKey() throws {
        let keyring = try SigningSamples.keyring(), design = design(barcode(expires: Self.expires.id))
        let merged = design.merged(with: Self.ana, context: context)
        _ = try image(merged, keyring)
        let text = String(decoding: try JSONEncoder().encode(design) + JSONEncoder().encode(merged), as: UTF8.self) + "\(merged)"
        #expect(text.contains(SigningSamples.id.rawValue) && text.contains("Front Desk"))
        #expect(SigningSamples.traces(of: SigningSamples.privateKey, in: text) == [])
        // Nor the day it was merged with.
        #expect(!String(decoding: try JSONEncoder().encode(merged.front.layers), as: UTF8.self).contains("2027-06-30"))
    }
}
