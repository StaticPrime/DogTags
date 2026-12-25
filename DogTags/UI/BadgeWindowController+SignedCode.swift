import AppKit
import DogTagsKit

// What signed codes need of the badge's window: the keys at hand before one is drawn, printed or exported, and the card drawn again when keys
// come or go.

extension BadgeWindowController {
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
