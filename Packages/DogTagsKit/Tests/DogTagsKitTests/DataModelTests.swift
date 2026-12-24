import Foundation
import Testing
@testable import DogTagsKit

/// Fields, records, the new layers, and how a badge file keeps them.
@Suite struct DataModelTests {
    /// A badge with a field of every kind, two people, and every kind of data layer.
    static func sample() -> (design: BadgeDesign, assets: AssetStore, history: PrintHistory) {
        var assets = AssetStore()
        let photo = assets.add(Data("photo".utf8), fileExtension: "jpg"), original = assets.add(Data("original".utf8), fileExtension: "jpg")
        let logo = assets.add(Data("logo".utf8), fileExtension: "png")
        let name = DataField(name: "Full Name"), number = DataField(name: "ID", kind: .serial, serial: SerialFormat(prefix: "E-", digits: 4, next: 7))
        let issued = DataField(name: "Issued", kind: .date), picture = DataField(name: "Photo", kind: .picture)
        let expires = DataField(name: "Expires", kind: .computed, formula: .dateAfter(field: issued.id, years: 1, months: 0, days: 0))
        var data = BadgeData(fields: [name, number, issued, picture, expires])
        for person in ["Ana Silva", "Bo Chen"] {
            var record = data.makeRecord()
            record[name.id] = person
            record[issued.id] = "2026-12-24"
            data.records.append(record)
        }
        data.records[0].pictures[picture.id] = RecordPicture(asset: photo, pixelWidth: 600, pixelHeight: 800,
                                                             crop: Rect(x: 0.1, y: 0, width: 0.8, height: 0.8), original: original,
                                                             originalName: "ana.jpg")
        data.records[1].pictures[picture.id] = RecordPicture(asset: logo, pixelWidth: 10, pixelHeight: 10)
        data.source = LinkedSource(fileName: "Staff.xlsx", sheetName: "Staff",
                                   options: ImportOptions(columns: [ColumnMapping(column: 1, header: "Name", field: name.id)],
                                                          mode: .update(matching: name.id, removesMissing: true)),
                                   refreshed: Date(timeIntervalSince1970: 1_800_000_000))
        let place = Placement(x: 5, y: 5, width: 20, height: 20)
        let layers = [
            Layer(name: "Code", content: .barcode(BarcodeContent(symbology: .code128, value: "{ID}", background: nil, showsText: false)), placement: place),
            Layer(name: "Photo", content: .placeholder(PlaceholderContent(field: picture.id, mask: .ellipse)), placement: place),
            Layer(name: "Star", content: .shape(ShapeContent(kind: .star)), placement: place,
                  rule: VisibilityRule(match: .any, conditions: [RuleCondition(field: name.id, test: .beginsWith, value: "A")])),
            Layer(name: "Logo", content: .image(ImageContent(asset: logo, pixelWidth: 10, pixelHeight: 10)), placement: place),
        ]
        let job = PrintJob(date: Date(timeIntervalSince1970: 1_800_000_100), printer: "Card Printer", sides: [.front], copies: 2,
                           records: [PrintedRecord(id: data.records[0].id, name: "Ana Silva")])
        return (BadgeDesign(front: CardSide(layers: layers), data: data), assets, PrintHistory(jobs: [job]))
    }

    @Test func fileKeepsDataLayersRecordsAndHistory() throws {
        let (design, assets, history) = Self.sample()
        let contents = try BadgeFile.read(BadgeFile.write(design, assets: assets, history: history, includesPreview: false))
        #expect(contents.design == design)
        #expect(contents.assets == assets)
        #expect(contents.history == history)
        #expect(!contents.isMissingRecords && contents.missingAssets.isEmpty)
    }

