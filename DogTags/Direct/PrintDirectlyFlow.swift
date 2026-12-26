import AppKit
import DogTagsKit
import SwiftUI

/// Print Directly…, from its options to the last card: a badge's cards, or Printer Doctor's test card. Its screens are sheets on one window,
/// one at a time. What was sent is noted in the badge's history as it goes, so that's right whatever stops the print.
final class PrintDirectlyFlow {
    /// The badge's window; nil for a test card, which is nobody's badge.
    private let badgeWindow: BadgeWindowController?
    private weak var window: NSWindow?
    let model: PrintDirectlyModel
    /// Looks at the signed codes again before each card is sent.
    private let codes: SignedCodeWatch?
    /// The screen showing, unless it's an alert.
    private(set) var sheet: PhotoSheet?
    /// What Add by Address… works on, while it's up.
    private(set) var adding: AddPrinterModel?
    /// The print under way.
    private(set) var progress: DirectProgress?
    /// Called once it's all over.
    var finished: (() -> Void)?
    private(set) var isOver = false
    /// Told as the window closes, whether or not a sheet is up then.
    private var closing: (any NSObjectProtocol)?
    private var isClosed = false
    private static let all = NSHashTable<PrintDirectlyFlow>.weakObjects()
    #if DEBUG
    /// The last one opened, for checks.
    private(set) static weak var latest: PrintDirectlyFlow?
    #endif

    /// Prints a badge's cards. With a `printer`, that one is picked to begin with.
    init(window: BadgeWindowController, run: BadgeRun, sides: OutputSides? = nil, printer: DirectPrinter? = nil) {
        badgeWindow = window
        self.window = window.window
        let model = PrintDirectlyModel(run: run, sides: sides, printer: printer)
        self.model = model
        codes = window.watchSignedCodes(in: run, for: .printing) { (run.records(model.choice), model.card.sides) }
        begin()
        #if DEBUG
        Self.latest = self
        #endif
    }

    /// Prints a card that shows what a printer can do.
    init(testCardFor printer: DirectPrinter, on window: NSWindow) {
        badgeWindow = nil
        codes = nil
        self.window = window
        let choices = PrinterRegistry.shared.choices(forQueue: PrintDirectlyModel.queue(of: printer))
        let run = BadgeRun(design: TestCardPrinting.design(for: printer.profile, choices: choices), assets: AssetStore())
        model = PrintDirectlyModel(run: run, printer: printer) { TestCardPrinting.design(for: $0.profile, choices: $1) }
        begin()
        #if DEBUG
        Self.latest = self
        #endif
    }

    /// Whether one is open on a window. It can be between two of its sheets, with nothing up.
    static func isOpen(on window: NSWindow) -> Bool { all.allObjects.contains { !$0.isOver && $0.window === window } }

