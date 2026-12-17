import AppKit
import DogTagsKit

// The Insert menu, and the toolbar's Text, Image and Shape controls. New layers go on top (a gradient background goes at
// the bottom) and are selected, each as one undo step.

extension BadgeWindowController {
    /// A text box across the middle of the card, ready to type into.
    @objc func dtInsertText(_ sender: Any?) {
        commandsFinishTyping()
        let layer = commandsTextLayer("Text", font: .bold, center: commandsCardCenter())
        controller.insert([layer], actionName: "Insert Text")
        window?.makeFirstResponder(canvas)
        canvas.beginTextEditing(layer.id)
    }

    /// Asks for picture files and places them in the middle of the card.
    @objc func dtInsertImage(_ sender: Any?) {
        commandsFinishTyping()
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ImageImport.readableTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Insert"
        panel.message = "Choose pictures to place on the card."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self else { return }
            let urls = panel.urls
            let (layers, skipped) = self.commandsImageLayers(from: urls, offset: 0)
            if !layers.isEmpty { self.controller.insert(layers, actionName: layers.count == 1 ? "Insert Image" : "Insert Images") }
            if !skipped.isEmpty {
                // After the open panel has gone, so the alert has the window to itself.
                DispatchQueue.main.async {
                    self.commandsShowProblem(skipped.count == 1 ? "The picture couldn’t be placed" : "Some pictures couldn’t be placed",
                                             detail: self.commandsUnreadableDetail(skipped))
                }
            }
        }
    }

    /// A shape in the middle of the card: 20 × 20 mm, or for a line, 30 mm long with a 2 pt stroke. The sender carries
    /// the `ShapeKind` raw value.
    @objc func dtInsertShape(_ sender: Any?) {
        guard let kind = commandsValue(of: sender).flatMap(ShapeKind.init(rawValue:)) else { return }
        commandsFinishTyping()
        let line = kind == .line
        let width = line ? 30.0 : 20, height = line ? 2.0 : 20
        let content = line ? ShapeContent(kind: .line, fill: .none, stroke: Stroke(color: .black, width: 2)) : ShapeContent(kind: kind)
        let center = commandsCardCenter()
        let layer = Layer(name: kind.title, content: .shape(content),
                          placement: Placement(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height))
        controller.insert([layer], actionName: "Insert \(kind.title)")
    }

    /// A rectangle with a two-color gradient behind everything else, covering the card and its bleed.
    @objc func dtInsertGradient(_ sender: Any?) {
        commandsFinishTyping()
        let design = controller.design
        let area = design.bounds.insetBy(dx: -design.margins.bleed, dy: -design.margins.bleed)
        let gradient = Gradient(from: RGBAColor(red: 0.78, green: 0.86, blue: 0.95), to: .white, angle: 90)
        let layer = Layer(name: "Background Gradient", content: .shape(ShapeContent(kind: .rectangle, fill: .linearGradient(gradient))),
                          placement: Placement(frame: area))
        controller.editCurrentSide("Insert Gradient Background", selecting: [layer.id]) { $0.layers.insert(layer, at: 0) }
    }

    /// A text layer centered on `center`: about 70% of the card wide and tall enough for its lines.
    func commandsTextLayer(_ string: String, font: FontSpec, center: CGPoint) -> Layer {
        let size = controller.design.size
        let width = (size.width * 0.7).rounded()
        // A line of 12 pt type takes about 5 mm; one line gets a 9 mm box.
        let lines = Double(max(string.components(separatedBy: .newlines).count, 1))
        let height = min(max(9, (lines * 5 + 4).rounded()), size.height)
        return Layer(name: "Text", content: .text(TextContent(string: string, font: font, alignment: .center)),
                     placement: Placement(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height))
    }
}
