import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct SheetRenderTests {
    private static let portrait = CGSize(width: 215.9, height: 279.4), landscape = CGSize(width: 279.4, height: 215.9)
    private static let square = CardStock.custom(width: 60, height: 40)

    private static func pixel(_ color: RGBAColor) -> RenderPixel {
        RenderPixel(Int((color.red * 255).rounded()), Int((color.green * 255).rounded()), Int((color.blue * 255).rounded()))
    }

    /// A 2 × 3 sheet with 6 mm between its places, each the size of a 60 × 40 mm card.
    private func layout(_ paper: CGSize = portrait, cell: CGSize = CGSize(width: 60, height: 40), gap: Double = 6, start: Int = 0,
                        flip: SheetFlip = .longEdge, marks: Bool = false, calibration: SheetCalibration = .none) -> SheetLayout {
        SheetLayout(template: SheetProbe.lopsided(paper: paper, columns: 2, rows: 3, cell: cell, gap: gap), cardSize: CGSize(width: 60, height: 40),
                    startCell: start, flip: flip, showsCropMarks: marks, calibration: calibration)
    }

    /// Whether a page's every point (a millimeter apart) passes `check`, given where it is and its color.
    private func everyPoint(_ bitmap: RenderProbe.Bitmap, _ template: SheetTemplate, _ check: (CGPoint, RenderPixel) -> Bool) -> Bool {
        for y in stride(from: 0.5, to: template.paperHeight, by: 1) {
            for x in stride(from: 0.5, to: template.paperWidth, by: 1) where !check(CGPoint(x: x, y: y), bitmap.at(x, y)) {
                Issue.record("(\(x), \(y)) is \(bitmap.at(x, y))")
                return false
            }
        }
        return true
    }

    // MARK: Where cards go, and which way up

    @Test func cardsAreDrawnTheWayTheirPlacesSay() throws {
        let design = SheetProbe.marked(stock: Self.square)
        let upright = layout(), turned = layout(cell: CGSize(width: 40, height: 60))
        for (layout, corners) in [(upright, [SheetProbe.red, SheetProbe.green, SheetProbe.blue, SheetProbe.yellow]),
                                  // A quarter turn clockwise: the top left goes to the top right.
                                  (turned, [SheetProbe.blue, SheetProbe.red, SheetProbe.yellow, SheetProbe.green])] {
            let page = try #require(layout.pages(count: 3, sides: [.front]).first)
            let bitmap = try #require(SheetProbe.render(page, layout, design: design))
            for place in page.places {
                let inside = place.frame.insetBy(dx: 5, dy: 5)
                let points = [CGPoint(x: inside.minX, y: inside.minY), CGPoint(x: inside.maxX, y: inside.minY),
                              CGPoint(x: inside.minX, y: inside.maxY), CGPoint(x: inside.maxX, y: inside.maxY)]
                for (point, color) in zip(points, corners) { #expect(bitmap.at(point.x, point.y) == Self.pixel(color)) }
            }
        }
    }

    /// The badge's back has its front's colors seen in a mirror, so a back page that lies right behind its front is that front
    /// page seen in a mirror, whole.
    @Test func backPagesLieBehindTheirFronts() throws {
        for paper in [Self.portrait, Self.landscape] {
            for cell in [CGSize(width: 60, height: 40), CGSize(width: 40, height: 60), CGSize(width: 40, height: 30)] {
                for flip in SheetFlip.allCases {
                    let layout = layout(paper, cell: cell, start: 3, flip: flip, marks: true)
                    let design = SheetProbe.marked(stock: Self.square)
                    var options = RenderOptions.print
                    options.bleed = 2
                    let pages = layout.pages(count: 5, sides: [.front, .back])
                    #expect(pages.count == 4)
                    for sheet in [0, 2] {
                        // Three pixels a millimeter.
                        let front = try #require(SheetProbe.render(pages[sheet], layout, design: design, options: options, dpi: 76.2))
                        let back = try #require(SheetProbe.render(pages[sheet + 1], layout, design: design, options: options, dpi: 76.2))
                        // Portrait paper turned over its long edge, and landscape over its short one, swap left and right.
                        let isSideways = (flip == .longEdge) == (paper.height > paper.width)
                        var wrong = 0, inked = 0
                        for y in stride(from: 0, to: front.height, by: 4) {
                            for x in stride(from: 0, to: front.width, by: 4) {
                                let behind = isSideways ? back.pixel(back.width - 1 - x, y) : back.pixel(x, back.height - 1 - y)
                                let ahead = front.pixel(x, y)
                                if ahead != .white { inked += 1 }
                                // Edges fall between pixels, a little differently each way.
                                if !behind.isClose(to: ahead, tolerance: 8), !isEdge(front, x, y) { wrong += 1 }
                            }
                        }
                        #expect(wrong == 0 && inked > 1000, "\(paper) \(cell) \(flip) sheet \(sheet / 2)")
                    }
                }
            }
        }
    }

    /// Whether a pixel is beside one of another color.
    private func isEdge(_ bitmap: RenderProbe.Bitmap, _ x: Int, _ y: Int) -> Bool {
        let here = bitmap.pixel(x, y)
        return (-1...1).contains { dy in (-1...1).contains { dx in !bitmap.pixel(x + dx, y + dy).isClose(to: here, tolerance: 8) } }
    }

    @Test func shrunkCardsAreDrawnWhole() throws {
        let layout = layout(cell: CGSize(width: 30, height: 40))
        #expect(layout.scale == 2.0 / 3)
        let page = layout.pages(count: 1, sides: [.front])[0]
        let bitmap = try #require(SheetProbe.render(page, layout, design: SheetProbe.marked(stock: Self.square)))
        let frame = page.places[0].frame
        #expect(page.places[0].isTurned && abs(frame.width - 40 * 2 / 3) < 1e-9 && abs(frame.height - 40) < 1e-9)
        // The corner squares are two thirds of their 10 mm.
        #expect(bitmap.at(frame.maxX - 1, frame.minY + 1) == Self.pixel(SheetProbe.red))
        #expect(bitmap.at(frame.maxX - 6, frame.minY + 6) == Self.pixel(SheetProbe.red))
        #expect(bitmap.at(frame.maxX - 7.5, frame.minY + 7.5) == RenderPixel(204, 204, 204))
        #expect(bitmap.at(frame.minX + 1, frame.maxY - 1) == Self.pixel(SheetProbe.yellow))
    }

    @Test func aMissingBadgeLeavesItsPlaceEmpty() throws {
        let layout = layout(marks: true), page = layout.pages(count: 3, sides: [.front])[0]
        let design = SheetProbe.flooded(SheetProbe.cyan, stock: Self.square)
        var asked: [Int] = []
        let image = SheetProbe.paper(layout.template) {
            SheetRenderer.draw(page, layout: layout, assets: AssetStore(), in: $0) { badge in
                asked.append(badge)
                return badge == 1 ? nil : design
            }
        }
        let bitmap = try #require(image.flatMap { RenderProbe.Bitmap($0, dpi: SheetProbe.dpi) })
        #expect(asked == [0, 1, 2])
        let empty = page.places[1].frame
        #expect(everyPoint(bitmap, layout.template) { !empty.insetBy(dx: -2.9, dy: -2.9).contains($0) || $1 == .white })
        #expect(bitmap.at(page.places[0].frame.midX, page.places[0].frame.midY) == Self.pixel(SheetProbe.cyan))
        #expect(bitmap.at(page.places[2].frame.midX, page.places[2].frame.midY) == Self.pixel(SheetProbe.cyan))
    }

    // MARK: Barcodes

    /// Every bar and square is a whole number of the printer's dots, and the same number, on sheets that shrink the card, turn
    /// it, turn it over, and stretch the page to put a printer right, more one way than the other. The page goes to the printer
    /// in points, as a PDF, so the dots aren't there to be seen: they're 0.24 points.
    @Test(arguments: [CGSize(width: 85.6, height: 53.98), CGSize(width: 53.98, height: 85.6), CGSize(width: 70, height: 50)])
    func codesKeepToWholeDotsOnSheets(cell: CGSize) throws {
        // 1,250 dots each way, so page and dots end together.
        let side = 1250 * 25.4 / 300
        let template = SheetTemplate(id: "", name: "", paperWidth: side, paperHeight: side, columns: 1, rows: 1, cellWidth: cell.width, cellHeight: cell.height,
                                     left: 9.3, top: 11.7, pitchX: 100, pitchY: 100)
        let codes: [(kind: Symbology, value: String, frame: CGRect)] = [
            (.qr, "https://example.org/id/000123", CGRect(x: 30.1, y: 14.2, width: 23.4, height: 23.4)), (.code128, "AB-000123", CGRect(x: 20.3, y: 20.4, width: 43.3, height: 12)),
        ]
        var options = RenderOptions.print
        options.dotsPerInch = 300
        for (scaleX, scaleY) in [(1.0, 1.0), (1.002, 1.002), (1.004, 0.997), (0.996, 1.003)] {
            for code in codes {
                let symbol = try BarcodeEncoder.encode(code.value, as: code.kind)
                for quarters in 0...1 {
                    let card = BarcodeProbe.design(BarcodeContent(symbology: code.kind, value: code.value, showsText: false), code.frame, rotation: Double(quarters) * 90)
                    let design = BadgeDesign(stock: card.stock, front: card.front, back: card.front)
                    let layout = SheetLayout(template: template, cardSize: design.size,
                                             calibration: SheetCalibration(offsetX: 0.37, offsetY: -0.61, scaleX: scaleX, scaleY: scaleY, backOffsetX: 0.21))
                    for page in layout.pages(count: 1, sides: [.front, .back]) {
                        let pdf = SheetProbe.pdf(template, pages: 1) { _, context in
                            SheetRenderer.draw(page, layout: layout, assets: AssetStore(), in: context, options: options) { _ in design }
                        }
                        let image = try #require(SheetProbe.raster(pdf, pixels: 1250))
                        let turns = quarters + (page.places[0].isTurned ? 1 : 0) + (page.places[0].isUpsideDown ? 2 : 0)
                        let grays = try #require(BarcodeProbe.Grays(image, CGRect(x: 0, y: 0, width: 1250, height: 1250), quarters: turns))
                        try expectWholeDots(grays, symbol, "\(code.kind) \(cell) \(scaleX) × \(scaleY), \(page.side), \(quarters)")
                    }
                }
            }
        }
    }

    /// Checks a drawing holds nothing dark but a code, dot for dot what its modules say.
    private func expectWholeDots(_ grays: BarcodeProbe.Grays, _ symbol: BarcodeSymbol, _ comment: String) throws {
        // Page coordinates are written to a few places, which leaves a trace on a dot's edge.
        let gray = grays.rows.reduce(0) { $0 + $1.count { $0 > 6 && $0 < 249 } }
        #expect(gray == 0, "\(gray) gray dots: \(comment)")
        let dark = grays.rows.map { $0.map { $0 < 128 } }
        let top = try #require(dark.firstIndex { $0.contains(true) }), bottom = try #require(dark.lastIndex { $0.contains(true) })
        let left = dark.compactMap { $0.firstIndex(of: true) }.min() ?? 0, right = dark.compactMap { $0.lastIndex(of: true) }.max() ?? 0
        let perModule = (right - left + 1) / symbol.columns, perRow = (bottom - top + 1) / symbol.rows
        #expect(perModule >= 2 && perModule * symbol.columns == right - left + 1 && perRow * symbol.rows == bottom - top + 1, "\(comment)")
        #expect(symbol.rows == 1 || perRow == perModule, "\(comment)")
        guard perModule * symbol.columns == right - left + 1, perRow * symbol.rows == bottom - top + 1 else { return }
        for row in 0..<symbol.rows {
            let expected = (0..<symbol.columns).flatMap { repeatElement(symbol[$0, row], count: perModule) }
            #expect((0..<perRow).allSatisfy { Array(dark[top + row * perRow + $0][left...right]) == expected }, "\(comment): row \(row)")
        }
    }

    // MARK: Clipping and bleed

    @Test func nothingIsDrawnPastTheCard() throws {
        let color = Self.pixel(SheetProbe.cyan)
        for side in SideKind.allCases {
            let layout = layout(start: 1), page = layout.pages(count: 4, sides: [side])[0]
            let bitmap = try #require(SheetProbe.render(page, layout, design: SheetProbe.flooded(SheetProbe.cyan, stock: Self.square)))
            #expect(everyPoint(bitmap, layout.template) { point, pixel in
                let isOnCard = page.places.contains { $0.frame.insetBy(dx: 0.3, dy: 0.3).contains(point) }
                let isNearCard = page.places.contains { $0.frame.insetBy(dx: -0.3, dy: -0.3).contains(point) }
                return isOnCard ? pixel == color : isNearCard || pixel == .white
            })
        }
    }

    @Test func cornersAreRoundedAsTheDesignHasThem() throws {
        let stock = CardStock.custom(width: 60, height: 40, cornerRadius: 8)
        let page = layout().pages(count: 1, sides: [.front])[0], frame = page.places[0].frame
        let bitmap = try #require(SheetProbe.render(page, layout(), design: SheetProbe.flooded(SheetProbe.cyan, stock: stock)))
        // A quarter circle leaves (1 − 1/√2) of its radius, 2.34 mm each way, off a corner's diagonal.
        #expect(bitmap.at(frame.minX + 2, frame.minY + 2) == .white && bitmap.at(frame.maxX - 2, frame.maxY - 2) == .white)
        #expect(bitmap.at(frame.minX + 2.8, frame.minY + 2.8) == Self.pixel(SheetProbe.cyan))
        #expect(bitmap.at(frame.maxX - 2.8, frame.maxY - 2.8) == Self.pixel(SheetProbe.cyan))
    }

    /// How far a color runs out from each edge of a card's frame, in pixels' steps, looking along lines through its middle.
    private func reach(_ bitmap: RenderProbe.Bitmap, _ frame: CGRect, color: RenderPixel) -> SheetLayout.Edges {
        func run(_ point: (Double) -> CGPoint) -> Double {
            var out = 0.1
            while out < 30, case let at = point(out), bitmap.at(at.x, at.y).isClose(to: color, tolerance: 60) { out += 0.2 }
            return ((out - 0.1) * 5).rounded() / 5
        }
        return SheetLayout.Edges(left: run { CGPoint(x: frame.minX - $0, y: frame.midY) }, right: run { CGPoint(x: frame.maxX + $0, y: frame.midY) },
                                 top: run { CGPoint(x: frame.midX, y: frame.minY - $0) }, bottom: run { CGPoint(x: frame.midX, y: frame.maxY + $0) })
    }

    @Test func bleedStopsHalfwayToTheNextCard() throws {
        let color = Self.pixel(SheetProbe.cyan)
        /// The first place's bleed when only it is printed: its left and top have no neighbors (on the front).
        func bleed(gap: Double, asked: Double, marks: Bool = false, side: SideKind = .front) throws -> SheetLayout.Edges {
            let layout = layout(gap: gap, marks: marks), page = layout.pages(count: 1, sides: [side])[0]
            var options = RenderOptions.print
            options.bleed = asked
            let bitmap = try #require(SheetProbe.render(page, layout, design: SheetProbe.flooded(SheetProbe.cyan, stock: Self.square), options: options))
            return reach(bitmap, page.places[0].frame, color: color)
        }
        // Read to the nearest pixel, a fifth of a millimeter.
        func expect(_ bleed: SheetLayout.Edges, _ left: Double, _ right: Double, _ top: Double, _ bottom: Double, line: Int = #line) {
            let isClose = zip([bleed.left, bleed.right, bleed.top, bleed.bottom], [left, right, top, bottom]).allSatisfy { abs($0 - $1) < 0.21 }
            #expect(isClose, "line \(line): \(bleed)")
        }
        expect(try bleed(gap: 6, asked: 2), 2, 2, 2, 2)
        expect(try bleed(gap: 6, asked: 5), 5, 3, 5, 3)
        expect(try bleed(gap: 0, asked: 2), 2, 0, 2, 0)
        expect(try bleed(gap: 0, asked: 2, side: .back), 0, 2, 2, 0)
        for none in [0, .nan, -4] { expect(try bleed(gap: 6, asked: none), 0, 0, 0, 0) }
        // With crop marks, bleed between cards leaves the marks half the room.
        expect(try bleed(gap: 6, asked: 5, marks: true), 5, 1.5, 5, 1.5)
    }

    @Test func touchingCardsMeetWithoutMixing() throws {
        let layout = layout(gap: 0), page = layout.pages(count: 6, sides: [.front])[0]
        let red = SheetProbe.flooded(SheetProbe.red, stock: Self.square), blue = SheetProbe.flooded(SheetProbe.blue, stock: Self.square)
        var options = RenderOptions.print
        options.bleed = 3
        let image = SheetProbe.paper(layout.template) {
            SheetRenderer.draw(page, layout: layout, assets: AssetStore(), in: $0, options: options) { [0, 3, 4].contains($0) ? red : blue }
        }
        let bitmap = try #require(image.flatMap { RenderProbe.Bitmap($0, dpi: SheetProbe.dpi) })
        for place in page.places {
            let color = Self.pixel([0, 3, 4].contains(place.badge) ? SheetProbe.red : SheetProbe.blue), inside = place.frame.insetBy(dx: 0.3, dy: 0.3)
            for point in [CGPoint(x: inside.minX, y: inside.minY), CGPoint(x: inside.maxX, y: inside.minY), CGPoint(x: inside.midX, y: inside.maxY),
                          CGPoint(x: inside.minX, y: inside.maxY), CGPoint(x: inside.maxX, y: inside.midY)] {
                #expect(bitmap.at(point.x, point.y) == color)
            }
        }
    }

    // MARK: Crop marks

    @Test func cropMarksAreClearOfTheCardsAndTheirNeighbors() throws {
        let color = Self.pixel(SheetProbe.yellow), design = SheetProbe.flooded(SheetProbe.yellow, stock: Self.square)
        for (gap, bleed) in [(6.0, 0.0), (6, 3), (4, 1), (1, 1), (0, 2)] {
            for side in SideKind.allCases {
                for start in [0, 3] {
                    let layout = layout(gap: gap, start: start, marks: true), page = layout.pages(count: 2, sides: [side])[0]
                    var options = RenderOptions.print
                    options.bleed = bleed
                    let bitmap = try #require(SheetProbe.render(page, layout, design: design, options: options))
                    for cell in 0..<6 {
                        let inside = layout.onPage(layout.template.cellFrame(cell), side: side).insetBy(dx: 0.2, dy: 0.2)
                        let isUsed = page.places.contains { $0.cell == cell }
                        // A mark over a card, or on a place that's still to be used, would darken it just inside an edge.
                        let edges = [CGRect(x: inside.minX, y: inside.minY, width: inside.width, height: 1),
                                     CGRect(x: inside.minX, y: inside.maxY - 1, width: inside.width, height: 1),
                                     CGRect(x: inside.minX, y: inside.minY, width: 1, height: inside.height),
                                     CGRect(x: inside.maxX - 1, y: inside.minY, width: 1, height: inside.height)]
                        for edge in edges {
                            #expect(bitmap.darkPixels(in: edge, below: isUsed ? 165 : 250) == 0, "gap \(gap), bleed \(bleed), cell \(cell)")
                        }
                        for point in [CGPoint(x: inside.minX, y: inside.midY), CGPoint(x: inside.midX, y: inside.maxY), CGPoint(x: inside.midX, y: inside.midY)] {
                            #expect(bitmap.at(point.x, point.y) == (isUsed ? color : .white), "gap \(gap), bleed \(bleed), cell \(cell)")
                        }
                    }
                }
            }
        }
    }

    @Test func cropMarksRunAlongTheCardsEdges() throws {
        /// Whether there's a mark across a small box.
        func isMarked(_ bitmap: RenderProbe.Bitmap, _ x: Double, _ y: Double) -> Bool {
            bitmap.darkPixels(in: CGRect(x: x - 0.25, y: y - 0.25, width: 0.5, height: 0.5), below: 200) > 0
        }
        let design = SheetProbe.flooded(SheetProbe.yellow, stock: Self.square)
        let spaced = layout(marks: true), page = spaced.pages(count: 1, sides: [.front])[0], card = page.places[0].frame
        let bitmap = try #require(SheetProbe.render(page, spaced, design: design, dpi: 254))
        for y in [card.minY, card.maxY] {
            #expect(isMarked(bitmap, card.minX - 1, y) && isMarked(bitmap, card.minX - 5, y))
            #expect(!isMarked(bitmap, card.minX - 6, y))
            // Halfway to the next place, 6 mm away, and no farther.
            #expect(isMarked(bitmap, card.maxX + 1, y) && isMarked(bitmap, card.maxX + 2.7, y))
            #expect(!isMarked(bitmap, card.maxX + 3.5, y))
        }
        for x in [card.minX, card.maxX] {
            #expect(isMarked(bitmap, x, card.minY - 1) && isMarked(bitmap, x, card.minY - 5))
            #expect(isMarked(bitmap, x, card.maxY + 1) && !isMarked(bitmap, x, card.maxY + 3.5))
        }
        // None unless they're asked for.
        let plain = try #require(SheetProbe.render(page, layout(), design: design, dpi: 254))
        #expect(!isMarked(plain, card.minX - 1, card.minY) && !isMarked(plain, card.maxX, card.minY - 1))

        // Cards that touch are cut along the marks at the ends of their rows and columns.
        let touching = layout(gap: 0, marks: true), full = touching.pages(count: 6, sides: [.front])[0]
        let sheet = try #require(SheetProbe.render(full, touching, design: design, dpi: 254))
        let box = touching.template.cellsFrame
        for y in [11.0, 51, 91, 131] { #expect(isMarked(sheet, box.minX - 2, y) && isMarked(sheet, box.maxX + 2, y)) }
        for x in [7.0, 67, 127] { #expect(isMarked(sheet, x, box.minY - 2) && isMarked(sheet, x, box.maxY + 2)) }
    }

    // MARK: Calibration

    /// The box around the badges on a page, in millimeters. They're solid, so every tenth row and column will do.
    private func inkBox(_ bitmap: RenderProbe.Bitmap) -> CGRect {
        var minX = bitmap.width, minY = bitmap.height, maxX = 0, maxY = 0
        for y in stride(from: 0, to: bitmap.height, by: 10) {
            for x in 0..<bitmap.width where bitmap.pixel(x, y).red < 128 { (minX, maxX) = (min(minX, x), max(maxX, x + 1)) }
        }
        for x in stride(from: 0, to: bitmap.width, by: 10) {
            for y in 0..<bitmap.height where bitmap.pixel(x, y).red < 128 { (minY, maxY) = (min(minY, y), max(maxY, y + 1)) }
        }
        let millimeters = Units.millimetersPerInch / bitmap.dpi
        return CGRect(x: Double(minX) * millimeters, y: Double(minY) * millimeters, width: Double(maxX - minX) * millimeters,
                      height: Double(maxY - minY) * millimeters)
    }

    @Test func calibrationMovesBadgesTheRightWay() throws {
        let design = SheetProbe.flooded(SheetProbe.cyan, stock: Self.square)
        func box(_ calibration: SheetCalibration, _ side: SideKind) throws -> CGRect {
            let layout = layout(calibration: calibration)
            return inkBox(try #require(SheetProbe.render(layout.pages(count: 6, sides: [side])[0], layout, design: design)))
        }
        func isClose(_ box: CGRect, _ x: Double, _ y: Double, _ maxX: Double, _ maxY: Double) -> Bool {
            [box.minX - x, box.minY - y, box.maxX - maxX, box.maxY - maxY].allSatisfy { abs($0) <= 0.11 }
        }
        // The places' box is 7…133 across and 11…143 down; the back's is that from the right of 215.9.
        #expect(isClose(try box(.none, .front), 7, 11, 133, 143))
        #expect(isClose(try box(.none, .back), 82.9, 11, 208.9, 143))
        let moved = SheetCalibration(offsetX: 2, offsetY: -3, backOffsetX: 1, backOffsetY: 4)
        #expect(isClose(try box(moved, .front), 9, 8, 135, 140))
        #expect(isClose(try box(moved, .back), 85.9, 12, 211.9, 144))
        #expect(isClose(try box(SheetCalibration(scaleX: 1.02, scaleY: 0.98), .front), 7.14, 10.78, 135.66, 140.14))
    }

    @Test func theTestPageHasItsRulersOnTheBadgesEdges() throws {
        for paper in [CGSize(width: 100, height: 120), CGSize(width: 120, height: 100)] {
            for side in SideKind.allCases {
                let card = CGSize(width: 36, height: 36)
                let layout = SheetLayout(template: SheetProbe.lopsided(paper: paper, columns: 2, rows: 2, cell: card), cardSize: card), box = layout.onPage(layout.template.cellsFrame, side: side)
                let image = SheetProbe.paper(layout.template, dpi: 508) { SheetRenderer.drawCalibrationPage(layout, side: side, in: $0) }
                let bitmap = try #require(image.flatMap { RenderProbe.Bitmap($0, dpi: 508) })
                /// Whether there's a tick (darker than the gray outlines) at a point.
                func isTicked(_ x: Double, _ y: Double) -> Bool {
                    bitmap.darkPixels(in: CGRect(x: x - 0.1, y: y - 0.1, width: 0.2, height: 0.2), below: 110) > 0
                }
                // Rulers start 8 mm along each edge; the half millimeters' ticks are 1.5 mm long, whole ones 2.5 and 0's 4.
                for half in -8...8 {
                    let along = Double(half) / 2, isWhole = half.isMultiple(of: 2)
                    #expect(isTicked(box.minX + along, box.minY + 9) && isTicked(box.maxX + along, box.maxY - 9))
                    #expect(isTicked(box.minX + 9, box.minY + along) && isTicked(box.maxX - 9, box.maxY + along))
                    #expect(isTicked(box.minX + along, box.minY + 10.2) == isWhole && isTicked(box.maxX - 10.2, box.maxY + along) == isWhole)
                    #expect(!isTicked(box.minX + along + 0.25, box.minY + 9))
                    #expect(isTicked(box.minX + along, box.minY + 11.5) == (half == 0))
                }
                #expect(!isTicked(box.minX - 4.5, box.minY + 9) && !isTicked(box.minX + 4.5, box.minY + 9))
                // Places are outlined.
                for cell in 0..<4 {
                    let place = layout.onPage(layout.template.cellFrame(cell), side: side)
                    #expect(bitmap.darkPixels(in: CGRect(x: place.midX, y: place.minY - 0.2, width: 5, height: 0.4), below: 220) > 0)
                    #expect(bitmap.darkPixels(in: CGRect(x: place.maxX - 0.2, y: place.midY, width: 0.4, height: 5), below: 220) > 0)
                }
            }
        }
    }

    @Test func theTestPageIsSpareWithInk() throws {
        let template = SheetTemplate.standard[0]
        let layout = SheetLayout(template: template, cardSize: CGSize(width: 101.6, height: 76.2))
        let image = SheetProbe.paper(template, dpi: 100) { SheetRenderer.drawCalibrationPage(layout, side: .front, in: $0) }
        let bitmap = try #require(image.flatMap { RenderProbe.Bitmap($0, dpi: 100) })
        let dark = bitmap.darkPixels(in: CGRect(origin: .zero, size: template.paperSize))
        #expect(dark > 0 && Double(dark) < Double(bitmap.width * bitmap.height) * 0.005)
    }

    @Test func theTestPageSaysItsSideAndShowsWhatIsLeftToCorrect() {
        let template = SheetTemplate.standard[0]
        func image(_ side: SideKind, _ calibration: SheetCalibration = .none) -> CGImage? {
            let layout = SheetLayout(template: template, cardSize: CGSize(width: 101.6, height: 76.2), calibration: calibration)
            return SheetProbe.paper(template) { SheetRenderer.drawCalibrationPage(layout, side: side, in: $0) }
        }
        func pixels(_ image: CGImage?) -> Data? { image?.dataProvider?.data as Data? }
        #expect(pixels(image(.front)) != nil && pixels(image(.front)) == pixels(image(.front)))
        #expect(pixels(image(.front)) != pixels(image(.back)))
        #expect(pixels(image(.front)) != pixels(image(.front, SheetCalibration(offsetX: 1))))
        #expect(pixels(image(.front)) == pixels(image(.front, SheetCalibration(backOffsetX: 1))))
        #expect(pixels(image(.back)) != pixels(image(.back, SheetCalibration(backOffsetX: 1))))
    }

    // MARK: PDFs

    @Test func pdfPagesKeepVectors() throws {
        var design = SheetProbe.marked(stock: Self.square)
        design.front.layers.append(Layer(name: "Name", content: .text(TextContent(string: "Ana Silva")), placement: Placement(x: 10, y: 15, width: 40, height: 10)))
        for cell in [CGSize(width: 60, height: 40), CGSize(width: 40, height: 60), CGSize(width: 40, height: 30)] {
            let layout = layout(cell: cell, marks: true), pages = layout.pages(count: 8, sides: [.front, .back])
            var options = RenderOptions.print
            options.bleed = 1
            let data = SheetProbe.pdf(layout.template, pages: pages.count) { index, context in
                SheetRenderer.draw(pages[index], layout: layout, assets: AssetStore(), in: context, options: options) { _ in design }
            }
            let text = String(decoding: data, as: UTF8.self)
            #expect(text.contains("/Font") && !text.contains("/Subtype /Image"))
            #expect(CGPDFDocument(CGDataProvider(data: data as CFData)!)?.numberOfPages == 4)
        }
        let layout = layout()
        let test = SheetProbe.pdf(layout.template, pages: 2) { SheetRenderer.drawCalibrationPage(layout, side: $0 == 0 ? .front : .back, in: $1) }
        let text = String(decoding: test, as: UTF8.self)
        #expect(text.contains("/Font") && !text.contains("/Subtype /Image"))
    }

    // MARK: Bad numbers

    @Test func badNumbersDrawNothingAndDoNotTrap() throws {
        let good = layout(marks: true), design = SheetProbe.flooded(SheetProbe.cyan, stock: Self.square)
        var options = RenderOptions.print
        options.bleed = .infinity
        options.dotsPerInch = .nan
        for bad in SheetTemplateTests.badNumbers {
            let frames = [CGRect(x: bad, y: 0, width: 60, height: 40), CGRect(x: 0, y: 0, width: bad, height: 40)]
            let page = SheetLayout.Page(side: .back, places: frames.enumerated().map { .init(badge: $0, cell: -7 + $0 * 100, frame: $1, isTurned: true) })
            var layouts = [good, good, good]
            layouts[1].template.columns = 0
            layouts[1].template.pitchX = bad
            layouts[2].calibration = SheetCalibration(offsetX: bad, scaleX: bad, backOffsetY: bad)
            for layout in layouts {
                var size = SheetProbe.lopsided(paper: Self.portrait, columns: 1, rows: 1, cell: CGSize(width: 1, height: 1))
                size.paperWidth = 50
                size.paperHeight = 50
                #expect(SheetProbe.paper(size, dpi: 50) { context in
                    SheetRenderer.draw(page, layout: layout, assets: AssetStore(), in: context, options: options) { _ in design }
                    SheetRenderer.drawCalibrationPage(layout, side: .back, in: context)
                } != nil)
            }
        }
        // A template with no places has no test page.
        var empty = good
        empty.template.rows = 0
        let image = SheetProbe.paper(good.template) { SheetRenderer.drawCalibrationPage(empty, side: .front, in: $0) }
        let bitmap = try #require(image.flatMap { RenderProbe.Bitmap($0, dpi: SheetProbe.dpi) })
        #expect(everyPoint(bitmap, good.template) { $1 == .white })
    }

    @Test func tinyPlacesStillGetATestPage() {
        for size in [1.0, 5, 12, 25] {
            let template = SheetProbe.lopsided(paper: Self.portrait, columns: 3, rows: 3, cell: CGSize(width: size, height: size), gap: 0)
            let layout = SheetLayout(template: template, cardSize: CGSize(width: size, height: size))
            #expect(SheetProbe.paper(template) { SheetRenderer.drawCalibrationPage(layout, side: .front, in: $0) } != nil)
        }
    }
}
