import CoreGraphics
import Foundation

/// Draws pages of badges, and the test page a printer is calibrated with.
public enum SheetRenderer {
    // MARK: Badges

    /// Draws a page into a context set to millimeters from the page's top-left corner, y down, moved and stretched by the
    /// layout's calibration. `badge` gives the design (already merged with its record) for a badge's number; without one, its
    /// place is left empty.
    ///
    /// Each badge is cut to its card. With a bleed in `options`, artwork that runs off the card fills that much past its edges,
    /// but never more than halfway to the next card, so nothing between cards that touch. With crop marks it stops halfway to
    /// that, and the marks have the rest.
    public static func draw(_ page: SheetLayout.Page, layout: SheetLayout, assets: AssetStore, in context: CGContext,
                            options: RenderOptions = .print, badge: (Int) -> BadgeDesign?) {
        let calibration = layout.calibrationTransform(for: page.side)
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(calibration)
        for place in page.places {
            let frame = place.frame
            guard [frame.minX, frame.minY, frame.maxX, frame.maxY].allSatisfy(\.isFinite), !frame.isEmpty,
                  let design = badge(place.badge) else { continue }
            let room = layout.gaps(around: place, on: page.side).map { $0 / 2 }
            let asked = options.bleed.isFinite ? max(options.bleed, 0) * layout.scale : 0
            let bleed = room.map { min(asked, layout.showsCropMarks ? $0 / 2 : $0) }
            var options = options
            // The printer's dots to an inch of the card, which is shrunk and stretched on the page: barcodes' bars are whole
            // numbers of dots there. Stretched more one way than the other, it's what's between the two (see `RenderDots`).
            options.dotsPerInch = options.dotsPerInch.map { $0 * layout.scale * (calibration.a * calibration.d).squareRoot() }
            draw(page.side, of: design, at: place, scale: layout.scale, bleed: bleed, assets: assets, in: context, options: options)
            if layout.showsCropMarks { drawCropMarks(around: frame, room: room, bleed: bleed, in: context) }
        }
    }

