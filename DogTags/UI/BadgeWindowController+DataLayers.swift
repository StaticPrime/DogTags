import AppKit
import DogTagsKit

// Data ▸ Edit Fields…, and Insert ▸ Barcode, the placeholders and Field.

extension BadgeWindowController {
    /// Checks these commands' items; nil for items that aren't theirs.
    func validateDataLayerItem(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(BadgeCommands.dtEditFields(_:)):
            return window?.attachedSheet == nil
        case #selector(BadgeCommands.dtInsertBarcode(_:)):
            return window?.attachedSheet == nil && commandsValue(of: item).flatMap(Symbology.init(rawValue:)) != nil
        case #selector(BadgeCommands.dtInsertContactCard(_:)):
            return window?.attachedSheet == nil
        case #selector(BadgeCommands.dtInsertPlaceholder(_:)):
            return window?.attachedSheet == nil && commandsValue(of: item).flatMap(PlaceholderKind.init(rawValue:)) != nil
        case #selector(BadgeCommands.dtInsertField(_:)):
            guard window?.attachedSheet == nil, let field = dataLayersField(of: item) else { return false }
            // A picture can't go in the middle of text.
            return field.kind != .picture || !dataLayersIsTyping
        default:
            return nil
        }
    }

    // MARK: Fields

    /// The badge's fields in a sheet: added, deleted, reordered, renamed and set up, all as one undo step.
    @objc func dtEditFields(_ sender: Any?) {
        commandsFinishTyping()
        guard let window, window.attachedSheet == nil else { return }
        // Anything typed in a panel goes to the badge first: it may name a field about to be renamed.
        window.makeFirstResponder(canvas)
        let selected = commandsValue(of: sender).flatMap(UUID.init(uuidString:))
        let model = FieldsSheetModel(design: controller.design, person: controller.shownRecord ?? controller.selectedRecords.first, selecting: selected)
        FieldsSheet.present(on: window, model: model) { [weak self] in self?.applyFields($0) }
    }

    /// Puts edited fields in the badge.
    func applyFields(_ draft: FieldDraft) {
        let source = controller.data.source
        controller.perform("Edit Fields", update: [.data, .content]) { $0 = draft.applied(to: $0) }
        // The link goes with a field it can't do without.
        if let source, controller.data.source == nil { recordsForget(source) }
    }

    // MARK: Inserting

    /// A barcode in the middle of the card, of the badge's ID number when it can hold one. The sender carries the
    /// `Symbology` raw value.
    @objc func dtInsertBarcode(_ sender: Any?) {
        guard let symbology = commandsValue(of: sender).flatMap(Symbology.init(rawValue:)) else { return }
        commandsFinishTyping()
        dataLayersInsert(BarcodeContent(symbology: symbology, value: controller.data.usualBarcodeValue(for: symbology)), called: symbology.title)
    }

    /// A QR code of each person's contact details, for phones, with what the badge's fields have of them.
    @objc func dtInsertContactCard(_ sender: Any?) {
        commandsFinishTyping()
        dataLayersInsert(BarcodeContent(value: ContactCard.suggestion(for: controller.design).text), called: BarcodeHolding.contact.title)
    }

    private func dataLayersInsert(_ barcode: BarcodeContent, called name: String) {
        let design = controller.design, data = design.data
        // Sized for the person shown, or the first.
        let person = controller.shownRecord ?? data.records.first ?? data.exampleRecord()
        let safe = design.bounds.insetBy(dx: design.margins.safe, dy: design.margins.safe).size
        let size = barcode.usualSize(for: data.barcode(barcode, for: person).value, within: CGSize(width: max(safe.width, 5), height: max(safe.height, 5)))
        // On the black panel, card printers print bars sharp.
        controller.insert([dataLayersCentered(name, .barcode(barcode), size: size, channel: .resinBlack)], actionName: "Insert \(name)")
    }

    /// A place for each person's photo or signature. It shows the badge's picture field of that kind; without one, a field is
    /// added in the same step. The sender carries the `PlaceholderKind` raw value.
    @objc func dtInsertPlaceholder(_ sender: Any?) {
        guard let kind = commandsValue(of: sender).flatMap(PlaceholderKind.init(rawValue:)) else { return }
        commandsFinishTyping()
        dataLayersInsertPlaceholder(kind, showing: controller.design.pictureDestinations(for: kind).first ?? .newField(kind))
    }

    /// Puts a field where text is being typed, or adds a text layer that shows it (for a picture, a placeholder). The sender
    /// carries the field's id.
    @objc func dtInsertField(_ sender: Any?) {
        guard let field = dataLayersField(of: sender) else { return }
        let token = FieldTokens.token(for: field)
        if field.kind == .picture {
            guard !dataLayersIsTyping else { return }
            dataLayersInsertPlaceholder(controller.design.pictureUse(of: field.id).kind, showing: .field(field.id))
        } else if let editor = canvas.chrome.textEditor {
            editor.insert(token)
        } else if !FieldTyping.insert(token, in: window) {
            var layer = commandsTextLayer(token, font: .bold, center: commandsCardCenter())
            layer.name = field.name
            // Names come in every length.
            layer.text?.fit = .shrinkToFit
            controller.insert([layer], actionName: "Insert Field")
        }
    }

    private func dataLayersField(of sender: Any?) -> DataField? {
        commandsValue(of: sender).flatMap(UUID.init(uuidString:)).flatMap(controller.data.field(id:))
    }

    /// Whether text that can name a field is being typed, on the card or in the inspector.
    private var dataLayersIsTyping: Bool { canvas.editingTextLayerID != nil || FieldTyping.isActive(in: window) }

    private func dataLayersInsertPlaceholder(_ kind: PlaceholderKind, showing destination: PictureDestination) {
        let height = controller.design.size.height
        // Head and shoulders for a photo; a signature is wide and low.
        let size = kind == .photo ? CGSize(width: min(24, height * 0.45), height: min(32, height * 0.6)) : CGSize(width: min(40, controller.design.size.width * 0.7), height: 12)
        let name = controller.design.pictureFieldName(of: destination)
        let layer = dataLayersCentered(name, .placeholder(PlaceholderContent(kind: kind)), size: size)
        let side = controller.currentSide
        controller.perform("Insert \(kind.title) Placeholder", update: [.content, .data], selecting: [layer.id]) { design in
            let field = design.addPictureField(for: destination)
            design[side].layers.append(layer)
            design[side].updateLayer(id: layer.id) { $0.placeholder?.field = field }
        }
    }

    private func dataLayersCentered(_ name: String, _ content: LayerContent, size: CGSize, channel: PrintChannel = .color) -> Layer {
        let center = commandsCardCenter()
        return Layer(name: name, content: content, placement: Placement(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height),
                     channel: channel)
    }
}
