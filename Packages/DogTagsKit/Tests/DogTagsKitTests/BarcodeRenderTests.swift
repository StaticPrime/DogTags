import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct BarcodeRenderTests {
    private static let samples: [(Symbology, String)] = [
        (.qr, "https://example.org/id/000123"), (.dataMatrix, "AB-000123"), (.aztec, "AB-000123"), (.pdf417, "Ana Silva 000123"),
        (.code128, "AB-000123"), (.code39, "000123"), (.code93, "000123"), (.codabar, "123456"), (.interleaved2of5, "123456"),
        (.ean13, "4006381333931"), (.ean8, "96385074"), (.upcA, "036000291452"), (.upcE, "01234565"),
    ]

    private func bitmap(_ barcode: BarcodeContent, _ frame: CGRect, rotation: Double = 0, dpi: Double = 300,
                        options: RenderOptions = .print, background: Fill = .solid(.white)) throws -> RenderProbe.Bitmap {
        var design = BarcodeProbe.design(barcode, frame, rotation: rotation)
        design.front.background = background
        return try #require(RenderProbe.render(design, dpi: dpi, options: options))
    }

    // MARK: Whole dots

    /// Every module of every kind is the same whole number of the printer's dots, wherever the layer is and however it's sized,
    /// and nothing is gray.
    @Test(arguments: [300.0, 600], [0, 1, 2, 3]) func modulesAreWholeDots(dpi: Double, quarters: Int) throws {
        for (index, sample) in Self.samples.enumerated() {
            let symbol = try BarcodeEncoder.encode(sample.1, as: sample.0)
            for step in 0..<2 {
                let shift = Double(index) * 0.137 + Double(step) * 0.291
                let frame = symbol.rows == 1 ? CGRect(x: 12 + shift, y: 21 + shift / 2, width: 43.21 + shift, height: 11.3 + shift)
                    : CGRect(x: 25 + shift, y: 12 + shift, width: 27.7 + shift, height: 23.1 + shift)
                try checkDots(BarcodeContent(symbology: sample.0, value: sample.1, showsText: false), symbol: symbol, frame: frame, quarters: quarters,
                              dpi: dpi, comment: "\(sample.0), \(step)")
            }
        }
    }

    /// Finds a code in the card it's drawn on and compares it with its modules, dot for dot.
    private func checkDots(_ barcode: BarcodeContent, symbol: BarcodeSymbol, frame: CGRect, quarters: Int = 0, dpi: Double, bleed: Double = 0,
                           comment: String) throws {
        var options = RenderOptions.print
        options.bleed = bleed
        let placement = Placement(frame: frame, rotation: Double(quarters) * 90)
        let image = try #require(BarcodeProbe.image(BarcodeProbe.design(barcode, frame, rotation: placement.rotation), dpi: dpi, options: options))
        let scale = dpi / Units.millimetersPerInch, box = placement.boundingBox.offsetBy(dx: bleed, dy: bleed)
        let area = CGRect(x: box.minX * scale, y: box.minY * scale, width: box.width * scale, height: box.height * scale).integral
        let grays = try #require(BarcodeProbe.Grays(image, area, quarters: quarters))
        // The background's own edge, white on white, can round to a hair under it.
        #expect(grays.rows.allSatisfy { $0.allSatisfy { $0 == 0 || $0 >= 254 } }, "gray in \(comment)")
        let dark = grays.rows.map { $0.map { $0 == 0 } }
        let top = try #require(dark.firstIndex { $0.contains(true) }, "\(comment)")
        let bottom = try #require(dark.lastIndex { $0.contains(true) })
        let left = dark.compactMap { $0.firstIndex(of: true) }.min() ?? 0, right = dark.compactMap { $0.lastIndex(of: true) }.max() ?? 0
        let across = right - left + 1, down = bottom - top + 1
        #expect(across.isMultiple(of: symbol.columns), "\(comment): \(across) dots for \(symbol.columns) columns")
        let perModule = max(across / symbol.columns, 1), perRow = symbol.rows == 1 ? down : perModule * Int(symbol.moduleHeight)
        // As many dots as fit in the frame.
        let zone = symbol.quietZone, units = Double(symbol.rows) * symbol.moduleHeight + Double(zone.top + zone.bottom)
        let wide = frame.width * scale / Double(symbol.columns + zone.left + zone.right)
        let most = symbol.rows == 1 ? wide : min(wide, frame.height * scale / units)
        #expect(Double(perModule) <= most + 0.01 && Double(perModule) > most * 0.99 - 1, "\(comment): \(perModule) of \(most)")
        #expect(down == perRow * symbol.rows, "\(comment)")
        guard down == perRow * symbol.rows else { return }
        for row in 0..<symbol.rows {
            let expected = (0..<symbol.columns).flatMap { repeatElement(symbol[$0, row], count: perModule) }
            let isRight = (row * perRow..<(row + 1) * perRow).allSatisfy { Array(dark[top + $0][left..<left + across]) == expected }
            #expect(isRight, "\(comment): row \(row)")
        }
    }

    @Test func modulesAreAsManyDotsAsFit() throws {
        // 40 mm at 300 dpi is 472.4 dots. "000123" in Code 128 is 68 modules and 20 of quiet zone: five dots each.
        let barcode = BarcodeContent(symbology: .code128, value: "000123", showsText: false)
        let picture = try bitmap(barcode, CGRect(x: 20, y: 20, width: 40, height: 10))
        let row = (0..<picture.width).map { picture.pixel($0, picture.height * 25 / 54) }
        let runs = try #require(BarcodeProbe.runs(row.map { $0.red >= 254 ? .white : $0 }))
        #expect(runs.lengths == BarcodeProbe.widths(try BarcodeEncoder.encode("000123", as: .code128)).map { $0 * 5 })
        // What's left over is shared between the sides.
        let left = Double(runs.start) - 20 * 300 / 25.4, right = 60 * 300 / 25.4 - Double(runs.start + runs.lengths.reduce(0, +))
        #expect(abs(left - right) <= 2)
        #expect(left >= 50 && right >= 50)
    }

    @Test func aCodeKeepsToWholeDotsInALayerThatsFadedOrBlended() throws {
        var design = BarcodeProbe.design(BarcodeContent(symbology: .code128, value: "000123", showsText: false),
                                         CGRect(x: 20.3, y: 20.4, width: 40, height: 10))
        design.front.layers[0].opacity = 0.5
        design.front.layers[0].blendMode = .multiply
        let picture = try #require(RenderProbe.render(design, dpi: 300))
        let row = (0..<picture.width).map { picture.pixel($0, picture.height * 25 / 54) }
        #expect(Set(row.map(\.red)).count == 2)
        let bars = try #require(BarcodeProbe.runs(row.map { $0.red < 200 ? .black : .white }))
        #expect(bars.lengths == BarcodeProbe.widths(try BarcodeEncoder.encode("000123", as: .code128)).map { $0 * 5 })
    }

    @Test func bleedKeepsWholeDots() throws {
        let symbol = try BarcodeEncoder.encode("AB-000123", as: .dataMatrix)
        try checkDots(BarcodeContent(symbology: .dataMatrix, value: "AB-000123"), symbol: symbol, frame: CGRect(x: 20.1, y: 13.3, width: 14, height: 14),
                      dpi: 300, bleed: 1.7, comment: "bleed")
    }

    @Test func dotsOnAPageAreCountedFromItsCorner() throws {
        // A page in points on its way to a 300 dpi printer: a dot is 0.24 points.
        let scale = Units.pointsPerMillimeter
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: 100, ty: 400)
        let dots = try #require(RenderDots(perMillimeter: 300 / 25.4, transform: transform, size: CGSize(width: 40, height: 10)))
        #expect(abs(dots.width - 25.4 / 300) < 1e-9 && abs(dots.height - 25.4 / 300) < 1e-9)
        let symbol = try BarcodeEncoder.encode("000123", as: .code128)
        let layout = RenderBarcodeLayout(symbol, size: CGSize(width: 40, height: 10), showsText: false, includesQuietZone: true,
                                         captionWidths: [], dots: dots)
        for column in 0...symbol.columns {
            let onPage = CGPoint(x: layout.x(column), y: layout.top).applying(transform)
            #expect(abs(onPage.x / 0.24 - (onPage.x / 0.24).rounded()) < 1e-6 && abs(onPage.y / 0.24 - (onPage.y / 0.24).rounded()) < 1e-6)
        }
        #expect(abs(layout.moduleWidth - 5 * 25.4 / 300) < 1e-9)
    }

    @Test func aTurnedCodeKeepsItsWholeDotWidth() throws {
        let dots = try #require(RenderDots(perMillimeter: 300 / 25.4, transform: CGAffineTransform(rotationAngle: 0.3), size: CGSize(width: 40, height: 10)))
        #expect(!dots.isAligned)
        let layout = RenderBarcodeLayout(try BarcodeEncoder.encode("000123", as: .code128), size: CGSize(width: 40, height: 10), showsText: false,
                                         includesQuietZone: true, captionWidths: [], dots: dots)
        #expect(abs(layout.moduleWidth - 5 * 25.4 / 300) < 1e-9)
        #expect(!layout.isOnDots)
    }

    // MARK: Without dots

    @Test func barsStretchAcrossTheFrameAndSquaresStayInTheMiddle() throws {
        let size = CGSize(width: 40, height: 12)
        for (kind, value) in Self.samples {
            let symbol = try BarcodeEncoder.encode(value, as: kind)
            let layout = RenderBarcodeLayout(symbol, size: size, showsText: false, includesQuietZone: true, captionWidths: [], dots: nil)
            let zone = symbol.quietZone, unit = layout.moduleWidth
            let left = layout.x(-zone.left), right = layout.x(symbol.columns + zone.right)
            #expect(abs(left + right - 40) < 1e-9, "\(kind)")
            if kind.isTwoDimensional {
                #expect(abs(layout.rowHeight - unit * symbol.moduleHeight) < 1e-9)
                #expect(abs(layout.top - Double(zone.top) * unit + layout.bottom + Double(zone.bottom) * unit - 12) < 1e-9)
                #expect(left >= -1e-9 && layout.top >= -1e-9)
            } else {
                #expect(abs(left) < 1e-9 && layout.top == 0 && layout.bottom == 12)
            }
        }
    }

    @Test func leavingOutTheQuietZoneMakesTheCodeLarger() throws {
        let size = CGSize(width: 20, height: 20)
        let symbol = try BarcodeEncoder.encode("000123", as: .qr)
        let without = RenderBarcodeLayout(symbol, size: size, showsText: false, includesQuietZone: false, captionWidths: [], dots: nil)
        #expect(abs(without.moduleWidth - 20.0 / 21) < 1e-9 && abs(without.left) < 1e-9 && abs(without.top) < 1e-9)
        // EAN-13's first digit still needs its place, when it's written.
        let retail = try BarcodeEncoder.encode("4006381333931", as: .ean13)
        let digits = RenderBarcodeLayout(retail, size: size, showsText: true, includesQuietZone: false, captionWidths: [0.56, 3.3, 3.3], dots: nil)
        #expect(digits.x(retail.text[0].columns.lowerBound) >= -1e-9 && abs(digits.x(95) - 20) < 1e-9)
    }

    /// At a thumbnail's size a module is less than a dot, and is drawn as gray as it covers.
    @Test func thumbnailsAreDrawnUnsnapped() throws {
        let design = BarcodeProbe.design(BarcodeContent(symbology: .code128, value: "AB-000123", showsText: false), CGRect(x: 2, y: 10, width: 80, height: 30))
        let image = try #require(CardRenderer.thumbnail(of: .front, in: design, assets: AssetStore(), maxPixelSize: 96))
        let picture = try #require(RenderProbe.Bitmap(image, dpi: 96 / (85.6 / 25.4)))
        let row = (4..<90).map { picture.pixel($0, 25).red }
        #expect(row.contains { $0 > 40 && $0 < 215 })
        #expect(row.contains { $0 < 200 })
    }

    @Test(arguments: [97.0, 144, 173.3, 211]) func modulesThatTouchLeaveNoLinesBetweenThem(dpi: Double) throws {
        // Drawn on no particular grid, a solid block still has to be solid: the finder squares of a QR code, 3 × 3 modules.
        var options = RenderOptions.print
        options.dotsPerInch = 1
        let frame = CGRect(x: 20.37, y: 10.71, width: 31.3, height: 31.3)
        let picture = try bitmap(BarcodeContent(symbology: .qr, value: "000123", includesQuietZone: false), frame, dpi: dpi, options: options)
        let unit = 31.3 / 21, scale = dpi / 25.4
        for (column, row) in [(2, 2), (16, 2), (2, 16)] {
            let left = Int(((frame.minX + Double(column) * unit) * scale).rounded(.up)) + 1
            let right = Int(((frame.minX + Double(column + 3) * unit) * scale).rounded(.down)) - 1
            let top = Int(((frame.minY + Double(row) * unit) * scale).rounded(.up)) + 1
            let bottom = Int(((frame.minY + Double(row + 3) * unit) * scale).rounded(.down)) - 1
            for y in top..<bottom {
                for x in left..<right { #expect(picture.pixel(x, y) == .black) }
            }
        }
    }

    // MARK: Colors and text

    @Test func theBackgroundFillsTheFrameAndNoneLetsTheCardThrough() throws {
        let frame = CGRect(x: 10, y: 10, width: 40, height: 20), card = RGBAColor(red: 0, green: 0, blue: 1)
        let filled = try bitmap(BarcodeContent(symbology: .qr, value: "000123", background: RGBAColor(red: 1, green: 1, blue: 0)), frame, background: .solid(card))
        #expect(filled.at(11, 11) == RenderPixel(255, 255, 0) && filled.at(9, 9) == RenderPixel(0, 0, 255))
        let clear = try bitmap(BarcodeContent(symbology: .qr, value: "000123", color: .black, background: nil), frame, background: .solid(card))
        #expect(clear.at(11, 11) == RenderPixel(0, 0, 255))
        #expect(clear.darkPixels(in: frame, below: 10) > 1000)
    }

    @Test func textIsWrittenUnderTheBarsWhenItsWanted() throws {
        let frame = CGRect(x: 20, y: 10, width: 40, height: 14)
        for (kind, value) in Self.samples where kind.canShowText {
            let with = try bitmap(BarcodeContent(symbology: kind, value: value), frame)
            let without = try bitmap(BarcodeContent(symbology: kind, value: value, showsText: false), frame)
            // The strip along the bottom: all bars without text; with it, digits, and guard bars.
            let strip = CGRect(x: 21, y: 21.6, width: 38, height: 2)
            #expect(with.darkPixels(in: strip) > 100, "\(kind)")
            #expect(Double(with.darkPixels(in: strip)) < Double(without.darkPixels(in: strip)) * 0.8, "\(kind)")
        }
        // Square codes write none.
        let qr = BarcodeContent(symbology: .qr, value: "000123"), plain = BarcodeContent(symbology: .qr, value: "000123", showsText: false)
        #expect(CardRenderer.pngData(of: .front, in: BarcodeProbe.design(qr, frame), assets: AssetStore(), dpi: 300)
            == CardRenderer.pngData(of: .front, in: BarcodeProbe.design(plain, frame), assets: AssetStore(), dpi: 300))
    }

    @Test func textStaysInTheFrameAndGuardBarsReachIntoIt() throws {
        for (kind, value) in Self.samples where kind.canShowText {
            let code = try RenderBarcodeCache.shared.code(value, symbology: kind, correction: .medium).get()
            for size in [CGSize(width: 40, height: 14), CGSize(width: 80, height: 6), CGSize(width: 12, height: 40), CGSize(width: 25, height: 9)] {
                let layout = RenderBarcodeLayout(code.symbol, size: size, showsText: true, includesQuietZone: true,
                                                 captionWidths: code.captionWidths, dots: nil)
                #expect(layout.fontSize > 0 && layout.baseline < size.height && layout.bottom < layout.baseline, "\(kind) \(size)")
                #expect(layout.bottom >= size.height * 0.5 && layout.tallBottom >= layout.bottom && layout.tallBottom < size.height, "\(kind) \(size)")
                for (run, width) in zip(code.symbol.text, code.captionWidths) {
                    #expect(width * layout.fontSize <= Double(run.columns.count) * layout.moduleWidth, "\(kind) \(size)")
                }
            }
        }
    }

    // MARK: Problems and fields

    @Test func aValueThatCantBeEncodedIsMarkedOnScreenAndLeftOutInPrint() throws {
        let frame = CGRect(x: 10, y: 10, width: 50, height: 20)
        let barcode = BarcodeContent(symbology: .ean13, value: "12A")
        let screen = try bitmap(barcode, frame, options: .screen)
        #expect(screen.at(11.2, 20) != .white)
        // The reason is written in it.
        #expect(screen.darkPixels(in: frame.insetBy(dx: 3, dy: 3), below: 140) > 100)
        let print = try bitmap(barcode, frame)
        #expect(print.darkPixels(in: frame, below: 254) == 0)
        // Too small for the reason, it's only the box.
        let small = try bitmap(barcode, CGRect(x: 10, y: 10, width: 6, height: 4), options: .screen)
        #expect(small.at(13, 12) != .white)
        #expect(small.darkPixels(in: CGRect(x: 11, y: 11, width: 4, height: 2), below: 140) == 0)
    }

    @Test func aFieldsNameShowsASampleOnScreen() throws {
        let frame = CGRect(x: 10, y: 10, width: 40, height: 16)
        func png(_ value: String, _ kind: Symbology, _ options: RenderOptions) -> Data? {
            var design = BarcodeProbe.design(BarcodeContent(symbology: kind, value: value), frame)
            design.data.fields = [DataField(name: "ID"), DataField(name: "ID Number")]
            return CardRenderer.pngData(of: .front, in: design, assets: AssetStore(), dpi: 150, options: options)
        }
        for kind in Symbology.allCases {
            #expect(png("{ID}", kind, .screen) == png(BarcodeEncoder.sample(for: kind), kind, .screen), "\(kind)")
        }
        #expect(png("https://example.org/{ID Number|0000}", .qr, .screen) == png("000123", .qr, .screen))
        // In print the value is drawn as it's given.
        #expect(png("{ID}", .qr, .print) != png("000123", .qr, .print))
    }

    /// Text in braces that names no field prints as it was typed, so with the badge's fields known, that's what's shown.
    @Test func onlyTokensOfTheBadgesFieldsShowASample() throws {
        let fields = FieldIndex([DataField(name: "ID Number")])
        func picture(_ value: String, _ kind: Symbology, showsProblems: Bool = true) throws -> Data? {
            let context = try #require(CGContext(data: nil, width: 300, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                                 bitmapInfo: CardRenderer.bitmapInfo))
            RenderBarcodes.draw(BarcodeContent(symbology: kind, value: value), size: CGSize(width: 300, height: 300), dotsPerMillimeter: nil,
                                showsProblems: showsProblems, fields: fields, in: context)
            return context.makeImage()?.dataProvider?.data as Data?
        }
        for kind in Symbology.allCases {
            #expect(try picture("{id number}", kind) == picture(BarcodeEncoder.sample(for: kind), kind), "\(kind)")
        }
        for value in [#"{"id":1}"#, "{ID Numbr}", "{Name} 000123"] {
            #expect(try picture(value, .qr) == picture(value, .qr, showsProblems: false), "\(value)")
            #expect(try picture(value, .qr) != picture("000123", .qr), "\(value)")
        }
        // One that can't be made is marked: nothing would print.
        #expect(try picture("{ID Numbr}", .ean13) != picture(BarcodeEncoder.sample(for: .ean13), .ean13))
    }

    // MARK: Cache

    @Test func codesAreKeptButNotForever() throws {
        let cache = RenderBarcodeCache()
        let first = try cache.code("000123", symbology: .code128, correction: .medium).get()
        #expect(try cache.code("000123", symbology: .code128, correction: .medium).get() === first)
        // How much damage it can stand is nothing to a kind that has no say in it.
        #expect(try cache.code("000123", symbology: .code128, correction: .high).get() === first)
        #expect(try cache.code("000123", symbology: .code39, correction: .medium).get() !== first)
        for number in 0..<1000 { _ = cache.code("\(number)", symbology: .code39, correction: .medium) }
        #expect(cache.count <= cache.limit)
        // Two ways to write é look alike and are equal as strings, but they aren't the same data.
        let one = try cache.code("\u{E9}", symbology: .dataMatrix, correction: .medium).get()
        let two = try cache.code("e\u{301}", symbology: .dataMatrix, correction: .medium).get()
        #expect(one.symbol != two.symbol)
    }

    @Test func manyThreadsDrawAtOnce() async {
        let design = RenderProbe.design(Self.samples.enumerated().map { index, sample in
            Layer(name: "", content: .barcode(BarcodeContent(symbology: sample.0, value: sample.1)),
                  placement: Placement(x: Double(index % 4) * 21, y: Double(index / 4) * 13, width: 20, height: 12))
        })
        let expected = CardRenderer.pngData(of: .front, in: design, assets: AssetStore(), dpi: 200)
        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<24 {
                group.addTask { CardRenderer.pngData(of: .front, in: design, assets: AssetStore(), dpi: 200) == expected }
            }
            for await same in group { #expect(same) }
        }
    }

    @Test func pdfsKeepCodesAsShapes() throws {
        let design = BarcodeProbe.design(BarcodeContent(symbology: .qr, value: "000123"), CGRect(x: 10, y: 10, width: 20, height: 20))
        let data = CardRenderer.pdfData(of: [.front], in: design, assets: AssetStore())
        #expect(!String(decoding: data, as: UTF8.self).contains("/Subtype /Image"))
        #expect(CGPDFDocument(try #require(CGDataProvider(data: data as CFData)))?.numberOfPages == 1)
    }
}