    private func begin() {
        Self.all.add(self)
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isClosed = true
                self?.progress?.stop()
            }
        }
    }

    /// Whether there's still a window to show anything on. A closed one mustn't be shown a sheet: that would bring it back.
    private var isOpen: Bool { !isOver && !isClosed && window != nil && badgeWindow?.isBadgeOpen != false }

    private func show(_ title: String, isResizable: Bool = false, closed: (() -> Void)? = nil, @ViewBuilder _ content: @escaping () -> some View) {
        guard isOpen, let window else { return end() }
        let shown = PhotoSheet.present(on: window, title: title, cleanUp: { [weak self] in
            // Closed with its window, and not by what comes next.
            guard let self, sheet != nil else { return }
            sheet = nil
            if let closed { closed() } else { end() }
        }) { _ in content() }
        if isResizable { shown.window.styleMask.insert(.resizable) }
        sheet = shown
    }

    private func closeSheet() {
        let shown = sheet
        sheet = nil
        adding = nil
        shown?.close()
    }

    /// Lets go of everything.
    private func end() {
        guard !isOver else { return }
        isOver = true
        closing.map(NotificationCenter.default.removeObserver)
        closeSheet()
        model.close()
        finished?()
    }

    // MARK: Screens

    func showOptions() {
        closeSheet()
        guard isOpen else { return end() }
        model.open()
        show(model.isTestCard ? "Print Test Card Directly" : "Print Directly", isResizable: true) { [self] in PrintDirectlySheet(model: model, flow: self) }
        guard let window, let sheet = sheet?.window, let content = sheet.contentView else { return }
        // On a small window, no taller than it is.
        let room = window.contentLayoutRect.height - 20, size = content.frame.size
        if size.height > room { sheet.setContentSize(NSSize(width: size.width, height: max(room, 400))) }
    }

    func cancel() {
        model.remember()
        end()
    }

    func addPrinter() {
        let adding = AddPrinterModel(catalog: DirectReach.catalog)
        closeSheet()
        self.adding = adding
        show("Add a Printer") { [self] in
            AddPrinterSheet(model: adding, add: {
                guard let printer = adding.add(to: self.model.finder) else { return }
                self.model.pick(printer.id)
                self.showOptions()
            }, cancel: showOptions)
        }
    }

    func openDoctor() {
        end()
        NSApp.sendAction(#selector(AppDelegate.showPrinterDoctor(_:)), to: nil, from: nil)
    }

    // MARK: Before printing

    /// Shows who would print wrong, from the note in the options.
    func showProblems() {
        // They can be printed from there, or one of them shown.
        model.remember()
        guard let badgeWindow else { return }
        Task {
            closeSheet()
            await badgeWindow.printWaitForSheets()
            guard isOpen, let window, let people = model.peopleWithProblems, !people.isEmpty else { return showOptions() }
            switch await ProblemsSheet.ask(on: window, people: people, total: model.badgeCount) {
            case .goOn: await printCards()
            case .cancel: showOptions()
            case let .show(person):
                end()
                badgeWindow.showProblems(of: person)
            }
        }
    }

    func print() {
        // Pressed twice, as the options go.
        guard sheet != nil else { return }
        guard model.canPrint else { return NSSound.beep() }
        model.remember()
        closeSheet()
        Task {
            await window?.waitForSheets()
            let heldBack = await model.station.whoIsHeldBack(), everybody = model.run.records(model.choice)
            let records = everybody.enumerated().filter { !heldBack.contains($0.offset) }.map(\.element)
            // With nobody left, all there's to ask about is their chips.
            if let badgeWindow, let codes, !records.isEmpty || everybody.isEmpty {
                // What was found while the options were up can be from before a key went.
                let problems = codes.hasLostAKey ? ProblemCheck(run: model.run, printing: model.problems.printing) : model.problems
                problems.leavesStripes = model.problems.leavesStripes
                codes.startAgain()
                switch await badgeWindow.askAboutProblems(of: records, on: model.card.sides, found: problems) {
                case .goOn: break
                case .cancel: return showOptions()
                case .show: return end()
                }
            }
            await printCards()
        }
    }

    // MARK: Printing

    /// Sends the cards, unless a key has gone since their codes were looked at and they're not to print without it.
    private func printCards() async {
        await window?.waitForSheets()
        switch await codes?.check() ?? .goOn {
        case .goOn: break
        case .cancel: return showOptions()
        case .show: return end()
        }
        guard isOpen, let printer = model.printer, var maker = model.maker else { return showOptions() }
        var heldBack: Set<Int> = []
        if model.station.isOn {
            guard let window, let held = await model.station.askWhoPrints(names: names(of: model.run.records(model.choice)), on: window) else { return showOptions() }
            heldBack = held
        }
        model.watch.stop()
        // Before anything's asked about it: another print could begin while the question is up, and make the answer wrong.
        guard await DirectReach.take(printer) else {
            await say("DogTags is already printing to the \(printer.name).", "Wait until that print is over, or choose another printer.")
            return showOptions()
        }
        if maker.driver.keepsTracks, model.passes.contains(where: maker.writesStripe) {
            guard let (shared, gaps) = await askAboutStripes(maker, printer, without: heldBack) else {
                DirectReach.giveBack(printer)
                return showOptions()
            }
            guard DirectReach.startWriting(shared.written, to: printer, among: model.printers) else {
                DirectReach.giveBack(printer)
                await say("DogTags is already printing to a printer that may be this one.",
                          "The \(printer.name) may have been found in two ways. The other print writes other tracks of the magnetic stripe, and one person’s details could come out on somebody else’s card.\n\nWait until that print is over, or choose another printer.")
                return showOptions()
            }
            maker.sharedTracks = shared.written
            heldBack.formUnion(gaps)
        }
        // Nobody left is no card at all, and not one that's nobody's.
        guard heldBack.isEmpty || heldBack.count < model.badgeCount else {
            DirectReach.giveBack(printer)
            await say("None of these cards can print together.", "Some can’t have their chips written, and the others don’t have the same tracks on their magnetic stripes.")
            return showOptions()
        }
        // The Mac sleeping would leave a print half done.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Printing badges")
        let job = DirectJob(model: model, without: heldBack, document: badgeWindow?.badgeDocument)
        if model.station.isOn, let words = await startStation(job, printer, maker) {
            ProcessInfo.processInfo.endActivity(activity)
            DirectReach.giveBack(printer)
            await say("The chips can’t be written.", words)
            return showOptions()
        }
        let outcome = await send(job, to: printer, with: maker)
        ProcessInfo.processInfo.endActivity(activity)
        DirectReach.giveBack(printer)
        endStation(job)
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        switch outcome {
        case let .unreached(why):
            await say("DogTags couldn’t reach the \(printer.name).", why)
            showOptions()
        case .canceled where !job.hasSent && job.cutShort == nil:
            if let words = job.wordsWithNothingSent { await say(words.title, words.detail) }
            showOptions()
        case .canceled, .failed, .done:
            if let words = job.closingWords(for: outcome) { await say(words.title, words.detail) }
            // Another reader can be chosen there, say.
            if job.station != nil, !job.hasSent, job.cutShort == nil { return showOptions() }
            end()
        }
    }

    /// Gets ready to write the cards' chips in the printer. Why it can't, in words; nil when it can.
    private func startStation(_ job: DirectJob, _ printer: DirectPrinter, _ maker: DirectCardMaker) async -> String? {
        let print = UUID()
        do {
            job.station = try await model.station.start(job, with: maker, mayHoldCard: DirectReach.mayHoldCard(printer, among: model.printers)) { [weak badgeWindow] number, field, record in
                // One that's closed has nowhere to keep it.
                guard let badgeWindow, badgeWindow.isBadgeOpen, badgeWindow.controller.keepPrintedChipNumber(number, in: field, of: record, print: print) else { return false }
                UndoSteps.end()
                return true
            }
            return nil
        } catch {
            return (error as? DirectStationChoice.Trouble)?.words ?? error.localizedDescription
        }
    }

    private func endStation(_ job: DirectJob) {
        guard let station = job.station else { return }
        station.end()
        EncodeCardsModel.letGo(by: station)
        // What's changed next is a step of its own.
        badgeWindow?.controller.stopContinuousEdit()
    }

    /// For a printer that may still have an earlier card's magnetic stripe: asks about cards that leave out a track another one writes, and
    /// about a track that an earlier print left there. Which cards go together, and the places of those that don't, or nil when none are to
    /// print. The ones that are `heldBack` already don't count: what they'd write isn't in the printer.
    private func askAboutStripes(_ maker: DirectCardMaker, _ printer: DirectPrinter, without heldBack: Set<Int>) async -> (shared: SharedTracks, gaps: [Int])? {
        let everybody = model.station.filled(model.run.records(model.choice)), places = everybody.indices.filter { !heldBack.contains($0) }
        let records = places.map { everybody[$0] }, shared = await DirectStripes.shared(by: records, with: maker)
        guard isOpen, let window else { return nil }
        if !shared.gaps.isEmpty {
            guard await DirectStripes.ask(about: shared, names: names(of: records), on: window) else { return nil }
        }
        while true {
            let left = DirectStripes.leftOut(by: shared.written, in: printer, among: model.printers), prints = DirectReach.stripePrints
            guard !left.isEmpty else { return (shared, shared.gaps.map { places[$0.place] }) }
            guard isOpen, await DirectStripes.askForRestart(of: printer, left: left, on: window) else { return nil }
            // Another print can have written to it while that was up, by another of its names. Whether it was before or after nobody can say.
            if prints == DirectReach.stripePrints { DirectStripes.restarted(printer) }
        }
    }

    private func names(of records: [BadgeRecord]) -> [String] {
        let people = Dictionary(model.run.people(records).map { ($0.id, $0.name) }) { first, _ in first }
        return records.map { people[$0.id] ?? "" }
    }

    /// Sends one pass after another, and has the cards turned over in between.
    private func send(_ job: DirectJob, to printer: DirectPrinter, with maker: DirectCardMaker) async -> DirectPrinting.Outcome {
        var outcome = DirectPrinting.Outcome.done
        // They hold each other, and everybody's records with them, for as long as it's there.
        defer { job.printing = nil }
        for (number, sides) in job.passes.enumerated() {
            var places = Array(0..<job.cardCount)
            if number > 0 {
                // A card that wasn't printed isn't turned over, and a front that may not have come out isn't in the stack either. Its back would go
                // on the next card, and so on.
                let blank = job.withoutFronts
                places.removeAll { blank.contains($0) || job.doubtful.contains($0) }
                guard !places.isEmpty else {
                    job.leaveOutBacks()
                    return .done
                }
                if !blank.isEmpty {
                    let words = StationWords.turning(without: blank.sorted().map { job.names.indices.contains($0) ? job.names[$0] : "" }, count: places.count * job.copies)
                    await say(words.title, words.detail)
                }
                guard let isReversed = await askForBacks(job, of: places, on: printer) else { return .canceled }
                job.leaveOutBacks()
                if isReversed { places.reverse() }
            }
            let progress = DirectProgress(title: job.title(of: sides), printer: printer.name, total: places.count * job.copies)
            self.progress = progress
            let printing = DirectPrinting(progress, to: printer, maker: maker, records: job.station?.records ?? job.records, names: job.names, copies: job.copies, finder: model.finder,
                                          codes: codes,
                                          // The badge can be closed, and saved, before the next is noted.
                                          askAboutCodes: { job.note(sides); return await self.askAboutCodes(progress) },
                                          askAboutCard: { job.note(sides); return await self.askAboutCard(in: printer, progress) },
                                          cardSent: { job.cardSent(sides) }, station: number == 0 ? job.station : nil)
            job.printing = printing
            outcome = await show(progress) ? await printing.run(places, sides: sides, waiting: number > 0) : .canceled
            job.passEnded(sides)
            self.progress = nil
            closeSheet()
            await window?.waitForSheets()
            guard outcome == .done else { return outcome }
        }
        return outcome
    }

    /// Shows how a print is going, which is all that can stop it. False when the window has closed: no card is to go then. Something else can
    /// have come up on it since the sheet before, and this one would be behind that, so it waits.
    private func show(_ progress: DirectProgress) async -> Bool {
        while isOpen, window?.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(20)) }
        guard isOpen else { return false }
        show(progress.title, closed: { progress.stop() }) { DirectProgressSheet(progress: progress) }
        return true
    }

    /// Asks what to do about a key that's gone in the middle of a print, in place of its progress.
    private func askAboutCodes(_ progress: DirectProgress) async -> Bool {
        closeSheet()
        await window?.waitForSheets()
        guard await codes?.check() ?? .goOn == .goOn else { return false }
        return await show(progress)
    }

    /// Asks somebody to look for a card that an earlier one may have left in the printer, in place of a print's progress.
    private func askAboutCard(in printer: DirectPrinter, _ progress: DirectProgress) async -> Bool {
        closeSheet()
        await window?.waitForSheets()
        guard isOpen, let window, await window.isReadyForSheet() else { return false }
        let alert = NSAlert()
        alert.messageText = "Look for a card in the printer."
        alert.informativeText = "The \(printer.name) stopped partway through a card, which may still be inside, and the next one would print on it.\n\nTurn the printer off, take out any card that’s left in it, and turn it on again."
        // Return doesn't say so by accident.
        alert.addButton(withTitle: "It’s Empty").keyEquivalent = ""
        alert.addButton(withTitle: "Cancel")
        guard await alert.answer(on: window) == .alertFirstButtonReturn else { return false }
        return await show(progress)
    }

    /// Says how to turn the cards over, once their fronts have printed: whether the last card goes first. Nil when the backs aren't to print.
    /// `places` are the cards that are turned over.
    private func askForBacks(_ job: DirectJob, of places: [Int], on printer: DirectPrinter) async -> Bool? {
        guard isOpen, let window, await window.isReadyForSheet() else { return nil }
        let queue = PrintDirectlyModel.queue(of: printer)
        func name(_ place: Int?) -> String? { place.flatMap { job.names.indices.contains($0) ? job.names[$0] : nil } }
        let turning = TurnCardsModel(count: places.count * job.copies, first: name(places.first), last: name(places.last), isOneBadge: places.count == 1,
                                     lastCardFirst: BackOrder.lastCardFirst(forQueue: queue))
        turning.leftOut = (job.doubtful.sorted().map(job.whoseFront), job.doubtful.count * job.copies)
        turning.needsCount = job.printing?.progress.isSilent == true
        guard await TurnCardsSheet.ask(turning, on: window) else { return nil }
        BackOrder.set(lastCardFirst: turning.lastCardFirst, forQueue: queue)
        return turning.lastCardFirst
    }

    private func say(_ title: String, _ detail: String) async {
        guard isOpen, let window, await window.isReadyForSheet() else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        await alert.answer(on: window)
        await window.waitForSheets()
    }
}

