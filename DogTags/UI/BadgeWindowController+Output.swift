import AppKit
import DogTagsKit

// Exporting is in `+Export`; printing is the document's (`BadgeDocument+Printing`). New from Template and Keyboard
// Shortcuts belong to `BadgeDocumentController`, so they work with no window open.

extension BadgeWindowController {
    /// Checks the export items; nil for items that aren't theirs. They wait while a sheet is open on the window.
    func validateOutputItem(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(BadgeCommands.dtExportPDF(_:)), #selector(BadgeCommands.dtExportPNG(_:)):
            return badgeDocument != nil && window?.attachedSheet == nil
        default:
            return nil
        }
    }
}
