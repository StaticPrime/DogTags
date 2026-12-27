import Foundation
import Testing
@testable import DogTagsKit

/// The Wallet pass and people's records: merging, fields that are renamed or go, and what's wrong with somebody's pass.
struct WalletRecordTests {
    typealias S = WalletSamples

    // MARK: Merging

    @Test func thePersonsValuesGoIn() throws {
        var pass = S.pass
        pass.summary = "{Full Name}’s badge"
        pass.title = "Harbor {Room}"
        pass.entries.append(WalletEntry(place: .corner, label: "{Job Title}", words: "{Expires|yyyy}"))
        pass.code?.words = "{ID Number}/{Expires}"
        let design = S.design(pass), own = try #require(design.merged(with: S.ana, context: S.context).pass)
        #expect(own.organization == "Harbor Museum" && own.summary == "Ana Silva’s badge" && own.title == "Harbor 12")
        // People read dates as the field writes them, and machines always in one way.
        #expect(own.entries.map(\.words) == ["Ana Silva", "Curator", "Room 12", "06/2027", "Please bring it to the front desk.\nThank you.", "2027"])
        #expect(own.entries.last?.label == "Curator" && own.code?.words == "000123/2027-06-30")
        #expect(own.expiryField == S.expires && own.entries.map(\.id) == pass.entries.map(\.id))
    }

    @Test func whatHasNothingOfThePersonsIsLeftOff() throws {
        let own = try #require(S.design().merged(with: S.record("Bo Chen", "", "", "7"), context: S.context).pass)
        #expect(own.entries.map(\.words) == ["Bo Chen", "", "", "", "Please bring it to the front desk.\nThank you."])
        #expect(own.layout[.below].isEmpty && own.layout[.back].count == 1)
        // A name that isn't a field's shows as it was typed, as it does on a card.
        var pass = S.pass
        pass.entries = [WalletEntry(place: .below, words: "{Rom} {Room}"), WalletEntry(place: .below, words: "{Full Name}, {Room}")]
        #expect(S.design(pass).merged(with: S.record("Bo Chen"), context: S.context).pass?.entries.map(\.words) == ["{Rom} ", "Bo Chen, "])
    }

    @Test func badgesWithoutAPassHaveNone() {
        #expect(S.design(nil).merged(with: S.ana).pass == nil && S.design(nil).passProblems(for: S.record()).isEmpty)
    }

    // MARK: Fields

    @Test func fieldsAreFoundInAPass() {
        var pass = S.pass
        #expect(S.design(pass).usedFields.map(\.name) == ["Full Name", "Job Title", "Room", "ID Number", "Expires"])
        pass = WalletPass(photoField: S.photo, expiryField: S.expires)
        #expect(S.design(pass).usedFields.map(\.name) == ["Expires", "Photo"])
        pass = WalletPass(organization: "{Full Name}", summary: "{Job Title}", title: "{Room}", entries: [WalletEntry(label: "{ID Number}")])
        #expect(S.design(pass).usedFields.map(\.name) == ["Full Name", "Job Title", "Room", "ID Number"])
        pass = WalletPass(code: WalletCode(signing: CodeSigning(key: SigningKeyID(rawValue: "00"), keyName: "", expires: S.expires)))
        #expect(S.design(pass).usedFields.map(\.name) == ["Expires"] && S.design(pass).passUses(of: S.expires) == [.passExpiry])
    }

    @Test func renamingAFieldReachesThePass() throws {
        var pass = S.pass
        pass.organization = "{full name} Ltd"
        pass.entries[0].label = "{Full Name|A}"
        pass.code?.words = "x{Full Name}"
        let renamed = try #require(S.design(pass).renamingField(S.name, to: "Who").pass)
        #expect(renamed.organization == "{Who} Ltd" && renamed.entries[0].label == "{Who|A}" && renamed.entries[0].words == "{Who}" && renamed.code?.words == "x{Who}")
        #expect(renamed.entries[1] == pass.entries[1])
    }

