import AppKit
import DogTagsKit
import SwiftUI

// File ▸ Encode Smart Cards…. What the cards hold is set in Card ▸ Smart Card… (`+Card`).

extension BadgeWindowController {
    /// Reads and writes people's cards on a card reader, one after another.
    @objc func dtEncodeChips(_ sender: Any?) {
        commandsFinishTyping()
        guard let window, let badgeDocument, window.attachedSheet == nil else { return NSSound.beep() }
        // Anything typed in a panel goes to the badge first.
        window.makeFirstResponder(canvas)
        guard controller.design.chip?.isEmpty == false else { return askForChip(on: window) }
        let model = EncodeCardsModel(run: badgeDocument.badgeRun(), remembered: CardReaderChoice.name)
        model.keep = { [weak self] number, field, record, others in
            guard let controller = self?.controller, controller.keepChipNumber(number, in: field, of: record, takingFrom: others) else { return false }
            UndoSteps.end()
            return true
        }
        // A check goes through many cards in no time, and nobody wants to hear it.
        if !KeyStores.isDebugLaunch { model.play = { NSSound(named: $0 == .yes ? "Glass" : "Basso")?.play() } }
        model.announce = { words in
            var words = AttributedString(words)
            // Over whatever else is being read out: the hands are waiting for it.
            words.accessibilitySpeechAnnouncementPriority = .high
            AccessibilityNotification.Announcement(words).post()
        }
        model.started = { CardReaderChoice.name = $0 }
        EncodeCardsSheet.present(on: window, model: model) { [weak self] in
            Task {
                await self?.printWaitForSheets()
                self?.dtEditChip(nil)
            }
        }
    }

    /// There's nothing to encode until the badge says what.
    private func askForChip(on window: NSWindow) {
        let alert = Self.nothingToEncode()
        alert.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .alertFirstButtonReturn else { return }
            Task {
                await self?.printWaitForSheets()
                self?.dtEditChip(nil)
            }
        }
    }

    static func nothingToEncode() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "First say what the cards hold."
        alert.informativeText = "This badge doesn’t say yet what’s read from each card’s chip, or written to it."
        alert.addButton(withTitle: "Smart Card…")
        alert.addButton(withTitle: "Cancel")
        return alert
    }
}

/// The reader cards were encoded on last, by name, for this Mac.
enum CardReaderChoice {
    private static let key = "SmartCardReader"

    static var name: String? {
        get { UserDefaults.standard.string(forKey: key) }
        set {
            // What's tried out in a check isn't anybody's choice.
            guard !KeyStores.isDebugLaunch else { return }
            UserDefaults.standard.set(newValue, forKey: key)
        }
    }
}

/// Undo steps that are made with nobody pressing anything.
enum UndoSteps {
    /// Has the step that was just made end by itself. AppKit ends one with the event it's part of, and cards come and go with no events at all:
    /// without this, two people's would be one step. So there's an event, which does nothing else. (Ending the step from here instead leaves
    /// AppKit ending it a second time, which it can't.)
    static func end() {
        guard let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                                             subtype: 0, data1: 0, data2: 0) else { return }
        NSApp.postEvent(event, atStart: false)
    }
}
