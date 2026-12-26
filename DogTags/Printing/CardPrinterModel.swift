import AppKit
import DogTagsKit
import Observation

/// The card printer a print is set to and what's chosen for it, as the print panel's Card Printer section shows it, the pages are
/// drawn for it and the driver is told. It follows the panel when another printer is picked there. Print Directly uses it too, with no
/// panel: what's chosen goes to DogTags' own driver.
@Observable
final class CardPrinterModel {
    /// How the two sides of a badge get onto one card.
    nonisolated enum Sides: Equatable, Sendable {
        /// Only one side prints.
        case one
        /// The printer turns each card over.
        case atOnce
        /// Every front prints, someone turns the stack over and puts it back, and then the backs print.
        case backsAfter
        /// Each side comes out on a card of its own.
        case apart
        /// The driver's own settings decide, and DogTags doesn't know what they are.
        case unknown
    }

    private(set) var run: BadgeRun
    /// Whose badges print, and which sides.
    @ObservationIgnored let pages: BadgePrintChoices
    /// The print's settings, which every choice goes into at once; nil for a printer DogTags drives itself, which has none.
    @ObservationIgnored private var info: NSPrintInfo?

    /// Nil while the print is set to a printer DogTags doesn't know.
    private(set) var printer: CardPrinters.Printer?
    /// What the printer's called, known or not.
    private(set) var printerName = ""
    private(set) var choices = PrinterChoices()
    /// Settings the driver's own pane has at something DogTags doesn't offer, with what the driver calls it.
    private(set) var setElsewhere: [SettingRole: String] = [:]
    /// Whether the backs of two-sided badges wait for the fronts, on a printer that doesn't turn cards over.
    private(set) var printsBacksAfter = true
    /// What to know before printing, a sentence each.
    private(set) var advice: [String] = []
    /// Choices the driver says can't be made together.
    private(set) var conflicts: [String] = []

    /// Called when anything here changes what's printed.
    @ObservationIgnored var changed: (() -> Void)?
    /// For a card that says what it's printed with: draws it again for another printer or other choices.
    @ObservationIgnored var redesign: ((CardPrinters.Printer, PrinterChoices) -> BadgeDesign)?
    /// What the card was last drawn again for.
    @ObservationIgnored private var designedFor: (printer: CardPrinters.Printer, choices: PrinterChoices)?
    /// Whether the settings have been looked at since the panel opened.
    @ObservationIgnored private var isSettled = false
    @ObservationIgnored private var advisedOn: AdviceKey?
    /// The options last put into the settings.
    @ObservationIgnored private var put = SentOptions()
    /// Goes up when whose badges print, or which sides, changes: `pages` can't be watched itself.
    private var pagesRevision = 0

    init(run: BadgeRun, pages: BadgePrintChoices) {
        self.run = run
        self.pages = pages
        pages.pagesChanged = { [weak self] in
            self?.pagesRevision += 1
            self?.apply()
        }
    }

    // MARK: Following the panel

    /// Looks at a print's settings: which printer it's for, and what its own pane has been set to since. Then puts in what the
    /// choices need.
    func refresh(_ info: NSPrintInfo) {
        self.info = info
        let found = CardPrinters.printer(for: info), name = info.printer.name, isNew = found?.queue != printer?.queue
        if printerName != name { printerName = name }
        if found != printer { printer = found }
        if isNew {
            // What the last printer needed is nothing to this one.
            DriverOptions.takeOut(of: info)
            setElsewhere = [:]
            choices = found.map { Self.withoutTracks(PrinterRegistry.shared.choices(forQueue: $0.queue)) } ?? PrinterChoices()
            isSettled = false
        } else if isSettled {
            readBack(from: info)
        } else {
            // The panel can open with settings of its own. The first time, what's shown here goes in again.
            isSettled = true
        }
        apply()
    }

    /// Takes up a printer DogTags drives itself, with what was last chosen for it; nil for none.
    func use(_ printer: CardPrinters.Printer?) {
        info = nil
        guard printer != self.printer else { return }
        self.printer = printer
        printerName = printer?.profile.name ?? ""
        setElsewhere = [:]
        choices = printer.map { Self.withoutTracks(PrinterRegistry.shared.choices(forQueue: $0.queue)) } ?? PrinterChoices()
        apply()
    }

