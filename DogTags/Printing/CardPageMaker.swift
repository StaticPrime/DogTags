import CoreGraphics
import DogTagsKit
import Foundation

/// Where a card printer's page goes on its paper: a picture of exactly the printer's own dots, from the paper's top-left corner, so
/// not one of them is blurred or moved on the way to the driver.
nonisolated struct CardPagePlace: Hashable, Sendable {
    /// The page, turned the way the card is.
    let raster: CardRaster
    /// Whether the paper is the other way round from the card, so the page is turned as it's drawn.
    let isTurned: Bool
    private let isWide: Bool

    /// - Parameters:
    ///   - card: The card's size, in millimeters.
    ///   - paper: The paper's, in points, as the print has it.
    init?(card: CGSize, paper: CGSize, dotsPerInch: Double) {
        isWide = card.width > card.height
        isTurned = (paper.width > paper.height) != isWide && paper.width != paper.height
        raster = CardRaster(card: card, paper: isTurned ? CGSize(width: paper.height, height: paper.width) : paper, dotsPerInch: dotsPerInch)
        guard raster.width > 0, raster.height > 0 else { return nil }
    }

    /// From the picture, in points up from its bottom-left corner, to the paper, in points down from its top-left one. A page that's
    /// turned goes the way macOS turns a landscape page to print it, so the card comes out the same either way.
    var transform: CGAffineTransform {
        let size = raster.pointSize
        guard isTurned else { return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height) }
        return isWide ? CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: size.height, ty: size.width) : CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
    }

    /// Draws the page in a context whose origin is the paper's top-left corner, with y running down.
    func draw(_ image: CGImage, in context: CGContext) {
        context.saveGState()
        // No smoothing: each dot of the picture is one of the printer's.
        context.interpolationQuality = .none
        context.setShouldAntialias(false)
        context.concatenate(transform)
        context.draw(image, in: CGRect(origin: .zero, size: raster.pointSize))
        context.restoreGState()
    }
}

/// Makes the pages a card printer is sent, one at a time and away from the main thread: the next one while a page is being printed or
/// shown. No more than two are ever kept, so a thousand cards take no more room than one.
final class CardPageMaker {
    /// Everything a page is made from.
    struct Page {
        var record: BadgeRecord?
        var side: SideKind
        var plan: CardPlan
        var raster: CardRaster
        var bleed: Double

        fileprivate func isSame(as other: Page) -> Bool {
            record?.id == other.record?.id && side == other.side && plan == other.plan && raster == other.raster && bleed == other.bleed
        }
    }

    /// A page being made. Its picture is read once the work's done.
    private nonisolated final class Work: @unchecked Sendable {
        let item: DispatchWorkItem
        private let result: Result

        nonisolated final class Result: @unchecked Sendable { var image: CGImage? }

        init(_ page: Page, of run: BadgeRun, on queue: DispatchQueue) {
            let result = Result()
            self.result = result
            let (record, side, plan, raster, bleed) = (page.record, page.side, page.plan, page.raster, page.bleed)
            item = DispatchWorkItem(qos: .userInitiated) {
                autoreleasepool {
                    result.image = CardComposer.page(side, of: run.badge(for: record), assets: run.assets, plan: plan, raster: raster, bleed: bleed)
                }
            }
            queue.async(execute: item)
        }

        var image: CGImage? {
            item.wait()
            return result.image
        }
    }

    var run: BadgeRun { didSet { drop() } }
    private let queue = DispatchQueue(label: "DogTags.CardPages", qos: .userInitiated)
    private var works: [(page: Page, work: Work)] = []
    /// How many pages have been started, for checks.
    private(set) var count = 0

    init(run: BadgeRun) { self.run = run }

    deinit { works.forEach { $0.work.item.cancel() } }

    /// A page, waiting for it if it has to. `next` is begun after it, to be ready when it's asked for.
    func image(of page: Page, next: Page? = nil) -> CGImage? {
        keep([page, next].compactMap(\.self))
        return works.first { $0.page.isSame(as: page) }?.work.image
    }

    /// Makes a page before it's asked for, without holding up the main thread.
    func prepare(_ page: Page) async {
        keep([page])
        guard let item = works.first(where: { $0.page.isSame(as: page) })?.work.item else { return }
        await withCheckedContinuation { done in item.notify(queue: .main) { done.resume() } }
    }

    /// Starts these pages, unless they've been started, and lets go of any others.
    private func keep(_ pages: [Page]) {
        works.removeAll { old in
            guard !pages.contains(where: old.page.isSame) else { return false }
            old.work.item.cancel()
            return true
        }
        for page in pages where !works.contains(where: { $0.page.isSame(as: page) }) {
            count += 1
            works.append((page, Work(page, of: run, on: queue)))
        }
    }

    private func drop() {
        works.forEach { $0.work.item.cancel() }
        works = []
    }
}