extension NSAlert {
    /// Shows it on a window and gives back the answer. AppKit gives none when the window is closed under it, and whatever waits for one would
    /// wait for good, with a printer: that's `.abort` here.
    @discardableResult
    func answer(on window: NSWindow) async -> NSApplication.ModalResponse {
        let closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                guard let window, let shown = self?.window, window.sheets.contains(shown) else { return }
                window.endSheet(shown, returnCode: .abort)
            }
        }
        defer { NotificationCenter.default.removeObserver(closing) }
        return await beginSheetModal(for: window)
    }
}

/// One direct print, as it was when it began: whose cards, on which sides, and what has been sent of them, for the badge's history.
final class DirectJob {
    let run: BadgeRun
    let records: [BadgeRecord]
    let names: [String]
    let sides: [SideKind]
    /// The sides that print together, a pass at a time.
    let passes: [[SideKind]]
    let copies: Int
    let isTestCard: Bool
    /// How many different cards there are: one for a card that's nobody's.
    var cardCount: Int { max(records.count, 1) }

    private weak var document: BadgeDocument?
    private let printerName: String
    /// The pass under way, or the last one.
    var printing: DirectPrinting?
    /// Writes the cards' chips in the printer; nil when they're left alone.
    var station: DirectStation?
    /// How many copies of each card's sides have been sent, by its place.
    private var sent: [SideKind: [Int: Int]] = [:]
    /// The cards that may not have come out right.
    private(set) var doubtful: Set<Int> = []
    /// The ones that got no back for that.
    private var withoutBacks: Set<Int> = []
    private(set) var cutShort: Int?
    private var noted: [PrintJob] = []
    private var sinceNoted = 0, sentCount = 0

