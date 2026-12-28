#if DEBUG
import AppKit
import DogTagsKit
import SwiftUI

/// `-DTFieldsCheck YES` checks fields from end to end, on badges of its own: the Insert commands, typing with fields in it while
/// a person is on the card, the Edit Fields sheet, a template made ready for visitors, and 5,000 people. It prints a line for
/// anything wrong, then `DTFieldsCheck: n of m checks, passed`, and exits 1 if any failed. `-DTFieldsOnly "the card"` does only
/// one part.
///
/// `-DTFieldsSnapshots YES` pictures the sheet and the window instead, light and dark, printing each as base64 after
/// `DTFieldsSnapshot name: `; `-DTFieldsOnly serial,rule` takes only some of them.
enum FieldsCheck {
    private static var hasRun = false

    static func runIfRequested() {
        let defaults = UserDefaults.standard
        let checks = defaults.bool(forKey: "DTFieldsCheck"), pictures = defaults.bool(forKey: "DTFieldsSnapshots")
        guard checks || pictures, !hasRun else { return }
        hasRun = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task {
                if checks { await run() }
                if pictures { await takeSnapshots() }
                fflush(stdout)
                exit(failed == 0 ? 0 : 1)
            }
        }
    }

    private static var passed = 0
    private static var failed = 0

    static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if condition {
            passed += 1
        } else {
            failed += 1
            print("DTFieldsCheck: FAILED \(name) \(detail())")
        }
    }

    private static func run() async {
        let sections: [(String, () async -> Void)] = [("inserting", checkInserting), ("contact card", checkContact), ("typing", checkTyping), ("sheet", checkSheet), ("fields' settings", checkModel),
                                                      ("visitors", checkVisitors), ("the card", checkCard), ("conditions", checkConditions),
                                                      ("the sheet's controls", checkControls), ("text", checkText), ("many", checkMany)]
        let only = UserDefaults.standard.string(forKey: "DTFieldsOnly")
        for (name, section) in sections where only == nil || only == name {
            let start = Date(), before = failed
            await section()
            print(String(format: "DTFieldsCheck: %@ %@ (%.1f s)", name, failed == before ? "ok" : "FAILED", Date().timeIntervalSince(start)))
            fflush(stdout)
        }
        print("DTFieldsCheck: \(passed) of \(passed + failed) checks, " + (failed == 0 ? "passed" : "FAILED \(failed)"))
    }

    // MARK: A badge to work on

    final class Bench {
        let document: BadgeDocument
        let window: BadgeWindowController
        var controller: DesignController { window.controller }
        var design: BadgeDesign { controller.design }
        var undo: UndoManager { document.undoManager! }
        var layers: [Layer] { controller.side.layers }

        init(_ design: BadgeDesign) {
            document = BadgeDocument(design: design)
            document.makeWindowControllers()
            window = document.windowControllers[0] as! BadgeWindowController
            window.window?.makeKeyAndOrderFront(nil)
        }

        /// A card with a name on it, and two people.
        convenience init() {
            var design = BadgeDesign.blank()
            let name = DataField(name: "Full Name"), number = DataField(name: "ID Number", kind: .serial, serial: SerialFormat(prefix: "E-", digits: 5, next: 3))
            let hired = DataField(name: "Hired", kind: .date)
            design.data = BadgeData(fields: [name, number, hired],
                                    records: [BadgeRecord(values: [name.id: "Ana Silva", number.id: "E-00001", hired.id: "2026-03-05"]),
                                              BadgeRecord(values: [name.id: "Bo Chen", number.id: "E-00002", hired.id: "2025-11-20"])])
            design.front.layers = [Layer(name: "Name", content: .text(TextContent(string: "{Full Name}", font: .bold.withSize(14))),
                                         placement: Placement(x: 5, y: 5, width: 70, height: 9))]
            self.init(design)
        }

        func field(_ name: String) -> DataField? { controller.data.field(named: name) }

        /// The menu item for a command, carrying a value as the real ones do.
        func item(_ action: Selector, _ value: String? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
            item.representedObject = value
            return item
        }

        func end() {
            document.updateChangeCount(.changeCleared)
            window.window?.close()
        }
    }

    @discardableResult
    static func wait(_ seconds: Double = 20, until condition: () -> Bool) async -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while !condition() {
            guard Date() < end else { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    /// Ends the event going on, as the next click or key would, so what comes after is an undo step of its own.
    static func endEvent() async {
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                          subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
        try? await Task.sleep(for: .milliseconds(60))
    }

    static func press(_ characters: String, _ code: UInt16, in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: code) else { continue }
            window.sendEvent(event)
        }
    }

    /// Presses a key as the keyboard does, through the app's queue of events: in a text field, Return finds the default button by
    /// the event the app is handling.
    static func post(_ characters: String, _ code: UInt16, in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: code) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    private static let insertBarcode = #selector(BadgeCommands.dtInsertBarcode(_:)), insertPlaceholder = #selector(BadgeCommands.dtInsertPlaceholder(_:))
    private static let insertField = #selector(BadgeCommands.dtInsertField(_:)), editFields = #selector(BadgeCommands.dtEditFields(_:))

    // MARK: Insert

    private static func checkInserting() async {
        let bench = Bench(), window = bench.window
        defer { bench.end() }
        check("the commands are ready", window.validateDataLayerItem(bench.item(insertBarcode, "qr")) == true && window.validateDataLayerItem(bench.item(insertPlaceholder, "photo")) == true
              && window.validateDataLayerItem(bench.item(insertField, bench.field("Hired")!.id.uuidString)) == true && window.validateDataLayerItem(bench.item(editFields)) == true)
        check("a field that's gone isn't offered", window.validateDataLayerItem(bench.item(insertField, UUID().uuidString)) == false)
        check("other items aren't claimed", window.validateDataLayerItem(bench.item(#selector(BadgeCommands.dtTakePhoto(_:)))) == nil)

        let before = bench.design
        for symbology in Symbology.allCases {
            await endEvent()
            window.dtInsertBarcode(bench.item(insertBarcode, symbology.rawValue))
            guard let layer = bench.controller.singleSelectedLayer, let barcode = layer.barcode else { check("a \(symbology.title) goes in", false); continue }
            let value = bench.controller.data.barcodeValue(barcode.value, for: bench.controller.data.records[0])
            let module = (try? barcode.moduleWidth(for: value, in: layer.placement.frame.size)) ?? 0
            check("a \(symbology.title) goes in at a size that scans, inside the card", barcode.symbology == symbology && module >= BarcodeContent.finestModule - 1e-6
                  && bench.design.bounds.contains(layer.placement.frame), "\(value) \(module) mm in \(layer.placement.frame)")
            check("it's one undo step named after it", bench.undo.undoActionName == "Insert \(symbology.title)", bench.undo.undoActionName)
        }
        let codes = bench.layers.compactMap(\.barcode)
        check("those that can hold the ID number do", codes.first { $0.symbology == .code128 }?.value == "{ID Number}" && codes.first { $0.symbology == .qr }?.value == "{ID Number}"
              && codes.first { $0.symbology == .ean13 }?.value == BarcodeEncoder.sample(for: .ean13))
        for _ in Symbology.allCases { bench.undo.undo() }
        check("each is undone by itself", bench.design == before)

        await endEvent()
        window.dtInsertPlaceholder(bench.item(insertPlaceholder, "photo"))
        let photo = bench.field("Photo")
        check("a photo placeholder brings its field", photo?.kind == .picture && bench.controller.singleSelectedLayer?.placeholder?.field == photo?.id
              && bench.undo.undoActionName == "Insert Photo Placeholder")
        await endEvent()
        window.dtInsertPlaceholder(bench.item(insertPlaceholder, "photo"))
        check("a second one shows the same field", bench.controller.data.fields.filter { $0.kind == .picture }.count == 1 && bench.controller.singleSelectedLayer?.placeholder?.field == photo?.id)
        await endEvent()
        window.dtInsertPlaceholder(bench.item(insertPlaceholder, "signature"))
        check("a signature gets its own", bench.field("Signature")?.kind == .picture && bench.controller.singleSelectedLayer?.placeholder?.field == bench.field("Signature")?.id)
        for _ in 0..<3 { bench.undo.undo() }
        check("undo takes a placeholder and its field together", bench.design == before)

        await endEvent()
        window.dtInsertField(bench.item(insertField, bench.field("Hired")!.id.uuidString))
        check("a field goes in as text of its own", bench.controller.singleSelectedLayer?.text?.string == "{Hired}" && bench.controller.singleSelectedLayer?.name == "Hired"
              && bench.undo.undoActionName == "Insert Field")
        bench.undo.undo()

        var portrait = BadgeDesign.blank(orientation: .portrait)
        portrait.data.fields = [DataField(name: "Notes")]
        let small = Bench(portrait)
        defer { small.end() }
        for symbology in Symbology.allCases {
            small.window.dtInsertBarcode(small.item(insertBarcode, symbology.rawValue))
            let layer = small.controller.singleSelectedLayer
            check("a \(symbology.title) without a number to hold starts with a sample that works, on a narrow card", (try? BarcodeEncoder.encode(layer?.barcode?.value ?? "", as: symbology)) != nil
                  && layer.map { small.design.bounds.contains($0.placement.frame) } == true, layer?.barcode?.value ?? "")
        }
    }

    // MARK: Typing

    /// Whatever is typed on the card while a person shows, the badge keeps the fields and never that person's values.
    private static func checkTyping() async {
        let bench = Bench(), window = bench.window, canvas = window.canvas, controller = bench.controller
        defer { bench.end() }
        let name = bench.layers[0].id, people = ["Ana", "Silva", "Bo Chen", "E-0000", "2026", "Mar"]
        func holdsNobody(_ design: BadgeDesign) -> Bool {
            design.front.allLayers.allSatisfy { layer in people.allSatisfy { !(layer.text?.string ?? "").contains($0) && !(layer.barcode?.value ?? "").contains($0) } }
        }
        controller.showRecord(controller.data.records[0].id)
        check("the card shows the person", controller.shownDesign.front.layers[0].text?.string == "Ana Silva")
        controller.select([name])
        canvas.beginTextEditing(name)
        guard let editor = canvas.chrome.textEditor else { return check("text can be typed on the card", false) }
        check("typing shows the field's name, not the person's", editor.string == "{Full Name}", editor.string)
        let fieldItem = bench.item(insertField, bench.field("ID Number")!.id.uuidString)
        check("Insert Field is ready while typing", window.validateDataLayerItem(fieldItem) == true)
        editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
        window.dtInsertField(fieldItem)
        check("it goes in at the insertion point", editor.string == "{ID Number}{Full Name}", editor.string)
        editor.textView.insertText(" ", replacementRange: editor.textView.selectedRange())
        check("the insertion point is after it", editor.string == "{ID Number} {Full Name}", editor.string)
        controller.stepRecord(by: 1)
        check("going to the next person leaves the words alone", canvas.chrome.textEditor.map { $0.string == "{ID Number} {Full Name}" } ?? (controller.side.layers[0].text?.string == "{ID Number} {Full Name}"))
        if canvas.chrome.textEditor == nil { canvas.beginTextEditing(name) }
        if let editor = canvas.chrome.textEditor, let event = NSEvent.mouseEvent(with: .rightMouseDown, location: editor.textView.convert(CGPoint(x: 4, y: 4), to: nil), modifierFlags: [],
                                                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.window!.windowNumber, context: nil,
                                                                                eventNumber: 0, clickCount: 1, pressure: 1) {
            let menu = editor.textView.menu(for: event), fields = menu?.items.first?.submenu
            check("the text's own menu starts with Insert Field", menu?.items.first?.title == "Insert Field" && fields?.items.prefix(3).map(\.title) == ["Full Name", "ID Number", "Hired"]
                  && menu?.items.contains { $0.action == #selector(NSText.paste(_:)) } == true, "\(menu?.items.map(\.title) ?? [])")
            let dates = fields?.items.first { $0.title == "Hired" }?.submenu?.items ?? []
            check("a date offers its formats", dates.count > 3 && dates.contains { $0.representedObject as? String == "{Hired|MM/yyyy}" }, "\(dates.map(\.title))")
            editor.textView.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
            if let item = dates.first(where: { $0.representedObject as? String == "{Hired|MM/yyyy}" }), let action = item.action { NSApp.sendAction(action, to: item.target, from: item) }
            check("choosing one puts it in", editor.string == "{ID Number} {Full Name}{Hired|MM/yyyy}", editor.string)
        } else {
            check("the text's own menu starts with Insert Field", false)
        }
        canvas.endTextEditing(commit: true)
        await endEvent()
        check("the badge keeps the fields", controller.side.layers[0].text?.string == "{ID Number} {Full Name}{Hired|MM/yyyy}", controller.side.layers[0].text?.string ?? "")
        check("and the card shows the person's", controller.shownDesign.front.layers[0].text?.string == "E-00002 Bo Chen11/2025", controller.shownDesign.front.layers[0].text?.string ?? "")
        check("nobody's values are in the badge", holdsNobody(bench.design))

        // Everything else that changes text, with someone on the card.
        controller.select([name])
        window.dtInsertBarcode(bench.item(insertBarcode, "qr"))
        window.dtInsertField(bench.item(insertField, bench.field("Full Name")!.id.uuidString))
        controller.select(controller.side.layers.map(\.id))
        NSApp.sendAction(#selector(BadgeCommands.dtDuplicate(_:)), to: window, from: nil)
        InspectorTarget(controller: controller).edit("Move") { $0.placement.x += 1 }
        check("nor after inserting, duplicating and moving", holdsNobody(bench.design) && controller.side.layers.count == 6, "\(controller.side.layers.count) layers")
        check("Undo works through it all", { while bench.undo.canUndo { bench.undo.undo() }; return bench.design.front.layers.map(\.text?.string) == ["{Full Name}"] }())
    }

    // MARK: The sheet

    private static func checkSheet() async {
        let bench = Bench(), window = bench.window.window!, controller = bench.controller
        defer { bench.end() }
        let before = bench.design
        bench.undo.removeAllActions()
        bench.window.dtEditFields(bench.item(editFields, bench.field("Hired")!.id.uuidString))
        check("Edit Fields opens its sheet", await wait { window.attachedSheet != nil })
        check("the commands wait while it's up", bench.window.validateDataLayerItem(bench.item(insertBarcode, "qr")) == false && bench.window.validateDataLayerItem(bench.item(editFields)) == false)
        if let sheet = window.attachedSheet { press("\u{1B}", 53, in: sheet) }
        check("Escape closes it", await wait { window.attachedSheet == nil })
        check("and changes nothing", bench.design == before && !bench.undo.canUndo)

        // The same sheet with its model in hand, worked by typing.
        func open() -> (PhotoSheet, FieldsSheetModel) {
            let model = FieldsSheetModel(design: controller.design, person: nil)
            return (FieldsSheet.present(on: window, model: model) { bench.window.applyFields($0) }, model)
        }
        var (sheet, model) = open()
        check("the first field is chosen, with a person's value for an example", model.field?.name == "Full Name" && model.personName == "Ana Silva" && model.field.map(model.example) == "Ana Silva")
        await wait { window.attachedSheet === sheet.window }
        model.add()
        let typing = await wait { (sheet.window.firstResponder as? NSTextView)?.isFieldEditor == true && (sheet.window.firstResponder as? NSTextView)?.string == "New Field" }
        check("a new field's name is ready to type over", typing, "\(String(describing: sheet.window.firstResponder))")
        if let editor = sheet.window.firstResponder as? NSTextView {
            check("all of it is selected", editor.selectedRange().length == (editor.string as NSString).length)
            editor.selectAll(nil)
            editor.insertText("full name", replacementRange: editor.selectedRange())
            await wait { !model.draft.canApply }
            check("a name that's taken says so", !model.draft.canApply && model.selection.flatMap { model.draft.nameProblems[$0] } != nil)
            press("\r", 36, in: sheet.window)
            try? await Task.sleep(for: .milliseconds(150))
            check("and Return doesn't finish", window.attachedSheet === sheet.window)
            editor.selectAll(nil)
            editor.insertText("Badge Type", replacementRange: editor.selectedRange())
            await wait { model.field?.name == "Badge Type" }
            check("a good one is kept as it's typed", model.draft.canApply && model.field?.name == "Badge Type", model.field?.name ?? "")
            // As long as anyone takes to reach for Return: the sheet has to be drawn again before Done is back.
            try? await Task.sleep(for: .milliseconds(200))
        }
        post("\r", 36, in: sheet.window)
        await wait { window.attachedSheet == nil }
        check("Return finishes", window.attachedSheet == nil && bench.field("Badge Type")?.kind == .text)
        check("in one undo step", bench.undo.undoActionName == "Edit Fields")
        await endEvent()
        bench.undo.undo()
        check("which undo takes back", bench.design == before && !bench.undo.canUndo)

        (sheet, model) = open()
        await wait { window.attachedSheet != nil }
        let name = model.draft.fields[0].id, number = model.draft.fields[1].id
        model.rename(name, to: "Name")
        model.selection = number
        model.moveSelection(by: -1)
        model.setSerial(number) { $0.prefix = "V-"; $0.digits = 3 }
        press("\u{1B}", 53, in: sheet.window)
        await wait { window.attachedSheet == nil }
        check("Cancel drops every change", bench.design == before && !bench.undo.canUndo)

        (sheet, model) = open()
        await wait { window.attachedSheet != nil }
        model.rename(name, to: "Name")
        model.selection = number
        model.moveSelection(by: -1)
        model.setSerial(number) { $0.prefix = "V-"; $0.digits = 3 }
        press("\r", 36, in: sheet.window)
        await wait { window.attachedSheet == nil }
        check("renaming reaches the text on the card", bench.layers[0].text?.string == "{Name}", bench.layers[0].text?.string ?? "")
        check("the order and the settings are kept", controller.data.fields.map(\.name) == ["ID Number", "Name", "Hired"] && controller.data.fields[0].serial?.prefix == "V-")
        check("people keep their values", controller.data.records.map { $0[name] } == ["Ana Silva", "Bo Chen"] && controller.data.records[0][number] == "E-00001")
        await endEvent()
        bench.undo.undo()
        check("all of it is one undo step", bench.design == before)

        (sheet, model) = open()
        await wait { window.attachedSheet != nil }
        press("\r", 36, in: sheet.window)
        await wait { window.attachedSheet == nil }
        await endEvent()
        check("Done with nothing changed isn't an undo step", !bench.undo.canUndo)
    }

    private static func checkModel() async {
        let bench = Bench(), design = bench.design
        defer { bench.end() }
        let model = FieldsSheetModel(design: design, person: nil), name = design.data.fields[0].id, hired = design.data.fields[2].id
        model.selection = name
        model.deleteSelection()
        guard case let .delete(_, detail)? = model.question else { return check("deleting a field that's used asks first", false) }
        check("deleting a field that's used asks first, and says where", detail.contains("Name") && detail.contains("2"), detail)
        model.answer(false)
        check("Cancel keeps it", model.draft.fields.count == 3)
        model.deleteSelection()
        model.answer(true)
        check("Delete takes it, and the next is chosen", model.draft.fields.map(\.name) == ["ID Number", "Hired"] && model.field?.name == "ID Number")
        model.add(.text)
        model.deleteSelection()
        check("a field nobody uses goes at once", model.question == nil && model.draft.fields.count == 2)
        model.setFormat("MM/yyyy", of: hired)
        check("a date's look has an example from a person", model.draft.field(hired).map(model.example) == "03/2026", model.draft.field(hired).map(model.example) ?? "")
        model.add(.computed)
        guard let made = model.selection else { return }
        model.setFormula(.combined("{ID Number} since {Hired|yyyy}"), of: made)
        check("so has combined text", model.field.map(model.example) == "E-00001 since 2026", model.field.map(model.example) ?? "")
        model.setFormula(.dateAfter(field: hired, years: 2, months: 0, days: 0), of: made)
        model.setFormat("yyyy-MM-dd", of: made)
        check("and a date counted from another", model.field.map(model.example) == "2028-03-05", model.field.map(model.example) ?? "")
        model.setKind(.picture, of: design.data.fields[1].id)
        check("a kind that would lose values asks first", { if case .change? = model.question { true } else { false } }())
    }

    // MARK: A template for visitors

    /// The whole of it: a template, a field for the kind of person, a barcode, a photo, and a stripe only visitors get.
    private static func checkVisitors() async {
        guard let template = BadgeTemplates.template(id: "employee-id") else { return check("there's an employee template", false) }
        let bench = Bench(template.design), window = bench.window, controller = bench.controller
        defer { bench.end() }
        check("a badge from a template has its fields", ["Full Name", "ID Number", "Photo"].allSatisfy { bench.field($0) != nil } && controller.side.allLayers.contains { $0.placeholder != nil })
        let model = FieldsSheetModel(design: bench.design, person: nil)
        model.add()
        model.rename(model.selection!, to: "Type")
        window.applyFields(model.draft)
        guard let type = bench.field("Type"), let name = bench.field("Full Name") else { return check("a field can be added", false) }

        // Someone's stripe: a band across the card, shown to visitors only.
        let stripe = Layer(name: "Visitor Stripe", content: .shape(ShapeContent(kind: .rectangle, fill: .solid(RGBAColor(hex: "#D9482B")!))),
                           placement: Placement(x: 0, y: bench.design.size.height - 6, width: bench.design.size.width, height: 6))
        await endEvent()
        controller.insert([stripe], actionName: "Insert Shape")
        await endEvent()
        var data = controller.data
        controller.addRecords([("Ana Silva", "Visitor"), ("Bo Chen", "Employee")].map { person in
            var record = data.makeRecord()
            record[name.id] = person.0
            record[type.id] = person.1
            return record
        }, actionName: "Add Records")
        controller.select([stripe.id])
        await endEvent()
        InspectorRules.setMatch(.all, of: InspectorTarget(controller: controller), fields: controller.data.fields)
        await endEvent()
        InspectorRules.edit(InspectorTarget(controller: controller), at: 0) { $0 = RuleCondition(field: type.id, test: .equals, value: "Visitor") }
        check("a rule is an undo step", bench.undo.undoActionName == "Change Condition")
        let people = controller.data.records
        controller.showRecord(people[0].id)
        func row() -> SidebarRowInfo? {
            SidebarNode.nodes(for: controller.side.layers, asShown: controller.sideAsShown.layers, fields: controller.data.fields).first { $0.id == stripe.id }?.row
        }
        check("a visitor has the stripe", controller.sideAsShown.layer(id: stripe.id)?.isHidden == false && row()?.rule?.hidesLayer == false)
        let point = CGPoint(x: bench.design.size.width / 2, y: bench.design.size.height - 1.5)
        check("and it can be clicked", window.canvas.clickedLayer(at: point)?.id == stripe.id)
        controller.showRecord(people[1].id)
        check("an employee hasn't", controller.sideAsShown.layer(id: stripe.id)?.isHidden == true)
        check("the layers list says it's the rule", row()?.rule?.hidesLayer == true && row()?.isHidden == false && row()?.rule?.sentence == "Shows when Type is “Visitor”", row()?.rule?.sentence ?? "")
        check("it isn't there to click, or for VoiceOver", window.canvas.clickedLayer(at: point)?.id != stripe.id
              && !window.canvas.accessibilityElements(for: controller.side.layers).contains { ($0 as? CanvasLayerAccessibility)?.layerID == stripe.id })
        check("a layer hidden by hand has no rule mark", {
            controller.editLayers([stripe.id], "Hide Layer") { $0.rule = nil; $0.isHidden = true }
            defer { controller.editLayers([stripe.id], "Show Layer") { $0.isHidden = false } }
            return row()?.isHidden == true && row()?.rule == nil
        }())
        let texts = controller.shownDesign.front.allLayers.compactMap(\.text?.string)
        check("the card has the person's name and number", texts.contains { $0.contains("Bo Chen") } && texts.contains { $0.contains(controller.data.value(of: bench.field("ID Number")!, in: people[1])) }, "\(texts)")
        check("nothing on it is still in braces", !texts.contains { $0.contains("{") }, "\(texts)")
        controller.showRecord(nil)
        check("with nobody on the card, everything shows", controller.sideAsShown.layer(id: stripe.id)?.isHidden == false && controller.sideAsShown == controller.side)
        check("the example picture of every template is filled in", BadgeTemplates.all.allSatisfy { template in
            (template.preview.front.allLayers + (template.preview.back?.allLayers ?? [])).allSatisfy { !($0.text?.string.contains("{") ?? false) }
        })
        for layer in [stripe] + template.design.front.allLayers + SampleDesign.make().back!.layers {
            guard let key = SidebarThumbnailKey(layer), layer.image == nil else { continue }
            check("\(layer.name) has a picture in the layers list", SidebarThumbnails.drawnPicture(for: key) != nil)
        }
    }

    // MARK: Many people

    /// The time this thread has worked, which other programs keeping the Mac busy don't change.
    nonisolated private static func cpuSeconds() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    private static func checkMany() async {
        let design = SampleDesign.makeWithRecords(5_000), bench = Bench(design), controller = bench.controller
        defer { bench.end() }
        var slowest: [String] = []
        func time(_ what: String, limit: Double, _ work: () -> Void) {
            let start = cpuSeconds()
            work()
            let seconds = cpuSeconds() - start
            slowest.append(String(format: "%@ %.0f ms", what, seconds * 1_000))
            check("\(what) is quick with 5,000 people", seconds < limit, String(format: "%.3f s", seconds))
        }
        var model = FieldsSheetModel(design: design, person: nil)
        time("opening the sheet", limit: 0.15) { model = FieldsSheetModel(design: design, person: nil) }
        let title = design.data.field(named: "Job Title")!
        time("a key typed in a name", limit: 0.05) { model.rename(title.id, to: "Job Titl") }
        time("a field's details", limit: 0.15) { _ = model.draft.field(title.id).map { (model.summary(of: $0), model.example(of: $0)) } }
        time("applying", limit: 1) { bench.window.applyFields(model.draft) }
        check("renaming reached the rule's field and the text", controller.side.allLayers.contains { $0.text?.string == "{Job Titl}" })
        controller.showRecord(controller.data.records[4_999].id)
        time("the layers list", limit: 0.05) { _ = SidebarNode.nodes(for: controller.side.layers, asShown: controller.sideAsShown.layers, fields: controller.data.fields) }
        time("the values offered for a condition", limit: 0.1) { _ = InspectorRules.values(of: title.id, in: controller.data) }
        let barcode = BarcodeContent(symbology: .code128, value: "{ID Number}"), data = controller.data
        let report = await Task.detached { () -> (BarcodeReport?, Double) in
            let start = cpuSeconds()
            return (BarcodeReport(barcode, size: CGSize(width: 50, height: 10), data: data), cpuSeconds() - start)
        }.value
        slowest.append(String(format: "every barcode %.2f s (in the background)", report.1))
        check("every barcode is looked at", report.0?.count == 5_000 && report.0?.failures == 0 && report.1 < 5, "\(report)")
        let stopped = BarcodeReport(barcode, size: CGSize(width: 50, height: 10), data: data) { true }
        check("and it can be stopped", stopped == nil)
        print("DTFieldsCheck: " + slowest.joined(separator: ", "))
    }

    // MARK: Snapshots

    private static func takeSnapshots() async {
        let only = UserDefaults.standard.string(forKey: "DTFieldsOnly")?.components(separatedBy: ",")
        func wants(_ title: String) -> Bool { only?.contains(title) ?? true }
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            NSApp.activate()
            let bench = Bench(SampleDesign.makeWithRecords(120)), window = bench.window.window!
            func shoot(_ title: String, _ prepare: (FieldsSheetModel) -> Void) async {
                guard wants(title) else { return }
                let model = FieldsSheetModel(design: bench.design, person: bench.controller.data.records[1])
                prepare(model)
                let sheet = FieldsSheet.present(on: window, model: model) { _ in }
                try? await Task.sleep(for: .milliseconds(700))
                snapshot(sheet.window, name: "\(title)-\(suffix)")
                sheet.close()
                await wait { window.attachedSheet == nil }
            }
            func choose(_ name: String) -> (FieldsSheetModel) -> Void { { model in model.selection = model.draft.fields.first { $0.name == name }?.id } }
            await shoot("text", choose("Job Title"))
            await shoot("serial", choose("ID Number"))
            await shoot("date", choose("Issued"))
            await shoot("combined", choose("Full Name"))
            await shoot("after", choose("Expires"))
            await shoot("picture", choose("Photo"))
            await shoot("number") { model in
                model.add(.number)
                model.rename(model.selection!, to: "Points")
            }
            await shoot("problem") { model in
                choose("Department")(model)
                model.rename(model.selection!, to: "Photo")
            }
            await shoot("delete") { model in
                choose("Job Title")(model)
                model.deleteSelection()
            }
            if wants("smallest") {
                window.setFrame(NSRect(origin: window.frame.origin, size: window.minSize), display: true)
                for name in ["Job Title", "ID Number", "Expires"] {
                    let model = FieldsSheetModel(design: bench.design, person: bench.controller.data.records[1])
                    choose(name)(model)
                    let sheet = FieldsSheet.present(on: window, model: model) { _ in }
                    try? await Task.sleep(for: .milliseconds(700))
                    print("DTFieldsSnapshots: the window is \(window.frame), its sheet \(sheet.window.frame), the screen \(window.screen?.visibleFrame ?? .zero)")
                    snapshot(sheet.window, name: "smallest-\(name.components(separatedBy: " ")[0])-\(suffix)")
                    if name == "Job Title" {
                        snapshot(window, name: "smallest-window-\(suffix)")
                        model.setKind(.picture, of: model.selection!)
                        try? await Task.sleep(for: .milliseconds(700))
                        snapshot(sheet.window.attachedSheet ?? sheet.window, name: "smallest-question-\(suffix)")
                        model.answer(false)
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                    sheet.close()
                    await wait { window.attachedSheet == nil }
                }
            }
            bench.end()
            if wants("inspector") {
                // Tall enough for the whole inspector: a barcode that can't be made on a badge with no fields, one too fine for some
                // people, text, and a layer with two conditions.
                var plain = BadgeDesign.blank()
                plain.front.layers = [Layer(name: "EAN-13", content: .barcode(BarcodeContent(symbology: .ean13, value: "ABC")), placement: Placement(x: 5, y: 5, width: 40, height: 15))]
                var people = SampleDesign.makeWithRecords(120)
                people.front.layers.append(Layer(name: "Code 39", content: .barcode(BarcodeContent(symbology: .code39, value: "{Full Name}", showsText: false)),
                                                 placement: Placement(x: 5, y: 40, width: 60, height: 10)))
                let type = people.data.fields[2].id, issued = people.data.fields[5].id
                people.front.layers[3].rule = VisibilityRule(match: .any, conditions: [RuleCondition(field: type, test: .doesNotContain, value: "Engineer"),
                                                                                       RuleCondition(field: issued, test: .isLessThan, value: "2026-06-30")])
                for (title, design, index) in [("inspector-nofields", plain, 0), ("inspector-fine", people, 7), ("inspector-text", people, 3)] {
                    let bench = Bench(design), window = bench.window.window!
                    window.setContentSize(NSSize(width: 1000, height: 1080))
                    bench.controller.select([design.front.layers[index].id])
                    try? await Task.sleep(for: .milliseconds(1_200))
                    snapshot(window, name: "\(title)-\(suffix)")
                    // And its end, with Show When.
                    let scrolls = InspectorDebugOptions.scrollViews(in: bench.window.inspectorItem.viewController.view)
                    if let scroll = scrolls.max(by: { $0.frame.height < $1.frame.height }), let end = scroll.documentView?.frame.height {
                        scroll.contentView.scroll(to: CGPoint(x: 0, y: max(end - scroll.contentView.bounds.height, 0)))
                        scroll.reflectScrolledClipView(scroll.contentView)
                    }
                    try? await Task.sleep(for: .milliseconds(400))
                    snapshot(window, name: "\(title)-end-\(suffix)")
                    bench.end()
                }
            }
            if wants("contact") {
                let bench = Bench(contactDesign()), window = bench.window.window!
                window.setContentSize(NSSize(width: 1000, height: 1080))
                bench.window.dtInsertContactCard(nil)
                bench.controller.showRecord(bench.controller.data.records[0].id)
                if let id = bench.controller.singleSelectedLayer?.id { bench.controller.editLayers([id], "Notes") { $0.barcode?.contact?[.notes] = "In an emergency call the front desk." } }
                try? await Task.sleep(for: .milliseconds(1_200))
                let scrolls = InspectorDebugOptions.scrollViews(in: bench.window.inspectorItem.viewController.view)
                scrolls.max { $0.frame.height < $1.frame.height }?.contentView.scroll(to: CGPoint(x: 0, y: 420))
                try? await Task.sleep(for: .milliseconds(400))
                snapshot(window, name: "contact-\(suffix)")
                bench.end()
            }
            if wants("empty") {
                let empty = Bench(BadgeDesign.blank()), sheet = FieldsSheet.present(on: empty.window.window!, model: FieldsSheetModel(design: empty.design, person: nil)) { _ in }
                try? await Task.sleep(for: .milliseconds(700))
                snapshot(sheet.window, name: "empty-\(suffix)")
                sheet.close()
                empty.end()
            }
        }
        if wants("thumbnails") {
            let layers = Symbology.allCases.map { Layer(name: $0.title, content: .barcode(BarcodeContent(symbology: $0, value: "1")), placement: Placement(x: 0, y: 0, width: 20, height: 20)) }
                + MaskShape.allCases.map { Layer(name: "Photo", content: .placeholder(PlaceholderContent(mask: $0)), placement: Placement(x: 0, y: 0, width: 20, height: 20)) }
            let bench = Bench()
            let panel = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.contentView = NSHostingView(rootView: VStack(alignment: .leading) {
                ForEach(layers) { layer in Label { Text(layer.name) } icon: { SidebarLayerIcon(info: SidebarRowInfo(layer), controller: bench.controller) } }
            }.padding().scaleEffect(2).frame(width: 400, height: 1000))
            panel.setContentSize(NSSize(width: 400, height: 1000))
            panel.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            snapshot(panel, name: "thumbnails")
            panel.close()
            bench.end()
        }
        print("DTFieldsSnapshots: done")
    }

    /// A PNG of one window as the window server draws it, or failing that, as its views draw themselves. (The window list
    /// function is deprecated, but a debug build may still use it; it's looked up at run time.)
    private static func snapshot(_ window: NSWindow, name: String) {
        typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        var png: Data?
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
           let image = unsafeBitCast(symbol, to: Create.self)(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 4)?.takeRetainedValue() {
            png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        } else if let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            print("DTFieldsSnapshots: \(name) was drawn by the window's views")
            view.cacheDisplay(in: view.bounds, to: rep)
            png = rep.representation(using: .png, properties: [:])
        }
        print("DTFieldsSnapshot \(name): \(png?.base64EncodedString() ?? "")")
    }
}
#endif
