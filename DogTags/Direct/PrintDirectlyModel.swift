import DogTagsKit
import Foundation
import Observation

/// What's chosen in Print Directly: the printer, whose badges, which sides, how many of each, and the printer's own settings.
@Observable
final class PrintDirectlyModel {
    /// The most copies of each card, as in Print Badges.
    static let mostCopies = ChosenPages.mostCopies

    let finder: any DirectPrinterFinding
    /// The printer's settings and what to know about them, as the print panel's Card Printer section has them.
    let card: CardPrinterModel
    /// How the printer is.
    let watch = DirectWatch()
    let problems: ProblemCheck
    /// For Printer Doctor's test card, which is nobody's badge.
    let isTestCard: Bool
    /// Whether each card's chip is written in the printer first, and with which reader.
    let station: DirectStationChoice
    var copies = 1

    /// The printer picked, by id: somebody's choice, or the one it settled on.
    private(set) var printerID: String?
    /// The name of the printer picked, to say so if it goes.
    private var pickedName = ""
    /// The printer used last time, while it's still being looked for.
    private var expected: String?
    @ObservationIgnored private var isOpen = false

    init(run: BadgeRun, sides: OutputSides? = nil, printer: DirectPrinter? = nil, finder: any DirectPrinterFinding = DirectReach.finder,
         redesign: ((CardPrinters.Printer, PrinterChoices) -> BadgeDesign)? = nil) {
        self.finder = finder
        let starting = sides.flatMap { $0.isAvailable(in: run.design) ? $0 : nil } ?? .standard(for: run.design)
        let pages = BadgePrintChoices(badges: run.standardChoice, sides: starting, includesBleed: false)
        card = CardPrinterModel(run: run, pages: pages)
        card.redesign = redesign
        problems = ProblemCheck(run: run)
        isTestCard = redesign != nil
        station = DirectStationChoice(run: run)
        choice = pages.badges
        expected = printer?.id ?? DirectPreferences.printer
        station.choose(run.records(choice))
        station.changed = { [weak self] in self?.useCard() }
    }

    var run: BadgeRun { card.run }

    // MARK: While the screen is up

    /// Looks for printers and asks the one picked how it is, until `close()`.
    func open() {
        guard !isOpen else { return }
        isOpen = true
        finder.look()
        station.open()
        follow()
        guard expected != nil else { return }
        Task { [weak self] in
            // Last time's printer isn't always there, and one on the network takes a moment to be found.
            try? await Task.sleep(for: .seconds(2))
            self?.expected = nil
        }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        watch.stop()
        problems.stop()
        station.close()
        finder.stop()
    }

    /// Keeps up with printers that come and go.
    private func follow() {
        guard isOpen else { return }
        withObservationTracking { _ = (finder.printers, expected, printerID) } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        settle()
    }

    /// Takes the printer to begin with, and passes on which one it is.
    private func settle() {
        if printerID == nil {
            let start = expected.flatMap { id in printers.first { $0.id == id } } ?? (expected == nil ? printers.first : nil)
            if let start { return pick(start.id) }
        }
        if let printer { pickedName = printer.name }
        useCard()
        if isOpen { watch.watch(printer) }
    }

    private func useCard() {
        card.use(printer.map { CardPrinters.Printer(queue: Self.queue(of: $0), profile: $0.profile) })
        writesStripe = !DirectPreferences.leavesStripe(printerID ?? "")
        problems.leavesStripes = !writesStripe
        station.use(printer, driver: driver)
        let printing = ProblemCheck.Printing(dotsPerInch: printer?.profile.match?.model?.dotsPerInch, stripes: stripeLimits, chipNumber: station.sample)
        if problems.printing != printing { problems.printing = printing }
        problems.check(run.records(choice))
    }

    // MARK: The printer

    var printers: [DirectPrinter] { finder.printers }
    /// Nil when there's none, or the one picked has gone: another doesn't take its place by itself.
    var printer: DirectPrinter? { printers.first { $0.id == printerID } }
    /// What the printer picked was called, once it's gone.
    var missing: String? { printerID != nil && printer == nil ? pickedName : nil }
    /// Whether last time's printer is still being waited for.
    var isWaiting: Bool { printerID == nil && expected != nil }

    func pick(_ id: String?) {
        guard let id, printers.contains(where: { $0.id == id }) else { return }
        expected = nil
        printerID = id
        settle()
    }

    var looksOnNetwork: Bool {
        get { finder.looksOnNetwork }
        set { finder.looksOnNetwork = newValue }
    }

    /// Whether somebody added it by its address, so they can take it away again.
    var canRemove: Bool { if case .address = printer?.way { true } else { false } }

    func removePrinter() {
        guard let printer else { return }
        finder.remove(printer)
        printerID = nil
        settle()
    }

    /// What the printer's settings are kept under, beside the ones of the Mac's own queues.
    static func queue(of printer: DirectPrinter) -> String { "direct:" + printer.id }

    var driver: (any DirectDriver)? { printer.flatMap { DirectReach.driver(for: $0.profile) } }

    // MARK: What prints

    var choice: BadgeChoice {
        didSet {
            guard choice != oldValue else { return }
            card.pages.badges = choice
            card.pages.pagesChanged?()
            problems.check(run.records(choice))
            station.choose(run.records(choice))
        }
    }

    var sides: OutputSides {
        get {
            _ = card.sides
            return card.pages.sides
        }
        set {
            card.pages.sides = newValue
            card.pages.pagesChanged?()
        }
    }