    /// Draws a badge in its place, cut to its card and its bleed.
    private static func draw(_ side: SideKind, of design: BadgeDesign, at place: SheetLayout.Place, scale: Double,
                             bleed: SheetLayout.Edges, assets: AssetStore, in context: CGContext, options: RenderOptions) {
        let frame = place.frame, most = bleed.largest
        context.saveGState()
        defer { context.restoreGState() }
        // The renderer cuts the card and its bleed to one outline, the same distance out all round. Edges with less bleed than
        // that are cut here. The others are left to it (this cut is well clear of them), so their antialiasing isn't doubled.
        if [bleed.left, bleed.right, bleed.top, bleed.bottom].contains(where: { $0 < most }) {
            let cut = bleed.map { $0 < most ? $0 : $0 + 1 }
            context.clip(to: CGRect(x: frame.minX - cut.left, y: frame.minY - cut.top, width: frame.width + cut.left + cut.right,
                                    height: frame.height + cut.top + cut.bottom))
        }
        context.translateBy(x: frame.midX, y: frame.midY)
        // Whole quarter turns, clockwise, without the hair's breadth a sine and cosine would add.
        if place.isTurned { context.concatenate(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)) }
        if place.isUpsideDown { context.scaleBy(x: -1, y: -1) }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -design.size.width / 2, y: -design.size.height / 2)
        var options = options
        options.clipsToCard = true
        options.bleed = most / scale
        options.light = .room
        CardRenderer.draw(side, of: design, assets: assets, in: context, options: options)
    }

    /// Crop marks are this long where there's room, and start this far from the card.
    private static let markLength = 5.0, markOffset = 0.5

    /// Draws a short line out from each end of each of a card's edges, to cut along. They start past the card and its bleed,
    /// and stop halfway to the next card, so none is on or beside a neighbor. Cards that touch have none between them: the
    /// marks at the ends of the row or column are cut along instead.
    private static func drawCropMarks(around card: CGRect, room: SheetLayout.Edges, bleed: SheetLayout.Edges, in context: CGContext) {
        /// Where marks run on one side of the card, as distances out from it; nil when there's no room for any.
        func reach(_ room: Double, _ bleed: Double) -> (start: Double, end: Double)? {
            let start = max(bleed, min(markOffset, room / 2)), end = min(room, start + markLength)
            return end - start >= 0.25 ? (start, end) : nil
        }
        func line(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
            context.move(to: CGPoint(x: x1, y: y1))
            context.addLine(to: CGPoint(x: x2, y: y2))
        }
        context.saveGState()
        defer { context.restoreGState() }
        setHairline(in: context)
        context.beginPath()
        for y in [card.minY, card.maxY] {
            if let marks = reach(room.left, bleed.left) { line(card.minX - marks.start, y, card.minX - marks.end, y) }
            if let marks = reach(room.right, bleed.right) { line(card.maxX + marks.start, y, card.maxX + marks.end, y) }
        }
        for x in [card.minX, card.maxX] {
            if let marks = reach(room.top, bleed.top) { line(x, card.minY - marks.start, x, card.minY - marks.end) }
            if let marks = reach(room.bottom, bleed.bottom) { line(x, card.maxY + marks.start, x, card.maxY + marks.end) }
        }
        context.strokePath()
    }

    /// A thin black line: fine enough to cut along, wide enough for any printer.
    private static func setHairline(in context: CGContext) {
        context.setStrokeColor(RenderPaint.color(.black))
        context.setLineWidth(Units.millimeters(fromPoints: 0.25))
        context.setLineCap(.butt)
        context.setLineDash(phase: 0, lengths: [])
    }

    // MARK: The test page

    /// How far each side of 0 the rulers go, in millimeters.
    private static let rulerReach = 4.0

    /// Draws the calibration page: the template's places outlined, which side it is and which way is up, and rulers at two
    /// corners to read how far off the printer is.
    ///
    /// Each ruler lies across the edge of a badge's place, its 0 on the edge. Printed on a sheet of badges, or on paper held
    /// behind one, the badge's real edge crosses the ruler at the number to correct by: right and down are plus, as in
    /// `SheetCalibration`. The layout's calibration is applied, so a second test page shows what's left to correct
    /// (`SheetLayout.calibration(correcting:back:)` works that out).
    public static func drawCalibrationPage(_ layout: SheetLayout, side: SideKind, in context: CGContext) {
        let template = layout.template
        guard template.isUsable else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(layout.calibrationTransform(for: side))
        setHairline(in: context)
        context.setStrokeColor(RenderPaint.color(RGBAColor(white: 0.6)))
        for cell in 0..<template.capacity { context.addRect(layout.onPage(template.cellFrame(cell), side: side)) }
        context.strokePath()

        let box = layout.onPage(template.cellsFrame, side: side)
        // Rulers sit a little way along their edges, clear of badges' rounded corners, and nearer on tiny badges.
        let alongX = min(template.cellWidth / 4, 8), alongY = min(template.cellHeight / 4, 8)
        drawRuler(across: CGPoint(x: box.minX, y: box.minY + alongY), numbersToward: 1, isVertical: false, in: context)
        drawRuler(across: CGPoint(x: box.minX + alongX, y: box.minY), numbersToward: 1, isVertical: true, in: context)
        drawRuler(across: CGPoint(x: box.maxX, y: box.maxY - alongY), numbersToward: -1, isVertical: false, in: context)
        drawRuler(across: CGPoint(x: box.maxX - alongX, y: box.maxY), numbersToward: -1, isVertical: true, in: context)

        // Which side it is goes in a place near the middle of the left column, away from the rulers' corners when there are
        // places to spare.
        let middle = CGRect(x: box.minX, y: box.minY + Double(template.rows / 2) * template.pitchY, width: template.cellWidth,
                            height: template.cellHeight)
        drawHeading(side, template: template, in: middle, context: context)
    }

    /// Draws a ruler across an edge, its 0 at `zero`: a tick each half millimeter, longer at whole ones and longest at 0,
    /// numbered at 0 and 2 either side. It measures across the page, or down it when it's vertical, and its ticks and then its
    /// numbers go from `zero` along the edge, forward (1) or back (-1).
    private static func drawRuler(across zero: CGPoint, numbersToward direction: Double, isVertical: Bool, in context: CGContext) {
        /// A point `along` the measured direction from 0, and `out` from it along the edge.
        func point(_ along: Double, _ out: Double) -> CGPoint {
            isVertical ? CGPoint(x: zero.x + out * direction, y: zero.y + along) : CGPoint(x: zero.x + along, y: zero.y + out * direction)
        }
        context.saveGState()
        defer { context.restoreGState() }
        setHairline(in: context)
        for half in -Int(rulerReach * 2)...Int(rulerReach * 2) {
            let along = Double(half) / 2
            context.move(to: point(along, 0))
            context.addLine(to: point(along, half == 0 ? 4 : half.isMultiple(of: 2) ? 2.5 : 1.5))
        }
        context.strokePath()
        for number in [-2, 0, 2] {
            let center = point(Double(number), 5.2)
            // The place's outline stops short of the 0 on it.
            context.setFillColor(RenderPaint.color(.white))
            if number == 0 { context.fill(CGRect(x: center.x - 0.8, y: center.y - 1, width: 1.6, height: 2)) }
            // The digit is what's centered: a minus sign hangs to its left.
            let hang = number < 0 ? 0.5 : 0
            drawText(number < 0 ? "−\(-number)" : "\(number)", size: 5,
                     in: CGRect(x: center.x - hang - 2, y: center.y - 1.2, width: 4, height: 2.4), context: context)
        }
    }

    /// Draws which side the page is, an arrow to its top, and how to read the rulers, in one of the template's places.
    private static func drawHeading(_ side: SideKind, template: SheetTemplate, in place: CGRect, context: CGContext) {
        // Clear of the rulers, should they share the place.
        let inset = min(7, place.width / 6, place.height / 6)
        let room = place.insetBy(dx: inset, dy: inset)
        let box = room.insetBy(dx: max(room.width - 80, 0) / 2, dy: max(room.height - 32, 0) / 2)
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: place)

        // The arrow: a stem and an open head, as tall as the text beside it.
        let arrow = CGRect(x: box.minX, y: box.minY, width: min(box.width / 6, box.height / 2), height: box.height)
        setHairline(in: context)
        context.setLineWidth(Units.millimeters(fromPoints: 1))
        context.setLineJoin(.miter)
        context.move(to: CGPoint(x: arrow.midX, y: arrow.maxY))
        context.addLine(to: CGPoint(x: arrow.midX, y: arrow.minY))
        context.move(to: CGPoint(x: arrow.minX, y: arrow.minY + arrow.width / 2))
        context.addLine(to: CGPoint(x: arrow.midX, y: arrow.minY))
        context.addLine(to: CGPoint(x: arrow.maxX, y: arrow.minY + arrow.width / 2))
        context.strokePath()

        let text = CGRect(x: arrow.maxX + arrow.width / 3, y: box.minY, width: box.maxX - arrow.maxX - arrow.width / 3, height: box.height)
        func row(_ from: Double, _ to: Double) -> CGRect {
            CGRect(x: text.minX, y: text.minY + text.height * from, width: text.width, height: text.height * (to - from))
        }
        drawText("\(side.title), This Way Up", size: 14, isBold: true, alignment: .left, in: row(0, 0.28), context: context)
        drawText(template.name, size: 8, alignment: .left, in: row(0.28, 0.45), context: context)
        drawText("""
            Line this page up behind a \(side == .front ? "" : "turned-over ")sheet of badges, and hold both up to the light. At each \
            ruler, read the number the badge’s edge crosses: that’s how many millimeters to move the print. Right and down are \
            plus, left and up are minus.
            """, size: 7, alignment: .left, in: row(0.5, 1), context: context)
    }

    /// Draws text, made smaller if it has to be, in a box in millimeters.
    private static func drawText(_ string: String, size: Double, isBold: Bool = false, alignment: TextAlignment = .center, in box: CGRect,
                                 context: CGContext) {
        guard box.width > 0, box.height > 0 else { return }
        let text = TextContent(string: string, font: (isBold ? FontSpec.bold : .default).withSize(size), alignment: alignment, minimumFontSize: 1)
        context.saveGState()
        context.translateBy(x: box.minX, y: box.minY)
        RenderText.draw(text, size: box.size, in: context)
        context.restoreGState()
    }
}
