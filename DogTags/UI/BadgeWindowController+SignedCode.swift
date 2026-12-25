import AppKit
import DogTagsKit
import SwiftUI

// Insert ▸ Signed Code…, and what signed codes need of the badge's window: the keys at hand before one is drawn, printed or exported, and the
// card drawn again when keys come or go.

extension BadgeWindowController {
    /// Checks the command's item; nil for items that aren't it.
    func validateSignedCodeItem(_ item: NSMenuItem) -> Bool? {
        item.action == #selector(BadgeCommands.dtInsertSignedCode(_:)) ? window?.attachedSheet == nil : nil
    }

    // MARK: Inserting

    /// A QR code of the badge's ID number, signed with the only key there is, or the one chosen. With none, one can be made there and then.
    @objc func dtInsertSignedCode(_ sender: Any?) {
        commandsFinishTyping()
        chooseSigningKey(button: "Insert") { [weak self] in self?.insertSignedCode(with: $0) }
    }

    /// Finds a key to sign with: the only one there is, or the one chosen. With none, or when it's to be new, one is made. `use` isn't
    /// told when it's canceled.
    func chooseSigningKey(isNew: Bool = false, button: String, _ use: @escaping (SigningKey) -> Void) {
        guard let window, window.attachedSheet == nil else { return }
        Task {
            guard await keysAreReady(), isBadgeOpen, window.attachedSheet == nil else { return }
            let keys = SigningKeys.shared, signers = keys.signers
            if isNew || signers.isEmpty {
                let unread = keys.troubles.isEmpty ? "" : " A key on this Mac couldn’t be read: see File ▸ Signing Keys."
                let reason = signers.isEmpty ? "To sign codes, this Mac needs a key. Its name says whose badges it’s for, and whoever checks them sees it.\(unread)" : nil
                await KeySheets(keys: keys).make(on: window, reason: reason, made: use)
            } else if signers.count == 1 {
                use(signers[0])
            } else {
                PhotoSheet.present(on: window, title: "Choose a Key") { close in ChooseKeySheet(signers: signers, button: button, choose: use, close: close) }
            }
        }
    }

    func insertSignedCode(with key: SigningKey) {
        guard isBadgeOpen else { return }
        commandsFinishTyping()
        let design = controller.design, data = design.data
        var barcode = BarcodeContent(symbology: .qr, value: data.usualBarcodeValue(for: .qr))
        // A badge with an expiry date has a code that expires with it.
        barcode.signing = CodeSigning(key: key.id, keyName: key.name, expires: data.usualExpiryField)
        // Sized for the person shown, or the first.
        let person = controller.shownRecord ?? data.records.first ?? data.exampleRecord()
        let safe = design.bounds.insetBy(dx: design.margins.safe, dy: design.margins.safe).size
        let size = barcode.usualSize(for: data.barcodeValue(barcode.value, for: person), within: CGSize(width: max(safe.width, 5), height: max(safe.height, 5)))
        let center = commandsCardCenter()
        // On the black panel, card printers print its squares sharp.
        let layer = Layer(name: "Signed Code", content: .barcode(barcode),
                          placement: Placement(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height), channel: .resinBlack)
        controller.insert([layer], actionName: "Insert Signed Code")
    }

    // MARK: The keys

    /// Reads the keys the first time a badge with a signed code is open, or gets one. Badges without any never ask for them.
    func readKeysIfNeeded() {
        guard SigningKeys.shared.phase == .notAsked, controller.design.hasSignedCodes else { return }
        Task { await SigningKeys.shared.load() }
    }

    /// Draws open badges with signed codes again: a key has come, gone or been renamed. The badges themselves don't change.
    static func redrawSignedCodes() {
        for case let badge as BadgeWindowController in NSApp.windows.map(\.windowController) where badge.isBadgeOpen && badge.controller.design.hasSignedCodes {
            badge.controller.notify(.content)
        }
    }

    /// Does something with the badge's codes once the keys are at hand: at once, when it has none signed or they already are. So a code is
    /// never called one that can't be signed because its key was still being read.
    func whenKeysAreReady(_ work: @escaping () -> Void) {
        guard controller.design.hasSignedCodes, !SigningKeys.shared.isReady else { return work() }
        Task { if await keysAreReady(orGoOn: true), isBadgeOpen { work() } }
    }

    /// Waits for the keys. When they're refused, says why, and asks to try again. With `orGoOn`, going on without them is a choice too:
    /// what can't be signed is asked about then.
    func keysAreReady(orGoOn: Bool = false) async -> Bool {
        let keys = SigningKeys.shared
        var isReady = await keys.load()
        while !isReady {
            guard case let .refused(error) = keys.phase else { return false }
            await printWaitForSheets()
            guard let window, isBadgeOpen, window.attachedSheet == nil else { return false }
            switch await Self.refusedQuestion(error, orGoOn: orGoOn).beginSheetModal(for: window) {
            case .alertFirstButtonReturn: isReady = await keys.tryAgain()
            case .alertThirdButtonReturn: isReady = true
            default: return false
            }
        }
        await printWaitForSheets()
        return true
    }

    static func refusedQuestion(_ error: KeyStoreError, orGoOn: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Your signing keys couldn’t be read."
        alert.informativeText = error.localizedDescription + (orGoOn ? "\n\nWithout them, signed codes are left off the badge." : "")
        alert.addButton(withTitle: "Try Again")
        alert.addButton(withTitle: "Cancel")
        if orGoOn { alert.addButton(withTitle: "Go On Without Them") }
        return alert
    }
}

extension BadgeDesign {
    /// Whether any barcode on the card is to be signed.
    nonisolated var hasSignedCodes: Bool { sides.contains { self[$0].allLayers.contains { $0.barcode?.signing != nil } } }
}
