import Contacts
import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// Codes that hold a person's contact details, as macOS's own reader of contact cards finds them.
struct ContactCardTests {
    private static let context = ValueContext(date: Date(timeIntervalSince1970: 1_780_000_000), locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)
    private static let fields = ["Full Name", "Job Title", "Phone", "Email", "Address", "First Name", "Last Name"].map { DataField(name: $0) }

    private static func data(_ people: [String]...) -> BadgeData {
        BadgeData(fields: fields, records: people.map { BadgeRecord(values: Dictionary(uniqueKeysWithValues: zip(fields.map(\.id), $0))) })
    }

    private static func card(_ parts: [ContactCard.Part: String]) -> ContactCard {
        ContactCard.Part.allCases.reduce(into: ContactCard()) { $0[$1] = parts[$1] ?? "" }
    }

    private static let full = card([.name: "{Full Name}", .jobTitle: "{Job Title}", .company: "Biscuit Bay Aquarium", .phone: "{Phone}", .email: "{Email}",
                                    .website: "https://example.org/staff?a=1,2;b=3", .address: "{Address}", .notes: "Front desk: 555-0100\nOpen 9; closed Monday, Tuesday"])
    private static let ana = ["Ana Silva", "Marine Biologist", "+1 555 010 0199", "ana@example.org", "12 Pier Road\nBiscuit Bay, 00100", "Ana", "Silva"]

    /// What a phone makes of a person's code. Nothing of the Mac's own contacts is read.
    private static func contact(_ card: ContactCard, _ person: [String]) throws -> CNContact {
        let data = data(person), barcode = BarcodeContent(value: card.text)
        let contacts = try CNContactVCardSerialization.contacts(with: Data(data.barcode(barcode, for: data.records[0], context: context).value.utf8))
        return try #require(contacts.count == 1 ? contacts.first : nil)
    }

    // MARK: On a phone

    @Test func aPhoneFindsEverythingInIt() throws {
        let contact = try Self.contact(Self.full, Self.ana)
        #expect(CNContactFormatter.string(from: contact, style: .fullName) == "Ana Silva")
        #expect(contact.jobTitle == "Marine Biologist")
        #expect(contact.organizationName == "Biscuit Bay Aquarium")
        #expect(contact.phoneNumbers.map(\.value.stringValue) == ["+1 555 010 0199"])
        #expect(contact.emailAddresses.map { $0.value as String } == ["ana@example.org"])
        #expect(contact.urlAddresses.map { $0.value as String } == ["https://example.org/staff?a=1,2;b=3"])
        #expect(contact.postalAddresses.map(\.value.street) == ["12 Pier Road\nBiscuit Bay, 00100"])
        #expect(contact.note == "Front desk: 555-0100\nOpen 9; closed Monday, Tuesday")
    }

    @Test func whatIsPrintedScans() throws {
        let data = Self.data(Self.ana), barcode = BarcodeContent(value: Self.full.text), size = barcode.usualSize(for: data.barcode(barcode, for: data.records[0], context: Self.context).value, within: CGSize(width: 80, height: 48))
        var design = BarcodeProbe.design(barcode, CGRect(x: 3, y: 3, width: size.width, height: size.height))
        design.data = data
        let image = try #require(BarcodeProbe.image(design.merged(with: data.records[0], context: Self.context)))
        let read = try #require(BarcodeProbe.scan(image, for: .qr).first)
        let contact = try #require(try CNContactVCardSerialization.contacts(with: Data(read.utf8)).first)
        #expect(contact.givenName == "Ana Silva" && contact.phoneNumbers.count == 1 && contact.note.hasSuffix("Tuesday"))
    }

    @Test(arguments: [["Smith; Jones, Ltd", "A\\B", "555,1;2", "a@example.org"], ["Zoë Ångström", "海洋生物学者", "٠١٢", "z@example.org"], ["{Email}", "x:y", "END:VCARD", "e@example.org"], ["Line\nEND:VCARD\nTEL:666", "", "1", "b@example.org"]])
    func whatAPersonHasStaysWhereItIsPut(_ person: [String]) throws {
        let contact = try Self.contact(Self.full, person + ["", "", ""])
        #expect(contact.givenName.split(whereSeparator: \.isWhitespace) == person[0].split(whereSeparator: \.isWhitespace), "\(contact.givenName)")
        #expect(contact.jobTitle == person[1] && contact.phoneNumbers.map(\.value.stringValue) == [person[2]] && contact.emailAddresses.map { $0.value as String } == [person[3]])
    }