    @Test func aFieldThatGoesIsLetGo() {
        var pass = S.pass
        pass.photoField = S.photo
        let design = S.design(pass)
        #expect(design.removingField(S.photo).pass?.photoField == nil && design.removingField(S.photo).pass?.expiryField == S.expires)
        #expect(design.removingField(S.expires).pass?.entries == pass.entries && design.removingField(S.name).pass == pass)
    }

    /// A pass that ran out on a day doesn't become one that never does, because its field went, or is for something else now, or can't be read.
    @Test func aPassNeverBecomesGoodForeverByItself() throws {
        let design = S.design(records: [S.ana])
        var draft = FieldDraft(design)
        draft.setKind(.picture, of: S.expires)
        for changed in [design.removingField(S.expires), draft.applied(to: design)] {
            #expect(changed.pass?.expiryField == S.expires)
            let ana = try #require(changed.data.records.first)
            #expect(changed.passProblems(for: ana, context: S.context).map(\.kind).contains(.pass(.noExpiry)))
            #expect(throws: WalletPassError.noExpiry) { try WalletPassFile.data(for: ana, in: changed, assets: AssetStore(), signer: PretendSigner(), context: S.context) }
        }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(WalletPass.self, from: Data(#"{"organization": "Harbor", "expiryField": "2027"}"#.utf8)) }
        #expect(try JSONDecoder().decode(WalletPass.self, from: Data(#"{"organization": "Harbor", "expiryField": null}"#.utf8)).expiryField == nil)
    }

    @Test func theFieldSheetSaysWhereAPassUsesOne() {
        var pass = S.pass
        pass.photoField = S.photo
        let draft = FieldDraft(S.design(pass))
        #expect(draft.uses(of: S.name) == [.pass] && draft.uses(of: S.photo) == [.passPhoto] && draft.uses(of: S.expires) == [.pass, .passExpiry])
        #expect(draft.deletionWarning(for: S.expires)
            == "It’s used by what the Wallet pass says and the day the Wallet pass runs out. Where it’s named, {Expires} stays as typed.")
        #expect(draft.deletionWarning(for: S.photo) == "It’s used by the Wallet pass’s photo.")
    }

    @Test func aFieldMadeAnotherKindIsLetGoWhenItHasTo() {
        var pass = S.pass
        pass.photoField = S.photo
        func changed(_ field: FieldID, to kind: FieldKind) -> WalletPass? {
            var draft = FieldDraft(S.design(pass))
            draft.setKind(kind, of: field)
            return draft.applied(to: S.design(pass)).pass
        }
        #expect(changed(S.photo, to: .text)?.photoField == nil)
        // Text can still say which day it is.
        #expect(changed(S.expires, to: .text)?.expiryField == S.expires)
    }

    // MARK: Problems

    private func problems(_ pass: WalletPass, _ record: BadgeRecord, assets: AssetStore? = nil) -> [RecordProblem] {
        S.design(pass, records: [record]).passProblems(for: record, context: S.context, assets: assets, keyring: SigningKeyring())
    }

    @Test func aGoodPassHasNone() { #expect(problems(S.pass, S.ana).isEmpty) }

    @Test func emptyOnesAreFound() {
        let found = problems(S.pass, S.record("Bo Chen"))
        #expect(found.map(\.kind) == [.pass(.code(.empty)), .pass(.noExpiry)] && found.allSatisfy { $0.keepsPassFromBeingMade && $0.layer == nil })
        #expect(found.map(\.message) == ["Bo Chen’s Wallet pass can’t be made: its code has nothing in it.",
                                         "Bo Chen’s Wallet pass can’t be made: there’s no date for it to run out on."])
        // The name matters, and the rest is just left off.
        let nameless = problems(S.pass, S.record("", "", "", "7", "2027-01-01"))
        #expect(nameless.map(\.kind) == [.emptyField(S.name)] && !nameless.contains(where: \.keepsPassFromBeingMade))
    }

