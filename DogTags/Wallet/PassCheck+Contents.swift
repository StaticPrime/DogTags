#if DEBUG
import AppKit
import DogTagsKit

// What's really in the files, one person after another, against what the Wallet Pass sheet shows of them.

extension PassCheck {
    /// What a pass's file says, read with nothing that made it.
    struct Opened {
        let files: [String: Data]
        let contents: [String: Any]

        init?(_ data: Data) {
            guard let files = PassCheck.unzip(data), let json = files["pass.json"], let contents = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
            (self.files, self.contents) = (files, contents)
        }

        subscript(_ name: String) -> String { contents[name] as? String ?? "" }
        /// What's in a place, as "label: words".
        func lines(_ place: WalletEntry.Place) -> [String] {
            let names: [WalletEntry.Place: String] = [.corner: "headerFields", .main: "primaryFields", .below: "secondaryFields", .bottom: "auxiliaryFields", .back: "backFields"]
            let fields = (contents["generic"] as? [String: Any])?[names[place] ?? ""] as? [[String: Any]] ?? []
            return fields.map { "\($0["label"] as? String ?? ""): \($0["value"] as? String ?? "")" }
        }
        var code: [String: Any] { (contents["barcodes"] as? [[String: Any]])?.first ?? [:] }
        /// How red the middle of its photo is.
        var photo: Double? { files["thumbnail.png"].flatMap(PassCheck.red) }
    }

    /// How red a picture is in its middle.
    static func red(_ picture: Data) -> Double? {
        NSBitmapImageRep(data: picture).flatMap { $0.colorAt(x: $0.pixelsWide / 2, y: $0.pixelsHigh / 2)?.usingColorSpace(.sRGB) }.map { Double($0.redComponent) }
    }

    /// The files in an archive, by the list at its end.
    static func unzip(_ data: Data) -> [String: Data]? {
        let bytes = [UInt8](data)
        func number(_ place: Int, _ size: Int) -> Int { (0..<size).reduce(0) { $0 | Int(bytes[place + $1]) << (8 * $1) } }
        guard bytes.count >= 22, number(bytes.count - 22, 4) == 0x0605_4B50 else { return nil }
        var place = number(bytes.count - 6, 4), files: [String: Data] = [:]
        for _ in 0..<number(bytes.count - 12, 2) {
            guard place + 46 <= bytes.count, number(place, 4) == 0x0201_4B50 else { return nil }
            let method = number(place + 10, 2), size = number(place + 20, 4), nameSize = number(place + 28, 2), local = number(place + 42, 4)
            let name = String(decoding: bytes[place + 46..<place + 46 + nameSize], as: UTF8.self), start = local + 30 + number(local + 26, 2) + number(local + 28, 2)
            let held = Data(bytes[start..<start + size])
            guard files[name] == nil, let whole = method == 0 ? held : try? (held as NSData).decompressed(using: .zlib) as Data else { return nil }
            files[name] = whole
            place += 46 + nameSize + number(place + 30, 2) + number(place + 32, 2)
        }
        return files
    }