    @Test func whatSomebodyDoesNotHaveIsLeftOut() throws {
        let data = Self.data(["Bo Chen", "", "", "", "", "", ""]), own = data.barcode(BarcodeContent(value: Self.full.text), for: data.records[0], context: Self.context).value
        #expect(!own.contains("TITLE") && !own.contains("TEL") && !own.contains("EMAIL") && !own.contains("ADR"))
        #expect(own.contains("FN:Bo Chen") && own.contains("ORG:") && own.contains("NOTE:"))
    }

    @Test func aCardWithNoNameIsTheCompanys() throws {
        let contact = try Self.contact(Self.card([.company: "Biscuit Bay, Aquarium", .name: "{Full Name}", .phone: "5"]), ["", "", "", "", "", "", ""])
        #expect(contact.organizationName == "Biscuit Bay, Aquarium" && contact.phoneNumbers.count == 1)
    }

    @Test(arguments: [("{First Name} {Last Name}", "Ana", "Silva"), ("{Last Name}, {First Name}", "Ana", "Silva"), ("Dr. {First Name} {Last Name}", "Dr. Ana", "Silva"), ("{Full Name}", "Ana Silva", ""), ("Front Desk", "Front Desk", "")])
    func namesInTheirOwnFieldsAreToldApart(_ words: String, _ given: String, _ family: String) throws {
        let contact = try Self.contact(Self.card([.name: words]), Self.ana)
        #expect(contact.givenName == given && contact.familyName == family)
    }

    // MARK: Typing

    @Test(arguments: ContactCard.Part.allCases) func whatIsTypedComesBack(_ part: ContactCard.Part) throws {
        let words = part.isMultiline ? "One; two, three\\four {Full Name}\n{Job, \\; Title}: five" : "One; two, three\\four {Full Name} {Job, \\; Title}: five"
        var card = ContactCard()
        card[part] = words
        #expect(card[part] == words)
        let read = try #require(ContactCard(card.text))
        #expect(read == card && read[part] == words)
        #expect(ContactCard.Part.allCases.filter { !read[$0].isEmpty } == [part])
        card[part] = "  "
        #expect(card == ContactCard() && card.isEmpty)
    }