    /// From now on, what the settings say is what was chosen, wherever that was.
    func settle() { isSettled = true }

    /// Takes up what's been set in the driver's own pane, or by a preset, since the options were last put in.
    private func readBack(from info: NSPrintInfo) {
        guard let profile = printer?.profile else { return }
        // A preset saved with DogTags' options in it has the notes of them too, which say nothing of what was put in this time.
        let options = DriverOptions.read(info), sent = DriverOptions.sent(in: info) == SentOptions() ? [:] : put.options
        var choices = choices, elsewhere = setElsewhere
        for setting in profile.settings where !setting.role.isTrack {
            let value = options[setting.keyword]
            // What was put in and is still there says nothing new, and neither does what wasn't and isn't.
            guard value != sent[setting.keyword]?.value else { continue }
            let role = shownRole(of: setting, in: profile)
            if let value, let choice = shownChoice(for: value, of: setting, as: role, in: profile) {
                choices[role] = choice
                elsewhere[role] = nil
            } else {
                choices[role] = nil
                elsewhere[role] = value.map { value in profile.description?.option(setting.keyword)?.choices.first { $0.id == value }?.title ?? value }
            }
        }
        if choices != self.choices { self.choices = choices }
        if elsewhere != setElsewhere { setElsewhere = elsewhere }
    }

    /// Whose setting an option is in this print: a back by itself goes through as a front, with the back's clear coat in the
    /// front's place.
    private func shownRole(of setting: PrinterProfile.Setting, in profile: PrinterProfile) -> SettingRole {
        setting.role == .frontCoat && sides == [.back] && profile.setting(.backCoat) != nil ? .backCoat : setting.role
    }

    /// The choice an option's value is shown as. For a back by itself it's the back's own clear coat that puts the value there, by name when
    /// there are several, since a coat for a wide stripe leaves the same thing bare as one for a narrow stripe. Nil when there's none, and
    /// then what was set stays as it is.
    private func shownChoice(for value: String, of setting: PrinterProfile.Setting, as role: SettingRole, in profile: PrinterProfile) -> String? {
        guard let set = setting.choices.first(where: { $0.id == value }) else { return nil }
        guard role != setting.role else { return value }
        let same = profile.setting(role)?.choices.filter { choice in
            choice.bare.map(Set.init) == set.bare.map(Set.init)
                && profile.options(for: PrinterChoices([role: choice.id]), sides: sides)[setting.keyword] ?? setting.defaultChoice == value
        } ?? []
        return (same.first { $0.id == value } ?? same.first { $0.title == set.title } ?? same.first)?.id
    }

    /// Puts what's chosen into the print's settings, and takes out what the last choice needed and this one doesn't.
    private func apply() {
        if let info {
            let wanted = printer?.profile.options(for: choices, sides: sides) ?? [:]
            DriverOptions.change(info, to: wanted)
            put = DriverOptions.sent(in: info)
        }
        if let printer, let redesign, designedFor?.printer != printer || designedFor?.choices != choices {
            designedFor = (printer, choices)
            let design = redesign(printer, choices), sides = run.design.sides
            run = BadgeRun(design: design, assets: run.assets, context: run.context)
            if design.sides != sides {
                pages.sides = .standard(for: design)
                pages.designChanged?(run)
            }
        }
        if let info { lookAtConflicts(in: info) }
        lookForAdvice()
    }

    // MARK: Choosing

    /// The settings with something to choose, for the sides that print.
    var settings: [PrinterProfile.Setting] {
        guard let profile = printer?.profile else { return [] }
        return profile.settings.filter { setting in
            guard !setting.role.isTrack, setting.choices.count > 1 || setElsewhere[setting.role] != nil else { return false }
            return setting.role != .backColors || way == .atOnce
        }
    }

    /// What a setting is at: one of its choices, or nil when the driver's at something else.
    func choice(_ setting: PrinterProfile.Setting) -> String? { setElsewhere[setting.role] == nil ? choices[setting.role] ?? setting.defaultChoice : nil }

