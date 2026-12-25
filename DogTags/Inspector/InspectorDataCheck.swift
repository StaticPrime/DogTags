#if DEBUG
import AppKit
import DogTagsKit
import SwiftUI

/// `-DTInspectorCheck YES` for the sections about people: Barcode, Placeholder and Show When, and putting fields in text. What it
/// adds to the badge it takes away again.
extension InspectorSelfCheck {
    func checkDataSections() async {
        guard let undo = controller.undoManager, let window = NSApp.windows.first(where: { ($0.windowController as? BadgeWindowController)?.controller === controller }) else {
            return check("sections about people", false, "no badge window")
        }
        let before = controller.design
        /// Ends the undo step, as the next click or key would.
        func endEvent() async {
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                              subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
            // On a busy Mac that can take longer than usual, and what's done next would join the step.
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(80))
                if undo.groupingLevel == 0 { break }
            }
        }
        let name = DataField(name: "Full Name"), type = DataField(name: "Type"), number = DataField(name: "ID Number", kind: .serial, serial: SerialFormat(digits: 6))
        let ends = DataField(name: "Ends", kind: .date)
        func person(_ values: [String]) -> BadgeRecord { BadgeRecord(values: Dictionary(uniqueKeysWithValues: zip([name.id, type.id, number.id, ends.id], values))) }
        let bars = Layer(name: "Code 128", content: .barcode(BarcodeContent(symbology: .code128, value: BarcodeEncoder.sample(for: .code128))),
                         placement: Placement(x: 5, y: 5, width: 60, height: 12))
        let square = Layer(name: "Square", content: .barcode(BarcodeContent(symbology: .qr, value: "{ID Number}")), placement: Placement(x: 5, y: 20, width: 20, height: 20))
        let photo = Layer(name: "A Photo", content: .placeholder(PlaceholderContent(kind: .photo)), placement: Placement(x: 30, y: 20, width: 15, height: 20))
        let signature = Layer(name: "A Signature", content: .placeholder(PlaceholderContent(kind: .signature)), placement: Placement(x: 50, y: 20, width: 30, height: 10))
        controller.perform("Add People", update: [.data, .content]) { design in
            design.data.fields += [name, type, number, ends]
            design.data.records = [person(["Ana Silva", "Visitor", "000001", "2027-01-31"]), person(["Bo Chen", "Employee", "000002", "2026-06-30"]),
                                   person(["Chidi Okafor", "Employee", "", "2026-06-30"])]
            design.front.layers += [bars, square, photo, signature]
        }
        await endEvent()
        let start = controller.design
        func layer(_ id: LayerID) -> Layer? { controller.side.layer(id: id) }
        /// Undoes what a check did, saying whether that took one step.
        func undone() async -> Bool {
            await endEvent()
            undo.undo()
            return controller.design == start
        }

        // Barcode.
        controller.select([bars.id, square.id])
        var target = InspectorTarget(controller: controller)
        check("different barcodes show Mixed", target.shared { $0.barcode?.symbology } == nil && target.shared { $0.barcode?.value } == nil && target.all(\.barcode)?.count == 2)
        InspectorBarcodes.setSymbology(.ean13, of: target)
        check("a type chosen goes to each, with a value it can hold in place of the sample", layer(bars.id)?.barcode?.symbology == .ean13
              && layer(bars.id)?.barcode?.value == BarcodeEncoder.sample(for: .ean13) && layer(bars.id)?.name == "EAN-13")
        check("but a value of the person's own stays", layer(square.id)?.barcode?.symbology == .ean13 && layer(square.id)?.barcode?.value == "{ID Number}" && layer(square.id)?.name == "Square")
        check("in one undo step", await undone())
        let data = controller.data, ana = data.records[0], chidi = data.records[2]
        func notes(_ symbology: Symbology, _ value: String, width: Double = 60, shown: BadgeRecord? = nil, everyone: Bool = false) -> [String] {
            let barcode = BarcodeContent(symbology: symbology, value: value), size = CGSize(width: width, height: 20)
            return InspectorBarcodeNotes.notes(for: barcode, size: size, data: data, shown: shown, report: everyone ? BarcodeReport(barcode, size: size, data: data) : nil,
                                               units: .millimeters)
        }
        check("a good barcode has nothing said of it", notes(.code128, "000123") == [] && notes(.qr, "{ID Number}", shown: ana) == [])
        check("one that can't be made says why", notes(.ean13, "ABC").count == 1, "\(notes(.ean13, "ABC"))")
        check("bars too fine to scan are warned of", notes(.code128, "000123-000123-000123", width: 20).first?.contains("too fine to scan") == true, "\(notes(.code128, "000123-000123-000123", width: 20))")
        check("so is a field that isn't there", notes(.qr, "{Badge}").first?.contains("“Badge”") == true, "\(notes(.qr, "{Badge}"))")
        check("the person on the card is named", notes(.code128, "{ID Number}", shown: chidi).first?.contains("Chidi Okafor") == true, "\(notes(.code128, "{ID Number}", shown: chidi))")
        check("and how many others have none", notes(.code128, "{ID Number}", everyone: true).first?.contains("1 of 3") == true, "\(notes(.code128, "{ID Number}", everyone: true))")
        // Signed with a key that's on no Mac.
        func signed(_ symbology: Symbology, expires: FieldID? = nil) -> [String] {
            let signing = CodeSigning(key: SigningKeyID(rawValue: "0000000000000000"), keyName: "Front Desk", expires: expires)
            return InspectorBarcodeNotes.notes(for: BarcodeContent(symbology: symbology, value: "{ID Number}", signing: signing), size: CGSize(width: 25, height: 25), data: data, shown: ana,
                                               report: nil, units: .millimeters)
        }
        check("a code whose key isn't here says so once, and what to do", signed(.qr, expires: ends.id).count == 1 && signed(.qr).first?.contains("“Front Desk”") == true
              && signed(.qr).first?.contains("Signing Keys") == true, "\(signed(.qr))")
        check("and so does a kind with no room for a signature", signed(.code128).count == 1 && signed(.code128).first?.contains("no room for a signature") == true, "\(signed(.code128))")

        // Placeholder.
        controller.select([photo.id, signature.id])
        target = InspectorTarget(controller: controller)
        check("a photo and a signature show Mixed", target.shared { $0.placeholder?.kind } == nil && target.shared { $0.placeholder?.scaling } == nil && target.shared { $0.placeholder?.mask } != nil)
        InspectorPlaceholders.addField(for: target)
        let added = controller.data.fields.last
        check("New Field adds one that both show", added?.kind == .picture && layer(photo.id)?.placeholder?.field == added?.id && layer(signature.id)?.placeholder?.field == added?.id,
              added?.name ?? "")
        check("in the same undo step", await undone())

        // Show When.
        controller.select([photo.id, signature.id])
        target = InspectorTarget(controller: controller)
        let fields = controller.data.fields
        check("layers always show to begin with", InspectorRules.shared(by: target.current) == .some(nil))
        InspectorRules.setMatch(.all, of: target, fields: fields)
        await endEvent()
        let ids = target.ids
        check("a rule starts with a condition ready to change", ids.allSatisfy { layer($0)?.rule?.conditions.count == 1 })
        InspectorRules.edit(target, at: 0) { $0 = RuleCondition(field: type.id, test: .equals, value: "Visitor") }
        InspectorRules.addCondition(to: target, fields: fields)
        InspectorRules.edit(target, at: 1) { $0.field = ends.id; $0.test = .isLessThan; $0.value = InspectorRules.keptValue("June 30, 2026", for: ends, test: .isLessThan) }
        check("dates are kept so they mean the same everywhere", layer(photo.id)?.rule?.conditions.last?.value == "2026-06-30", layer(photo.id)?.rule?.conditions.last?.value ?? "")
        check("and shown the Mac's way", InspectorRules.shownValue("2026-06-30", for: ends) != "2026-06-30" && InspectorRules.keptValue(InspectorRules.shownValue("2026-06-30", for: ends), for: ends, test: .equals) == "2026-06-30",
              InspectorRules.shownValue("2026-06-30", for: ends))
        let rate = DataField(name: "Rate", kind: .number), comma = NSLocale.current.decimalSeparator ?? "."
        check("whole numbers are too", InspectorRules.shownValue("1.5", for: rate) == "1\(comma)5" && InspectorRules.keptValue("1\(comma)5", for: rate, test: .equals) == "1.5")
        check("some of a number's letters stay as they're typed", ["1,5", "1.000", "1.5"].allSatisfy {
            let kept = InspectorRules.keptValue($0, for: rate, test: .contains)
            return kept == $0 && InspectorRules.shownValue(kept, for: rate, test: .contains) == $0
        })
        check("the layers go on sharing it", InspectorRules.shared(by: target.current)??.conditions.count == 2)
        InspectorRules.setField(number, at: 0, of: target)
        check("another field brings a value of its own", layer(photo.id)?.rule?.conditions[0].value == "000001" && layer(photo.id)?.rule?.conditions[0].test == .equals)
        InspectorRules.edit(target, at: 0) { $0.field = type.id; $0.value = "Visitor" }
        let rule = layer(photo.id)?.rule
        check("it shows for the right people", rule?.isMet(by: ana, in: controller.data) == false)
        InspectorRules.setMatch(.any, of: target, fields: fields)
        check("any of them is enough for Any", layer(photo.id)?.rule?.isMet(by: ana, in: controller.data) == true && layer(photo.id)?.rule?.conditions == rule?.conditions)
        InspectorRules.removeCondition(at: 0, from: target)
        check("a condition can go", ids.allSatisfy { layer($0)?.rule?.conditions.map(\.field) == [ends.id] })
        InspectorRules.removeCondition(at: 0, from: target)
        check("without any, the layers always show", ids.allSatisfy { layer($0)?.rule == nil })
        await endEvent()
        while controller.design != start, undo.canUndo { undo.undo() }
        check("and undo gets back to the start", controller.design == start)
        controller.editLayers([photo.id], "Rule") { $0.rule = VisibilityRule(conditions: [RuleCondition(field: type.id, test: .equals, value: "Visitor")]) }
        check("layers with different rules show Mixed", InspectorRules.shared(by: InspectorTarget(controller: controller).current) == nil)
        InspectorRules.setMatch(.any, of: InspectorTarget(controller: controller), fields: fields)
        check("and one rule chosen goes to both", InspectorRules.shared(by: InspectorTarget(controller: controller).current)??.conditions.map(\.value) == ["Visitor"])
        await endEvent()
        while controller.design != start, undo.canUndo { undo.undo() }
        check("tests go with the kind of field", InspectorRules.tests(for: .picture) == [.isNotEmpty, .isEmpty] && !InspectorRules.tests(for: .date).contains(.contains)
              && InspectorRules.title(of: .isLessThan, for: ends) == "is before")

        await checkTypingFields(in: window, start: start, square: square, number: number, endEvent: endEvent)
        while controller.design != before, undo.canUndo { undo.undo() }
        check("sections about people undone", controller.design == before)
        controller.select([])
        undo.removeAllActions()
    }

    /// Insert Field into text typed in the inspector goes in at the insertion point, and is one undo step with the typing.
    private func checkTypingFields(in window: NSWindow, start: BadgeDesign, square: Layer, number: DataField, endEvent: () async -> Void) async {
        guard let badge = window.windowController as? BadgeWindowController, let undo = controller.undoManager else { return }
        controller.showRecord(controller.data.records[0].id)
        controller.select([square.id])
        try? await Task.sleep(for: .milliseconds(400))
        let inspector = badge.inspectorItem.viewController.view
        guard let field = InspectorCheckFields.fields(in: inspector).first(where: { $0.stringValue == "{ID Number}" }) else {
            return check("the barcode's value shows its field, not the person's", false, "\(InspectorCheckFields.fields(in: inspector).map(\.stringValue))")
        }
        check("the barcode's value shows its field, not the person's", true)
        window.makeFirstResponder(field)
        try? await Task.sleep(for: .milliseconds(300))
        guard let editor = field.currentEditor() as? NSTextView else { return check("the value can be typed in", false) }
        editor.selectAll(nil)
        editor.insertText("ID--X", replacementRange: editor.selectedRange())
        editor.setSelectedRange(NSRange(location: 3, length: 0))
        let item = NSMenuItem(title: "ID Number", action: #selector(BadgeCommands.dtInsertField(_:)), keyEquivalent: "")
        item.representedObject = number.id.uuidString
        check("Insert ▸ Field knows text is being typed", FieldTyping.isActive(in: window) && badge.validateDataLayerItem(item) == true)
        badge.dtInsertField(item)
        check("and puts the field at the insertion point", editor.string == "ID-{ID Number}-X", editor.string)
        await endEvent()
        window.makeFirstResponder(nil)
        try? await Task.sleep(for: .milliseconds(200))
        await endEvent()
        let value = controller.side.layer(id: square.id)?.barcode?.value
        check("leaving the field applies it", value == "ID-{ID Number}-X", value ?? "")
        undo.undo()
        check("in one undo step", controller.design == start)
        check("Insert ▸ Field goes back to adding text", !FieldTyping.isActive(in: window))
        controller.showRecord(nil)
        await endEvent()
    }
}
#endif
