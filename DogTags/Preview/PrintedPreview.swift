import AppKit
import DogTagsKit
import Observation

/// The preview as printed of one window: what the canvas draws in place of the design while `EditorState.previewMode` is `.printed`,
/// and what its floating control shows.
///
/// Pictures are made on other threads, one at a time, and the newest wins: while one is being made the last stays up, as long as it's
/// of the same side, person, printer and panel. When any of those changes there's nothing fit to show until the next picture, so the
/// canvas waits for it a moment, and past that draws the design.
@Observable
final class PrintedPreview {
    @ObservationIgnored private weak var canvas: CardCanvasView?
    @ObservationIgnored let controller: DesignController
    /// Checks use invented printers.
    @ObservationIgnored var source: any PreviewPrinterSource = PrinterRegistry.shared {
        didSet { settingsDidChange() }
    }
    /// Called when there's a new picture for the card.
    @ObservationIgnored var onPicture: (() -> Void)?
    /// Called when the settings change, or what there is to say about the badge: the control shows them.
    @ObservationIgnored var onChange: (() -> Void)?

    /// What there is to say about the badge on this printer, for the last picture made.
    private(set) var advice: [PrintAdvice] = []

    /// The picture that's up.
    @ObservationIgnored private var shown: PreviewPicture?
    /// Pictures being made, and the one to make once there's room.
    @ObservationIgnored private var working: [PreviewWork] = []
    @ObservationIgnored private var next: PreviewJob?
    /// What the newest picture asked for is of.
    @ObservationIgnored private var asked: Request?
    /// The picture the canvas last waited for, which it does once.
    @ObservationIgnored private var waited: Request?
    /// How many pictures have been asked for.
    @ObservationIgnored private(set) var count = 0
    /// Pictures up to this number are of the card before a drag, or before the preview was last turned off, and never go up.
    @ObservationIgnored private var outdated = 0
    /// Goes up with every change that could change the picture.
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var wasOn = false
    @ObservationIgnored private var following = 0
    /// Whether the drag under way shows the design itself; nil while nothing's being dragged.
    @ObservationIgnored private var dragShowsDesign: Bool?
    /// How long the last two pictures took to make. The first is often slow, with fonts and photos to read.
    @ObservationIgnored private var recentSeconds: [Double] = []

    private struct Request: Equatable {
        var subject: PreviewSubject
        var detail: PreviewDetail
        /// What there is to say can change with a choice that leaves the picture as it is.
        var printer: PreviewPrinter
        var revision: Int
    }

    /// The longest the canvas waits for a picture when it has none to show, in seconds: a few frames.
    private static let patience = 0.05
    /// Past this many seconds a picture, a drag shows the design instead: the card would trail the pointer.
    static let slowestToDrag = 0.035
    /// Checks try both.
    @ObservationIgnored var slowest = PrintedPreview.slowestToDrag
    /// A picture of something else starts at once, without waiting for one that's under way.
    private static let mostWorking = 2
    private static let queue = DispatchQueue(label: "com.pugglesoft.DogTags.preview", qos: .userInteractive, attributes: .concurrent)

    init(canvas: CardCanvasView, controller: DesignController) {
        self.canvas = canvas
        self.controller = controller
        follow()
    }

    private var state: EditorState { controller.state }

    // MARK: What's previewed

    var isOn: Bool { state.previewMode == .printed }

    var printer: PreviewPrinter { PreviewPrinter(in: source) }

    /// A card printer that's plugged in but not set up, for when there's no other.
    var unready: String? { source.printers.first { $0.profile.isCardPrinter && $0.report.queue == nil }?.name }

    /// The panels of the ribbon on the side shown.
    var panels: [Panel] { PreviewPrinter.panels(of: printer.plan(for: controller.design.sides), on: controller.currentSide) }

    /// The panel shown; nil for the whole card. One the ribbon doesn't have on this side is kept for when it does.
    var panel: Panel? { panel(among: panels) }

    private func panel(among panels: [Panel]) -> Panel? { state.previewPanel.flatMap { panels.contains($0) ? $0 : nil } }

    /// Turns the preview on or off.
    func setOn(_ isOn: Bool) {
        guard isOn != self.isOn else { return }
        state.previewMode = isOn ? .printed : .design
        settingsDidChange()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: isOn ? "Preview as printed, \(printer.name)" : "Preview off", .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }

    /// Shows one panel, or with nil the whole card, turning the preview on.
    func show(_ panel: Panel?) {
        state.previewPanel = panel
        if isOn { settingsDidChange() } else { setOn(true) }
    }

    func choosePrinter(_ queue: String) {
        source.previewQueue = queue
        settingsDidChange()
    }

    /// Changes what's chosen for the printer, here and wherever else it's used.
    func choose(_ change: (inout PrinterChoices) -> Void) {
        guard let queue = printer.queue else { return }
        var choices = source.choices(forQueue: queue)
        change(&choices)
        source.choose(choices, forQueue: queue)
        settingsDidChange()
    }

    /// Looks at the printers again, as the preview comes on and when DogTags comes back to the front.
    func lookForPrinters() {
        guard isOn else { return }
        Task { [weak self] in await self?.source.refresh() }
        // Ones that are plugged in turn up at once, and it's over with.
        let finder = DirectReach.finder
        finder.look()
        Task {
            try? await Task.sleep(for: .seconds(3))
            finder.stop()
        }
    }

