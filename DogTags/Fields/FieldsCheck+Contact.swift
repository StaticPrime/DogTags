#if DEBUG
import AppKit
import DogTagsKit

/// The part of `-DTFieldsCheck` about contact cards in codes: the Insert command, the inspector's lines, and going from a number to a card and back.
extension FieldsCheck {
    /// A badge that knows how to reach people, two of whom have everything and one only a name.
    static func contactDesign() -> BadgeDesign {
        var design = BadgeDesign.blank()
        let fields = ["Full Name", "Job Title", "Phone", "Email", "Home Address"].map { DataField(name: $0) }
        let people = [["Ana Silva", "Marine Biologist", "+1 555 010 0199", "ana@example.org", "1 Quay Street"], ["Bo Chen", "Aquarist", "+1 555 010 0142", "bo@example.org", "2 Quay Street"], ["Chidi Okafor"]]
        design.data = BadgeData(fields: fields, records: people.map { BadgeRecord(values: Dictionary(uniqueKeysWithValues: zip(fields.map(\.id), $0))) })
        design.front.layers = [Layer(name: "Organization", content: .text(TextContent(string: "Biscuit Bay Aquarium", font: .bold.withSize(12))), placement: Placement(x: 5, y: 5, width: 75, height: 8)),
                               Layer(name: "Name", content: .text(TextContent(string: "{Full Name}", font: .bold.withSize(14))), placement: Placement(x: 5, y: 15, width: 40, height: 9))]
        return design
    }

    static func checkContact() async {
        let bench = Bench(contactDesign()), window = bench.window, controller = bench.controller
        defer { bench.end() }
        let command = #selector(BadgeCommands.dtInsertContactCard(_:)), before = bench.design
        check("the command is ready", window.validateDataLayerItem(bench.item(command)) == true)
        await endEvent()
        window.dtInsertContactCard(bench.item(command))
        guard let id = controller.singleSelectedLayer?.id else { return check("a contact card goes in", false) }
        func layer() -> Layer? { controller.side.layer(id: id) }
        func card() -> ContactCard? { layer()?.barcode?.contact }
        /// What a person's code holds.
        func words(_ person: Int) -> String { controller.data.barcode(layer()?.barcode ?? BarcodeContent(), for: controller.data.records[person]).value }
        check("a contact card goes in as a QR code, in one step", layer()?.barcode?.symbology == .qr && layer()?.name == "Contact Card" && bench.undo.undoActionName == "Insert Contact Card", bench.undo.undoActionName)
        check("with what the badge knows of people", card()?[.name] == "{Full Name}" && card()?[.jobTitle] == "{Job Title}" && card()?[.phone] == "{Phone}" && card()?[.email] == "{Email}"
              && card()?[.company] == "Biscuit Bay Aquarium", layer()?.barcode?.value ?? "")
        check("but not where they live", card()?[.address] == "" && !words(0).contains("Quay"))
        let module = (try? layer()?.barcode?.moduleWidth(for: words(0), in: layer()?.placement.frame.size ?? .zero)) ?? 0
        check("at a size that scans, inside the card", module >= BarcodeContent.finestModule - 1e-6 && layer().map { bench.design.bounds.contains($0.placement.frame) } == true, "\(module) mm")
        check("somebody with only a name has only that on theirs", words(2).contains("FN:Chidi Okafor") && !words(2).contains("TEL") && !words(2).contains("EMAIL"), words(2))
        check("and nothing's said to be wrong with it", controller.data.records.allSatisfy { bench.design.problems(for: $0).isEmpty })

        // The inspector.
        controller.showRecord(controller.data.records[0].id)
        let inspector = window.inspectorItem.viewController.view
        func fields() -> [String] { InspectorCheckFields.fields(in: inspector).map(\.stringValue) }
        check("the inspector has a line for each thing on it", await wait { fields().contains("{Phone}") && fields().contains("{Email}") }, "\(fields())")
        check("and not the text it's written as", !fields().contains { $0.contains("BEGIN:VCARD") })
        check("each with a menu of fields", ContactCard.Part.allCases.allSatisfy { ControlDriver.control("Insert Field in \($0.title)", in: inspector) != nil })
        if let phone = InspectorCheckFields.fields(in: inspector).first(where: { $0.stringValue == "{Phone}" }) {
            await endEvent()
            window.window?.makeFirstResponder(phone)
            _ = await wait { phone.currentEditor() != nil }
            try? await Task.sleep(for: .milliseconds(300))
            (phone.currentEditor() as? NSTextView)?.insertText("{Phone}, ext. 5; ask for Ana", replacementRange: NSRange(location: 0, length: phone.stringValue.utf16.count))
            await endEvent()
            window.window?.makeFirstResponder(nil)
            check("what's typed goes on the card", await wait(5) { card()?[.phone] == "{Phone}, ext. 5; ask for Ana" }, card()?[.phone] ?? "")
            check("and nothing else changes", card()?[.email] == "{Email}" && bench.undo.undoActionName == "Change Contact Card", bench.undo.undoActionName)
            check("written so that a phone takes it whole", words(0).contains("TEL;TYPE=WORK:+1 555 010 0199\\, ext. 5\\; ask for Ana"), words(0))
            await endEvent()
            bench.undo.undo()
            check("in one undo step", card()?[.phone] == "{Phone}")
        } else {
            check("the phone number can be typed in", false)
        }

        // What it says of itself.
        func notes(_ card: ContactCard?, side: Double, signed: Bool = false) -> [String] {
            var barcode = BarcodeContent(value: card?.text ?? "")
            if signed { barcode.signing = CodeSigning(key: SigningKeyID(rawValue: "0000000000000000"), keyName: "Front Desk", expires: nil) }
            return InspectorBarcodeNotes.notes(for: barcode, size: CGSize(width: side, height: side), data: controller.data, shown: controller.data.records[0], report: nil, units: .millimeters)
        }
        check("one that's too small says what to do", notes(card(), side: 9).first?.contains("leave something out of the contact card") == true, "\(notes(card(), side: 9))")
        var nameless = ContactCard()
        nameless[.phone] = "{Phone}"
        check("one with no name says so", notes(nameless, side: 30).first?.contains("Fill in a name or a company") == true, "\(notes(nameless, side: 30))")
        check("and one that's signed", notes(card(), side: 40, signed: true).contains { $0.contains("Phones can’t read") }, "\(notes(card(), side: 40, signed: true))")

        // There and back.
        await endEvent()
        let target = InspectorTarget(controller: controller)
        InspectorBarcodes.setHolding(.text, of: target)
        check("it can hold a number again", card() == nil && layer()?.barcode?.value == controller.data.usualBarcodeValue(for: .qr) && layer()?.name == "QR Code", layer()?.barcode?.value ?? "")
        controller.editLayers([id], "Sign") { $0.barcode?.signing = CodeSigning(key: SigningKeyID(rawValue: "0000000000000000"), keyName: "Front Desk", expires: nil) }
        InspectorBarcodes.setHolding(.contact, of: target)
        check("and a card again, which isn't signed", card()?[.name] == "{Full Name}" && layer()?.barcode?.signing == nil && layer()?.name == "Contact Card")
        controller.editLayers([id], "Type") { $0.barcode?.symbology = .code128 }
        let held = layer()?.barcode
        InspectorBarcodes.setHolding(.contact, of: target)
        check("a kind with no room for one is left as it is", layer()?.barcode == held)
        await endEvent()
        while bench.undo.canUndo { bench.undo.undo() }
        check("and undo gets back to the start", bench.design == before)
    }
}
#endif
