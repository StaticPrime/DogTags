import CoreGraphics
import DogTagsKit
import Foundation
import Observation

/// What's chosen in Print on Sheets…: whose badges, which sheet, where on it to start, and the printer.
@Observable
final class PrintSheetsModel {
    let run: BadgeRun
    let problems: ProblemCheck
    let cardSize: CGSize
    /// The printers this Mac has.
    let printers: [String]
    /// The ones of them that print on cards and nothing else, which no sheet goes through.
    private let cardPrinters: Set<String>
    /// The windows' unit, for lengths in what's said.
    let unit: LengthUnit

    var choice: BadgeChoice { didSet { choiceChanged() } }
    /// Whether copies of the design fill the sheet from its first free place, or there are `copies` of them.
    var fillsSheet = true
    var copies = 1
    private(set) var library: SheetLibrary
    /// The sheet chosen. Another sheet starts at its first place.
    var sheetID: String {
        didSet {
            guard sheetID != oldValue else { return }
            startCell = 0
            lookUpAlignment()
        }
    }
    /// The first place to use, counting across then down from 0.
    var startCell = 0
    var sides: OutputSides { didSet { choiceChanged() } }
    var flip: SheetFlip
    var includesBleed: Bool
    var showsCropMarks: Bool
    var printer: String? { didSet { if printer != oldValue { lookUpAlignment() } } }
    /// The correction kept for the printer and the paper.
    private(set) var alignment = SheetCalibration.none
    /// Whether the printer lists the sheet's paper; a card printer doesn't.
    private(set) var printerHasPaper = true
    /// The page shown in the preview, counting from 0.
    var pageIndex = 0

    init(run: BadgeRun, sides: OutputSides? = nil, unit: LengthUnit = .millimeters, printers: [String] = PrinterFacts.names, cardPrinters: Set<String>? = nil) {
        let cardPrinters = cardPrinters ?? Set(printers.filter(CardPrinters.isCardPrinter(named:)))
        self.run = run
        self.unit = unit
        self.printers = printers
        self.cardPrinters = cardPrinters
        problems = ProblemCheck(run: run)
        cardSize = run.design.size
        choice = run.standardChoice
        let library = SheetLibrary(cardSize: run.design.size, custom: SheetPreferences.customSheets)
        self.library = library
        let first = library.first(remembered: SheetPreferences.templateID, cardSize: run.design.size)
        sheetID = first.id
        self.sides = sides.flatMap { $0.isAvailable(in: run.design) ? $0 : nil } ?? .standard(for: run.design)
        flip = SheetPreferences.flip
        includesBleed = SheetPreferences.includesBleed
        showsCropMarks = SheetPreferences.showsCropMarks
        printer = Self.firstPrinter(of: printers, besides: cardPrinters, for: first.paperSize)
        lookUpAlignment()
        choiceChanged()
    }

    /// The printer to begin with: the one last used for sheets, or the default one, unless it hasn't the paper and another has.
    /// Never a card printer, even when it's the Mac's default one or all there is: sheets don't go through it.
    static func firstPrinter(of printers: [String], besides cardPrinters: Set<String>, usual: String = PrinterFacts.info(forPrinter: nil).printer.name,
                             for paper: CGSize) -> String? {
        let printers = printers.filter { !cardPrinters.contains($0) }
        let likely = [SheetPreferences.printer, usual].compactMap(\.self).filter(printers.contains) + printers
        return likely.first { PrinterFacts.offers(paper: paper, printer: $0) } ?? likely.first
    }

    /// Why the printer won't do for sheets, or why none is chosen; nil when there's nothing to say.
    var cardPrinterNote: String? {
        if let printer { return cardPrinters.contains(printer) ? "This is a card printer: sheets don’t go through it. Print cards on it with Print Badges, in the File menu." : nil }
        guard !printers.isEmpty else { return nil }
        return "\(printers.count == 1 ? "This Mac’s only printer is a card printer" : "This Mac has only card printers"), and sheets don’t go through one. You can save the sheets as a PDF."
    }

