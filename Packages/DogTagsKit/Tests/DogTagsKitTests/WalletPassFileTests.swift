import CoreImage
import CryptoKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DogTagsKit

/// The files passes are.
struct WalletPassFileTests {
    typealias S = WalletSamples

    private static func file(_ pass: WalletPass? = S.pass, for record: BadgeRecord = S.ana, assets: AssetStore = AssetStore(), signer: any WalletSigning = PretendSigner(),
                             context: ValueContext = S.context) throws -> Data {
        try WalletPassFile.data(for: record, in: S.design(pass), assets: assets, signer: signer, date: Date(), context: context, keyring: SigningKeyring())
    }

    private static func json(_ pass: WalletPass, for record: BadgeRecord = S.ana, context: ValueContext = S.context) throws -> [String: Any] {
        try S.open(try file(pass, for: record, context: context)).json
    }

    private static func texts(_ json: [String: Any], _ place: String) -> [String] {
        ((json["generic"] as? [String: Any])?[place] as? [[String: Any]] ?? []).compactMap { $0["value"] as? String }
    }

    private static func size(_ file: Data?) -> [Int] {
        guard let file, let source = CGImageSourceCreateWithData(file as CFData, nil), CGImageSourceGetType(source) as String? == "public.png",
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [] }
        return [image.width, image.height]
    }

    /// macOS has two types for a pass: a folder that's one before it's packed, and the file.
    @Test(arguments: [(WalletPassFile.typeIdentifier, WalletPassFile.fileExtension), (WalletPassBundle.typeIdentifier, WalletPassBundle.fileExtension)])
    func macOSKnowsTheFilesAsFiles(identifier: String, fileExtension: String) throws {
        let type = try #require(UTType(identifier))
        #expect(type.preferredFilenameExtension == fileExtension)
        #expect(type.conforms(to: .data) && !type.conforms(to: .directory))
    }

    // MARK: The whole of one

    @Test func aPassHasAllItsParts() throws {
        var pass = S.pass, record = S.ana, assets = AssetStore()
        pass.photoField = S.photo
        pass.logo = assets.add(S.picture(width: 400, height: 100), fileExtension: "png")
        let photo = assets.add(S.picture(width: 300, height: 400), fileExtension: "png")
        record.pictures[S.photo] = RecordPicture(asset: photo, pixelWidth: 300, pixelHeight: 400)
        let made = try S.certificates(), file = try Self.file(pass, for: record, assets: assets, signer: try S.signer()), (files, json) = try S.open(file)
        let pictures = ["icon", "logo", "thumbnail"].flatMap { name in ["\(name).png", "\(name)@2x.png", "\(name)@3x.png"] }
        #expect(Set(files.keys) == Set(pictures + ["pass.json", "manifest.json", "signature"]))

        // The manifest has the SHA-1 of everything else, and is what's signed.
        let manifest = try #require(files["manifest.json"]), sums = try #require(try JSONSerialization.jsonObject(with: manifest) as? [String: String])
        #expect(Set(sums.keys) == Set(pictures + ["pass.json"]))
        for (name, sum) in sums { #expect(Insecure.SHA1.hash(data: try #require(files[name])).map { String(format: "%02x", $0) }.joined() == sum, "\(name)") }

        // The tools that come with macOS take it apart, and find the signature good.
        let folder = try S.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try file.write(to: folder.appendingPathComponent("ana.pkpass"))
        try made.root.write(to: folder.appendingPathComponent("root.pem"))
        _ = try S.run("/usr/bin/unzip", ["-q", "ana.pkpass", "-d", "pass"], in: folder)
        for (name, data) in files { #expect(try Data(contentsOf: folder.appendingPathComponent("pass/\(name)")) == data) }
        let checked = try S.openssl(["cms", "-verify", "-binary", "-inform", "der", "-in", "pass/signature", "-content", "pass/manifest.json", "-CAfile", "root.pem", "-purpose", "any"], in: folder)
        #expect(checked == manifest)
        #expect(json["passTypeIdentifier"] as? String == S.passType && json["teamIdentifier"] as? String == S.team)
    }

    @Test func itSaysWhatItShould() throws {
        let json = try Self.json(S.pass)
        #expect(Set(json.keys) == ["formatVersion", "passTypeIdentifier", "teamIdentifier", "serialNumber", "organizationName", "description", "logoText", "backgroundColor",
                                   "foregroundColor", "labelColor", "expirationDate", "sharingProhibited", "barcodes", "generic"])
        #expect(json["formatVersion"] as? Int == 1 && json["serialNumber"] as? String == S.ana.id.uuidString)
        #expect(json["organizationName"] as? String == "Harbor Museum" && json["description"] as? String == "Staff badge" && json["logoText"] as? String == "Harbor")
        #expect(json["backgroundColor"] as? String == "rgb(18, 58, 107)" && json["foregroundColor"] as? String == "rgb(255, 255, 255)" && json["labelColor"] as? String == "rgb(192, 208, 224)")
        #expect(json["expirationDate"] as? String == "2027-06-30T23:59:59+00:00" && json["sharingProhibited"] as? Bool == true)
        #expect(json["barcodes"] as? [[String: String]] == [["format": "PKBarcodeFormatQR", "message": "000123", "messageEncoding": "iso-8859-1", "altText": "000123"]])
        let generic = try #require(json["generic"] as? [String: [[String: String]]])
        #expect(generic == [
            "primaryFields": [["key": "main1", "label": "Name", "value": "Ana Silva"]],
            "secondaryFields": [["key": "below1", "label": "Title", "value": "Curator"], ["key": "below2", "label": "Room", "value": "Room 12"]],
            "auxiliaryFields": [["key": "bottom1", "label": "Expires", "value": "06/2027"]],
            "backFields": [["key": "back1", "label": "Found it?", "value": "Please bring it to the front desk.\nThank you."]],
        ])
    }

    /// The same person and badge make the same file, but for the signature.
    @Test func itIsTheSameEachTime() throws {
        #expect(try Self.file() == Self.file())
        let one = try S.open(try Self.file(signer: try S.signer("curve"))).files, two = try S.open(try Self.file(signer: try S.signer("curve"))).files
        #expect(one.filter { $0.key != "signature" } == two.filter { $0.key != "signature" })
    }

    // MARK: Words

    @Test func whatIsEmptyIsLeftOff() throws {
        var pass = WalletPass(organization: "Harbor Museum", entries: [WalletEntry(place: .main, words: "{Full Name}"), WalletEntry(place: .below, label: "Title", words: "{Job Title}")],
                              canBeShared: true)
        var json = try Self.json(pass, for: S.record("Bo Chen"))
        #expect(Set(json.keys) == ["formatVersion", "passTypeIdentifier", "teamIdentifier", "serialNumber", "organizationName", "description", "backgroundColor", "foregroundColor",
                                   "labelColor", "sharingProhibited", "generic"])
        #expect(json["description"] as? String == "Harbor Museum" && json["sharingProhibited"] as? Bool == false)
        #expect(json["generic"] as? [String: [[String: String]]] == ["primaryFields": [["key": "main1", "value": "Bo Chen"]]])
        pass.title = "Harbor"
        json = try Self.json(pass, for: S.record())
        #expect(json["description"] as? String == "Harbor" && (json["generic"] as? [String: Any])?.isEmpty == true)
    }

    @Test func whatThereIsNoRoomForStaysOut() throws {
        var pass = S.pass
        pass.entries = (1...6).map { WalletEntry(place: .below, words: "\($0)") } + [WalletEntry(place: .bottom, words: "7")]
        let json = try Self.json(pass)
        #expect(Self.texts(json, "secondaryFields") == ["1", "2", "3", "4"] && Self.texts(json, "auxiliaryFields").isEmpty)
        pass.code?.kind = .pdf417
        #expect(Self.texts(try Self.json(pass), "auxiliaryFields") == ["7"])
    }

    @Test func machinesCharactersAreTakenOut() throws {
        var pass = S.pass
        pass.organization = " Harbor\r\nMuseum\u{0} "
        pass.entries = [WalletEntry(place: .main, label: "Na\u{7}me", words: "Ana\n\u{1B}[1mSilva"), WalletEntry(place: .back, words: "One\r\nTwo\tthree\u{0}\n\nFour\n")]
        let json = try Self.json(pass)
        #expect(json["organizationName"] as? String == "Harbor Museum" && Self.texts(json, "primaryFields") == ["Ana [1mSilva"])
        #expect(Self.texts(json, "backFields") == ["One\nTwo three\n\nFour"])
        // Line breaks of other kinds don't run words together, and what has nothing else in it is as good as empty.
        pass.entries = [WalletEntry(place: .main, words: "\u{7} \u{0}"), WalletEntry(place: .main, words: "Pier 3\u{0B}Harbor\u{85}Town"), WalletEntry(place: .back, words: "One\u{0B}Two\u{2028}Three")]
        let broken = try Self.json(pass)
        #expect(Self.texts(broken, "primaryFields") == ["Pier 3 Harbor Town"] && Self.texts(broken, "backFields") == ["One\nTwo\nThree"])
    }

    @Test func codesSayHowTheyAreWritten() throws {
        func code(_ kind: WalletCode.Kind, _ words: String) throws -> [String: String] {
            var pass = S.pass
            pass.code = WalletCode(kind: kind, words: words)
            return try #require((try Self.json(pass)["barcodes"] as? [[String: String]])?.first)
        }
        #expect(try code(.qr, "A-1") == ["format": "PKBarcodeFormatQR", "message": "A-1", "messageEncoding": "iso-8859-1"])
        #expect(try code(.qr, "Zoë ÿ") == ["format": "PKBarcodeFormatQR", "message": "Zoë ÿ", "messageEncoding": "utf-8"])
        #expect(try code(.aztec, "Zoë ÿ")["messageEncoding"] == "iso-8859-1" && code(.pdf417, "Zoë ÿ")["messageEncoding"] == "iso-8859-1")
        #expect(try code(.aztec, "Łódź") == ["format": "PKBarcodeFormatAztec", "message": "Łódź", "messageEncoding": "utf-8"])
        #expect(try code(.pdf417, "漢")["format"] == "PKBarcodeFormatPDF417" && code(.pdf417, "漢")["messageEncoding"] == "utf-8")
        #expect(try code(.code128, "A-1") == ["format": "PKBarcodeFormatCode128", "message": "A-1", "messageEncoding": "iso-8859-1"])
    }

    /// Wallet draws the bytes a message is in its encoding, and nothing says which that is, so scanners have to guess it right. In Latin-1, "£12"
    /// in a QR code was taken for Japanese, and "Þór" couldn't be read at all.
    @Test(arguments: [(WalletCode.Kind.qr, "CIQRCodeGenerator"), (.aztec, "CIAztecCodeGenerator"), (.pdf417, "CIPDF417BarcodeGenerator")])
    func scannersReadAccentsInCodes(_ kind: WalletCode.Kind, _ generator: String) throws {
        let encodings = ["iso-8859-1": String.Encoding.isoLatin1, "utf-8": .utf8]
        for words in ["£12", "Þór", "Raum 3 §7", "«A»", "ÁÉÍÓÚ", "José Núñez", "Müller"] {
            var pass = S.pass
            pass.code = WalletCode(kind: kind, words: words)
            let code = try #require((try Self.json(pass)["barcodes"] as? [[String: String]])?.first)
            let encoding = try #require(encodings[code["messageEncoding"] ?? ""]), bytes = try #require(code["message"]?.data(using: encoding))
            let filter = try #require(CIFilter(name: generator, parameters: ["inputMessage": bytes])), drawn = try #require(filter.outputImage)
            let large = drawn.transformed(by: CGAffineTransform(scaleX: 8, y: 8)), frame = large.extent.insetBy(dx: -80, dy: -80)
            let image = try #require(CIContext().createCGImage(large.composited(over: CIImage(color: .white).cropped(to: frame)), from: frame))
            #expect(BarcodeProbe.scan(image, for: kind.symbology.visionKind) == [words], "\(kind) \(words)")
        }
    }

    @Test(arguments: [("Asia/Kolkata", "2027-06-30", "+05:30"), ("America/New_York", "2027-06-30", "-04:00"), ("America/New_York", "2027-12-31", "-05:00"),
                      // The clocks change in the night before, and in the night after.
                      ("Europe/Berlin", "2027-03-28", "+02:00"), ("Europe/Berlin", "2027-03-27", "+01:00"), ("Europe/Berlin", "2027-10-30", "+02:00"),
                      ("Europe/Berlin", "2027-10-31", "+01:00"),
                      // They go back at midnight, so the day's last hour comes twice; and forward, so the next day begins at one.
                      ("America/Santiago", "2027-04-03", "-04:00"), ("America/Nuuk", "2027-10-30", "-02:00"), ("America/Santiago", "2027-09-04", "-04:00"),
                      ("Africa/Cairo", "2027-10-28", "+02:00"),
                      ("Pacific/Kiritimati", "2027-01-01", "+14:00"), ("America/St_Johns", "2027-01-01", "-03:30")])
    func aPassIsGoodToTheEndOfItsLastDay(_ zone: String, _ day: String, _ offset: String) throws {
        let context = RecordSamples.context(zone: zone), text = try #require(try Self.json(S.pass, for: S.record("Bo", "", "", "7", day), context: context)["expirationDate"] as? String)
        #expect(text == "\(day)T23:59:59\(offset)")
        // The second after it is another day there.
        let end = try #require(ISO8601DateFormatter().date(from: text))
        #expect(CivilDate(end, in: context.timeZone)?.stored == day && CivilDate(end.addingTimeInterval(1), in: context.timeZone)?.stored != day)
    }

    @Test func aDateTypedInTextCounts() throws {
        #expect(try Self.json(S.pass, for: S.record("Bo", "", "", "7", "Jun 30, 2027"))["expirationDate"] as? String == "2027-06-30T23:59:59+00:00")
    }

    // MARK: When there can't be one

    @Test func itSaysWhyThereIsNone() throws {
        func error(_ pass: WalletPass?, _ record: BadgeRecord = S.ana) -> WalletPassError? {
            do { _ = try Self.file(pass, for: record) } catch { return error as? WalletPassError }
            return nil
        }
        var pass = S.pass
        #expect(error(nil) == .noPass && error(pass) == nil && error(WalletPass()) == .noOrganization)
        #expect(error(pass, S.record("Bo", "", "", "7")) == .noExpiry && error(pass, S.record("Bo", "", "", "7", "soon")) == .noExpiry)
        guard case let .badCode(empty)? = error(pass, S.record("Bo", "", "", "", "2027-01-01")) else { Issue.record("an empty code was made"); return }
        #expect(empty == "The pass’s code has nothing in it for this person.")
        pass.code = WalletCode(kind: .code128, words: "漢")
        guard case let .badCode(reason)? = error(pass) else { Issue.record("a bad code was made"); return }
        #expect(reason.contains("Code 128 can’t encode “漢”"))
        pass = S.pass
        pass.entries += [WalletEntry(place: .back, words: String(repeating: "x", count: 100_001))]
        #expect(error(pass) == .tooMuch)
    }

    @Test func aSignersErrorComesThrough() {
        struct Refusing: WalletSigning {
            let issuer = WalletIssuer(passType: "pass.x", team: "T")
            func signature(for manifest: Data, on date: Date) throws -> Data { throw WalletPassError.refused }
        }
        #expect(throws: WalletPassError.refused) { try Self.file(signer: Refusing()) }
    }

    // MARK: Pictures

    @Test func thereIsAlwaysAnIcon() throws {
        for pass in [S.pass, WalletPass(organization: "漢字", background: .clear), WalletPass(organization: "…"), WalletPass(organization: "ﬃ", logo: AssetID(rawValue: "gone.png"))] {
            let (files, _) = try S.open(try Self.file(pass, for: S.ana))
            #expect(Self.size(files["icon.png"]) == [38, 38] && Self.size(files["icon@2x.png"]) == [76, 76] && Self.size(files["icon@3x.png"]) == [114, 114])
            #expect(files["logo.png"] == nil && files["thumbnail.png"] == nil)
        }
        #expect(WalletPictures.letter(for: WalletPass(organization: "Museum", title: "“élan”")) == "É" && WalletPictures.letter(for: WalletPass(organization: "7 Harbors")) == "7")
    }

    @Test(arguments: [(400, 100, [160, 40]), (100, 100, [50, 50]), (100, 400, [13, 50]), (4000, 10, [160, 1]), (20, 10, [100, 50])])
    func logosKeepTheirProportions(_ width: Int, _ height: Int, _ size: [Int]) throws {
        var assets = AssetStore(), pass = S.pass
        pass.logo = assets.add(S.picture(width: width, height: height), fileExtension: "png")
        let files = try S.open(try Self.file(pass, assets: assets)).files
        #expect(Self.size(files["logo.png"]) == size && files["logo@3x.png"] != nil && Self.size(files["icon.png"]) == [38, 38])
    }

    /// Photos are 90 points high, and from 60 wide to square.
    @Test(arguments: [(300, 400, [68, 90]), (400, 300, [90, 90]), (100, 100, [90, 90]), (100, 900, [60, 90]), (900, 100, [90, 90])])
    func photosFitTheirPlace(_ width: Int, _ height: Int, _ size: [Int]) throws {
        let files = try photo(width: width, height: height, crop: .unit)
        #expect(Self.size(files["thumbnail.png"]) == size && Self.size(files["thumbnail@3x.png"]).max() == 270)
    }

    private func photo(width: Int, height: Int, crop: Rect) throws -> [String: Data] {
        var assets = AssetStore(), pass = S.pass, record = S.ana
        pass.photoField = S.photo
        let photo = assets.add(S.picture(width: width, height: height), fileExtension: "png")
        record.pictures[S.photo] = RecordPicture(asset: photo, pixelWidth: Double(width), pixelHeight: Double(height), crop: crop)
        return try S.open(try Self.file(pass, for: record, assets: assets)).files
    }

    /// The left half of the picture is black and the right is white.
    @Test func photosKeepTheirCrop() throws {
        func light(_ crop: Rect) throws -> [Double] {
            let file = try #require(try photo(width: 400, height: 200, crop: crop)["thumbnail@2x.png"])
            let source = try #require(CGImageSourceCreateWithData(file as CFData, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.alphaInfo == .none || image.alphaInfo == .noneSkipLast || image.alphaInfo == .noneSkipFirst)
            let context = try #require(CGContext(data: nil, width: image.width, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB, bitmapInfo: CardRenderer.bitmapInfo))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: 1))
            let dots = try #require(context.data).assumingMemoryBound(to: UInt8.self)
            return [0.1, 0.9].map { (Double(dots[Int(Double(image.width) * $0) * 4]) / 255).rounded() }
        }
        #expect(try light(Rect(x: 0, y: 0, width: 0.4, height: 1)) == [0, 0] && light(Rect(x: 0.6, y: 0, width: 0.4, height: 1)) == [1, 1])
        #expect(try light(Rect(x: 0.25, y: 0, width: 0.5, height: 1)) == [0, 1])
        // Twice as wide as it's tall, it keeps its middle.
        #expect(try light(.unit) == [0, 1])
    }

    @Test func aLostPhotoIsLeftOut() throws {
        var pass = S.pass, record = S.ana
        pass.photoField = S.photo
        record.pictures[S.photo] = RecordPicture(asset: AssetID(rawValue: "lost.jpg"), pixelWidth: 3, pixelHeight: 4)
        #expect(try S.open(try Self.file(pass, for: record)).files["thumbnail.png"] == nil)
    }

    // MARK: Colors

    @Test func colorsAreMixedAsTheyLook() {
        #expect(RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.2).flattened(on: .white).wallet == "rgb(204, 204, 204)")
        #expect(RGBAColor.clear.flattened(on: .white) == .white && RGBAColor.white.contrast(with: .black) == 21 && RGBAColor.black.contrast(with: .black) == 1)
    }

    // MARK: Several

    @Test func severalGoInOneFile() throws {
        let pass = try Self.file()
        let archive = try ZipReader(data: try WalletPassBundle.data(of: [("Ana Silva", pass), ("ana silva", pass), ("../Bo/Chen.pkpass", pass), ("", pass), ("\u{0}...", pass)]))
        #expect(archive.entries.map(\.path) == ["Ana Silva.pkpass", "ana silva 2.pkpass", "-Bo-Chen.pkpass", "Pass.pkpass", "Pass 2.pkpass"])
        for entry in archive.entries { #expect(try archive.read(entry) == pass) }
        #expect(throws: WalletPassError.noPass) { try WalletPassBundle.data(of: []) }
        #expect(throws: WalletPassError.tooManyPasses) { try WalletPassBundle.data(of: Array(repeating: ("Ana", pass), count: 11)) }
        #expect(throws: WalletPassError.tooManyPasses) { try WalletPassBundle.data(of: [("Ana", Data(count: WalletPassBundle.mostBytes + 1))]) }
    }

    // MARK: Hostile and enormous

    /// A damaged or malicious badge makes a pass, or says why not, in a moment.
    @Test func enormousValuesEnd() throws {
        // Each field is the one before twice.
        var fields = [DataField(name: "0")]
        for number in 1..<40 { fields.append(DataField(name: "\(number)", kind: .computed, formula: .combined("{\(number - 1)}{\(number - 1)}"))) }
        let record = BadgeRecord(values: [fields[0].id: String(repeating: "\u{0}\"\\漢", count: 1000)])
        let pass = WalletPass(organization: "{39}", summary: "{39}", title: "{39}", entries: (0..<200).map { WalletEntry(place: .allCases[$0 % 5], label: "{39}", words: "{39}") },
                              code: WalletCode(words: "{39}"), expiryField: fields[39].id)
        let design = BadgeDesign(data: BadgeData(fields: fields, records: [record]), pass: pass)
        #expect(throws: WalletPassError.self) { try WalletPassFile.data(for: record, in: design, assets: AssetStore(), signer: PretendSigner(), context: S.context) }
        #expect(design.passProblems(for: record, context: S.context).contains { $0.kind == .pass(.tooMuch) })
    }

    @Test func oddValuesMakeGoodFiles() throws {
        let odd = ["\"}],\"x\":[{\"", "\\u0000", "\u{202E}Ana", "👩🏽‍🚀", "a\u{2028}b", "</script>", String(repeating: "e\u{301}", count: 400), "{Full Name}"]
        for value in odd {
            let json = try Self.json(S.pass, for: S.record(value, value, "", "7", "2027-06-30"))
            #expect(Self.texts(json, "primaryFields") == [WalletPassFile.oneLine(value)] && Self.texts(json, "secondaryFields").count == 1)
        }
    }

    // MARK: Speed

    /// Two thousand people's passes shouldn't be a long wait: 10 thousandths of a second each, with a photo and a signature.
    @Test func passesAreMadeQuickly() throws {
        var pass = S.pass, assets = AssetStore(), records: [BadgeRecord] = []
        pass.photoField = S.photo
        pass.logo = assets.add(S.picture(width: 600, height: 200), fileExtension: "png")
        for number in 0..<20 {
            var record = S.ana
            record.id = UUID()
            let photo = assets.add(S.picture(width: 600, height: 800, left: RGBAColor(red: Double(number) / 20, green: 0, blue: 0)), fileExtension: "png")
            record.pictures[S.photo] = RecordPicture(asset: photo, pixelWidth: 600, pixelHeight: 800, crop: Rect(x: 0.1, y: 0.1, width: 0.6, height: 0.6))
            records.append(record)
        }
        let signer = try S.signer(), design = S.design(pass)
        _ = try WalletPassFile.data(for: records[0], in: design, assets: assets, signer: signer, context: S.context)
        let seconds = try WorkTimer.seconds { for record in records { _ = try WalletPassFile.data(for: record, in: design, assets: assets, signer: signer, context: S.context) } }
        #if DEBUG
        #expect(seconds / 20 < 0.2, "\(seconds / 20) seconds each")
        #else
        #expect(seconds / 20 < 0.05, "\(seconds / 20) seconds each")
        #endif
    }
}
