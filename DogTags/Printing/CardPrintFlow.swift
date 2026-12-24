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
    private let note: ((SentPrint) -> Void)?
    private let copies: Int

    private let pages: BadgePages
    private var sentPages: [Int] = []
    private var progress: WorkProgress
    private var sheet: PhotoSheet?
    private var isCanceled = false

    private enum Outcome { case done, failed(Int?), canceled }

    init(_ jobs: CardJobs, of view: BadgePrintView, printer: CardPrinterModel, info: NSPrintInfo, title: String, window: NSWindow?, note: ((SentPrint) -> Void)?) {
        self.jobs = jobs
        whole = view
        self.printer = printer
        self.info = info
        self.title = title
        self.window = window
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
        for job in jobs {
            guard !isCanceled else { return .canceled }
            let isDone = await send(job, byItself: jobs.count == 1)
            guard isDone else { return isCanceled ? .canceled : .failed(job.card) }
            sentPages += job.pages
            progress.add()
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
        return await withCheckedContinuation { done in
            let relay = PrintRelay { done.resume(returning: $0) }
            operation.runModal(for: window, delegate: relay, didRun: #selector(PrintRelay.printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
        }
    }

    // MARK: What's shown

    private func showProgress(of jobs: [CardJobs.Job]) {
        progress = WorkProgress(total: jobs.count)
        guard let window, window.attachedSheet == nil else { return }
        let title = "Printing \(jobs.count.formatted()) badges…"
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
        await waitForSheets()
        guard let window, window.isVisible else { return nil }
        let queue = printer.printer?.queue ?? "", names = names
        func name(_ card: Int?) -> String? { card.flatMap { names.indices.contains($0) ? names[$0] : nil } }
        let model = TurnCardsModel(count: jobs.stack.count, first: name(jobs.stack.first), last: name(jobs.stack.last), lastCardFirst: BackOrder.lastCardFirst(forQueue: queue))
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
        await waitForSheets()
        guard let window, window.isVisible else { return }
        let words = Self.words(sent: sentCards.map { names.indices.contains($0) ? names[$0] : "" }, total: total, failedAt: { () -> String? in
            guard case let .failed(card) = outcome else { return nil }
            return card.flatMap { names.indices.contains($0) ? names[$0] : nil } ?? ""
        }(), backsLeft: !jobs.stack.isEmpty && sentPages.count < jobs.stack.count * 2)
        let alert = NSAlert()
        alert.messageText = words.title
        alert.informativeText = words.detail
        await alert.beginSheetModal(for: window)
    }

    /// The people who had a page sent, by their places, in order.
    private var sentCards: [Int] {
        var seen = Set<Int>()
        return sentPages.map { ($0 - 1) / max(pages.sides.count, 1) }.filter { seen.insert($0).inserted }.sorted()
    }

    /// How many badges there were to print.
    private var total: Int {
        let all = jobs.first + jobs.last
        return Set(all.flatMap(\.pages).map { ($0 - 1) / max(pages.sides.count, 1) }).count
    }

    /// - Parameters:
    ///   - sent: Whose badges were sent, by name.
    ///   - failedAt: Whose badge couldn't be; empty when that isn't known, and nil when it was canceled.
    ///   - backsLeft: Whether some of them still have no back.
    static func words(sent: [String], total: Int, failedAt: String?, backsLeft: Bool) -> (title: String, detail: String) {
        let title = switch failedAt {
        case nil: "Printing was canceled."
        case ""?: backsLeft ? "The backs couldn’t be printed." : "The badges couldn’t be printed."
        case let name?: "The print stopped at \(name)’s badge."
        }
        let names = sent.filter { !$0.isEmpty }
        guard !sent.isEmpty else { return (title, failedAt == nil ? "Nothing was sent to the printer." : "Nothing was sent to the printer. See how it is in Printer Doctor, in the File menu.") }
        let shown = names.count > 5 ? Array(names.prefix(4)) + ["\((names.count - 4).formatted()) more"] : names
        let who = shown.isEmpty ? "What was already sent will still print." : "\(shown.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))) \(names.count == 1 ? "was" : "were") already sent to the printer, and will still print."
        if backsLeft { return (title, "\(who) Some of those cards have only their fronts.") }
        let left = total - sent.count
        guard left > 0, !names.isEmpty else { return (title, who) }
        return (title, "\(who) To print the other \(left == 1 ? "badge" : "\(left.formatted()) badges"), choose Print Badges in the File menu, and then “Not Yet Printed”.")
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