    func choose(_ id: String?, for role: SettingRole) {
        guard let id else { return }
        setElsewhere[role] = nil
        choices[role] = id
        choiceMade()
    }

    /// Whether the printer turns cards over, from someone who has it.
    var turnsCards: Bool {
        get { choices.turnsCards ?? false }
        set {
            choices.turnsCards = newValue
            choiceMade()
        }
    }

    func setPrintsBacksAfter(_ value: Bool) {
        printsBacksAfter = value
        choiceMade()
    }

    private func choiceMade() {
        apply()
        changed?()
    }

    /// Keeps the choices for the printer's next print.
    func remember() {
        guard let printer else { return }
        PrinterRegistry.shared.choose(Self.withoutTracks(choices), forQueue: printer.queue)
    }

    /// A track's text is somebody's, and never kept.
    private static func withoutTracks(_ choices: PrinterChoices) -> PrinterChoices {
        PrinterChoices(choices.values.filter { !$0.key.isTrack }, turnsCards: choices.turnsCards)
    }

    // MARK: Sides

    /// Whether to ask if the printer turns cards over: for two sides, or for a test card, which has two only if it does.
    var asksAboutTurning: Bool { printer?.profile.mayPrintBothSides == true && (sides.count > 1 || redesign != nil) }

    var sides: [SideKind] {
        _ = pagesRevision
        return pages.sides.sides(of: run.design)
    }

    var way: Sides {
        guard sides.count > 1 else { return .one }
        guard let profile = printer?.profile, profile.isCardPrinter else { return .unknown }
        if profile.printsBothSides(with: choices) { return .atOnce }
        guard profile.knowsHowSidesPrint else { return .unknown }
        return printsBacksAfter ? .backsAfter : .apart
    }

    /// Whether two pages may end up on one card: the printer turns cards over, or it's a card printer whose driver may be set to.
    var mayTurnCards: Bool { way == .atOnce || way == .unknown && printer?.profile.isCardPrinter == true }

    // MARK: Pages

    /// How the pages are drawn dot by dot, for a driver whose rule for resin is known; nil for one that's sent text and shapes.
    var plan: CardPlan? { plan(for: sides) }

    func plan(for sides: [SideKind]) -> CardPlan? {
        printer?.profile.plan(for: choices, sides: sides).flatMap { $0.resin == nil ? nil : $0 }
    }

    /// The options for a job of its own on some sides, with a card's tracks.
    func options(for sides: [SideKind], tracks: [SettingRole: String]) -> [String: String] {
        var choices = Self.withoutTracks(choices)
        choices.values.merge(tracks) { $1 }
        return printer?.profile.options(for: choices, sides: sides) ?? [:]
    }

    // MARK: Magnetic stripe

    /// The tracks with something on them that the printer's driver can write.
    var stripeTracks: [StripeTrack] {
        guard let stripe = run.design.stripe, let profile = printer?.profile else { return [] }
        return StripeTrack.allCases.filter { !stripe[$0].isEmpty && profile.writes($0) }
    }

    /// What's written on a card's stripe, by the settings the driver takes it in; nothing when any of it can't be written, since half
    /// a stripe is no use to anybody. That was said before the print (`BadgeDesign.problems`).
    func tracks(of badge: BadgeDesign) -> [SettingRole: String] {
        guard let stripe = badge.stripe else { return [:] }
        var tracks: [SettingRole: String] = [:]
        for track in stripeTracks where !stripe[track].isEmpty {
            guard let text = try? track.marked(stripe[track]) else { return [:] }
            tracks[track.role] = text
        }
        return tracks
    }

    /// The same for DogTags' own drivers, which add the marks themselves; nil when there's nothing to write.
    func stripe(of badge: BadgeDesign) -> MagneticStripe? { Self.stripe(of: badge, tracks: stripeTracks) }

