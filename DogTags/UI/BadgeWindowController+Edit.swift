import AppKit
import DogTagsKit

// The Edit menu: the clipboard, deleting, selecting and duplicating layers. While text is being typed on the card, the
// text view takes Cut, Copy, Paste, Delete and Select All itself (see `+Commands`).

extension BadgeWindowController {
    @objc func cut(_ sender: Any?) {
        commandsFinishTyping()
        guard commandsCopySelection() else { return NSSound.beep() }
        controller.deleteSelection(actionName: "Cut")
    }

    @objc func copy(_ sender: Any?) {
        commandsFinishTyping()
        if !commandsCopySelection() { NSSound.beep() }
    }

    @objc func paste(_ sender: Any?) {
        commandsFinishTyping()
        if !commandsPaste(from: .general) { NSSound.beep() }
    }

    /// Pastes layers copied in DogTags where they were (then 2 mm further each time the same thing is pasted again);
    /// pictures and picture files from other apps as image layers; and text as a text layer. Returns false when there was
    /// nothing to paste.
    @discardableResult
    func commandsPaste(from pasteboard: NSPasteboard) -> Bool {
        guard let contents = Clipboard.contents(of: pasteboard) else { return false }
        let kind = controller.currentSide, document = controller.documentID
        let offset = Clipboard.pasteOffset(on: kind, of: document, from: pasteboard)
        var layers: [Layer] = []
        switch contents {
        case let .layers(clipboard):
            layers = Clipboard.layers(from: clipboard, into: controller, offset: offset)
        case let .files(urls):
            let (made, skipped) = commandsImageLayers(from: urls, offset: offset)
            layers = made
            if !skipped.isEmpty {
                commandsShowProblem(made.isEmpty ? "There’s no picture to paste" : "Some files couldn’t be pasted",
                                    detail: commandsUnreadableDetail(skipped))
                if made.isEmpty { return true }
            }
        case let .pictures(pictures):
            for (index, picture) in pictures.enumerated() {
                let center = commandsCardCenter(offset: offset + Double(index) * Clipboard.offsetStep)
                if let layer = ImageImport.makeLayer(from: picture.data, fileExtension: picture.fileExtension, name: "Image",
                                                     in: controller, center: center) {
                    layers.append(layer)
                }
            }
        case let .text(text):
            layers = [commandsTextLayer(text, font: .default, center: commandsCardCenter(offset: offset))]
        }
        guard !layers.isEmpty else { return false }
        controller.insert(layers, actionName: "Paste")
        Clipboard.notePaste(on: kind, of: document, from: pasteboard)
        return true
    }

    @objc func delete(_ sender: Any?) {
        commandsFinishTyping()
        controller.deleteSelection()
    }

    /// Selects every layer on the side shown that can be picked on the card: not locked, and not hidden, for the person
    /// on it either. Groups are picked whole.
    override func selectAll(_ sender: Any?) {
        commandsFinishTyping()
        controller.select(controller.sideAsShown.layers.filter { !$0.isHidden && !$0.isLocked }.map(\.id))
    }

    @objc func dtDeselectAll(_ sender: Any?) {
        commandsFinishTyping()
        controller.select([])
    }

    /// Copies of the selected layers, 2 mm right and down, each just in front of its original; the copies are selected.
    @objc func dtDuplicate(_ sender: Any?) {
        commandsFinishTyping()
        var side = controller.side
        let copies = side.duplicateLayers(controller.selectedLayerIDs, dx: Clipboard.offsetStep, dy: Clipboard.offsetStep)
        guard !copies.isEmpty else { return NSSound.beep() }
        controller.editCurrentSide("Duplicate", selecting: copies) { $0 = side }
    }

    // MARK: Helpers

    /// Puts the selected layers on the pasteboard (a group and a layer in it go once, with the group). Returns false
    /// when nothing is selected.
    @discardableResult
    func commandsCopySelection(to pasteboard: NSPasteboard = .general) -> Bool {
        let side = controller.side
        let layers = side.outermostLayerIDs(controller.selectedLayerIDs).compactMap(side.layer(id:))
        guard !layers.isEmpty else { return false }
        Clipboard.copy(layers, assets: controller.assets, to: pasteboard)
        return true
    }

    /// The middle of the card, moved `offset` millimeters right and down.
    func commandsCardCenter(offset: Double = 0) -> CGPoint {
        let size = controller.design.size
        return CGPoint(x: size.width / 2 + offset, y: size.height / 2 + offset)
    }

    /// Image layers for picture files, each one 2 mm further right and down than the one before; and the names of the
    /// files that aren't pictures DogTags can use.
    func commandsImageLayers(from urls: [URL], offset: Double) -> (layers: [Layer], skipped: [String]) {
        var layers: [Layer] = [], skipped: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let center = commandsCardCenter(offset: offset + Double(layers.count) * Clipboard.offsetStep)
            if let file = ImageImport.read(url),
               let layer = ImageImport.makeLayer(from: file.data, fileExtension: file.fileExtension,
                                                 name: url.deletingPathExtension().lastPathComponent, in: controller, center: center) {
                layers.append(layer)
            } else {
                skipped.append(url.lastPathComponent)
            }
        }
        return (layers, skipped)
    }

    /// What to say about files that couldn't be placed.
    func commandsUnreadableDetail(_ names: [String]) -> String {
        let quoted = names.map { "“\($0)”" }
        let start = quoted.count == 1 ? "\(quoted[0]) isn’t a picture" : "\(quoted.formatted(.list(type: .and))) aren’t pictures"
        return "\(start) DogTags can place. Use PNG, JPEG, HEIC, TIFF, GIF, BMP, WebP or PDF files."
    }
}
