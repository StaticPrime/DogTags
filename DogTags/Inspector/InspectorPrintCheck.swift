#if DEBUG
import AppKit
import DogTagsKit
import SwiftUI

/// `-DTInspectorCheck YES` for the Print section and the marks it puts in the layers list. What it adds to the badge it takes away
/// again.
extension InspectorSelfCheck {
    func checkPrinting() async {
        guard let undo = controller.undoManager,
              let window = NSApp.windows.lazy.compactMap({ $0.windowController as? BadgeWindowController }).first(where: { $0.controller === controller }) else {
            return check("printing", false, "no badge window")
        }
        func box(_ name: String, _ x: Double) -> Layer {
            Layer(name: name, content: .shape(ShapeContent(kind: .rectangle, fill: .solid(.black))), placement: Placement(x: x, y: 5, width: 10, height: 10))
        }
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
        let before = controller.design
        await endEvent()
        let a = box("A", 5), b = box("B", 20), c = box("C", 35), d = box("D", 50)
        controller.insert([a, b, c, d], actionName: "Insert Shapes")
        var side = controller.side
        guard let group = side.groupLayers([c.id, d.id]) else { return check("printing", false, "couldn't group") }
        controller.editCurrentSide("Group", selecting: [a.id, b.id]) { $0 = side }
        await endEvent()
        let start = controller.design
        func layer(_ id: LayerID) -> Layer? { controller.side.layer(id: id) }
        func undone() async -> Bool {
            await endEvent()
            undo.undo()
            return controller.design == start
        }
        func target(_ ids: [LayerID]) -> InspectorTarget {
            controller.select(ids)
            return InspectorTarget(controller: controller)
        }
        func notes(_ ids: [LayerID]) -> [String] { InspectorPrinting.notes(for: ids.compactMap(layer), in: controller.side.groupChannels(of: ids)) }
        func marks() -> [LayerID: PrintMark] {
            var found: [LayerID: PrintMark] = [:]
            func look(_ nodes: [SidebarNode]) {
                for node in nodes {
                    if let mark = node.row.printing { found[node.id] = mark }
                    look(node.children ?? [])
                }
            }
            look(SidebarNode.nodes(for: controller.side.layers, asShown: controller.sideAsShown.layers, fields: controller.data.fields))
            return found
        }
        let ours = [a.id, b.id, c.id, d.id, group]
        check("layers print in color to begin with, with nothing to say", target([a.id, b.id]).shared { $0.channel } == .color && notes([a.id, b.id]) == [] && ours.allSatisfy { marks()[$0] == nil })

        var both = target([a.id, b.id])
        InspectorPrinting.setChannel(.metallic, of: both)
        check("metallic layers start as printed in color", [a.id, b.id].allSatisfy { layer($0)?.channel == .metallic && layer($0)?.fallback == .printInColor })
        check("it says no driver can be told yet", notes([a.id, b.id]).last == "No printer maker’s Mac driver can be told about these yet, so for now they print in color.", "\(notes([a.id, b.id]))")
        check("in one undo step", undo.undoActionName == "Change Printing")
        check("which undo takes back", await undone())
        both = target([a.id, b.id])
        InspectorPrinting.setChannel(.uv, of: both)
        check("the other special ones start as left out", [a.id, b.id].allSatisfy { layer($0)?.fallback == .leaveOut } && notes([a.id]).last == "No printer maker’s Mac driver can be told about this yet, so for now it’s left out of every print.", "\(notes([a.id]))")
        await endEvent()
        InspectorPrinting.setFallback(.printInColor, of: target([a.id]))
        await endEvent()
        check("layers that differ show Mixed", InspectorPrinting.sharedFallback(of: target([a.id, b.id])) == nil && notes([a.id, b.id]).last?.hasSuffix("each does what’s chosen here.") == true, "\(notes([a.id, b.id]))")
        InspectorPrinting.setChannel(.uv, of: target([a.id, b.id]))
        check("choosing what they have already changes nothing", layer(a.id)?.fallback == .printInColor)
        InspectorPrinting.setChannel(.resinBlack, of: target([b.id]))
        await endEvent()
        let mixed = target([a.id, b.id, c.id])
        check("so do different panels", mixed.shared { $0.channel } == nil && InspectorPrinting.sharedFallback(of: mixed) == .printInColor)
        InspectorPrinting.setFallback(.leaveOut, of: mixed)
        check("what happens otherwise is only for special ones", layer(a.id)?.fallback == .leaveOut && layer(b.id)?.fallback == .leaveOut && layer(b.id)?.channel == .resinBlack && layer(c.id)?.channel == .color)
        check("the layers list marks them", marks()[a.id]?.sentence == "For a UV panel, left out on printers that can’t print it" && marks()[b.id]?.sentence == "Printed with resin black" && marks()[c.id] == nil,
              "\(marks().mapValues(\.sentence))")
        await endEvent()
        while controller.design != start, undo.canUndo { undo.undo() }

        // What's said of resin black is what the engine makes of it.
        func ink(_ content: LayerContent) -> Double {
            var layer = a
            (layer.content, layer.channel) = (content, .resinBlack)
            layer.placement = Placement(x: 10, y: 10, width: 60, height: 30)
            let design = BadgeDesign(front: CardSide(layers: [layer])), plan = CardPlan(resin: ResinRule(threshold: 55))
            let raster = CardRaster(card: design.size, dotsPerInch: 300)
            guard let page = CardComposer.panels(.front, of: design, assets: AssetStore(), plan: plan, raster: raster)?.others[.resinBlack], let bytes = page.dataProvider?.data as Data? else { return 0 }
            let across = page.bitsPerPixel / 8
            var count = 0
            for y in 0..<page.height { for x in 0..<page.width where bytes[y * page.bytesPerRow + x * across] < 128 { count += 1 } }
            return Double(count)
        }
        func words(_ color: RGBAColor) -> Double { ink(.text(TextContent(string: "HHH", font: .bold.withSize(60), color: color))) }
        func fill(_ color: RGBAColor) -> Double { ink(.shape(ShapeContent(kind: .rectangle, fill: .solid(color)))) }
        let yellow = RGBAColor(hex: "#FFE000")!, gray = RGBAColor(hex: "#C0C0C0")!
        InspectorPrinting.setChannel(.resinBlack, of: target([a.id]))
        let said = notes([a.id]).joined(separator: " ")
        check("resin black is solid whatever the color of the letters", words(.black) > 1_000 && words(yellow) == words(.black) && said.contains("solid black") && said.contains("whatever color"),
              "\(words(.black)) \(words(yellow)) \(said)")
        check("but it says that white isn't printed", words(.white) == 0 && fill(.white) == 0 && said.contains("White isn’t printed"), "\(words(.white)) \(fill(.white)) \(said)")
        check("and that light fills are dots", fill(gray) > 1_000 && fill(gray) < fill(.black) / 2 && said.contains("dots"), "\(fill(gray)) \(fill(.black)) \(said)")
        await endEvent()
        while controller.design != start, undo.canUndo { undo.undo() }

        // Groups.
        InspectorPrinting.setChannel(.resinBlack, of: target([group]))
        check("a group takes it for all it holds", layer(group)?.channel == .resinBlack && layer(c.id)?.channel == .color && controller.side.groupChannels(of: [c.id, a.id]) == [.resinBlack, .color])
        check("the layers in it say so", notes([c.id]) == ["Its group is printed with resin black, and so is this."] && marks()[c.id]?.sentence == "Printed with resin black, like its group", "\(notes([c.id]))")
        await endEvent()
        InspectorPrinting.setChannel(.uv, of: target([c.id]))
        check("one with a choice of its own keeps it", controller.side.groupChannels(of: [c.id, a.id]) == [.resinBlack, .color] && marks()[c.id]?.sentence.hasPrefix("For a UV panel") == true
              && notes([group]).last == "Layers in the group with a choice of their own keep it.", "\(notes([group]))")
        await endEvent()
        InspectorPrinting.setChannel(.previewOnly, of: target([group]))
        check("nothing prints in a group that isn't printed", marks()[c.id]?.sentence == "Not printed, like its group" && notes([c.id]).last == "Its group isn’t printed, so neither is this.", "\(notes([c.id]))")
        check("and nothing else is said of them", notes([c.id]) == ["Its group isn’t printed, so neither is this."] && notes([c.id, d.id]) == ["Their group isn’t printed, so neither are these."],
              "\(notes([c.id])) \(notes([c.id, d.id]))")
        await endEvent()
        while controller.design != start, undo.canUndo { undo.undo() }

        // A group for a panel no driver can print: what's in it goes the way of the group, off the card to begin with.
        InspectorPrinting.setChannel(.uv, of: target([group]))
        let plan = CardPlan(resin: ResinRule(threshold: 55)), raster = CardRaster(card: controller.design.size, dotsPerInch: 100)
        func page() -> Data? { CardComposer.page(controller.currentSide, of: controller.design, assets: controller.assets, plan: plan, raster: raster)?.dataProvider?.data as Data? }
        let without = page()
        controller.editLayers([c.id, d.id], "Move") { $0.placement.y += 15 }
        check("a layer in a UV group isn't said to be printed with UV", page() == without && notes([c.id]).first == "Its group is for a UV panel, and so is this."
              && notes([c.id]).last?.contains("left out or printed in color, as chosen for the group") == true && notes([c.id, d.id]).first == "Their group is for a UV panel, and so are these.",
              "\(notes([c.id])) \(notes([c.id, d.id]))")
        await endEvent()
        while controller.design != start, undo.canUndo { undo.undo() }

        // Every mark has a picture, on this Mac at least.
        for channel in PrintChannel.allCases where channel != .color {
            var layer = a
            layer.channel = channel
            let symbol = PrintMark(layer)?.symbolName ?? ""
            check("\(channel.title) has a mark", NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, symbol)
        }

        // The section itself, by its pop-ups.
        let inspector = window.inspectorItem.viewController.view
        controller.select([a.id])
        try? await Task.sleep(for: .milliseconds(500))
        if let printed = ControlDriver.control("Printed with", in: inspector) {
            check("what happens otherwise shows only where it matters", ControlDriver.control("If the printer can’t", in: inspector) == nil)
            let offered = await ControlDriver.choose(["Clear Coat"], from: printed)
            check("the inspector offers each", offered == ["Color", "Resin Black", "UV", "Clear Coat", "Metallic", "Not Printed"], "\(String(describing: offered))")
            check("choosing one there changes the layer", layer(a.id)?.channel == .overlayMask)
            if let fallback = ControlDriver.control("If the printer can’t", in: inspector) {
                let offered = await ControlDriver.choose(["Print in Color"], from: fallback)
                check("then what happens otherwise can be chosen", offered == ["Leave Out", "Print in Color"] && layer(a.id)?.fallback == .printInColor, "\(String(describing: offered))")
            } else { check("then what happens otherwise can be chosen", false, ControlDriver.outline(of: inspector)) }
        } else { check("the inspector offers each", false, ControlDriver.outline(of: inspector)) }
        await endEvent()
        while controller.design != before, undo.canUndo { undo.undo() }
        check("printing undone", controller.design == before)
        controller.select([])
        undo.removeAllActions()
    }
}
#endif