    private func lookUpAlignment() {
        let id = printer.flatMap(PrinterFacts.id(ofPrinter:))
        alignment = SheetPreferences.alignment(printer: id, paper: sheet.paperSize)
        printerHasPaper = printer.map { PrinterFacts.offers(paper: sheet.paperSize, printer: $0) } ?? false
        let dotsPerInch = printer.flatMap { PrinterFacts.dotsPerInch(for: PrinterFacts.info(forPrinter: $0)) }
        let printing = ProblemCheck.Printing(dotsPerInch: dotsPerInch, scale: layout.scale)
        guard printing != problems.printing else { return }
        problems.printing = printing
        choiceChanged()
    }

    /// Reads the correction again, after the printer has been aligned.
    func alignmentChanged() { lookUpAlignment() }

    private func choiceChanged() { problems.check(run.records(choice)) }

    // MARK: The sheet

    var sheet: SheetTemplate { library.sheet(id: sheetID) ?? library.groups[0].sheets[0] }
    var isCustomSheet: Bool { SheetPreferences.customSheets.contains { $0.id == sheetID } }

    /// The first place used, on this sheet: one that was picked on a bigger sheet stops at the last place.
    var start: Int { min(max(startCell, 0), max(sheet.capacity - 1, 0)) }

    var layout: SheetLayout {
        SheetLayout(template: sheet, cardSize: cardSize, startCell: start, flip: flip, showsCropMarks: showsCropMarks)
    }

    /// Keeps a sheet someone has measured, in place of the one with its id if there is one, and chooses it.
    func keep(_ sheet: SheetTemplate) {
        var custom = SheetPreferences.customSheets
        if let index = custom.firstIndex(where: { $0.id == sheet.id }) { custom[index] = sheet } else { custom.append(sheet) }
        SheetPreferences.customSheets = custom
        library = SheetLibrary(cardSize: cardSize, custom: custom)
        sheetID = sheet.id
        startCell = start
        lookUpAlignment()
    }

    func deleteSheet() {
        SheetPreferences.customSheets.removeAll { $0.id == sheetID }
        library = SheetLibrary(cardSize: cardSize, custom: SheetPreferences.customSheets)
        sheetID = library.first(remembered: nil, cardSize: cardSize).id
    }

    // MARK: The pages

    /// How many badges are laid out.
    var badgeCount: Int { choice == .design ? (fillsSheet ? max(sheet.capacity - start, 0) : max(copies, 1)) : run.count(choice) }

    /// The most copies of the design that can be asked for.
    static let mostCopies = 10_000

    private struct JobKey: Hashable {
        var choice: BadgeChoice
        var count: Int
        var layout: SheetLayout
        var sides: [SideKind]
        var bleed: Bool
    }

    private var jobKey: JobKey {
        JobKey(choice: choice, count: badgeCount, layout: layout, sides: sides.sides(of: run.design), bleed: includesBleed)
    }

    /// The badges laid out as chosen, made again only when something changes.
    var job: SheetJob {
        let key = jobKey
        if let made, made.key == key { return made.job }
        let job = SheetJob(run: run, choice: choice, copies: badgeCount, layout: layout, sides: key.sides, includesBleed: includesBleed)
        made = (key, job)
        return job
    }

    @ObservationIgnored private var made: (key: JobKey, job: SheetJob)?

    /// The page shown: the last one when there are fewer than there were.
    var shownPage: Int { min(max(pageIndex, 0), max(job.pages.count - 1, 0)) }
    /// Whether the page shown is the first sheet of paper's, where the starting place is.
    var showsFirstSheet: Bool { shownPage < max(sides.sides(of: run.design).count, 1) }

    /// What a picture of the page shown depends on.
    var pictureKey: AnyHashable { [AnyHashable(jobKey), AnyHashable(shownPage)] }

    var canPrint: Bool { sheet.isUsable && badgeCount > 0 && !job.pages.isEmpty }

    /// Who would print wrong, of those looked at so far; nil while there are some to look at.
    var peopleWithProblems: [PersonProblems]? {
        let records = run.records(choice)
        return problems.isDone(records) ? problems.problems(of: records, on: sides.sides(of: run.design)) : nil
    }

    /// Keeps the choices for the next time.
    func remember() {
        SheetPreferences.templateID = sheetID
        SheetPreferences.printer = printer
        SheetPreferences.flip = flip
        SheetPreferences.includesBleed = includesBleed
        SheetPreferences.showsCropMarks = showsCropMarks
    }