    /// `heldBack` are the places, among the cards that were chosen, of the ones that aren't to be sent.
    init(model: PrintDirectlyModel, without heldBack: Set<Int> = [], document: BadgeDocument?) {
        run = model.run
        records = run.records(model.choice).enumerated().filter { !heldBack.contains($0.offset) }.map(\.element)
        let people = Dictionary(run.people(records).map { ($0.id, $0.name) }) { first, _ in first }
        names = records.map { people[$0.id] ?? "" }
        sides = model.card.sides
        passes = model.passes
        copies = model.cardCopies
        isTestCard = model.isTestCard
        printerName = model.printer?.name ?? ""
        self.document = document
    }

    var hasSent: Bool { sentCount > 0 }

    /// Whose front one is, to find it among the cards that came out. Visitors' badges, say, can all have one name, so those have their number.
    func whoseFront(_ place: Int) -> String {
        guard names.indices.contains(place) else { return "the card" }
        let first = (place * copies + 1).formatted(), last = ((place + 1) * copies).formatted(), isShared = names.count { $0 == names[place] } > 1
        if copies > 1 { return "all of \(names[place])’s cards" + (isShared ? " (fronts \(first) to \(last))" : "") }
        return "\(names[place])’s card" + (isShared ? " (front \(first))" : "")
    }

