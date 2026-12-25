import AppKit
import DogTagsKit

/// Prints badges in the several jobs a card printer needs, one after another: a job a card for magnetic stripes, or fronts first and
/// backs once the cards have been turned over. It's one print to whoever pressed the button: one sheet with one Cancel, and what was
/// sent is noted together.
///
/// Nothing's sent after a job that fails or once it's canceled, and then it says whose badges were.
final class CardPrintFlow {
    private let jobs: CardJobs
    private let whole: BadgePrintView
    private let printer: CardPrinterModel
    /// The settings the panel left, which each job starts from.
    private let info: NSPrintInfo
    private let title: String
    private weak var window: NSWindow?
    /// Asks before a job is sent when a key its codes are signed with has gone: the cards can have been waiting to be turned over a while.
    private let codes: SignedCodeWatch?
    private let note: ((SentPrint) -> Void)?
    private let copies: Int

    private let pages: BadgePages
    private var sentPages: [Int] = []
    private var progress: WorkProgress
    private var sheet: PhotoSheet?
    private var isCanceled = false

    private enum Outcome { case done, failed(Int?), canceled }

    init(_ jobs: CardJobs, of view: BadgePrintView, printer: CardPrinterModel, info: NSPrintInfo, title: String, window: NSWindow?, codes: SignedCodeWatch? = nil,
         note: ((SentPrint) -> Void)?) {
        self.jobs = jobs
        whole = view
        self.printer = printer
        self.info = info
        self.title = title
        self.window = window
        self.codes = codes
        self.note = note
        pages = view.pages
        copies = ChosenPages(count: view.pages.count, in: info).copies
        progress = WorkProgress(total: 1)
    }

    /// Sends the jobs. Gives back whether all of them went.
    func run() async -> Bool {
        var outcome = await send(jobs.first)
        if case .done = outcome, !jobs.stack.isEmpty {
            // Whatever comes of the backs, the fronts are on their cards.
            keepNote()
            outcome = .canceled
            if let backs = await askForBacks() { outcome = await send(backs) }
        }
        if case .done = outcome, !jobs.last.isEmpty { outcome = await send(jobs.last) }
        keepNote()
        switch outcome {
        case .done: return true
        case .canceled: if isCanceled { await say(outcome) }
        case .failed: await say(outcome)
        }
        return false
    }

    // MARK: Sending

    private func send(_ jobs: [CardJobs.Job]) async -> Outcome {
        // A job of many pages has macOS's own progress. Many jobs have one sheet for all of them.
        if jobs.count > 1 { showProgress(of: jobs) }
        defer { hideProgress() }
        for (index, job) in jobs.enumerated() {
            guard !isCanceled else { return .canceled }
            if let codes, codes.hasLostAKey {
                hideProgress()
                guard await codes.check() == .goOn else {
                    isCanceled = true
                    return .canceled
                }
                if jobs.count > 1 { showProgress(of: Array(jobs[index...])) }
            }
            let isDone = await send(job, byItself: jobs.count == 1)
            guard isDone else { return isCanceled ? .canceled : .failed(job.card) }
            sentPages += job.pages
            progress.add(cards(on: job.pages).count)
        }
        return .done
    }