    @Test func aCardFromElsewhereKeepsWhatIsNotShown() throws {
        let text = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Silva;Ana;Maria;Dr.;\r\nFN:Dr. Ana Maria Silva\r\nORG:Aquarium;Research\r\nitem1.TEL;type=CELL:1\r\nTEL;TYPE=HOME:2\r\n"
            + "ADR;TYPE=HOME:;;1 Quay St;Biscuit Bay;;00100;\r\nNOTE:A long li\r\n ne\r\nBDAY:1990-01-01\r\nEND:VCARD\r\n"
        var card = try #require(ContactCard(text))
        #expect(card[.name] == "Dr. Ana Maria Silva" && card[.company] == "Aquarium" && card[.phone] == "1" && card[.address] == "1 Quay St, Biscuit Bay, 00100" && card[.notes] == "A long line")
        // Typed again, nothing changes.
        let before = card
        for part in ContactCard.Part.allCases { card[part] = card[part] }
        #expect(card == before)
        card[.company] = "Harbor"
        card[.phone] = "3"
        #expect(card.text.contains("ORG:Harbor;Research") && card.text.contains("item1.TEL;type=CELL:3") && card.text.contains("TEL;TYPE=HOME:2") && card.text.contains("BDAY:1990-01-01")
                && card.text.contains("N:Silva;Ana;Maria;Dr.;"))
    }

    @Test(arguments: ["", "{ID Number}", "BEGIN:VCARD", "BEGIN:VCARD\nEND:VCARD", "BEGIN:VCARD\nVERSION:2.1\nFN:A\nEND:VCARD", "BEGIN:VCARD\nVERSION:3.0\nno colon\nEND:VCARD",
                      "BEGIN:VCARD\nVERSION:3.0\nFN:A\nEND:VCARD\nBEGIN:VCARD\nVERSION:3.0\nFN:B\nEND:VCARD", "BEGIN:VEVENT\nVERSION:3.0\nEND:VEVENT and more", ":::::BEGIN:::::::::::::::::"])
    func otherTextIsNotACard(_ text: String) {
        #expect(ContactCard(text) == nil)
        let data = Self.data(Self.ana)
        #expect(data.barcode(BarcodeContent(value: text), for: data.records[0], context: Self.context).value == data.barcodeValue(text, for: data.records[0], context: Self.context))
    }

    // MARK: In a badge

    private static func design(_ card: ContactCard, _ people: [String]..., side: Double = 30) -> BadgeDesign {
        var design = BarcodeProbe.design(BarcodeContent(value: card.text), CGRect(x: 3, y: 3, width: side, height: side))
        design.data = BadgeData(fields: fields, records: people.map { BadgeRecord(values: Dictionary(uniqueKeysWithValues: zip(fields.map(\.id), $0))) })
        return design
    }

    @Test func itsFieldsAreTheBadges() throws {
        let design = Self.design(Self.full, Self.ana)
        #expect(design.usedFields.map(\.name) == ["Full Name", "Job Title", "Phone", "Email", "Address"])
        let renamed = design.renamingField(Self.fields[2].id, to: "Desk, Phone; Direct")
        #expect(renamed.front.layers.compactMap(\.barcode?.contact).first?[.phone] == "{Desk, Phone; Direct}")
        #expect(renamed.merged(with: renamed.data.records[0], context: Self.context).front.layers[0].barcode?.value.contains("TEL;TYPE=WORK:+1 555 010 0199\n") == true)
    }

    @Test func onlyAMissingNameIsAProblem() {
        let nobody = Array(repeating: "", count: 7), design = Self.design(Self.full, ["Bo Chen", "", "", "", "", "", ""], nobody)
        #expect(design.problems(for: design.data.records[0], context: Self.context).isEmpty)
        #expect(design.problems(for: design.data.records[1], context: Self.context).map(\.kind) == [.emptyField(Self.fields[0].id)])
        let stray = Self.design(Self.card([.name: "{Full Name}", .phone: "{Desk}"]), Self.ana)
        #expect(stray.problems(for: stray.data.records[0], context: Self.context).map(\.kind) == [.unknownField("Desk")])
    }

    @Test func aBadgesFirstCardHasNothingPrivateInIt() {
        var design = BadgeDesign.blank()
        design.data.fields = ["Full Name", "Job Title", "Company", "Work Phone", "Mobile", "Email", "Home Address", "DOB", "Notes"].map { DataField(name: $0) }
        let card = ContactCard.suggestion(for: design)
        #expect(card[.name] == "{Full Name}" && card[.jobTitle] == "{Job Title}" && card[.company] == "{Company}" && card[.phone] == "{Work Phone}" && card[.email] == "{Email}")
        #expect(FieldTokens.tokens(in: card.text).count == 6 && card[.address].isEmpty && card[.notes].isEmpty)
        design.data.fields = ["First Name", "Last Name"].map { DataField(name: $0) }
        #expect(ContactCard.suggestion(for: design)[.name] == "{First Name} {Last Name}")
        design.data.fields = []
        #expect(ContactCard.suggestion(for: design).isEmpty)
    }

    @Test func aDesignShowsAStandInAsFineAsTheCode() throws {
        let code = BarcodeContent(value: Self.full.text), standIn = try code.standInValue(with: .shared)
        #expect(standIn.utf8.count == code.value.utf8.count && ContactCard(standIn) == nil && !standIn.contains("{"))
    }

    @Test func aPassTakesTheNumberBeforeTheCard() {
        var design = Self.design(Self.full, Self.ana)
        #expect(WalletPass.suggestion(for: design).code?.words == Self.full.text)
        design.front.layers.append(Layer(name: "Number", content: .barcode(BarcodeContent(value: "{Phone}")), placement: Placement(x: 40, y: 3, width: 20, height: 20)))
        #expect(WalletPass.suggestion(for: design).code?.words == "{Phone}")
    }
}