    /// Selects the layer some advice is about, on its side of the card.
    func select(_ advice: PrintAdvice) {
        guard let id = advice.layer else { return }
        canvas?.endTextEditing(commit: true, closingStep: true)
        if let side = advice.side { controller.showSide(side) }
        controller.select([id])
        canvas?.showOnScreen(id)
    }

    // MARK: Changes

    /// Called by the canvas after every change to the badge.
    func designDidUpdate(_ update: DesignUpdate) {
        guard !update.isSubset(of: [.selection, .guides]) else { return }
        revision += 1
        guard isOn else { return }
        order()
    }

    /// Watches the settings, whoever changes them: the menu, the print panel, or a printer that's come or gone.
    private func follow() {
        following += 1
        let turn = following
        withObservationTracking {
            _ = (state.previewMode, state.previewPanel, source.isLooking, printer, source.previewPrinters.count)
        } onChange: { [weak self] in
            // It's called just before the change.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, turn == self.following else { return }
                    self.settingsDidChange()
                }
            }
        }
    }

    private func settingsDidChange() {
        follow()
        if isOn {
            order()
            if !wasOn {
                wasOn = true
                lookForPrinters()
            }
        } else {
            wasOn = false
            forget()
        }
        onPicture?()
        onChange?()
    }

    /// Lets go of every picture, and of what there was to say.
    private func forget() {
        forgetPictures()
        (waited, dragShowsDesign) = (nil, nil)
        if !advice.isEmpty { advice = [] }
    }

    private func forgetPictures() {
        (shown, next, asked) = (nil, nil, nil)
        outdated = count
    }

    // MARK: Pictures

    /// What the card shows now, asked afresh each time: whatever has just changed, a picture of anything else never passes for it.
    private func subject(for printer: PreviewPrinter) -> PreviewSubject {
        let design = controller.design, side = controller.currentSide, plan = printer.plan(for: design.sides)
        return PreviewSubject(side: side, record: controller.shownRecord?.id, queue: printer.queue, plan: plan,
                              bare: printer.barePlaces(on: side, of: design), panel: panel(among: PreviewPrinter.panels(of: plan, on: side)),
                              omitted: canvas?.editingTextLayerID, card: design.size)
    }

    /// Whether the design itself is drawn for now: during a drag, when pictures take too long to keep up with it. Decided as the drag
    /// starts, so the card doesn't change its look on the way. A panel by itself is never swapped for the whole card.
    private func isDragShowingDesign() -> Bool {
        guard controller.isInteractive else {
            dragShowsDesign = nil
            return false
        }
        if let dragShowsDesign { return dragShowsDesign }
        let isSlow = recentSeconds.count > 1 && recentSeconds.allSatisfy { $0 > slowest } && state.previewPanel == nil
        dragShowsDesign = isSlow
        // The picture from before would show the layer back where it was once the drag ends.
        if isSlow { forgetPictures() }
        return isSlow
    }

    /// Whether a picture's up.
    var hasPicture: Bool { shown?.image != nil }

    /// The number of the picture that's up.
    var number: Int? { shown?.number }

    /// Whether the newest picture asked for is up, and none is being made.
    var isSettled: Bool { working.isEmpty && next == nil && (!isOn || shown?.number == count) }

    /// The picture for the canvas to draw; nil while there's none of what's shown, for it to draw the design.
    func picture() -> PreviewPicture? {
        guard isOn, let subject = order() else { return nil }
        if shown?.subject != subject { shown = nil }
        if shown == nil, let asked, waited != asked {
            waited = asked
            if let work = working.last(where: { $0.job.subject == subject && $0.job.number > outdated }) {
                // The rest of what comes with it is seen to when it's handed over (`finish`), not in the middle of drawing.
                shown = work.result(by: Date(timeIntervalSinceNow: Self.patience))
            }
        }
        return shown?.image == nil ? nil : shown
    }

    /// Asks for a picture of the card as it is now, unless that's been done, and says what it's of. Nil when none is wanted.
    @discardableResult
    private func order() -> PreviewSubject? {
        guard isOn, let canvas, !isDragShowingDesign() else { return nil }
        let printer = printer, subject = subject(for: printer)
        let request = Request(subject: subject, detail: PreviewDetail(pixelsPerMillimeter: canvas.pixelsPerMillimeter, plan: subject.plan), printer: printer, revision: revision)
        guard request != asked else { return subject }
        asked = request
        count += 1
        let job = PreviewJob(number: count, subject: subject, detail: request.detail, design: controller.shownDesign, assets: controller.assets, printer: printer)
        if working.contains(where: { $0.job.subject == subject && $0.job.number > outdated }) || working.count >= Self.mostWorking {
            next = job
        } else {
            next = nil
            start(job)
        }
        return subject
    }

    private func start(_ job: PreviewJob) {
        let work = PreviewWork(job)
        working.append(work)
        Self.queue.async { [weak self] in
            work.run()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.finish(work) } }
        }
    }

    private func finish(_ work: PreviewWork) {
        working.removeAll { $0 === work }
        guard isOn else { return next = nil }
        if let job = next {
            next = nil
            start(job)
        }
        guard let made = work.result() else { return }
        recentSeconds = recentSeconds.suffix(1) + [made.seconds]
        guard made.number > outdated, made.number >= shown?.number ?? 0, made.subject == subject(for: printer) else { return }
        // It may be up already, if the canvas waited for it.
        if made.number != shown?.number {
            shown = made
            onPicture?()
        }
        if advice != made.advice {
            advice = made.advice
            onChange?()
        }
    }
}
