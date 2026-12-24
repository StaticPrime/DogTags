import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct SheetLayoutTests {
    private static let portrait = CGSize(width: 215.9, height: 279.4), landscape = CGSize(width: 279.4, height: 215.9)

    // MARK: Fitting

    private func layout(card: CGSize, cell: CGSize) -> SheetLayout {
        SheetLayout(template: SheetProbe.lopsided(paper: Self.portrait, columns: 2, rows: 2, cell: cell), cardSize: card)
    }

    @Test func cardsAreCenteredTurnedOrShrunkToFit() {
        // Upright, with room to spare: never enlarged.
        let loose = layout(card: CGSize(width: 60, height: 40), cell: CGSize(width: 80, height: 70))
        let looseFrame = loose.pages(count: 1, sides: [.front])[0].places[0]
        #expect(loose.scale == 1 && !looseFrame.isTurned && !looseFrame.isUpsideDown)
        #expect(looseFrame.frame == CGRect(x: 7 + 10, y: 11 + 15, width: 60, height: 40))

        // Only turned.
        let turned = layout(card: CGSize(width: 70, height: 40), cell: CGSize(width: 50, height: 80))
        let turnedPlace = turned.pages(count: 1, sides: [.front])[0].places[0]
        #expect(turned.scale == 1 && turnedPlace.isTurned)
        #expect(turnedPlace.frame == CGRect(x: 7 + 5, y: 11 + 5, width: 40, height: 70))

        // Neither: whichever way is shrunk less.
        let shrunk = layout(card: CGSize(width: 100, height: 80), cell: CGSize(width: 50, height: 60))
        #expect(shrunk.scale == 0.6)
        #expect(shrunk.pages(count: 1, sides: [.front])[0].places[0].isTurned)
        let shrunkUpright = layout(card: CGSize(width: 100, height: 80), cell: CGSize(width: 90, height: 60))
        #expect(shrunkUpright.scale == 0.75)
        #expect(!shrunkUpright.pages(count: 1, sides: [.front])[0].places[0].isTurned)

        // A hair over is rounding, not a card that doesn't fit.
        #expect(layout(card: CGSize(width: 85.6, height: 53.98), cell: CGSize(width: 85.725, height: 53.975)).scale == 1)
    }

    // MARK: Start cells and sheets

    @Test func startCellsSkipPlacesOnTheFirstSheetOnly() {
        var layout = SheetLayout(template: SheetTemplate.standard[0], cardSize: CGSize(width: 101.6, height: 76.2), startCell: 4)
        let pages = layout.pages(count: 10, sides: [.front, .back])
        #expect(pages.map(\.side) == [.front, .back, .front, .back, .front, .back])
        #expect(pages.map { $0.places.map(\.cell) } == [[4, 5], [4, 5], [0, 1, 2, 3, 4, 5], [0, 1, 2, 3, 4, 5], [0, 1], [0, 1]])
        #expect(pages.map { $0.places.map(\.badge) } == [[0, 1], [0, 1], [2, 3, 4, 5, 6, 7], [2, 3, 4, 5, 6, 7], [8, 9], [8, 9]])
        for (start, cell) in [(-3, 0), (Int.min, 0), (6, 5), (Int.max, 5)] {
            layout.startCell = start
            #expect(layout.pages(count: 1, sides: [.front])[0].places[0].cell == cell)
        }
    }

    @Test func sidesCanBeEitherOrBoth() {
        let layout = SheetLayout(template: SheetTemplate.standard[0], cardSize: CGSize(width: 101.6, height: 76.2), startCell: 1)
        let both = layout.pages(count: 7, sides: [.front, .back])
        #expect(layout.pages(count: 7, sides: [.back, .front, .back]) == both)
        // One side alone is laid out as it is with the other, so backs can go on sheets whose fronts are done.
        #expect(layout.pages(count: 7, sides: [.front]) == both.filter { $0.side == .front })
        #expect(layout.pages(count: 7, sides: [.back]) == both.filter { $0.side == .back })
        #expect(layout.pages(count: 7, sides: []).isEmpty)
        #expect(layout.pages(count: 0, sides: [.front]).isEmpty)
        #expect(layout.pages(count: -5, sides: [.front]).isEmpty)
    }

    // MARK: Two-sided sheets

    /// Where a point of the card (0…1 across and down, as the card is read) is on the page, from what a place says.
    private func onPage(_ u: Double, _ v: Double, _ place: SheetLayout.Place) -> CGPoint {
        var (x, y) = (u, v)
        // A quarter turn clockwise carries the card's top edge to the right.
        if place.isTurned { (x, y) = (1 - y, x) }
        if place.isUpsideDown { (x, y) = (1 - x, 1 - y) }
        return CGPoint(x: place.frame.minX + x * place.frame.width, y: place.frame.minY + y * place.frame.height)
    }

    /// Where a point of the back page is on the front page, straight through the paper: the sheet is turned over about its
    /// long or short edges, whichever way those run.
    private func throughPaper(_ point: CGPoint, _ layout: SheetLayout) -> CGPoint {
        let paper = layout.template.paperSize
        let longEdgesRunDown = paper.height >= paper.width
        let turnsAboutUprightAxis = (layout.flip == .longEdge) ? longEdgesRunDown : !longEdgesRunDown
        return turnsAboutUprightAxis ? CGPoint(x: paper.width - point.x, y: point.y) : CGPoint(x: point.x, y: paper.height - point.y)
    }

    @Test func everyBackIsBehindItsFrontAndTheRightWayUp() {
        var templates = SheetTemplate.standard
        for paper in [Self.portrait, Self.landscape, CGSize(width: 200, height: 200)] {
            templates.append(SheetProbe.lopsided(paper: paper, columns: 2, rows: 3, cell: CGSize(width: 60, height: 40)))
            templates.append(SheetProbe.lopsided(paper: paper, columns: 3, rows: 2, cell: CGSize(width: 40, height: 60)))
            templates.append(SheetProbe.lopsided(paper: paper, columns: 1, rows: 1, cell: CGSize(width: 90, height: 90)))
            templates.append(.filling(paper, paperName: "Plain", cardSize: CardStock.cr80.size(in: .landscape)))
        }
        var kinds = Set<[Bool]>()
        for template in templates {
            for stock in [CardStock.cr80, .cr50, .eventBadge, .largeEventBadge, .custom(width: 50, height: 50)] {
                for orientation in Orientation.allCases {
                    for flip in SheetFlip.allCases {
                        for start in 0..<template.capacity {
                            for count in [1, 2, template.capacity - 1, template.capacity, template.capacity + 1, template.capacity * 2 + 1] {
                                let layout = SheetLayout(template: template, cardSize: stock.size(in: orientation), startCell: start, flip: flip)
                                let pages = layout.pages(count: count, sides: [.front, .back])
                                guard pages.count.isMultiple(of: 2), pages.flatMap(\.places).count == max(count, 0) * 2 else {
                                    Issue.record("\(template.name): \(pages.count) pages for \(count)")
                                    continue
                                }
                                for sheet in stride(from: 0, to: pages.count, by: 2) {
                                    let front = pages[sheet], back = pages[sheet + 1]
                                    guard front.side == .front, back.side == .back, front.places.count == back.places.count else {
                                        Issue.record("\(template.name): a front without its back")
                                        continue
                                    }
                                    for (ahead, behind) in zip(front.places, back.places) {
                                        // The card turned over about its own upright edge: its back's left is behind its front's
                                        // right, and its top is still its top.
                                        let isBehind = [(0.0, 0.0), (1, 0), (0, 1), (1, 1), (0.25, 0.1)].allSatisfy { u, v in
                                            let through = throughPaper(onPage(u, v, behind), layout), expected = onPage(1 - u, v, ahead)
                                            return hypot(through.x - expected.x, through.y - expected.y) < 1e-9
                                        }
                                        if !isBehind || ahead.badge != behind.badge || ahead.cell != behind.cell || ahead.isUpsideDown {
                                            Issue.record("\(template.name), \(stock.id) \(orientation), \(flip), start \(start): \(behind)")
                                        }
                                        kinds.insert([layout.turnsLeftToRight, behind.isTurned, behind.isUpsideDown])
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        // Upright and turned cards came up, on sheets turned over both ways.
        #expect(kinds == [[true, false, false], [true, true, true], [false, false, true], [false, true, false]])
    }

    // MARK: Gaps

    @Test func gapsAreToTheNextPlaceOnThePageAsItLies() {
        let template = SheetProbe.lopsided(paper: Self.portrait, columns: 2, rows: 3, cell: CGSize(width: 60, height: 40), gap: 6)
        var layout = SheetLayout(template: template, cardSize: CGSize(width: 50, height: 40))
        func gaps(_ side: SideKind) -> SheetLayout.Edges {
            layout.gaps(around: layout.pages(count: 1, sides: [side])[0].places[0], on: side)
        }
        #expect(gaps(.front) == .init(left: .infinity, right: 16, top: .infinity, bottom: 6))
        #expect(gaps(.back) == .init(left: 16, right: .infinity, top: .infinity, bottom: 6))
        layout.flip = .shortEdge
        #expect(gaps(.back) == .init(left: .infinity, right: 16, top: 6, bottom: .infinity))
    }

    // MARK: Bad numbers

    @Test func badNumbersGiveNoPages() {
        let good = SheetTemplate.standard[0], card = CGSize(width: 85.6, height: 53.98)
        func expectNone(_ change: (inout SheetTemplate) -> Void) {
            var template = good
            change(&template)
            let layout = SheetLayout(template: template, cardSize: card, startCell: 3)
            #expect(layout.pages(count: 5, sides: [.front, .back]).isEmpty)
            #expect(layout.scale == 1)
            #expect(layout.calibration(correcting: SheetReading(left: 1), back: SheetReading()) == .none)
            let place = SheetLayout.Place(badge: 0, cell: 7, frame: CGRect(x: 0, y: 0, width: 10, height: 10))
            #expect(layout.gaps(around: place, on: .back).largest == 0)
        }
        for count in [0, -1, .min, .max, SheetTemplate.mostAcross + 1] {
            expectNone { $0.columns = count }
            expectNone { $0.rows = count }
        }
        for bad in [Double.nan, .infinity, -.infinity, 1e300] {
            for path in [\SheetTemplate.paperWidth, \.paperHeight, \.cellWidth, \.cellHeight, \.left, \.top, \.pitchX, \.pitchY] {
                expectNone { $0[keyPath: path] = bad }
            }
        }
        for bad in SheetTemplateTests.badNumbers where bad != 1e-300 && bad != .leastNonzeroMagnitude {
            for size in [CGSize(width: bad, height: 50), CGSize(width: 50, height: bad)] {
                let layout = SheetLayout(template: good, cardSize: size)
                #expect(layout.pages(count: 5, sides: [.front]).isEmpty && layout.scale == 1)
            }
        }
    }

    @Test func hugeCountsEndQuickly() {
        let template = SheetProbe.lopsided(paper: Self.portrait, columns: 10, rows: 10, cell: CGSize(width: 10, height: 10))
        let layout = SheetLayout(template: template, cardSize: CGSize(width: 10, height: 10))
        let clock = ContinuousClock()
        var pages: [SheetLayout.Page] = []
        let time = clock.measure { pages = layout.pages(count: .max, sides: [.front]) }
        #expect(pages.count == SheetLayout.mostBadges / 100)
        #expect(time < .seconds(20))
    }

    // MARK: Calibration

    @Test func calibrationMovesAndStretchesFromTheCorner() {
        var layout = SheetLayout(template: SheetTemplate.standard[0], cardSize: CGSize(width: 101.6, height: 76.2))
        #expect(layout.calibrationTransform(for: .front) == .identity && layout.calibrationTransform(for: .back) == .identity)
        layout.calibration = SheetCalibration(offsetX: 1, offsetY: -2, scaleX: 1.01, scaleY: 0.99, backOffsetX: 0.5, backOffsetY: 0.25)
        let point = CGPoint(x: 100, y: 200)
        let front = point.applying(layout.calibrationTransform(for: .front)), back = point.applying(layout.calibrationTransform(for: .back))
        #expect(abs(front.x - 102) < 1e-9 && abs(front.y - 196) < 1e-9)
        #expect(abs(back.x - 102.5) < 1e-9 && abs(back.y - 196.25) < 1e-9)
        for bad in [Double.nan, .infinity, -.infinity] {
            layout.calibration = SheetCalibration(offsetX: bad, offsetY: bad, scaleX: bad, scaleY: bad, backOffsetX: bad, backOffsetY: bad)
            #expect(layout.calibrationTransform(for: .front) == .identity && layout.calibrationTransform(for: .back) == .identity)
        }
        layout.calibration = SheetCalibration(scaleX: 0, scaleY: -1)
        #expect(layout.calibrationTransform(for: .front) == .identity)
    }

    /// A printer that's off: what it's told to print at a point lands somewhere else.
    private struct Printer {
        var scale: Double
        var front: Double
        var back: Double

        func lands(_ told: Double, _ side: SideKind) -> Double { told * scale + (side == .front ? front : back) }
        /// What has to be told for something to land at `point`.
        func told(_ point: Double, _ side: SideKind) -> Double { (point - (side == .front ? front : back)) / scale }
    }

    @Test func readingsFromATestPagePutThePrinterRight() {
        let across = Printer(scale: 0.997, front: 1.3, back: -0.6), down = Printer(scale: 1.004, front: -2.1, back: 0.4)
        for template in SheetTemplate.standard + [SheetProbe.lopsided(paper: Self.landscape, columns: 2, rows: 2, cell: CGSize(width: 60, height: 40))] {
            for flip in SheetFlip.allCases {
                // From nothing, and from a calibration that's already wrong.
                for start in [SheetCalibration.none, SheetCalibration(offsetX: 0.7, offsetY: 1, scaleX: 1.002, scaleY: 0.998, backOffsetX: -1, backOffsetY: 0.3)] {
                    var layout = SheetLayout(template: template, cardSize: CGSize(width: 50, height: 30), flip: flip, calibration: start)
                    /// The number at a badge's real edge: how far along the page, as laid out, what lands on the edge is from it.
                    func read(_ side: SideKind) -> SheetReading {
                        let box = layout.onPage(template.cellsFrame, side: side), page = layout.calibrationTransform(for: side).inverted()
                        func x(_ edge: Double) -> Double { CGPoint(x: across.told(edge, side), y: 0).applying(page).x - edge }
                        func y(_ edge: Double) -> Double { CGPoint(x: 0, y: down.told(edge, side)).applying(page).y - edge }
                        return SheetReading(left: x(box.minX), top: y(box.minY), right: x(box.maxX), bottom: y(box.maxY))
                    }
                    layout.calibration = layout.calibration(correcting: read(.front), back: read(.back))
                    for side in SideKind.allCases {
                        for point in [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 50), CGPoint(x: 210, y: 270)] {
                            let told = point.applying(layout.calibrationTransform(for: side))
                            #expect(abs(across.lands(told.x, side) - point.x) < 1e-6 && abs(down.lands(told.y, side) - point.y) < 1e-6)
                        }
                    }
                }
            }
        }
    }

    @Test func readingsOfOnlyAnOffsetAreTheOffset() {
        var layout = SheetLayout(template: SheetTemplate.standard[0], cardSize: CGSize(width: 101.6, height: 76.2))
        let first = layout.calibration(correcting: SheetReading(left: 1.5, top: -0.5, right: 1.5, bottom: -0.5))
        #expect(abs(first.offsetX - 1.5) < 1e-9 && abs(first.offsetY + 0.5) < 1e-9)
        #expect(abs(first.scaleX - 1) < 1e-9 && abs(first.scaleY - 1) < 1e-9)
        #expect(first.backOffsetX == 0 && first.backOffsetY == 0)
        // Without a reading of the back, it keeps its own; readings that aren't numbers count as 0.
        layout.calibration = SheetCalibration(offsetX: 1, backOffsetX: 2, backOffsetY: 3)
        let second = layout.calibration(correcting: SheetReading(left: .nan, top: .infinity, right: .nan, bottom: .infinity))
        #expect(abs(second.offsetX - 1) < 1e-9 && second.backOffsetX == 2 && second.backOffsetY == 3)
    }
}
