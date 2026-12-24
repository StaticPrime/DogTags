#if DEBUG
import AppKit
import DogTagsKit
import SwiftUI

/// The parts of `-DTFieldsCheck` about what's on the card for the person shown, and about controls worked as a person works
/// them: conditions in the inspector, the Edit Fields sheet's own, and fields put into text.
extension FieldsCheck {
    static func views<Wanted: NSView>(_ kind: Wanted.Type, in view: NSView?) -> [Wanted] {
        guard let view else { return [] }
        return ((view as? Wanted).map { [$0] } ?? []) + view.subviews.flatMap { views(kind, in: $0) }
    }

    /// A card with layers only a visitor has, and one visitor and one employee.
    private static func visitorCard() -> (bench: Bench, layers: [String: LayerID], people: [RecordID]) {
        let name = DataField(name: "Full Name"), type = DataField(name: "Type")
        let visitors = VisibilityRule(conditions: [RuleCondition(field: type.id, test: .equals, value: "Visitor")])
        func box(_ name: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double, rule: VisibilityRule? = nil) -> Layer {
            var layer = Layer(name: name, content: .shape(ShapeContent(kind: .rectangle)), placement: Placement(x: x, y: y, width: width, height: height))
            layer.rule = rule
            return layer
        }
        var group = Layer(name: "Group", content: .group(GroupContent(layers: [box("Inner", 10, 38, 20, 8), box("Other", 40, 38, 20, 8)])),
                          placement: Placement(x: 0, y: 0, width: 1, height: 1))
        group.refreshGroupBounds()
        group.rule = visitors
        var picture = Layer(name: "Picture", content: .image(ImageContent(asset: AssetStore.id(for: Data([1]), fileExtension: "png"), pixelWidth: 100, pixelHeight: 100)), placement: Placement(x: 70, y: 8, width: 10, height: 10))
        picture.rule = visitors
        let layers = [box("Band", 0, 34, 85.6, 16), box("Plain", 5, 21, 10, 7), box("Mark", 50, 21, 14, 7, rule: visitors), group, picture,
                      Layer(name: "Name", content: .text(TextContent(string: "{Full Name}")), placement: Placement(x: 5, y: 6, width: 40, height: 8))]
        var design = BadgeDesign.blank()
        design.front.layers = layers
        design.data = BadgeData(fields: [name, type], records: [BadgeRecord(values: [name.id: "Ana Silva", type.id: "Visitor"]), BadgeRecord(values: [name.id: "Bo Chen", type.id: "Employee"])])
        let bench = Bench(design)
        return (bench, Dictionary(design.front.allLayers.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first }), design.data.records.map(\.id))
    }

    /// What the person on the card doesn't have can't be reached on the card: with Tab, the pointer or VoiceOver, or lined up with.
    static func checkCard() async {
        let (bench, ids, people) = visitorCard(), canvas = bench.window.canvas, controller = bench.controller
        defer { bench.end() }
        try? await Task.sleep(for: .milliseconds(200))
        func reached() -> Set<LayerID> {
            controller.select([])
            var reached = Set<LayerID>()
            for _ in 0..<8 where canvas.selectNeighborLayer(forward: true) { reached.formUnion(controller.selectedLayerIDs) }
            return reached
        }
        controller.showRecord(people[0])
        check("Tab goes through everything a visitor has", reached() == Set(controller.side.layers.map(\.id)))
        controller.showRecord(people[1])
        check("Tab passes over what an employee hasn't", reached() == Set([ids["Band"]!, ids["Plain"]!, ids["Name"]!]), "\(reached().compactMap { controller.side.layer(id: $0)?.name })")
        controller.select([ids["Mark"]!])
        canvas.selectNeighborLayer(forward: true)
        check("from a layer that isn't there, Tab goes on to one that is", controller.singleSelectedLayer?.name == "Name", controller.singleSelectedLayer?.name ?? "none")

        bench.window.selectAll(nil)
        check("Select All leaves out what an employee hasn't", Set(controller.selectedLayerIDs) == Set([ids["Band"]!, ids["Plain"]!, ids["Name"]!]))
        controller.showRecord(people[0])
        bench.window.selectAll(nil)
        check("and takes in everything a visitor has", Set(controller.selectedLayerIDs) == Set(controller.side.layers.map(\.id)))
        controller.select([])

        /// Drags a layer to the right as the mouse does, and says where it came to.
        func drag(_ name: String, by distance: Double) -> Double {
            guard let layer = controller.side.layer(id: ids[name]!), let window = canvas.window else { return .nan }
            func event(_ type: NSEvent.EventType, _ offset: Double) -> NSEvent {
                let point = canvas.convert(canvas.viewPoint(fromCard: CGPoint(x: layer.placement.center.x + offset, y: layer.placement.center.y)), to: nil)
                return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            canvas.mouseDown(with: event(.leftMouseDown, 0))
            for step in 1...5 { canvas.mouseDragged(with: event(.leftMouseDragged, distance * Double(step) / 5)) }
            canvas.mouseUp(with: event(.leftMouseUp, distance))
            defer { controller.editLayers([layer.id], "Move") { $0.placement = layer.placement } }
            return controller.side.layer(id: layer.id)?.placement.x ?? .nan
        }
        controller.showRecord(people[0])
        let lined = drag("Plain", by: 45.3)
        check("a layer lines up with a visitor's mark", abs(lined - 50) < 1e-6, "\(lined)")
        controller.showRecord(people[1])
        let loose = drag("Plain", by: 45.3)
        check("but not with one that isn't there", abs(loose - 50.3) < 1e-6, "\(loose)")

        let inner = CGPoint(x: 20, y: 42)
        controller.showRecord(people[0])
        controller.select([ids["Inner"]!])
        check("inside a group, a click picks its layers", canvas.clickedLayer(at: inner)?.id == ids["Inner"])
        controller.showRecord(people[1])
        check("a group that isn't there has none to pick", canvas.clickedLayer(at: inner)?.id == ids["Band"], canvas.clickedLayer(at: inner)?.name ?? "none")

        let corner = CGPoint(x: 75, y: 13)
        check("a picture that isn't there can't be dropped on", canvas.dropImageLayer(at: corner) == nil)
        controller.showRecord(people[0])
        check("one that is can", canvas.dropImageLayer(at: corner)?.id == ids["Picture"])
        controller.select([])
        canvas.updateLayerHover(at: canvas.viewPoint(fromCard: CGPoint(x: 57, y: 24)))
        check("the pointer finds the mark", canvas.interaction.hoveredLayerID == ids["Mark"])
        controller.showRecord(people[1])
        check("its outline goes with it", canvas.interaction.hoveredLayerID == nil)

        let element = canvas.accessibilityElement(for: ids["Name"]!)
        check("VoiceOver reads the person's name, as the card shows it", element.accessibilityValue() as? String == "Bo Chen", "\(element.accessibilityValue() ?? "nothing")")
        controller.showRecord(nil)
        check("and the field's name on the design", element.accessibilityValue() as? String == "{Full Name}", "\(element.accessibilityValue() ?? "nothing")")
    }

    /// Conditions typed and taken away in the inspector itself.
    static func checkConditions() async {
        let (bench, ids, _) = visitorCard(), controller = bench.controller, type = bench.field("Type")!, mark = ids["Mark"]!
        defer { bench.end() }
        let values = ["Visitor", "Guest", "Contractor"]
        controller.editLayers([mark], "Rule") { $0.rule = VisibilityRule(match: .any, conditions: values.map { RuleCondition(field: type.id, test: .equals, value: $0) }) }
        bench.window.window?.setContentSize(NSSize(width: 1100, height: 1000))
        controller.select([mark])
        await endEvent()
        let start = controller.design, inspector = bench.window.inspectorItem.viewController.view
        func kept() -> [String] { controller.side.layer(id: mark)?.rule?.conditions.map(\.value) ?? [] }
        /// Types into the value of the condition that has `value`, and leaves it there.
        func typeValue(_ text: String, over value: String) async -> Bool {
            var field: NSTextField?
            await wait(5) {
                if let scroll = InspectorDebugOptions.scrollViews(in: inspector).max(by: { $0.frame.height < $1.frame.height }), let end = scroll.documentView?.frame.height {
                    scroll.contentView.scroll(to: CGPoint(x: 0, y: max(end - scroll.contentView.bounds.height, 0)))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                field = views(NSTextField.self, in: inspector).first { $0.stringValue == value }
                return field != nil
            }
            guard let field else { return false }
            bench.window.window?.makeFirstResponder(field)
            try? await Task.sleep(for: .milliseconds(200))
            guard let editor = field.currentEditor() as? NSTextView else { return false }
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
            try? await Task.sleep(for: .milliseconds(150))
            return true
        }
        func restart() async {
            bench.window.window?.makeFirstResponder(bench.window.canvas)
            try? await Task.sleep(for: .milliseconds(200))
            controller.perform("Start Over") { $0 = start }
            controller.select([mark])
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard await typeValue("Vis", over: "Visitor") else { return check("a condition's value can be typed", false, "\(views(NSTextField.self, in: inspector).map(\.stringValue))") }
        InspectorRules.removeCondition(at: 0, from: InspectorTarget(controller: controller))
        try? await Task.sleep(for: .milliseconds(300))
        bench.window.window?.makeFirstResponder(bench.window.canvas)
        try? await Task.sleep(for: .milliseconds(300))
        check("taking away a condition while its value is typed leaves the others alone", kept() == ["Guest", "Contractor"], "\(kept())")

        await restart()
        guard await typeValue("Host", over: "Guest") else { return check("another condition's value can be typed", false) }
        InspectorRules.removeCondition(at: 0, from: InspectorTarget(controller: controller))
        try? await Task.sleep(for: .milliseconds(300))
        bench.window.window?.makeFirstResponder(bench.window.canvas)
        try? await Task.sleep(for: .milliseconds(300))
        check("a value typed goes to its own condition, wherever that is by then", kept() == ["Host", "Contractor"], "\(kept())")
    }

    /// What the sheet shows as a field is made another kind.
    static func checkControls() async {
        let bench = Bench(), window = bench.window.window!, controller = bench.controller
        defer { bench.end() }
        let hired = bench.field("Hired")!.id, name = bench.field("Full Name")!.id
        let model = FieldsSheetModel(design: controller.design, person: nil)
        let sheet = FieldsSheet.present(on: window, model: model) { bench.window.applyFields($0) }
        await wait { window.attachedSheet != nil }
        model.setKind(.picture, of: name)
        check("choosing a kind that loses values asks, and nothing has changed yet", model.question != nil && model.field?.kind == .text)
        model.answer(true)
        let summary = model.field.map(model.summary) ?? ""
        check("a text field made one for pictures has none", model.field?.kind == .picture && summary.contains("0 of 2 records have a picture"), summary)
        model.setKind(.text, of: name)
        check("and made text again, it has its values", model.question == nil && model.field.map(model.summary)?.contains("Every record has a value.") == true, model.field.map(model.summary) ?? "")

        // The placeholder that shows it is left with nothing, though no record has a picture.
        let photo = DataField(name: "Portrait", kind: .picture)
        var pictured = controller.design
        pictured.data.fields.append(photo)
        pictured.front.layers.append(Layer(name: "Their Photo", content: .placeholder(PlaceholderContent(field: photo.id)), placement: Placement(x: 5, y: 5, width: 20, height: 25)))
        let other = FieldsSheetModel(design: pictured, person: nil, selecting: photo.id)
        other.setKind(.text, of: photo.id)
        if case let .change(_, _, detail)? = other.question {
            check("a picture field a placeholder shows isn't made text without asking", detail == "It’s used by “Their Photo” on the front, which will be left without a field.", detail)
        } else { check("a picture field a placeholder shows isn't made text without asking", false) }
        other.answer(true)
        other.setKind(.number, of: photo.id)
        check("which is asked once", other.question == nil && other.field?.kind == .number)

        // A pattern of one's own for numbers isn't one for dates.
        func typed() -> [String] { views(NSTextField.self, in: sheet.window.contentView).filter(\.isEditable).map(\.stringValue) }
        model.selection = name
        model.setKind(.number, of: name)
        model.setFormat("0.0", of: name)
        model.selection = hired
        await wait { typed() == ["Hired"] }
        model.selection = name
        await wait { typed().count == 2 }
        check("a pattern of one's own is there to type in", typed() == ["Full Name", "0.0"], "\(typed())")
        model.setKind(.date, of: name)
        try? await Task.sleep(for: .milliseconds(400))
        check("a field made another kind starts with that kind's usual way", model.field?.format == nil && typed() == ["Full Name"], "\(typed())")
        sheet.close()
        await wait { window.attachedSheet == nil }
        check("closing it changes nothing", !bench.undo.canUndo)
    }

    /// Fields put into text on the card: in place of what's selected, and undone with the typing.
    static func checkText() async {
        let bench = Bench(), canvas = bench.window.canvas, id = bench.layers[0].id
        defer { bench.end() }
        let item = bench.item(#selector(BadgeCommands.dtInsertField(_:)), bench.field("Hired")!.id.uuidString)
        canvas.beginTextEditing(id)
        guard let view = canvas.chrome.textEditor?.textView else { return check("text can be typed on the card", false) }
        /// Ends the event going on, however long the app takes to get to it: until then, what comes next is in the same undo step.
        func endStep() async {
            for _ in 0..<50 {
                await endEvent()
                if view.undoManager?.groupingLevel == 0 { return }
            }
        }
        view.insertText("Since then, {Full Name}", replacementRange: NSRange(location: 0, length: (view.string as NSString).length))
        await endStep()
        view.setSelectedRange(NSRange(location: 6, length: 4))
        bench.window.dtInsertField(item)
        check("a field takes the place of what's selected", view.string == "Since {Hired}, {Full Name}", view.string)
        await endStep()
        view.undoManager?.undo()
        check("Undo while typing takes it back", view.string == "Since then, {Full Name}", view.string)
        view.undoManager?.redo()
        check("and Redo puts it in again", view.string == "Since {Hired}, {Full Name}", view.string)
        canvas.endTextEditing(commit: true)
        await endEvent()
        check("the badge has it as one step", bench.layers[0].text?.string == "Since {Hired}, {Full Name}" && bench.undo.undoActionName == "Typing", bench.layers[0].text?.string ?? "")
        bench.undo.undo()
        check("which goes back in one", bench.layers[0].text?.string == "{Full Name}" && !bench.undo.canUndo)
    }
}
#endif