    @Test func datesAreLookedAt() {
        #expect(problems(S.pass, S.record("Bo Chen", "", "", "7", "soon")).map(\.kind) == [.pass(.noExpiry)])
        let past = problems(S.pass, S.record("Bo Chen", "", "", "7", "2026-12-23"))
        #expect(past.map(\.kind) == [.pass(.hasRunOut)] && past.first?.message == "Bo Chen’s Wallet pass ran out on Dec 23, 2026." && past.first?.keepsPassFromBeingMade == false)
        // It's good to the end of its last day.
        #expect(problems(S.pass, S.record("Bo Chen", "", "", "7", "2026-12-24")).isEmpty)
        var pass = S.pass
        pass.expiryField = UUID()
        #expect(problems(pass, S.ana).map(\.kind) == [.pass(.noExpiry)])
    }

    @Test func codesAreLookedAt() {
        func found(_ kind: WalletCode.Kind, _ words: String, signing: CodeSigning? = nil) -> [RecordProblem.Kind] {
            var pass = S.pass
            pass.code = WalletCode(kind: kind, words: words, signing: signing)
            return problems(pass, S.ana).map(\.kind)
        }
        #expect(found(.code128, "é") == [.pass(.code(.unsupportedCharacters("é", .code128)))])
        #expect(found(.qr, String(repeating: "x", count: 3000)) == [.pass(.code(.tooLong(.qr)))] && found(.pdf417, String(repeating: "x", count: 3000)) == [.pass(.code(.tooLong(.pdf417)))])
        #expect(found(.code128, "HARBOR-000123").isEmpty && found(.code128, String(repeating: "Ab", count: 20)) == [.pass(.codeTooFine)])
        let key = CodeSigning(key: SigningKeyID(rawValue: "0123456789abcdef"), keyName: "Front desk")
        #expect(found(.qr, "1", signing: key) == [.pass(.code(.cannotSign(.noKey("Front desk"))))])
        #expect(found(.code128, "1", signing: key) == [.pass(.code(.cannotSign(.kind(.code128))))])
    }

    @Test func photosAreLookedAt() {
        var pass = S.pass, record = S.ana, assets = AssetStore()
        pass.photoField = S.photo
        #expect(problems(pass, record).map(\.message) == ["Ana Silva has no photo for the Wallet pass."])
        let photo = assets.add(S.picture(width: 30, height: 40), fileExtension: "png")
        record.pictures[S.photo] = RecordPicture(asset: photo, pixelWidth: 30, pixelHeight: 40)
        #expect(problems(pass, record, assets: assets).isEmpty && problems(pass, record).isEmpty)
        record.pictures[S.photo] = RecordPicture(asset: AssetID(rawValue: "gone.png"), pixelWidth: 30, pixelHeight: 40)
        #expect(problems(pass, record, assets: assets).map(\.message) == ["Ana Silva’s photo is missing from the badge’s file, so the Wallet pass has none."])
        #expect(problems(pass, record, assets: assets).first?.keepsPassFromBeingMade == false)
    }

    @Test func wordsAreLookedAt() {
        var pass = S.pass
        pass.organization = "{Company}"
        pass.entries[3].words = "{Compnay} {Company}"
        let found = problems(pass, S.ana)
        #expect(found.map(\.kind) == [.unknownField("Company"), .unknownField("Compnay")])
        #expect(found.first?.message == "Ana Silva’s Wallet pass has “{Company}” in it, but there’s no field with that name.")
        pass.organization = "{Room}"
        #expect(problems(pass, S.record("Bo Chen", "", "", "7", "2027-01-01")).first?.kind == .pass(.noOrganization))
        pass = S.pass
        pass.entries.append(WalletEntry(place: .back, words: String(repeating: "word ", count: 30_000)))
        #expect(problems(pass, S.ana).map(\.kind) == [.pass(.tooMuch)])
    }

    /// A card is as good without a pass, and a pass without a card.
    @Test func cardsAndPassesHaveTheirOwnProblems() {
        let record = S.record("Bo Chen")
        var design = S.design(records: [record])
        design.front.layers = [RecordSamples.code("{ID Number}")]
        #expect(!design.problems(for: record, context: S.context).contains { if case .pass = $0.kind { true } else { false } })
        #expect(design.problems(for: record, context: S.context).count == 1 && design.passProblems(for: record, context: S.context).count == 2)
        design.pass = WalletPass(organization: "Harbor Museum")
        #expect(design.passProblems(for: record, context: S.context).isEmpty)
    }