    /// The backs print without the fronts that may not have come out right.
    func leaveOutBacks() { (withoutBacks, doubtful) = (doubtful, []) }

    func title(of pass: [SideKind]) -> String {
        let count = cardCount * copies, number = count.formatted()
        guard passes.count > 1 else { return count == 1 ? "Printing 1 Card" : "Printing \(number) Cards" }
        return pass == [.back] ? (count == 1 ? "Printing the Back" : "Printing \(number) Backs") : count == 1 ? "Printing the Front" : "Printing \(number) Fronts"
    }

    // MARK: The history

    /// Notes what's been sent now and then, so a long print is in the history even if the Mac goes off.
    func cardSent(_ pass: [SideKind]) {
        sentCount += 1
        sinceNoted += 1
        if sinceNoted >= max(25, sentCount / 20) { note(pass) }
    }

    /// Notes all that's been sent so far.
    func note(_ pass: [SideKind]) {
        take(pass)
        keepNote()
    }

    func passEnded(_ pass: [SideKind]) {
        doubtful.formUnion(printing?.doubtful ?? [])
        cutShort = printing?.cutShort
        note(pass)
    }

    private func take(_ pass: [SideKind]) {
        guard let printing else { return }
        // A back that has nothing on it is done with its front.
        let done = passes.count == 1 ? sides : pass
        for side in done { sent[side] = printing.sent }
    }