    static func checkContents() async {
        // Names that are hard on files, each person's own number, and each their own color of photo.
        let names = ["Ana Silva", "Bo Chen", "Ana Silva", "../../Bo/Chen", "...", "👩🏽‍🚀 Zoë Łódź", "", "ana silva", "ANA SILVA 2", "CON", ".hidden: name\nof two lines", String(repeating: "Long Name ", count: 40)]
        let people = names.enumerated().map { [$1, ["Front Desk", "", "日本 & <b>“語”</b>", "North Hall\r\nSecond Floor"][$0 % 4], "E-\(100 + $0)", "2028-0\($0 % 9 + 1)-28"] }
        var design = design(people) { pass, _ in pass.entries.append(WalletEntry(place: .back, label: "Whose", words: "{Full Name}\n{ID Number}")) }
        var assets = AssetStore()
        guard let photo = design.pass?.photoField else { return check("there's a photo field", false) }
        for index in design.data.records.indices {
            let picture = NSImage(size: NSSize(width: 300, height: 400), flipped: false) { box in
                NSColor(srgbRed: Double(index) / 12, green: 0.5, blue: 1 - Double(index) / 12, alpha: 1).setFill()
                box.fill()
                return true
            }
            guard let file = picture.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]) else { return check("a photo's made", false) }
            design.data.records[index].pictures[photo] = RecordPicture(asset: assets.add(file, fileExtension: "png"), pixelWidth: 300, pixelHeight: 400)
        }
        let bench = bench(design), window = bench.window.window!, desk = Desk("DTPassCheckContents"), records = design.data.records
        defer {
            desk.putAway()
            bench.end()
        }
        let run = BadgeRun(design: design, assets: assets), (certificates, _, _) = certificates([certificate()]), flow = PassExportFlow(badge: bench.window, certificates: certificates, panels: desk.panels)
        /// Exports, though one of them has no name on their pass.
        func export(_ people: [BadgeRecord], _ saving: PassSaving) async {
            let work = Task { await flow.export(people, of: run, as: saving) }
            check("a pass with no name on it is asked about", await wait { has("Export Anyway", in: window.attachedSheet) }, said(in: window.attachedSheet))
            await press("Export Anyway", in: window.attachedSheet)
            await work.value
        }
        await export(records, .files)
        let wanted = ExportFileNames.unique(run.people(records).map(\.name)).map { "\($0).pkpass" }
        check("there's a file for each, whatever they're called", Set(desk.names) == Set(wanted) && wanted.count == records.count && Set(wanted.map { $0.lowercased() }).count == records.count,
              "\(desk.names) \(said(in: window.attachedSheet))")
        check("and nothing beside the folder", ((try? FileManager.default.contentsOfDirectory(atPath: desk.folder.deletingLastPathComponent().path)) ?? []).allSatisfy { !$0.hasSuffix(".pkpass") })
        for (index, record) in records.enumerated() where index < wanted.count {
            guard let pass = Opened(desk.data(wanted[index])) else { check("the pass of number \(index) can be read", false, wanted[index]); continue }
            compare(pass, with: record, number: index, design: design, assets: assets)
        }

        // A few in one file: each under its own person's name.
        desk.empty()
        desk.file = desk.folder.appendingPathComponent("Badge.pkpasses")
        let few = Array(records.prefix(WalletPassBundle.mostPasses))
        await export(few, .bundle)
        let inside = unzip(desk.data("Badge.pkpasses")) ?? [:], fileNames = PassExporter(run: run, records: few, signer: PassSigner(Signer(certificate().issuer))).files
        check("ten go in one file", inside.count == few.count, "\(inside.keys.sorted())")
        let numbers = inside.mapValues { Opened($0)?.code["message"] as? String ?? "" }
        check("each once", Set(numbers.values) == Set((0..<few.count).map { "E-\(100 + $0)" }), "\(numbers)")
        check("and under their own name", few.indices.filter { $0 != 3 && $0 != 4 && $0 != 6 }.allSatisfy { numbers[fileNames[$0]] == "E-\(100 + $0)" }, "\(numbers) \(fileNames)")
    }

    /// Everything in somebody's file against what the sheet shows for them.
    private static func compare(_ pass: Opened, with record: BadgeRecord, number index: Int, design: BadgeDesign, assets: AssetStore) {
        let model = WalletPassSheetModel(design: design, shown: record, assets: assets), face = model.face, own = "E-\(100 + index)"
        check("number \(index)'s file is theirs", pass["serialNumber"] == record.id.uuidString && pass.code["message"] as? String == own && pass.code["altText"] as? String == own, "\(pass.contents)")
        for place in WalletEntry.Place.allCases {
            let shown = (face.lines[place] ?? []).map { "\($0.label): \($0.words.trimmingCharacters(in: .whitespacesAndNewlines))" }, held = pass.lines(place).map { place == .back ? $0 : String($0.prefix(210)) }
            check("the \(place.title) of number \(index)'s is as the picture has it", zip(shown, held).allSatisfy { $1.hasPrefix($0) || $0 == $1 } && shown.count == held.count, "\(shown) \(held)")
        }
        func rgb(_ color: RGBAColor) -> String { "rgb(\([color.red, color.green, color.blue].map { "\(Int(($0 * 255).rounded()))" }.joined(separator: ", ")))" }
        check("so are number \(index)'s colors and title", pass["backgroundColor"] == rgb(face.background) && pass["foregroundColor"] == rgb(face.ink) && pass["labelColor"] == rgb(face.labelInk)
              && pass["logoText"] == face.title && pass["organizationName"] == face.organization && pass.contents["sharingProhibited"] as? Bool == !face.canBeShared, "\(pass.contents)")
        check("number \(index)'s runs out when their record says", pass["expirationDate"].hasPrefix("2028-0\(index % 9 + 1)-28T23:59:59"), pass["expirationDate"])
        let everything = String(decoding: pass.files["pass.json"] ?? Data(), as: UTF8.self)
        check("nobody else's number is in it", !(0..<12).contains { $0 != index && everything.contains("E-\(100 + $0)") })
        // Each is redder than the one before, by more than a twentieth.
        let red = pass.photo ?? -1, theirs = design.pass?.photoField.flatMap { record.pictures[$0] }.flatMap { assets[$0.asset] }.flatMap(Self.red) ?? -2
        check("the photo in number \(index)'s is theirs", abs(red - theirs) < 0.02 && pass.files["thumbnail@3x.png"] != nil, "\(red) \(theirs)")
        check("number \(index)'s manifest has every file", (pass.files["manifest.json"].flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] })?.keys.sorted()
              == pass.files.keys.filter { $0 != "manifest.json" && $0 != "signature" }.sorted())
    }
}
#endif
