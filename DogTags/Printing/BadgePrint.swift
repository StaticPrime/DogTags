import AppKit
import ApplicationServices
import DogTagsKit

/// A print of badges, from its panel to the last card: File ▸ Print Badges…, and Printer Doctor's test card.
///
/// Most go to the printer as one job, the way macOS prints anything. A card printer can need more than one (see `CardJobs`), and then
/// the panel is the same, and the jobs go one after another when Print is pressed (`CardPrintFlow`).
enum BadgePrint {
    /// A print operation for a run's badges, with DogTags' own sections in its panel.
    ///
    /// - Parameters:
    ///   - info: The print's settings, which are changed: its paper becomes the card's.
    ///   - redesign: For a card that says what it's printed with, how it looks on another printer or with other choices.
    static func operation(for run: BadgeRun, choices: BadgePrintChoices, info: NSPrintInfo, title: String, problems: ProblemCheck,
                          redesign: ((CardPrinters.Printer, PrinterChoices) -> BadgeDesign)? = nil) -> NSPrintOperation {
        CardPaper.apply(cardSize: run.design.size, to: info)
        // With no card printer there's nothing more to it.
        let printer = CardPrinters.isAnyHere ? CardPrinterModel(run: run, pages: choices) : nil
        printer?.redesign = redesign
        let paper = CardPaperChoice(card: run.design.size)
        let view = BadgePrintView(run: run, choices: choices, printer: printer, paper: paper)
        let operation = NSPrintOperation(view: view, printInfo: info)
        view.operation = operation
        // The operation has settings of its own, which the panel changes too.
        view.follow(operation.printInfo)
        operation.jobTitle = title
        if printer != nil || run.design.hasSignedCodes { operation.printPanel = CardPrintPanel() }
        operation.printPanel.options.formUnion([.showsCopies, .showsPageRange, .showsPaperSize, .showsPreview])
        operation.printPanel.addAccessoryController(BadgePrintAccessory(choices: choices, run: run, problems: problems, paper: paper))
        if let printer { operation.printPanel.addAccessoryController(CardPrinterAccessory(model: printer)) }
        return operation
    }

    /// A print that `codes` stopped as Print was pressed, to go on as the panel left it, without the panel.
    static func goingOn(_ operation: NSPrintOperation, of view: BadgePrintView, with info: NSPrintInfo) -> NSPrintOperation {
        let next = NSPrintOperation(view: view, printInfo: info)
        view.operation = next
        view.follow(next.printInfo)
        next.jobTitle = operation.jobTitle
        next.showsPrintPanel = false
        return next
    }

    /// Runs a print.
    ///
    /// - Parameters:
    ///   - window: Where its sheets go; none for a print with no window.
    ///   - codes: Stops it as Print is pressed when a key has gone since its codes were looked at, and is asked before each job of several.
    ///   - begin: Starts macOS's own part of it, which tells the relay when it's over.
    ///   - note: Keeps who was printed, when that's to be kept. It's told again as more are, with everyone so far.
    ///   - finished: Called when it's all over, with whether everything went to the printer.
    static func run(_ operation: NSPrintOperation, of view: BadgePrintView, on window: NSWindow?, codes: SignedCodeWatch? = nil, begin: (PrintRelay) -> Void,
                    note: ((SentPrint) -> Void)?, finished: @escaping (Bool) -> Void) {
        var flow: CardPrintFlow?
        /// Whether the print's been taken on here, in several jobs.
        func takeOver(_ info: NSPrintInfo) -> Bool {
            // The panel's own preview may not have been drawn since the last choice, here or in the driver's pane.
            if operation.showsPrintPanel { view.printer?.settle() }
            view.follow(info)
            view.isOnItsWay = true
            // Several jobs start from the settings with DogTags' notes still in them, so what one side needed is taken out for the other.
            let own = info.copy() as? NSPrintInfo
            DriverOptions.forgetSent(in: info)
            // A PDF is one file, however many jobs the cards would take.
            guard PrintRecorder.wasSentToPrinter(info) else { return false }
            view.printer?.remember()
            if let printer = view.printer, let jobs = jobs(of: view, with: info), let own {
                flow = CardPrintFlow(jobs, of: view, printer: printer, info: own, title: operation.jobTitle ?? "Badge", window: window, codes: codes, note: note)
                return true
            }
            if view.printer?.mayTurnCards == true {
                // Copies of cards with two sides go as whole sets, so a back always follows its own front, however the driver makes copies.
                PMSetCollate(OpaquePointer(info.pmPrintSettings()), true)
                // Left unsaid, a driver's description can have the last page go first, which is a back.
                info.printSettings[kPMOutputOrderStr] = "Normal"
            }
            return false
        }
        func pressed(_ info: NSPrintInfo) -> Bool {
            if let codes, codes.hasLostAKey {
                // The settings are kept as they'd have been sent.
                view.printer?.settle()
                return codes.holds(info)
            }
            return view.printer != nil && takeOver(info)
        }
        func finish(_ success: Bool) {
            (operation.printPanel as? CardPrintPanel)?.takeOver = nil
            guard let flow else {
                if success { note?(SentPrint(view.sent, with: operation.printInfo)) }
                return finished(success)
            }
            Task { finished(await flow.run()) }
        }
        if operation.showsPrintPanel, let panel = operation.printPanel as? CardPrintPanel {
            panel.takeOver = pressed
        } else if view.printer != nil, takeOver(operation.printInfo) {
            return finish(false)
        }
        begin(PrintRelay(finished: finish))
    }

    /// The jobs a print has to be cut into; nil when it goes as one.
    private static func jobs(of view: BadgePrintView, with info: NSPrintInfo) -> CardJobs? {
        guard let printer = view.printer else { return nil }
        let chosen = ChosenPages(count: view.pages.count, in: info)
        // One whose driver may be set to turn cards over is sent nothing that would go wrong if it is.
        return CardJobs(chosen.pages, sides: view.pages.sides, copies: chosen.copies, isReversed: chosen.isReversed, way: printer.mayTurnCards ? .atOnce : printer.way,
                        stripeSide: printer.writesStripe ? view.run.design.stripeSide : nil)
    }
}

/// What a print sent to a printer: whose badges, on which sides, and how many of each.
struct SentPrint {
    let badges: [SentBadges]
    let printer: String
    let copies: Int

    init(_ badges: [SentBadges], printer: String, copies: Int) {
        self.badges = badges
        self.printer = printer
        self.copies = max(copies, 1)
    }

    init(_ badges: [SentBadges], with info: NSPrintInfo) {
        self.init(PrintRecorder.wasSentToPrinter(info) ? badges : [], printer: info.printer.name,
                  copies: info.dictionary()[NSPrintInfo.AttributeKey.copies.rawValue] as? Int ?? 1)
    }
}