    /// Whatever the finder says keeps a pass from being made does, and nothing else.
    @Test func theFileAgrees() {
        var passes = [S.pass, WalletPass(), WalletPass(organization: "\u{7}"), WalletPass(organization: "{Room}"), WalletPass(organization: "Harbor", expiryField: S.expires)]
        for kind in WalletCode.Kind.allCases {
            passes += ["", "{ID Number}", "{Full Name}é漢", String(repeating: "1", count: 5000)].map { WalletPass(organization: "Harbor", code: WalletCode(kind: kind, words: $0)) }
        }
        for pass in passes {
            for record in [S.ana, S.record(), S.record("Zoë", "", "", "7", "soon")] {
                let isKept = problems(pass, record).contains(where: \.keepsPassFromBeingMade)
                let file = try? WalletPassFile.data(for: record, in: S.design(pass), assets: AssetStore(), signer: PretendSigner(), context: S.context, keyring: SigningKeyring())
                #expect(isKept == (file == nil), "\(pass.code?.kind.rawValue ?? "no code") \(record.values.count)")
            }
        }
    }

    // MARK: Signed codes

    @Test func aSignedCodeStaysSigned() throws {
        let keyring = SigningKeyring(), key = keyring.makeKey(named: "Front desk")
        var pass = S.pass
        pass.code?.signing = CodeSigning(key: key.id, keyName: key.name, expires: S.expires)
        let design = S.design(pass), file = try WalletPassFile.data(for: S.ana, in: design, assets: AssetStore(), signer: PretendSigner(), context: S.context, keyring: keyring)
        let code = try #require((try S.open(file).json["barcodes"] as? [[String: String]])?.first), message = try #require(code["message"])
        guard case let .genuine(found, _) = keyring.check(message, on: S.day) else { Issue.record("not signed"); return }
        #expect(found.value == "000123" && found.expiry == "2027-06-30" && code["altText"] == "000123")
        #expect(design.passProblems(for: S.ana, context: S.context, keyring: keyring).isEmpty)
        // Without the key, or the day, there's no pass rather than a code that isn't signed.
        for (record, ring) in [(S.ana, SigningKeyring()), (S.record("Bo Chen", "", "", "7"), keyring)] {
            #expect(throws: WalletPassError.self) { try WalletPassFile.data(for: record, in: design, assets: AssetStore(), signer: PretendSigner(), context: S.context, keyring: ring) }
        }
        // It comes back from a file, and one that can't be read takes the code with it.
        #expect(try JSONDecoder().decode(WalletPass.self, from: JSONEncoder().encode(pass)) == pass)
        #expect(try JSONDecoder().decode(WalletPass.self, from: Data(#"{"code": {"kind": "qr", "words": "7", "signing": {"keyName": "x"}}}"#.utf8)).code == nil)
    }

    // MARK: A first pass

