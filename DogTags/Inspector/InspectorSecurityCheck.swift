#if DEBUG
import AppKit
import DogTagsKit
import SwiftUI

/// `-DTInspectorCheck YES` for the sections of patterns, microtext and looks, the hologram fill and the ready-made blends. What it adds to the badge it takes away again.
extension InspectorSelfCheck {
    func checkSecurity() async {
        guard let undo = controller.undoManager,
              let window = NSApp.windows.lazy.compactMap({ $0.windowController as? BadgeWindowController }).first(where: { $0.controller === controller }) else {
            return check("security sections", false, "no badge window")
        }
        let inspector = window.inspectorItem.viewController.view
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
        func pause() async { try? await Task.sleep(for: .milliseconds(400)) }
        func layer(_ id: LayerID) -> Layer? { controller.side.layer(id: id) }
        func pattern(_ id: LayerID) -> PatternContent? { layer(id)?.pattern }
        func target(_ ids: [LayerID]) -> InspectorTarget {
            controller.select(ids)
            return InspectorTarget(controller: controller)
        }
        func added(_ command: () -> Void) async -> LayerID {
            command()
            await endEvent()
            return controller.selectedLayerIDs.first ?? UUID()
        }
        let before = controller.design
        await endEvent()
        controller.select([])
        let rosette = await added { window.dtInsertPattern(PatternKind.rosette.rawValue) }, lines = await added { window.dtInsertPattern(PatternKind.fineLines.rawValue) }
        let words = await added { window.dtInsertPattern(PatternKind.words.rawValue) }, microtext = await added { window.dtInsertMicrotext(nil) }
        let hologram = await added { window.dtInsertHologram(nil) }
        let start = controller.design
        /// Undoes one step, and says whether that was all of it.
        func undone() async -> Bool {
            await endEvent()
            undo.undo()
            defer { while controller.design != start, undo.canUndo { undo.undo() } }
            return controller.design == start
        }

        // Another kind of pattern takes its usual settings, and keeps what was chosen.
        controller.editLayers([rosette], "Change") { $0.pattern?.lineWidth = 0.6 }
        await endEvent()
        InspectorPatterns.setKind(.fineLines, of: target([rosette]))
        let usual = PatternContent(kind: .fineLines)
        check("another pattern keeps the line width chosen, with its own waves", pattern(rosette)?.lineWidth == 0.6 && pattern(rosette)?.repeats == usual.repeats && pattern(rosette)?.spacing == usual.spacing)
        check("and its own name", layer(rosette)?.name == "Fine Lines" && undo.undoActionName == "Change Pattern")
        InspectorPatterns.setKind(.words, of: target([rosette]))
        check("small words have a size of their own", pattern(rosette)?.spacing == PatternContent(kind: .words).spacing && pattern(rosette)?.string == "AUTHENTIC" && pattern(rosette)?.angle == -30)
        controller.editLayers([rosette], "Rename") { $0.name = "Mine" }
        InspectorPatterns.setKind(.ribbon, of: target([rosette]))
        check("a name that was typed stays", layer(rosette)?.name == "Mine")
        while controller.design != start, undo.canUndo { undo.undo() }

        // Several at once.
        let both = target([rosette, lines, words])
        check("patterns that differ show Mixed", both.shared { $0.pattern?.kind } == nil && both.sharedNumber { $0.pattern?.spacing } == nil)
        InspectorPatterns.setKind(.rays, of: both)
        check("a kind chosen goes to all of them", [rosette, lines, words].allSatisfy { pattern($0)?.kind == .rays })
        check("in one undo step", await undone())
        let seeds = [rosette, lines, words].compactMap { pattern($0)?.seed }
        // Should steps have run together all the same, undoing one took the patterns away too, and there's nothing left to check.
        guard seeds.count == 3 else {
            check("the patterns are there after undoing one step", false, "\(controller.side.layers.map(\.name))")
            while controller.design != before, undo.canUndo { undo.undo() }
            return
        }
        InspectorPatterns.chooseAnotherVariation(of: target([rosette, lines, words]))
        check("Another Variation gives each its next", pattern(rosette)?.seed == seeds[0] + 1 && pattern(lines)?.seed == seeds[1] + 1 && pattern(words)?.seed == seeds[2])
        check("which undo takes back", await undone())
        check("the last variation of all has a next one", InspectorVariations.next(after: .max) == .min && InspectorVariations.seed(1e300) == 999_999_999 && InspectorVariations.seed(-5) == 0 && InspectorVariations.seed(.nan) == nil)

        // A drag is one step, however long it is.
        let depth = target([rosette, lines]).number("Change Depth", key: "patternDepth", read: { $0.pattern?.depth }, write: { layer, value in layer.pattern?.depth = value })
        controller.beginContinuousGesture()
        for step in 1...20 { depth.wrappedValue = Double(step) / 20 }
        controller.stopContinuousEdit()
        check("a drag of a slider reaches each", pattern(rosette)?.depth == 1 && pattern(lines)?.depth == 1 && undo.undoActionName == "Change Depth")
        check("and is one undo step", await undone())

        // What's said of microtext.
        func note(_ string: String, _ size: CGSize = CGSize(width: 80, height: 48), _ path: MicrotextPath = .frame, points: Double = 3, name: String? = nil) -> (text: String, isProblem: Bool) {
            InspectorMicrotexts.note(for: MicrotextContent(string: string, path: path, font: FontSpec.bold.withSize(points)), size: size, name: name)
        }
        let fits = note("ANA SILVA", name: "Ana Silva")
        check("microtext that fits says how often it repeats", !fits.isProblem && fits.text.hasPrefix("The words repeat ") && fits.text.hasSuffix(" times for Ana Silva."), fits.text)
        let cut = note(String(repeating: "Ana Silva ", count: 60), CGSize(width: 20, height: 10))
        check("microtext that's cut says so", cut.isProblem && cut.text.contains("the end is left off"), cut.text)
        check("microtext with no room says so", note("ANA", CGSize(width: 0.2, height: 0.2), points: 40).isProblem && note("  ").text.contains("no words") && note("ANA🙂").text.contains("emoji"))
        check("a name that's no field's is pointed out", InspectorPatterns.strangerNote(in: "{Nobody} {Full Name}", data: BadgeData(fields: [DataField(name: "Full Name")]))?.contains("“Nobody”") == true
              && InspectorPatterns.strangerNote(in: "{Full Name}", data: BadgeData(fields: [DataField(name: "Full Name")])) == nil)

        // Looks.
        controller.insert([Layer(name: "Photo", content: .placeholder(PlaceholderContent(kind: .photo)), placement: Placement(x: 5, y: 5, width: 20, height: 25))], actionName: "Insert Photo")
        await endEvent()
        let photo = controller.selectedLayerIDs.first ?? UUID(), withPhoto = controller.design
        InspectorLooks.makeGhost(target([photo]))
        check("Make Ghost", layer(photo)?.look == .ghost && layer(photo)?.opacity == Layer.ghostOpacity && undo.undoActionName == "Make Ghost Image")
        await endEvent()
        InspectorLooks.reset(target([photo]))
        check("Reset Look puts it all back", controller.design == withPhoto)
        await endEvent()

        // What's said of printing.
        func notes(_ id: LayerID, _ channel: PrintChannel) -> [String] {
            guard var one = layer(id) else { return [] }
            one.channel = channel
            return InspectorPrinting.notes(for: [one], in: [.color])
        }
        check("the clear coat's note tells of the watermark and Preview Tilting", notes(rosette, .overlayMask).contains { $0.contains("watermark") } && notes(rosette, .overlayMask).contains { $0.contains("View ▸ Preview Tilting") }
              && !notes(hologram, .overlayMask).contains { $0.contains("watermark") } && notes(hologram, .metallic).contains { $0.contains("View ▸ Preview Tilting") })
        check("UV's tells of the black light", notes(rosette, .uv).contains { $0.contains("View ▸ Preview in Black Light") } && notes(rosette, .uv).last?.hasPrefix("No printer maker’s Mac driver") == true)
        check("resin black's says that pale lines are solid", notes(rosette, .resinBlack).joined().contains("much darker") && notes(hologram, .resinBlack).joined().contains("lost in black"))
        let titles = Set((NSApp.mainMenu?.items ?? []).flatMap { $0.submenu?.items ?? [] }.map(\.title))
        check("the menus have what the notes name", ["Preview Tilting", "Preview in Black Light", "Hologram Look"].allSatisfy { title in titles.contains { $0.hasSuffix(title) } }, "\(titles.sorted())")

        // Blends.
        check("each blend has two inks or more, end to end", InspectorBlend.all.allSatisfy { $0.stops.count >= 2 && $0.stops.first?.location == 0 && $0.stops.last?.location == 1 && InspectorBlend.matching($0.stops) == $0 }
              && Set(InspectorBlend.all.map(\.name)).count == InspectorBlend.all.count)

        // Small pictures.
        for id in [rosette, lines, hologram] {
            let key = layer(id).flatMap(SidebarThumbnailKey.init)
            check("the layers list has a picture of \(layer(id)?.name ?? "")", key.flatMap(SidebarThumbnails.drawnPicture) != nil)
            if var moved = layer(id) {
                moved.placement.x += 10
                check("the same one when it's moved", SidebarThumbnailKey(moved) == key)
            }
        }
        check("words and microtext have a symbol", [words, microtext].allSatisfy { id in layer(id).map { SidebarThumbnailKey($0) == nil && NSImage(systemSymbolName: SidebarRowInfo($0).symbolName, accessibilityDescription: nil) != nil } == true })

        // What VoiceOver says.
        func said(_ id: LayerID) -> CanvasLayerDescription.Description? { layer(id).map(CanvasLayerDescription.describe) }
        check("VoiceOver says what they are", said(rosette)?.roleDescription == "rosette pattern" && said(words)?.roleDescription == "repeated words" && said(words)?.value == "AUTHENTIC"
              && said(microtext)?.roleDescription == "microtext around its frame" && said(hologram)?.value == "Pastel hologram look")

        // The sections themselves, by their controls.
        while controller.design != start, undo.canUndo { undo.undo() }
        await endEvent()
        func press(_ name: String, _ what: String, _ passed: () -> Bool) async {
            guard let button = ControlDriver.control(name, in: inspector) else { return check(what, false, ControlDriver.outline(of: inspector)) }
            button.press()
            await pause()
            check(what, passed())
        }
        func choose(_ title: String, from name: String, _ what: String, _ passed: ([String]) -> Bool) async {
            guard let control = ControlDriver.control(name, in: inspector) else { return check(what, false, ControlDriver.outline(of: inspector)) }
            let offered = await ControlDriver.choose([title], from: control)
            await pause()
            check(what, offered.map(passed) == true, "\(String(describing: offered))")
        }
        controller.select([rosette])
        await pause()
        let seed = pattern(rosette)?.seed ?? 0
        await press("Another Variation", "the button chooses another variation") { pattern(rosette)?.seed == seed + 1 }
        await choose("Hologram Look", from: "Ink", "the ink can have a hologram's look") { offered in
            guard case .iridescent? = pattern(rosette)?.ink else { return false }
            return offered == ["Color", "Linear Gradient", "Radial Gradient", "Hologram Look"]
        }
        check("it's said to be ink", ControlDriver.words(in: inspector).contains("Ink that looks like a hologram. It moves only on screen."))
        await choose("Gold", from: "Colors", "its colors can be chosen") { offered in
            guard case let .iridescent(shine)? = pattern(rosette)?.ink else { return false }
            return shine.palette == .gold && offered == IridescencePalette.allCases.map(\.title)
        }
        await choose("Linear Gradient", from: "Ink", "or a gradient") { _ in pattern(rosette)?.ink.gradient != nil }
        if let menu = ControlDriver.control("Rainbow", in: inspector) ?? ControlDriver.control("Choose", in: inspector) {
            let offered = await ControlDriver.choose([InspectorBlend.all[1].name], from: menu)
            await pause()
            check("a blend changes the gradient's inks", pattern(rosette)?.ink.gradient?.stops == InspectorBlend.all[1].stops && offered == InspectorBlend.all.map(\.name), "\(String(describing: offered))")
        } else {
            check("a blend changes the gradient's inks", false, ControlDriver.outline(of: inspector))
        }
        await choose("Copy Mark", from: "Pattern", "a copy mark says how it looks on screen") { offered in
            offered == PatternKind.allCases.map(\.title) && ControlDriver.words(in: inspector).contains(InspectorPatterns.copyMarkNote)
        }
        check("and has no variations", ControlDriver.control("Another Variation", in: inspector) == nil)
        controller.select([hologram])
        await pause()
        await choose("Oval", from: "Shape", "a hologram can have another shape") { offered in
            offered == ShapeKind.allCases.map(\.title) && layer(hologram)?.shape?.kind == .ellipse && layer(hologram)?.hasHologramLook == true
        }

        // Typed past the limits.
        func type(_ text: String, intoFieldShowing shown: String) async -> Bool {
            guard let field = InspectorCheckFields.fields(in: inspector).first(where: { $0.stringValue == shown }), let window = window.window else { return false }
            window.makeFirstResponder(field)
            await pause()
            guard let editor = field.currentEditor() as? NSTextView else { return false }
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
            await pause()
            window.makeFirstResponder(nil)
            await endEvent()
            return true
        }
        while controller.design != start, undo.canUndo { undo.undo() }
        controller.select([lines])
        await pause()
        let typed = await type("99", intoFieldShowing: "3")
        check("more waves than there can be are brought back", typed && pattern(lines)?.repeats == 60, "\(typed) \(pattern(lines)?.repeats ?? 0)")
        let thick = await type("900", intoFieldShowing: "0.25 pt"), thickness = pattern(lines)?.lineWidth
        check("so is a line far too wide", thick && thickness == InspectorPatterns.lineWidths.upperBound, "\(thick) \(thickness ?? 0)")
        controller.select([microtext])
        await pause()
        let small = await type("0.1", intoFieldShowing: "3 pt")
        check("and type too small to keep in a file", small && layer(microtext)?.microtext?.font.size == 1, "\(small) \(layer(microtext)?.microtext?.font.size ?? 0)")
        let changed = controller.design
        check("all of it is the same from a file", (try? BadgeFile.read(BadgeFile.write(changed, assets: controller.assets)))?.design == changed)

        await endEvent()
        while controller.design != before, undo.canUndo { undo.undo() }
        check("security layers undone", controller.design == before)
        controller.select([])
        undo.removeAllActions()
    }
}
#endif