    @Test func recordPicturesGoWithTheRecords() throws {
        let (design, assets, history) = Self.sample()
        let archive = try ZipReader(data: BadgeFile.write(design, assets: assets, history: history, includesPreview: false))
        for id in design.assetIDs {
            let isLayers = design.layerAssetIDs.contains(id)
            #expect((archive.entry("assets/\(id)") != nil) == isLayers)
            #expect((archive.entry("records/photos/\(id)") != nil) == !isLayers)
        }
        let json = try archive.read(try #require(archive.entry("badge.json")))
        #expect(!String(decoding: json, as: UTF8.self).contains("Ana Silva"))
    }

    @Test func aBadgeWithNoDataSaysNothingOfIt() throws {
        let archive = try ZipReader(data: BadgeFile.write(.blank(), assets: AssetStore(), includesPreview: false))
        #expect(archive.entry("records/records.json") == nil && archive.entry("records/history.json") == nil)
        let json = try archive.read(try #require(archive.entry("badge.json")))
        #expect(!String(decoding: json, as: UTF8.self).contains("\"data\""))
    }

    /// A sample's file with one entry's bytes changed.
    private func file(_ sample: (design: BadgeDesign, assets: AssetStore, history: PrintHistory) = sample(), replacing name: String,
                      with bytes: Data) throws -> Data {
        let (design, assets, history) = sample
        let archive = try ZipReader(data: BadgeFile.write(design, assets: assets, history: history, includesPreview: false))
        var writer = ZipWriter()
        for entry in archive.entries { try writer.add(entry.path, entry.path == name ? bytes : archive.read(entry)) }
        return try writer.finish()
    }

    @Test func damagedRecordsAreNoticed() throws {
        let sample = Self.sample(), design = sample.design
        let broken = try BadgeFile.read(file(sample, replacing: "records/records.json", with: Data("{\"records\": [".utf8)))
        #expect(broken.isMissingRecords && broken.design.data.records.isEmpty)
        #expect(broken.design.data.fields == design.data.fields && broken.design.front == design.front)
        let partial = try BadgeFile.read(file(replacing: "records/records.json", with: Data("{\"records\": [{\"values\": {}}, 4]}".utf8)))
        #expect(partial.isMissingRecords && partial.design.data.records.count == 1)
    }

    @Test func recordsThatShareAnIDEachGetTheirOwn() throws {
        let id = UUID().uuidString
        let json = Data("{\"records\": [{\"id\": \"\(id)\", \"values\": {}}, {\"id\": \"\(id)\", \"values\": {}}]}".utf8)
        let contents = try BadgeFile.read(file(replacing: "records/records.json", with: json))
        #expect(Set(contents.design.data.records.map(\.id)).count == 2 && !contents.isMissingRecords)
    }

    @Test func damagedHistoryIsLeftOutAndNoticed() throws {
        for damage in ["[]", "{\"jobs\": [4]}", "{\"jobs\": ["] {
            let contents = try BadgeFile.read(file(replacing: "records/history.json", with: Data(damage.utf8)))
            #expect(contents.history.isEmpty && contents.design.data.records.count == 2 && contents.isMissingRecords, "\(damage)")
        }
    }

    /// Wherever a file is cut short, or whichever of its entries is lost, what's gone of the records and the history is noticed.
    @Test func lostRecordsAreNoticed() throws {
        let (design, assets, history) = Self.sample()
        let file = try BadgeFile.write(design, assets: assets, history: history, includesPreview: false)
        var opened = 0
        for length in stride(from: 0, to: file.count, by: 7) {
            guard let contents = try? BadgeFile.read(file.prefix(length)) else { continue }
            opened += 1
            #expect(contents.isMissingRecords == (contents.design.data.records != design.data.records || contents.history != history), "\(length)")
        }
        #expect(opened > 100)
        let archive = try ZipReader(data: file)
        for lost in ["records/records.json", "records/history.json"] {
            var writer = ZipWriter()
            for entry in archive.entries where entry.path != lost { try writer.add(entry.path, archive.read(entry)) }
            #expect(try BadgeFile.read(writer.finish()).isMissingRecords, "\(lost)")
        }
    }

    /// Millions of records that can't be read are given up on, not gone through one by one.
    @Test func endlessDamagedRecordsAreGivenUpOn() throws {
        let list = Data("{\"records\": [\((0..<200_000).map { $0 % 7 == 0 ? "[]" : "\($0 % 10)" }.joined(separator: ","))]}".utf8)
        var contents: BadgeFileContents?
        let seconds = try WorkTimer.seconds { contents = try BadgeFile.read(file(replacing: "records/records.json", with: list)) }
        #expect(contents?.isMissingRecords == true && contents?.design.data.records.isEmpty == true)
        #if !DEBUG
        #expect(seconds < 0.15, "read in \(seconds) seconds")
        #endif
    }

    @Test func serialNumbersCountOn() {
        var data = BadgeData(fields: [DataField(name: "ID", kind: .serial, serial: SerialFormat(prefix: "E-", suffix: "/X", digits: 3, next: 99, step: 1))])
        let made = (0..<3).map { _ in data.makeRecord()[data.fields[0].id] }
        #expect(made == ["E-099/X", "E-100/X", "E-101/X"])
        #expect(data.fields[0].serial?.next == 102)
        var last = SerialFormat(digits: 1, next: .max)
        #expect(last.take() == String(Int.max) && last.next == .max)
        #expect(SerialFormat(digits: 4).text(for: -12) == "-0012")
        #expect(SerialFormat(digits: .min).text(for: 12) == "12" && SerialFormat(digits: .max).text(for: 12).count == 30)
    }

    /// A serial number typed by hand isn't given to somebody else.
    @Test func serialNumbersInUseArePassedOver() {
        let id = DataField(name: "ID", kind: .serial, serial: SerialFormat(digits: 3))
        var data = BadgeData(fields: [id], records: ["002", "003"].map { BadgeRecord(values: [id.id: $0]) })
        for _ in 0..<3 { data.records.append(data.makeRecord()) }
        #expect(data.records.map { $0[id.id] } == ["002", "003", "001", "004", "005"] && data.fields[0].serial?.next == 6)
        data.fields[0].serial = SerialFormat(digits: 3, next: 4, step: 0)
        #expect(data.makeRecord()[id.id] == "004")
    }

    @Test func fieldsAreFoundWhateverTheirCase() {
        let data = BadgeData(fields: [DataField(name: "Full Name"), DataField(name: "Straße")])
        #expect(data.field(named: " full name ")?.name == "Full Name")
        #expect(data.field(named: "name") == nil)
    }

    @Test func fieldsThatShareANameKeepTheFirst() throws {
        let json = "{\"fields\": [{\"id\": \"\(UUID())\", \"name\": \"Name\"}, {\"id\": \"\(UUID())\", \"name\": \"NAME\", \"kind\": \"date\"}]}"
        let data = try JSONDecoder().decode(BadgeData.self, from: Data(json.utf8))
        #expect(data.fields.map(\.kind) == [.text])
    }

    @Test func historyKnowsWhatsPrinted() {
        var (design, _, history) = Self.sample()
        let ana = design.data.records[0].id, bo = design.data.records[1].id
        #expect(history.lastPrinted(ana) != nil && history.lastPrinted(bo) == nil && history.printedRecordIDs == [ana])
        design.data.records.removeAll()
        #expect(history.jobs[0].records[0].name == "Ana Silva")
        history.markUnprinted([ana])
        #expect(history.isEmpty)
    }

    /// A badge printed without a person's picture leaves its place empty; the screen shows where it goes.
    @Test func placeholdersShowOnScreenOnly() throws {
        let layer = Layer(name: "Photo", content: .placeholder(PlaceholderContent()), placement: Placement(x: 0, y: 0, width: 85.6, height: 53.98))
        let design = BadgeDesign(front: CardSide(layers: [layer]))
        let blank = try #require(CardRenderer.pngData(of: .front, in: .blank(), assets: AssetStore(), dpi: 72))
        #expect(CardRenderer.pngData(of: .front, in: design, assets: AssetStore(), dpi: 72, options: .print) == blank)
        #expect(CardRenderer.pngData(of: .front, in: design, assets: AssetStore(), dpi: 72, options: .screen) != blank)
    }
}