    // MARK: Words

    /// "120 badges on 20 sheets, printed on both sides".
    var summary: String {
        let badges = badgeCount == 1 ? "1 badge" : "\(badgeCount.formatted()) badges", sheets = job.sheetCount
        let both = sides.sides(of: run.design).count > 1 ? ", printed on both sides" : ""
        return "\(badges) on \(sheets == 1 ? "1 sheet" : "\(sheets.formatted()) sheets")\(both)"
    }

    /// Which page the preview shows: "Sheet 2 of 20, back".
    var pageTitle: String {
        let job = job
        guard job.pages.indices.contains(shownPage) else { return "Nothing to print" }
        let sheet = shownPage / max(job.sides.count, 1) + 1
        return "Sheet \(sheet.formatted()) of \(job.sheetCount.formatted()), \(job.pages[shownPage].side.title.lowercased())"
    }

    /// How the cards fit the sheet's places, when they don't at their real size.
    var fitNote: String? {
        let scale = layout.scale
        guard scale < 0.9995 else { return nil }
        let percent = (scale * 100).rounded(.down)
        return "Badges are larger than this sheet’s places, so they’ll print at \(Int(percent))% of their size."
    }

    /// What the printer can't reach, when badges are there. A quarter of a millimeter is less than sheets shift as they feed.
    var marginNote: String? {
        let margins = margins, cut = layout.cutOff(by: margins, on: sides.sides(of: run.design))
        guard cut > 0.25 else { return nil }
        return "This printer leaves up to \(unit.format(margins.largest)) blank at the paper’s edges, so badges there will lose up to \(unit.format(cut))."
    }

    /// The printer's margins on the sheet's paper, asked for once for each.
    private var margins: PageMargins {
        guard let printer else { return PageMargins() }
        let paper = sheet.paperSize
        if let known, known.printer == printer, known.paper == paper { return known.margins }
        let margins = PrinterFacts.margins(paper: paper, printer: printer)
        known = (printer, paper, margins)
        return margins
    }

    @ObservationIgnored private var known: (printer: String, paper: CGSize, margins: PageMargins)?

    /// The printer's correction in words.
    var alignmentNote: String { AlignmentWords.describe(alignment) ?? "Not corrected" }
}

/// A printer's correction, in words.
enum AlignmentWords {
    /// "1 mm right and 0.5 mm down, 0.2% wider", with the front and the back apart when they differ; nil when there's no correction.
    static func describe(_ calibration: SheetCalibration) -> String? {
        let front = move(calibration.offsetX, calibration.offsetY), stretch = stretch(calibration.scaleX, calibration.scaleY)
        var moved = front
        if move(calibration.backOffsetX, calibration.backOffsetY) != nil {
            let back = move(calibration.offsetX + calibration.backOffsetX, calibration.offsetY + calibration.backOffsetY)
            moved = "\(front ?? "not moved") on the front, \(back ?? "not moved") on the back"
        }
        let parts = [moved, stretch].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private static func move(_ x: Double, _ y: Double) -> String? {
        func length(_ value: Double) -> String { InspectorNumbers.format(abs(value), decimals: 2) }
        var parts: [String] = []
        if abs(x) >= 0.005 { parts.append("\(length(x)) mm \(x > 0 ? "right" : "left")") }
        if abs(y) >= 0.005 { parts.append("\(length(y)) mm \(y > 0 ? "down" : "up")") }
        return parts.isEmpty ? nil : parts.joined(separator: " and ")
    }

    private static func stretch(_ x: Double, _ y: Double) -> String? {
        func percent(_ value: Double) -> String { InspectorNumbers.format(abs(value - 1) * 100, decimals: 2) }
        var parts: [String] = []
        if abs(x - 1) >= 0.00005 { parts.append("\(percent(x))% \(x > 1 ? "wider" : "narrower")") }
        if abs(y - 1) >= 0.00005 { parts.append("\(percent(y))% \(y > 1 ? "taller" : "shorter")") }
        return parts.isEmpty ? nil : parts.joined(separator: " and ")
    }
}