    private func keepNote() {
        sinceNoted = 0
        guard !records.isEmpty, let document, hasSent else { return }
        let pages = BadgePages(records: records, sides: sides)
        var byCopies: [Int: IndexSet] = [:]
        for (index, side) in sides.enumerated() {
            for (place, count) in sent[side] ?? [:] { byCopies[count, default: IndexSet()].insert(place * sides.count + index + 1) }
        }
        var jobs: [PrintJob] = []
        // The one whose copies were cut short is noted with how many there are of it.
        let earlier = noted, date = earlier.first?.date ?? Date()
        for (index, count) in byCopies.keys.sorted().enumerated() {
            let print = SentPrint(pages.sent(on: byCopies[count] ?? []), printer: printerName, copies: count)
            jobs += PrintRecorder.note(print, of: run, in: document, at: date, inPlaceOf: index == 0 ? earlier : [])
        }
        noted = jobs
    }

    // MARK: What to say at the end

    /// How far it came, when that isn't to the end or some of it may not have come out right; nil when there's nothing to say.
    func words(for outcome: DirectPrinting.Outcome) -> (title: String, detail: String)? {
        if outcome == .done {
            let look = [withoutBacksWords, look(at: doubtful)].compactMap(\.self).joined(separator: "\n\n")
            guard !look.isEmpty else { return nil }
            return (withoutBacks.isEmpty ? "Every card was sent to the printer." : withoutBacks.count == cardCount ? "The backs weren’t printed." : "Some backs weren’t printed.", look)
        }
        var failedAt: String?, why: String?
        if case let .failed(place, words) = outcome { (failedAt, why) = (names.indices.contains(place) ? names[place] : "", words) }
        func isSent(_ place: Int) -> Bool { sent.values.contains { $0[place] != nil } }
        let done = (0..<cardCount).filter(isSent), left = (0..<cardCount).filter { !isSent($0) }
        func name(_ place: Int) -> String { names.indices.contains(place) ? names[place] : "" }
        func ids(_ places: [Int]) -> Set<RecordID> { Set(places.filter(records.indices.contains).map { records[$0].id }) }
        // The ones whose front may not have come out are said apart.
        let backless = passes.count > 1 ? done.filter { sent[.back]?[$0] == nil && !withoutBacks.contains($0) } : []
        var words = CardPrintFlow.words(sent: done.map(name), left: left.map(name), failedAt: failedAt, backsLeft: !backless.isEmpty,
                                        whoseBacks: backlessWords(backless.map(name), isAll: backless.count == done.count), leftAreUnprinted: run.areJustUnprinted(ids(left), besides: ids(done)), why: why, command: "Print Directly")
        if isTestCard, failedAt != nil { words.title = "The test card couldn’t be printed." }
        if let cutShort {
            let whose = name(cutShort).isEmpty ? "The card on its way" : "\(name(cutShort))’s card"
            // It isn't in the history, so it's printed again with the others unless somebody sees that it needn't be.
            let cut = "\(whose) was cut off partway, so it doesn’t count as printed. If it comes out all the same, look at it before you print it again."
            // Part of a card isn't nothing.
            words.detail = (done.isEmpty ? [why, cut] : [words.detail, cut]).compactMap(\.self).joined(separator: "\n\n")
        }
        for more in [tooFewWords, withoutBacksWords, look(at: doubtful)].compactMap(\.self) { words.detail += "\n\n" + more }
        return words
    }

