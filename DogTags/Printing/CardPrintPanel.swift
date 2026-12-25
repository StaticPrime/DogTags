import AppKit

/// The print panel on a Mac with a card printer, or for badges with signed codes. When Print is pressed and the print can't go as one job,
/// or something has to be asked first, `takeOver` has it done some other way, and macOS is told that nothing's to be printed.
///
/// It's macOS's own panel in every other way: it's still the print operation that puts it up, which its preview needs.
final class CardPrintPanel: NSPrintPanel {
    /// Asked when Print is pressed, with the settings as the panel leaves them. True when macOS isn't to print.
    var takeOver: ((NSPrintInfo) -> Bool)?

    override func beginSheet(using printInfo: NSPrintInfo, on parentWindow: NSWindow, completionHandler handler: ((NSPrintPanel.Result) -> Void)? = nil) {
        #if DEBUG
        if PrintRehearsal.file != nil {
            let answer = result(PrintRehearsal.answer(for: printInfo) ? .printed : .cancelled, printInfo)
            return DispatchQueue.main.async { handler?(answer) }
        }
        #endif
        super.beginSheet(using: printInfo, on: parentWindow) { [self] result in handler?(self.result(result, printInfo)) }
    }

    override func runModal(with printInfo: NSPrintInfo) -> Int {
        #if DEBUG
        if PrintRehearsal.file != nil { return result(PrintRehearsal.answer(for: printInfo) ? .printed : .cancelled, printInfo).rawValue }
        #endif
        let answer = super.runModal(with: printInfo)
        return NSPrintPanel.Result(rawValue: answer).map { result($0, printInfo).rawValue } ?? answer
    }

    private func result(_ result: NSPrintPanel.Result, _ info: NSPrintInfo) -> NSPrintPanel.Result {
        result == .printed && takeOver?(info) == true ? .cancelled : result
    }
}