    private func send(_ job: CardJobs.Job, byItself: Bool) async -> Bool {
        guard let own = info.copy() as? NSPrintInfo else { return false }
        ChosenPages.reset(in: own)
        let badge = job.hasStripe ? whole.run.badge(for: job.card.flatMap { pages.records.indices.contains($0) ? pages.records[$0] : nil }) : nil
        // The tracks are in this job's own settings and nowhere else, and go when it has.
        DriverOptions.change(own, to: printer.options(for: job.sides, tracks: badge.map(printer.tracks) ?? [:]))
        DriverOptions.forgetSent(in: own)
        let view = BadgePrintView(job, of: whole)
        await view.prepare(with: own)
        // Let the sheet draw, and Cancel be pressed.
        try? await Task.sleep(for: .milliseconds(1))
        guard !isCanceled else { return false }
        let operation = NSPrintOperation(view: view, printInfo: own)
        view.operation = operation
        operation.jobTitle = title
        operation.showsPrintPanel = false
        operation.showsProgressPanel = byItself
        operation.pageOrder = .ascendingPageOrder
        #if DEBUG
        guard PrintRehearsal.allows(operation) else { return false }
        #endif
        guard byItself, let window, window.attachedSheet == nil else {
            operation.showsProgressPanel = false
            return autoreleasepool { operation.run() }
        }
        let isDone = await withCheckedContinuation { done in
            let relay = PrintRelay { done.resume(returning: $0) }
            operation.runModal(for: window, delegate: relay, didRun: #selector(PrintRelay.printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
        }
        // Somebody's Cancel in macOS's own progress panel.
        if !isDone, operation.printInfo.jobDisposition == .cancel { isCanceled = true }
        return isDone
    }

    // MARK: What's shown

    private func showProgress(of jobs: [CardJobs.Job]) {
        // A job can be many people's.
        let count = jobs.reduce(0) { $0 + cards(on: $1.pages).count }
        progress = WorkProgress(total: count)
        guard let window, window.attachedSheet == nil else { return }
        let title = "Printing \(count.formatted()) badges…"
        sheet = PhotoSheet.present(on: window, title: title, cleanUp: { [weak self] in self?.isCanceled = self?.sheet != nil }) { [progress] close in
            WorkProgressView(title: title, progress: progress, cancel: close)
        }
    }

    private func hideProgress() {
        // Its own closing isn't somebody's Cancel.
        let shown = sheet
        sheet = nil
        let wasCanceled = isCanceled
        shown?.close()
        isCanceled = wasCanceled
    }

    /// Says how to turn the cards over, once their fronts have printed. Nil when the backs aren't to be printed.
    private func askForBacks() async -> [CardJobs.Job]? {
        guard let window = await windowForSheets() else { return nil }
        let queue = printer.printer?.queue ?? "", names = names
        func name(_ card: Int?) -> String? { card.flatMap { names.indices.contains($0) ? names[$0] : nil } }
        let model = TurnCardsModel(count: jobs.stack.count, first: name(jobs.stack.first), last: name(jobs.stack.last), isOneBadge: jobs.stack.first == jobs.stack.last,
                                   lastCardFirst: BackOrder.lastCardFirst(forQueue: queue))
        let isGoingOn: Bool = await withCheckedContinuation { done in
            var answer = false
            PhotoSheet.present(on: window, title: "Turn the Cards Over", cleanUp: { done.resume(returning: answer) }) { close in
                TurnCardsSheet(model: model) {
                    answer = $0
                    close()
                }
            }
        }
        await waitForSheets()
        guard isGoingOn else { return nil }
        BackOrder.set(lastCardFirst: model.lastCardFirst, forQueue: queue)
        return jobs.backs(lastCardFirst: model.lastCardFirst)
    }

    private func waitForSheets() async {
        for _ in 0..<200 where window?.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// The window, once a sheet can be seen on it; nil when it's been closed. One that's in the Dock is brought back, and while DogTags
    /// is hidden it waits: cards are waiting too.
    private func windowForSheets() async -> NSWindow? {
        if NSApp.isHidden { NSApp.requestUserAttention(.informationalRequest) }
        while NSApp.isHidden { try? await Task.sleep(for: .milliseconds(100)) }
        await waitForSheets()
        if let window, window.isMiniaturized {
            window.deminiaturize(nil)
            for _ in 0..<200 where !window.isVisible { try? await Task.sleep(for: .milliseconds(10)) }
        }
        return window?.isVisible == true ? window : nil
    }

    /// What each person in the print is called.
    private lazy var names: [String] = {
        let people = whole.run.people(pages.records)
        let names = Dictionary(people.map { ($0.id, $0.name) }) { first, _ in first }
        return pages.records.map { names[$0.id] ?? "" }
    }()

    // MARK: What was sent

    private var sent: [SentBadges] { BadgePages(records: pages.records, sides: pages.sides).sent(on: IndexSet(sentPages)) }

    private func keepNote() {
        let sent = sent
        guard !sent.isEmpty else { return }
        note?(SentPrint(sent, printer: info.printer.name, copies: copies))
    }

    /// Says how far it came, when that isn't to the end.
    private func say(_ outcome: Outcome) async {
        guard let window = await windowForSheets() else { return }
        func name(_ card: Int) -> String { names.indices.contains(card) ? names[card] : "" }
        let sent = cards(on: sentPages), left = cards(on: (jobs.first + jobs.last).flatMap(\.pages)).filter { !sent.contains($0) }
        let words = Self.words(sent: sent.map(name), left: left.map(name), failedAt: { () -> String? in
            guard case let .failed(card) = outcome else { return nil }
            return card.map(name) ?? ""
        }(), backsLeft: !jobs.stack.isEmpty && sentPages.count < jobs.stack.count * 2, leftAreUnprinted: isUnprinted(left, besides: sent))
        let alert = NSAlert()
        alert.messageText = words.title
        alert.informativeText = words.detail
        await alert.beginSheetModal(for: window)
    }

    /// The people with a side on some of the pages, by their places, in order.
    private func cards(on pages: [Int]) -> IndexSet { IndexSet(pages.map { ($0 - 1) / max(self.pages.sides.count, 1) }) }

    /// Whether the people left out of the print are just those the next one calls Not Yet Printed: nobody else was left out of this one, and
    /// none of them was printed before.
    private func isUnprinted(_ left: [Int], besides sent: IndexSet) -> Bool {
        let records = pages.records
        func ids(_ places: some Sequence<Int>) -> Set<RecordID> { Set(places.filter(records.indices.contains).map { records[$0].id }) }
        return Set(whole.run.records(.unprinted).map(\.id)).subtracting(ids(sent)) == ids(left)
    }

    /// Several people's names in a sentence, only some of them when there are many.
    private static func list(_ names: [String]) -> String {
        let shown = names.count > 5 ? Array(names.prefix(4)) + ["\((names.count - 4).formatted()) more"] : names
        return shown.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
    }

    /// - Parameters:
    ///   - sent: Whose badges were sent, by name.
    ///   - left: Whose were to print and weren't sent.
    ///   - failedAt: Whose badge couldn't be; empty when that isn't known, and nil when it was canceled.
    ///   - backsLeft: Whether some of them still have no back.
    ///   - leftAreUnprinted: Whether Not Yet Printed is them and nobody else.
    static func words(sent: [String], left: [String], failedAt: String?, backsLeft: Bool, leftAreUnprinted: Bool = true) -> (title: String, detail: String) {
        let title = switch failedAt {
        case nil: "Printing was canceled."
        case ""?: backsLeft ? "The backs couldn’t be printed." : "The badges couldn’t be printed."
        case let name?: "The print stopped at \(name)’s badge."
        }
        let names = sent.filter { !$0.isEmpty }
        guard !sent.isEmpty else { return (title, failedAt == nil ? "Nothing was sent to the printer." : "Nothing was sent to the printer. See how it is in Printer Doctor, in the File menu.") }
        let who = names.isEmpty ? "What was already sent will still print." : "\(list(names)) \(names.count == 1 ? "was" : "were") already sent to the printer, and will still print."
        if backsLeft { return (title, "\(who) Some of those cards have only their fronts.") }
        guard !left.isEmpty, !names.isEmpty else { return (title, who) }
        let others = left.count == 1 ? "badge" : "\(left.count.formatted()) badges"
        if leftAreUnprinted { return (title, "\(who) To print the other \(others), choose Print Badges in the File menu, and then “Not Yet Printed”.") }
        return (title, "\(who) \(list(left)) \(left.count == 1 ? "wasn’t" : "weren’t"). To print the other \(others), select \(left.count == 1 ? "that record" : "those records") in the sidebar, "
                + "choose Print Badges in the File menu, and then “Selected”.")
    }
}

/// Which card a printer takes first when the printed cards are put back in it, for the ones that turned out to do it the other way.
enum BackOrder {
    private static let key = "BacksFromFirstCard"

    static func lastCardFirst(forQueue queue: String) -> Bool {
        !((PrinterRegistry.shared.store.stringArray(forKey: key) ?? []).contains(queue))
    }

    static func set(lastCardFirst: Bool, forQueue queue: String) {
        let store = PrinterRegistry.shared.store, old = store.stringArray(forKey: key) ?? []
        var queues = old.filter { $0 != queue }
        if !lastCardFirst { queues.append(queue) }
        guard queues != old else { return }
        if queues.isEmpty { store.removeObject(forKey: key) } else { store.set(queues, forKey: key) }
    }
}