    /// Whether what the design has for the magnetic stripe is written, on a printer that can.
    var writesStripe = true {
        didSet {
            problems.leavesStripes = !writesStripe
            guard writesStripe != oldValue, let printerID else { return }
            DirectPreferences.setLeavesStripe(!writesStripe, printerID)
        }
    }

    /// Which of the tracks that would be written the printer's driver can't send it.
    private var stripeLimits: ProblemCheck.StripeLimits? {
        let tracks = card.stripeTracks
        guard let printer, let driver, !tracks.isEmpty else { return nil }
        return .init(printer: "\(printer.id) \(printer.profile.name) \(tracks.map(\.rawValue))") { stripe in
            var stripe = stripe
            for track in StripeTrack.allCases where !tracks.contains(track) { stripe[track] = "" }
            return driver.refusal(of: stripe)
        }
    }

    /// The tracks that are written; none when stripes are to be left alone.
    var tracks: [StripeTrack] { writesStripe ? card.stripeTracks : [] }

    /// How many badges print, a card each.
    var badgeCount: Int { max(run.records(choice).count, choice == .design ? 1 : 0) }
    var cardCount: Int { badgeCount * cardCopies }

    var peopleWithProblems: [PersonProblems]? {
        let records = run.records(choice)
        return problems.isDone(records) ? problems.problems(of: records, on: card.sides) : nil
    }

    /// The sides that print together, a pass at a time: both at once, or the fronts and then the backs.
    ///
    /// A back with nothing on it needs no second pass.
    var passes: [[SideKind]] {
        let sides = card.sides
        guard sides.count > 1, card.way != .atOnce, let profile = card.printer?.profile else { return [sides] }
        let key = TurningKey(profile: profile, choices: card.choices, sides: sides)
        if key != turning?.key {
            turning = (key, run.design.advice(for: profile, choices: card.choices, sides: sides).contains { $0.kind == .needsTurning })
        }
        return turning?.isNeeded == false ? [[sides[0]]] : sides.map { [$0] }
    }

    /// Which card has to go in first when only the backs of several print; nil otherwise. Nobody's told on the way, as they are after the fronts.
    var whoseBackIsFirst: String? {
        guard passes == [[.back]], badgeCount > 1 else { return nil }
        let name = run.people(Array(run.records(choice).prefix(1))).first?.name ?? ""
        return "Backs print in the list’s order. If the cards have their fronts already, the first one the printer takes has to be \(name.isEmpty ? "the first person" : name)’s."
    }

    private struct TurningKey: Equatable {
        var profile: PrinterProfile
        var choices: PrinterChoices
        var sides: [SideKind]
    }

    /// Whether the backs need a pass of their own, for what was chosen when that was last looked at.
    @ObservationIgnored private var turning: (key: TurningKey, isNeeded: Bool)?

    // MARK: Whether it can

    /// Makes the cards, for the printer picked; nil when it can't take them.
    var maker: DirectCardMaker? { try? makeMaker() }

    private func makeMaker() throws -> DirectCardMaker? {
        guard let printer, let driver else { return nil }
        return try DirectCardMaker(run: run, profile: printer.profile, driver: driver, choices: card.choices, tracks: tracks)
    }

    /// Why the printer can't print this card at all; nil when it can.
    var refusal: String? {
        do {
            _ = try makeMaker()
            return nil
        } catch {
            return DirectReach.words(for: error)
        }
    }

    var canPrint: Bool { badgeCount > 0 && maker != nil && stationProblem == nil }

    /// What will print, in a few words.
    var summary: String {
        guard printer != nil else { return "" }
        let cards = cardCount == 1 ? "1 card" : "\(cardCount.formatted()) cards"
        return passes.count > 1 ? "\(cards), fronts and then backs" : cards
    }

    /// That the ribbon won't last for all of it.
    var ribbonNote: String? {
        guard case let .said(status) = watch.hearing, let left = status.cardsLeft, left < cardCount else { return nil }
        return "The ribbon has enough for about \(left == 1 ? "1 card" : "\(left.formatted()) cards"). Have a new one ready."
    }

    /// Keeps the printer and its settings for next time, on this Mac.
    func remember() {
        guard let printer else { return }
        card.remember()
        DirectPreferences.printer = printer.id
    }
}

/// What Print Directly keeps on this Mac for next time.
enum DirectPreferences {
    private static let printerKey = "DirectPrinter", stripeKey = "DirectWithoutStripe", readerKey = "DirectReaders"
    private static var store: UserDefaults { PrinterRegistry.shared.store }

    /// The printer used last, by id.
    static var printer: String? {
        get { store.string(forKey: printerKey) }
        set { store.set(newValue, forKey: printerKey) }
    }

    /// The reader somebody said is the one in a printer, by name.
    static func reader(in printer: String) -> String? { (store.dictionary(forKey: readerKey) as? [String: String])?[printer] }

    static func setReader(_ name: String, in printer: String) {
        var readers = store.dictionary(forKey: readerKey) as? [String: String] ?? [:]
        guard readers[printer] != name else { return }
        readers[printer] = name
        store.set(readers, forKey: readerKey)
    }

    /// Whether stripes are left alone on a printer that could write them.
    static func leavesStripe(_ printer: String) -> Bool { (store.stringArray(forKey: stripeKey) ?? []).contains(printer) }

    static func setLeavesStripe(_ leaves: Bool, _ printer: String) {
        let old = store.stringArray(forKey: stripeKey) ?? []
        guard old.contains(printer) != leaves else { return }
        store.set(leaves ? old + [printer] : old.filter { $0 != printer }, forKey: stripeKey)
    }
}