    /// Who has only a front, and how to print the backs: for the cards of a badge that's turned over by hand, the order matters.
    private func backlessWords(_ backless: [String], isAll: Bool) -> String {
        let isOne = backless.count == 1, whose = isAll ? isOne ? "That card" : "All of those cards" : CardPrintFlow.list(backless)
        let left = "\(whose) \(isOne ? "has only its front" : "have only their fronts")."
        guard !records.isEmpty, let first = backless.first else { return left }
        let how = "To print \(isOne ? "that back, select that record" : "those backs, select those records") in the sidebar, choose Print Directly in the File menu, and then “Selected” and “Back”."
        return left + "\n\n" + how + (isOne ? "" : " The first card the printer takes has to be \(first)’s, as backs print in the list’s order.")
    }

    /// Whose copies were cut short. They count as printed, so nothing else would say it.
    private var tooFewWords: String? {
        let words = passes.compactMap { pass -> String? in
            guard let (place, count) = pass.first.flatMap({ sent[$0] })?.first(where: { $0.value < copies }) else { return nil }
            let isOne = count == 1, isBack = passes.count > 1 && pass == [.back], whose = names.indices.contains(place) ? "\(names[place])’s" : "the"
            return "Only \(count.formatted()) of \(whose) \(copies.formatted()) cards \(isBack ? isOne ? "has its back" : "have their backs" : isOne ? "was sent" : "were sent")."
        }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    /// Who has only a front, as it may not have come out right.
    private var withoutBacksWords: String? {
        guard !withoutBacks.isEmpty else { return nil }
        let names = withoutBacks.sorted().filter(self.names.indices.contains).map { self.names[$0] }
        guard names.count > 1 else { return "\(names.first.map { "\($0)’s" } ?? "The") front may not have come out right, so that badge has no back. Print it again, on both sides." }
        return "The fronts of \(Self.everybody(names)) may not have come out right, so those badges have no backs. Print them again, on both sides."
    }

    /// All of the names, as nothing else says whose cards they are. Only so many fit on a screen.
    private static func everybody(_ names: [String]) -> String {
        let shown = names.count > 40 ? Array(names.prefix(39)) + ["\((names.count - 39).formatted()) more"] : names
        return shown.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
    }

    /// Whose cards to look at, since the printer stopped while they were in it.
    private func look(at places: Set<Int>) -> String? {
        guard !places.isEmpty else { return nil }
        let names = places.sorted().compactMap { self.names.indices.contains($0) ? self.names[$0] : nil }.filter { !$0.isEmpty }
        guard !names.isEmpty else { return "Look at the card before you use it: it may not have come out right." }
        let whose = names.count == 1 ? "\(names[0])’s card before you use it: it" : "the cards of \(Self.everybody(names)) before you use them: they"
        return "Look at \(whose) may not have come out right. Print History can print \(names.count == 1 ? "it" : "them") again."
    }
}
