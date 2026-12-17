import AppKit
import DogTagsKit

/// The pages a badge prints on: each chosen side on a page of its own, stacked top to bottom. The card renderer draws
/// them in millimeters straight into the print context, so text and shapes stay vectors. A page is the card, and the
/// bleed all round when it's included; the paper is the card's (see `CardPaper`), with the page centered on it.
final class BadgePrintView: NSView {
    let design: BadgeDesign
    let assets: AssetStore
    let choices: BadgePrintChoices

    init(design: BadgeDesign, assets: AssetStore, choices: BadgePrintChoices) {
        self.design = design
        self.assets = assets
        self.choices = choices
        super.init(frame: .zero)
        fitFrameToPages()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    /// The sides printed, a page each.
    var sides: [SideKind] { choices.sides.sides(of: design) }

    /// How far the artwork runs past the card's edge, in millimeters.
    var bleed: Double { choices.includesBleed ? design.margins.bleed : 0 }

    /// A page's size in points: the card, and the bleed all round when it's included.
    var pageSize: CGSize {
        CGSize(width: Units.points(fromMillimeters: design.size.width + bleed * 2),
               height: Units.points(fromMillimeters: design.size.height + bleed * 2))
    }

    private func fitFrameToPages() {
        setFrameSize(NSSize(width: pageSize.width, height: pageSize.height * CGFloat(max(sides.count, 1))))
    }

    // MARK: Pages

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        // The print panel asks again after its options change: the sides, the bleed or the printer.
        if let info = NSPrintOperation.current?.printInfo { CardPaper.refresh(cardSize: design.size, in: info) }
        fitFrameToPages()
        range.pointee = NSRange(location: 1, length: max(sides.count, 1))
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        NSRect(x: 0, y: CGFloat(page - 1) * pageSize.height, width: pageSize.width, height: pageSize.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        var options = RenderOptions.print
        options.bleed = bleed
        for (index, side) in sides.enumerated() {
            let page = rectForPage(index + 1)
            guard page.intersects(dirtyRect) else { continue }
            // The view is flipped, so y already runs down: millimeters from the card's top-left corner.
            context.saveGState()
            context.translateBy(x: page.minX, y: page.minY)
            context.scaleBy(x: Units.pointsPerMillimeter, y: Units.pointsPerMillimeter)
            context.translateBy(x: bleed, y: bleed)
            CardRenderer.draw(side, of: design, assets: assets, in: context, options: options)
            context.restoreGState()
        }
    }
}
