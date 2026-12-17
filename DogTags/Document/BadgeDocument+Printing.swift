import AppKit
import DogTagsKit

/// File ▸ Print Badges: each chosen side prints as a page the size of the card, on the card's own paper.
extension BadgeDocument {
    /// Called by `printDocument(_:)`, which then runs the operation, with the print panel, as a sheet on the window.
    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        makeBadgePrintOperation(settings: printSettings)
    }

    /// A print operation for the badge. Sides and bleed come from `sides` and `includesBleed` when they're given, and
    /// otherwise from the last print (both sides of a two-sided card, and no bleed, the first time).
    func makeBadgePrintOperation(settings: [NSPrintInfo.AttributeKey: Any] = [:], sides: OutputSides? = nil,
                                 includesBleed: Bool? = nil) -> NSPrintOperation {
        // Text being typed on the card prints as it's been typed so far.
        for case let window as BadgeWindowController in windowControllers { window.canvas.endTextEditing(commit: true) }
        let info = (printInfo.copy() as? NSPrintInfo) ?? NSPrintInfo()
        for (key, value) in settings { info.dictionary()[key.rawValue] = value }

        let choices = BadgePrintChoices(from: info, for: design)
        if let sides, sides.isAvailable(in: design) { choices.sides = sides }
        if let includesBleed { choices.includesBleed = includesBleed }
        choices.store(in: info)
        // The next print starts from this one's choice.
        choices.onChange = { [weak self] choices in
            if let info = self?.printInfo { choices.store(in: info) }
        }
        CardPaper.apply(cardSize: design.size, to: info)

        let view = BadgePrintView(design: design, assets: assets, choices: choices)
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = BadgeExport.baseName(of: self)
        operation.printPanel.options.formUnion([.showsPaperSize, .showsPreview])
        operation.printPanel.addAccessoryController(BadgePrintAccessory(choices: choices, design: design))
        return operation
    }

    #if DEBUG
    /// Prints `sides` to a PDF file at `url` through the real print operation, with no panels: for the self-test. The
    /// job is only ever saved (`jobDisposition` save), never sent to a printer. Returns whether it printed.
    func debugPrint(to url: URL, sides: [SideKind], includesBleed: Bool = false) -> Bool {
        let operation = makeBadgePrintOperation(settings: [.jobDisposition: NSPrintInfo.JobDisposition.save.rawValue, .jobSavingURL: url],
                                                sides: OutputSides(covering: sides), includesBleed: includesBleed)
        // Belt and braces: a job that isn't going to the file doesn't run.
        let info = operation.printInfo
        guard info.jobDisposition == .save, info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL.rawValue] as? URL == url else {
            Swift.print("debugPrint: the job wasn't set to save to \(url.path); nothing printed")
            return false
        }
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        return operation.run()
    }
    #endif
}