    nonisolated static func stripe(of badge: BadgeDesign, tracks: [StripeTrack]) -> MagneticStripe? {
        guard var stripe = badge.stripe else { return nil }
        for track in StripeTrack.allCases where !stripe[track].isEmpty {
            guard tracks.contains(track) else {
                stripe[track] = ""
                continue
            }
            guard (try? track.marked(stripe[track])) != nil else { return nil }
        }
        return stripe.isEmpty ? nil : stripe
    }

    /// Whether a side prints that has the stripe behind it. An encoder writes on the side of the card that isn't being printed.
    var printsBesideStripe: Bool { sides.contains { $0 != run.design.stripeSide } }

    /// Whether any card of this print gets a stripe. The design alone has only its fields' names, which a stripe can't hold.
    var writesStripe: Bool {
        _ = pagesRevision
        guard !stripeTracks.isEmpty, printsBesideStripe else { return false }
        return run.count(pages.badges) > 0 && (pages.badges != .design || stripe(of: run.design) != nil)
    }

    /// Why nothing is written on a stripe the printer could write; nil when it is, or there's nothing to write.
    var noStripeReason: String? {
        guard !writesStripe, !stripeTracks.isEmpty else { return nil }
        return printsBesideStripe ? "Nothing is written on the magnetic stripe when the design prints with no one’s details."
            : "Nothing is written on the magnetic stripe when only the side it’s on prints, because printers write it from the other side."
    }

    // MARK: What to know

    private struct AdviceKey: Equatable {
        var printer: CardPrinters.Printer
        var choices: PrinterChoices
        var sides: [SideKind]
        var record: RecordID?
        var design: BadgeDesign?
    }

    private func lookForAdvice() {
        guard let printer, printer.profile.match?.model != nil else {
            advisedOn = nil
            if !advice.isEmpty { advice = [] }
            return
        }
        let record = run.records(pages.badges).first
        let key = AdviceKey(printer: printer, choices: choices, sides: sides, record: record?.id, design: redesign == nil ? nil : run.design)
        guard key != advisedOn else { return }
        advisedOn = key
        // How the sides print is said beside the choice for it.
        let found = run.badge(for: record).advice(for: printer.profile, choices: choices, sides: sides).filter { $0.kind != .needsTurning }
        var seen = Set<String>()
        advice = found.map(\.message).filter { seen.insert($0).inserted }
    }

    private func lookAtConflicts(in info: NSPrintInfo) {
        guard let profile = printer?.profile, let description = profile.description else { return conflicts = [] }
        var options = DriverOptions.read(info)
        options["PageSize"] = CardPaper.driverPaper(of: info)
        let found = description.conflicts(in: options).filter { $0.choices.contains { options[$0.keyword] != nil } }
        let words = found.map { conflict in
            let parts = conflict.choices.map { Self.words(for: $0.keyword, at: options[$0.keyword], in: profile, description) }
            return "The printer’s driver says \(parts.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))) can’t be used together, so it may change one of them."
        }
        if words != conflicts { conflicts = words }
    }

    /// A setting and what it's at, as it's shown here, or else in the driver's own words: "“Ribbon: Black (K)”".
    private static func words(for keyword: String, at value: String?, in profile: PrinterProfile, _ description: PrinterDescription) -> String {
        let option = description.option(keyword), value = value ?? option?.defaultChoice ?? ""
        if let setting = profile.settings.first(where: { $0.keyword == keyword }), let choice = setting.choices.first(where: { $0.id == value }) {
            return "“\(setting.role.title): \(choice.title)”"
        }
        let paper = description.papers.first { keyword == "PageSize" && $0.id == value }?.title
        return "“\(option?.title ?? (keyword == "PageSize" ? "Paper" : keyword)): \(paper ?? option?.choices.first { $0.id == value }?.title ?? value)”"
    }

    /// How sure DogTags is of all this, when it's only read about it; nil when the driver itself was looked at.
    var evidence: String? {
        if let untried = printer?.profile.untried { return untried }
        guard printer?.profile.isDirect != true, let match = printer?.profile.match, [match.model?.evidence, match.driver?.evidence].contains(.guide) else { return nil }
        return "What’s here is from \(match.maker.name)’s own guides, and hasn’t been checked with the printer itself."
    }
}
