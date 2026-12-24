import AppKit
import DogTagsKit

// PLACEHOLDER (cardprint worker)
/// Prints a test card, through the same panel and page as any badge.
enum TestCardPrinting {
    static func print(on printer: PrinterRegistry.Printer, from window: NSWindow?) { NSSound.beep() }
}
