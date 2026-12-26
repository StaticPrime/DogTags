import AppKit
import DogTagsKit

// The Card menu: the side shown, the back, the card's size and orientation, zones, the magnetic stripe and the chip. The changes go through
// `DesignController+Card`, shared with the toolbar and the inspector.

extension BadgeWindowController {
    @objc func dtShowFront(_ sender: Any?) {
        commandsFinishTyping()
        controller.showSide(.front)
    }

    @objc func dtShowBack(_ sender: Any?) {
        commandsFinishTyping()
        controller.showSide(.back)
    }

    /// Gives the card a back (and shows it), or takes the back away.
    @objc func dtToggleBackSide(_ sender: Any?) {
        commandsFinishTyping()
        controller.setDoubleSided(!controller.design.isDoubleSided)
    }

    /// A standard card stock, by the id the sender carries.
    @objc func dtSetCardStock(_ sender: Any?) {
        guard let stock = commandsValue(of: sender).flatMap(CardStock.standard(id:)) else { return }
        commandsFinishTyping()
        controller.setStock(stock)
    }

    /// Asks for a card size of one's own, in the window's units.
    @objc func dtCustomCardSize(_ sender: Any?) {
        commandsFinishTyping()
        guard let window else { return }
        let design = controller.design
        CustomCardSizeSheet.present(on: window, size: design.size, cornerRadius: design.stock.cornerRadius,
                                    unit: state.units) { [weak self] width, height, cornerRadius in
            self?.commandsSetCustomSize(width: width, height: height, cornerRadius: cornerRadius)
        }
    }

    /// Makes the card a custom size, in millimeters as it's designed: taller than wide turns it to portrait, in the same
    /// undo step.
    func commandsSetCustomSize(width: Double, height: Double, cornerRadius: Double) {
        let design = controller.design
        let stock = CardStock.custom(width: width, height: height, cornerRadius: cornerRadius)
        let orientation: Orientation = width == height ? design.orientation : (width > height ? .landscape : .portrait)
        guard orientation != design.orientation else { return controller.setStock(stock) }
        controller.perform("Change Card Size", update: [.card, .content]) { design in
            design.stock = stock
            design.orientation = orientation
        }
    }

    /// Landscape or portrait, by the raw value the sender carries.
    @objc func dtSetOrientation(_ sender: Any?) {
        guard let orientation = commandsValue(of: sender).flatMap(Orientation.init(rawValue:)) else { return }
        commandsFinishTyping()
        controller.setOrientation(orientation)
    }

    /// Adds a zone to the side shown, or takes it away, by the `ZoneKind` raw value the sender carries.
    @objc func dtToggleZone(_ sender: Any?) {
        guard let kind = commandsValue(of: sender).flatMap(ZoneKind.init(rawValue:)) else { return }
        commandsFinishTyping()
        controller.toggleZone(kind)
    }

    // MARK: The magnetic stripe

    /// What's written to the card's magnetic stripe, in a sheet. Done, or Remove, is one undo step.
    @objc func dtEditStripe(_ sender: Any?) {
        commandsFinishTyping()
        guard let window, window.attachedSheet == nil else { return }
        // Anything typed in a panel goes to the badge first.
        window.makeFirstResponder(canvas)
        let model = StripeSheetModel(design: controller.design, shown: controller.shownRecord)
        StripeSheet.present(on: window, model: model) { [weak self] removes in
            if removes { self?.removeStripe() } else { self?.applyStripe(model) }
        }
    }

    /// Puts an edited stripe in the badge.
    func applyStripe(_ model: StripeSheetModel) {
        controller.perform(model.actionName) { model.apply(to: &$0) }
    }

    /// Takes the stripe's data out of the badge. Its place on the card stays marked: the cards still have one.
    func removeStripe() {
        controller.perform("Remove Magnetic Stripe") { $0.stripe = nil }
    }

    // MARK: The chip

    /// What's read from the card's chip and written to it, in a sheet. Done, or Remove, is one undo step.
    @objc func dtEditChip(_ sender: Any?) {
        commandsFinishTyping()
        guard let window, window.attachedSheet == nil else { return }
        window.makeFirstResponder(canvas)
        let model = SmartCardSheetModel(design: controller.design, shown: controller.shownRecord)
        SmartCardSheet.present(on: window, model: model) { [weak self] removes in
            guard let controller = self?.controller else { return }
            if removes {
                controller.perform("Remove Smart Card") { $0.chip = nil }
            } else {
                controller.perform(model.actionName, update: [.content, .data]) { model.apply(to: &$0) }
            }
        }
    }
}
