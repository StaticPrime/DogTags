import Foundation
import Testing
@testable import DogTagsKit

/// The Wallet pass, DESFire files and a link to a database, in a badge file.
struct PassAndFilesFormatTests {
    @Test func theyComeBackAsTheyWere() throws {
        let photo = DataField(name: "Photo", kind: .picture), until = DataField(name: "Until", kind: .date), key = UUID()
        var design = BadgeDesign.blank()
        design.data.fields = [photo, until]
        design.data.source = LinkedSource(fileName: "staff in hr", database: .postgreSQL, options: ImportOptions(columns: [ColumnMapping(column: 0, field: until.id)]))
        design.pass = WalletPass(organization: "Harbor Museum", summary: "Staff badge", title: "Harbor", photoField: photo.id,
                                 entries: [WalletEntry(place: .main, label: "Name", words: "{Name}"), WalletEntry(place: .back, words: "Found it?")],
                                 code: WalletCode(kind: .pdf417, words: "{ID}", showsWords: true), background: RGBAColor(red: 0, green: 0.2, blue: 0.4),
                                 ink: .white, labelInk: .white, expiryField: until.id, canBeShared: true)
        design.chip = ChipRecipe(files: [ChipFile(application: 0xF51234, file: 2, words: "{ID}", masterKey: .kept(key, name: "Master"), writeKey: .kept(key, name: "Write"),
                                                  readKey: .kept(key, name: "Doors"), hasOwnKeys: true),
                                         ChipFile(application: 1, file: 0, words: "7", masterKey: .kept(key, name: "Master"), writeKey: .kept(key, name: "Write"))])
        let read = try BadgeFile.read(try BadgeFile.write(design, assets: AssetStore(), includesPreview: false)).design
        #expect(read.pass == design.pass && read.chip == design.chip && read.data.source == design.data.source)
    }

    @Test func aBadgeWithoutThemStillOpens() throws {
        let read = try JSONDecoder().decode(BadgeDesign.self, from: Data(#"{"formatVersion": 5, "chip": {"sectors": [{"sector": 2, "words": "7"}]}}"#.utf8))
        #expect(read.pass == nil && read.chip?.files == [] && read.chip?.sectors.count == 1)
    }

    /// A file whose place, or a key whose id, can't be read isn't put anywhere else, or opened with the key everybody knows.
    @Test func damagedFilesAreNotGuessedAt() throws {
        let json = #"{"files": [{"application": "x", "file": 1, "words": "a"}, {"application": 5, "words": "b"}, {"application": 5, "file": 1, "words": "c", "writeKey": 9, "readKey": "?"}]}"#
        let files = try JSONDecoder().decode(ChipRecipe.self, from: Data(json.utf8)).files
        #expect(files.map(\.words) == ["c"] && files.first?.masterKey == .factory)
        guard case .kept = files.first?.writeKey, case .kept = files.first?.readKey else { Issue.record("a damaged key became another"); return }
    }

    @Test func thePassKeepsItsLogo() throws {
        let assets = AssetStore(), logo = Data("not really a picture".utf8), id = AssetStore.id(for: logo, fileExtension: "png")
        var design = BadgeDesign.blank(), store = assets
        store.files[id] = logo
        design.pass = WalletPass(logo: id)
        #expect(design.assetIDs == [id])
        let contents = try BadgeFile.read(try BadgeFile.write(design, assets: store, includesPreview: false))
        #expect(contents.design.pass?.logo == id && contents.assets.files[id] == logo && contents.missingAssets.isEmpty)
    }
}