    @Test func templatesMakeGoodPasses() throws {
        for template in BadgeTemplates.all {
            let design = template.design, pass = WalletPass.suggestion(for: design)
            #expect(pass.entries.count { $0.place == .main } == (design.data.fields.isEmpty ? 0 : 1), "\(template.name)")
            #expect(pass.layout.left.isEmpty && !pass.canBeShared && pass.ink.contrast(with: pass.background) >= 4.5 && pass.labelInk.contrast(with: pass.background) >= 4.5,
                    "\(template.name)")
            #expect(Set(pass.entries.map(\.words)).count == pass.entries.count, "\(template.name)")
            var badge = design
            badge.pass = pass
            #expect(badge.usedFields == design.usedFields, "\(template.name)")
        }
    }

    @Test func aSuggestionHasWhatTheCardShows() throws {
        let design = try #require(BadgeTemplates.all.first { $0.id == "employee-id" }).design, pass = WalletPass.suggestion(for: design)
        #expect(pass.organization == "Organization Name" && pass.title == pass.organization && pass.summary == "Organization Name badge")
        #expect(pass.entries.map(\.words) == ["{Full Name}", "{Job Title}", "{Department}", "{ID Number}", "{Expires}"])
        #expect(pass.entries.map(\.place) == [.main, .below, .below, .bottom, .bottom] && pass.entries.map(\.label) == ["Full Name", "Job Title", "Department", "ID Number", "Expires"])
        #expect(pass.photoField == design.data.field(named: "Photo")?.id && pass.expiryField == design.data.field(named: "Expires")?.id)
        #expect(pass.background == RGBAColor(hex: "#123A6B") && pass.ink == .white)
    }

    @Test func aSuggestionSaysNothingTheCardDoesNot() {
        var design = S.design(nil)
        #expect(WalletPass.suggestion(for: design).entries.isEmpty && WalletPass.suggestion(for: design).photoField == nil && WalletPass.suggestion(for: design).background == .white)
        var hidden = RecordSamples.text("{ID Number}")
        hidden.isHidden = true
        design.front.layers = [RecordSamples.text("{Job Title}"), hidden]
        #expect(WalletPass.suggestion(for: design).entries.map(\.words) == ["{Job Title}"])
        design.data.fields += [DataField(name: "First Name"), DataField(name: "Last Name")]
        design.front.layers.append(RecordSamples.text("{First Name} {Last Name}"))
        #expect(WalletPass.suggestion(for: design).entries.map(\.words) == ["{First Name} {Last Name}", "{Job Title}"])
    }

    @Test func aSuggestionTakesTheCode() throws {
        var design = S.design(nil)
        let signing = CodeSigning(key: SigningKeyID(rawValue: "0123456789abcdef"), keyName: "Front desk", expires: S.expires)
        design.front.layers = [RecordSamples.layer(.barcode(BarcodeContent(symbology: .dataMatrix, value: "{ID Number}", signing: signing)))]
        #expect(WalletPass.suggestion(for: design).code == WalletCode(kind: .qr, words: "{ID Number}", signing: signing))
        design.front.layers = [RecordSamples.code("{ID Number}", .code39)]
        #expect(WalletPass.suggestion(for: design).code == WalletCode(kind: .code128, words: "{ID Number}", showsWords: true))
    }

    /// "400638133393" scans as "4006381333931" on the card, and wouldn't in another kind of code.
    @Test func aSuggestionLeavesOutCodesForProducts() {
        var design = S.design(nil)
        for kind in [Symbology.ean13, .ean8, .upcA, .upcE] {
            design.front.layers = [RecordSamples.code("{ID Number}", kind)]
            #expect(WalletPass.suggestion(for: design).code == nil, "\(kind)")
        }
        // Another code on the card still counts.
        design.front.layers.append(RecordSamples.code("{ID Number}", .qr))
        #expect(WalletPass.suggestion(for: design).code?.kind == .qr && WalletPass.suggestion(for: design).code?.words == "{ID Number}")
    }

    @Test func aSuggestionNeverTakesTheKindOfBadgeForAnOrganization() throws {
        func organization(_ id: String) throws -> String { WalletPass.suggestion(for: try #require(BadgeTemplates.all.first { $0.name == id }).design).organization }
        #expect(try organization("Contractor") == "")
        #expect(try organization("Event Badge") == "Event Name 2027")
        #expect(try organization("Library Card") == "Library Name")
    }

    @Test func aSuggestionTakesTheLogoAndOrganization() {
        var design = S.design(nil)
        func picture(_ name: String, _ width: Double) -> Layer {
            RecordSamples.layer(.image(ImageContent(asset: AssetID(rawValue: "\(name).png"), pixelWidth: 10, pixelHeight: 10)), name: name, width: width, height: 20)
        }
        design.front.layers = [picture("Background", 80), picture("Emblem", 20), RecordSamples.text("Harbor Museum"), RecordSamples.text("Name:")]
        #expect(WalletPass.suggestion(for: design).logo == AssetID(rawValue: "Emblem.png") && WalletPass.suggestion(for: design).organization == "Harbor Museum")
        design.front.layers += [picture("Seal", 10)]
        #expect(WalletPass.suggestion(for: design).logo == nil)
        design.front.layers += [picture("Our Logo", 60)]
        #expect(WalletPass.suggestion(for: design).logo == AssetID(rawValue: "Our Logo.png"))
    }
}
