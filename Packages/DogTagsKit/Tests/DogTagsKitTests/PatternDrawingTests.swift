import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// How patterns look: on a screen, in a picture or a PDF, and as one shade of ink.
@Suite struct PatternDrawingTests {
    private typealias P = PatternProbe
    private let red = RGBAColor(red: 0.9, green: 0, blue: 0), blue = RGBAColor(red: 0, green: 0, blue: 0.9)
    private static let fade = Fill.linearGradient(Gradient(from: .black, to: .white, angle: 0))

    /// The front as a window shows it, so many pixels to a millimeter.
    private func screen(_ layers: [Layer], scale: Double, light: RenderLight = .room) throws -> RenderProbe.Bitmap {
        let context = try context(width: Int(P.card.width * scale), height: Int(P.card.height * scale), scale: scale)
        var options = RenderOptions.screen
        options.light = light
        CardRenderer.draw(.front, of: RenderProbe.design(layers), assets: AssetStore(), in: context, options: options)
        return try #require(context.makeImage().flatMap { RenderProbe.Bitmap($0, dpi: scale * Units.millimetersPerInch) })
    }

    private func context(width: Int, height: Int, scale: Double) throws -> CGContext {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        return context
    }

    /// How dark part of the card is on the whole, from 0 to 1.
    private func darkness(_ bitmap: RenderProbe.Bitmap, in rect: CGRect) -> Double {
        let scale = bitmap.dpi / Units.millimetersPerInch
        var sum = 0, count = 0
        for y in Int((rect.minY * scale).rounded())..<Int((rect.maxY * scale).rounded()) {
            for x in Int((rect.minX * scale).rounded())..<Int((rect.maxX * scale).rounded()) {
                let pixel = bitmap.pixel(x, y)
                sum += (255 - pixel.green) * pixel.alpha / 255
                count += 1
            }
        }
        return Double(sum) / Double(max(count, 1)) / 255
    }

    // MARK: On a screen

    /// Zoomed out, a line thinner than a pixel is a pale one a pixel wide: it neither vanishes nor turns the card gray.
    @Test func hairlinesAreAsDarkAsTheyPrint() throws {
        let part = CGRect(x: 12, y: 12, width: 60, height: 30)
        for kind in P.lined where kind != .frame {
            for width in [0.1, 0.25] {
                let pattern = P.pattern(kind) { $0.lineWidth = width }
                let printed = darkness(try #require(RenderProbe.render(RenderProbe.design([P.layer(pattern)]), dpi: 600)), in: part)
                for scale in [2.5, 5, 11.7] {
                    let seen = darkness(try screen([P.layer(pattern)], scale: scale), in: part)
                    #expect(seen > printed * 0.75 && seen < printed * 1.12, "\(kind) \(width) pt at \(scale): \(seen) for \(printed)")
                }
            }
        }
        // Each line can be followed all the way: no column of pixels is without them.
        for scale in [2.5, 5, 11.7] {
            let lines = try screen([P.layer(P.pattern(.fineLines) { ($0.lineWidth, $0.spacing, $0.depth) = (0.1, 4, 0) })], scale: scale)
            for x in 5..<lines.width - 5 {
                let ink = (5..<lines.height - 5).reduce(0) { $0 + 255 - lines.pixel(x, $1).green }
                guard Double(ink) > 255 * Units.millimeters(fromPoints: 0.1) * scale * 9 else {
                    Issue.record("Nothing at \(x)")
                    break
                }
            }
        }
    }

    /// Dragged by less than a pixel or by a few whole ones, it's the same picture, so it doesn't shimmer.
    @Test func aPatternThatsDraggedStaysTheSame() throws {
        for kind in PatternKind.allCases {
            let pattern = P.pattern(kind) { $0.string = "OK" }
            func pixels(at x: Double, from start: Int) throws -> [Int] {
                let bitmap = try screen([P.layer(pattern, CGRect(x: x, y: 10, width: 30, height: 20))], scale: 10)
                return (100..<300).flatMap { y in (0..<300).map { bitmap.pixel(start + $0, y).red } }
            }
            let still = try pixels(at: 20, from: 200)
            #expect(still.contains { $0 < 200 } && still.contains(255), "\(kind)")
            #expect(try pixels(at: 20.03, from: 200) == still && pixels(at: 23.7, from: 237) == still, "\(kind)")
        }
    }

    @Test func aPatternStaysInItsFrame() throws {
        let frame = CGRect(x: 20, y: 10, width: 40, height: 30)
        for kind in PatternKind.allCases {
            for ink in [Fill.solid(red), .linearGradient(Gradient(from: red, to: blue))] {
                let layer = P.layer(P.pattern(kind) { ($0.ink, $0.lineWidth) = (ink, 1.5) }, frame)
                for bitmap in [try screen([layer], scale: 10), try #require(RenderProbe.render(RenderProbe.design([layer]), dpi: 254))] {
                    let outside = [CGRect(x: 0, y: 0, width: 85, height: 9.9), CGRect(x: 0, y: 40.1, width: 85, height: 13), CGRect(x: 0, y: 0, width: 19.9, height: 53),
                                   CGRect(x: 60.1, y: 0, width: 25, height: 53)]
                    #expect(outside.allSatisfy { darkness(bitmap, in: $0) == 0 } && darkness(bitmap, in: frame) > 0.02, "\(kind)")
                }
            }
        }
    }

    /// From so far off that its dots can't be told apart, a copy mark is an even tint and not stripes.
    @Test func aCopyMarkFromAfarIsATint() throws {
        let bitmap = try screen([P.layer(P.pattern(.copyMark))], scale: 2.8)
        let middle = bitmap.at(40, 26)
        #expect((200...240).contains(middle.red))
        #expect(stride(from: 5.0, to: 80, by: 0.7).allSatisfy { x in stride(from: 5.0, to: 50, by: 0.7).allSatisfy { bitmap.at(x, $0).isClose(to: middle) } })
    }

    // MARK: Ink

    @Test func aGradientRunsAcrossTheWholeFrame() throws {
        let ink = Fill.linearGradient(Gradient(from: red, to: blue, angle: 0))
        for kind in PatternKind.allCases {
            let layer = P.layer(P.pattern(kind) { ($0.ink, $0.lineWidth) = (ink, 0.8) })
            for bitmap in [try screen([layer], scale: 20), try #require(RenderProbe.render(RenderProbe.design([layer]), dpi: 508))] {
                func most(_ x: Int, _ color: KeyPath<RenderPixel, Int>) -> Int { (80..<bitmap.height - 80).map { 255 - bitmap.pixel(x, $0)[keyPath: color] }.max() ?? 0 }
                let across = [60, bitmap.width / 2, bitmap.width - 60].map { x in (x - 20..<x + 20).map { (most($0, \.red), most($0, \.blue)) }.max { $0.0 + $0.1 < $1.0 + $1.1 }! }
                // Red at one end, half and half in the middle and blue at the other, on lines and words alike.
                #expect(across[0].1 > 220 && across[0].0 < 70 && across[2].0 > 220 && across[2].1 < 70, "\(kind): \(across)")
                #expect(kind == .frame || abs(across[1].0 - across[1].1) < 50, "\(kind): \(across)")
            }
        }
    }

    /// Lines that can be seen through are no darker where they cross.
    @Test func crossingsAreNoDarker() throws {
        let clear = RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.4)
        let layer = P.layer(P.pattern(.rosette) { ($0.ink, $0.lineWidth) = (.solid(clear), 2) })
        for bitmap in [try screen([layer], scale: 10), try #require(RenderProbe.render(RenderProbe.design([layer]), dpi: 254))] {
            let darkest = (0..<bitmap.height).flatMap { y in (0..<bitmap.width).map { bitmap.pixel($0, y) } }.filter { $0.alpha == 255 }.map(\.red).min()
            #expect(abs((darkest ?? 0) - 153) <= 2)
        }
    }

    @Test func nothingIsDrawnWithNoInk() throws {
        for ink in [Fill.none, .solid(.clear)] {
            for kind in PatternKind.allCases {
                let bitmap = try screen([P.layer(P.pattern(kind) { $0.ink = ink })], scale: 4)
                #expect(darkness(bitmap, in: CGRect(x: 1, y: 1, width: 80, height: 50)) == 0)
            }
        }
    }

    // MARK: Output

    @Test(arguments: PatternKind.allCases) func pdfsHoldLinesAndNoPictures(_ kind: PatternKind) throws {
        for ink in [Fill.solid(blue), .solid(RGBAColor(red: 0, green: 0, blue: 1, alpha: 0.3)), .linearGradient(Gradient(from: red, to: blue)), .radialGradient(Gradient(from: red, to: .clear))] {
            let design = RenderProbe.design([P.layer(P.pattern(kind) { $0.ink = ink })]), data = CardRenderer.pdfData(of: [.front], in: design, assets: AssetStore())
            // But for how a gradient fades, which PDFs have no other way to say.
            let pictures = String(decoding: data, as: UTF8.self).components(separatedBy: "/Subtype /Image").count - 1, isFading = ink.gradient?.stops.last?.color.alpha == 0
            #expect(isFading ? pictures <= 2 : pictures == 0, "\(kind): \(pictures)")
            #expect(data.count < 2_500_000, "\(kind): \(data.count) bytes")
            // It looks like the picture of it.
            let page = try #require(CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init)?.page(at: 1))
            let context = try #require(CGContext(data: nil, width: 1011, height: 638, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(.white)
            context.fill(CGRect(x: 0, y: 0, width: 1011, height: 638))
            context.scaleBy(x: 1011 / page.getBoxRect(.mediaBox).width, y: 638 / page.getBoxRect(.mediaBox).height)
            context.drawPDFPage(page)
            let drawn = try #require(context.makeImage().flatMap { RenderProbe.Bitmap($0, dpi: 300) }), picture = try #require(RenderProbe.render(design, dpi: 300))
            for part in [CGRect(x: 5, y: 1, width: 70, height: 50), CGRect(x: 1, y: 5, width: 20, height: 20), CGRect(x: 50, y: 30, width: 30, height: 20)] {
                let (one, other) = (darkness(drawn, in: part), darkness(picture, in: part))
                #expect(abs(one - other) < 0.01 + other * 0.12, "\(kind): \(one) and \(other)")
            }
        }
    }

    /// In a frame that's all but flat the parts of a line lie over each other by the hundred, and working out where they cross all at once took
    /// ten seconds, at every step of a drag.
    @Test func aFlatPatternIsDrawnSoon() throws {
        for (kind, width, height) in [(PatternKind.frame, 55.6, 1.55), (.frame, 48, 0.8), (.ribbon, 43, 0.21)] {
            var layer = P.layer(P.pattern(kind) { ($0.lineWidth, $0.ink) = (0.25, .linearGradient(Gradient(from: red, to: blue))) })
            layer.placement = Placement(x: 2, y: 2, width: width, height: height)
            let design = RenderProbe.design([layer]), seconds = WorkTimer.seconds {
                #expect(RenderProbe.render(design, dpi: 300) != nil)
                _ = CardRenderer.pdfData(of: [.front], in: design, assets: AssetStore())
            }
            #expect(seconds < 2.5, "\(kind) \(width) x \(height): \(seconds)")
        }
        // Whatever it's cut into is the whole line.
        let shape = try #require(PatternShape(PatternContent(kind: .frame), size: CGSize(width: 50, height: 2)))
        for curve in shape.curves {
            let paths = curve.runs
            #expect(paths.count > 1)
            for (path, next) in zip(paths, paths.dropFirst() + paths.prefix(1)) {
                var start: CGPoint?
                next.applyWithBlock { if start == nil { start = $0.pointee.points[0] } }
                #expect(path.currentPoint == start)
            }
        }
        // And in a frame like any other they stay whole.
        let usual = try #require(PatternShape(PatternContent(kind: .frame), size: CGSize(width: 80, height: 50)))
        #expect(usual.curves.allSatisfy { $0.runs.count == 1 })
    }

    /// The pages of everyone's badges share the lines of a pattern, however it's painted, faded or grouped. There can be a megabyte of them.
    @Test(arguments: PatternKind.allCases) func pagesShareAPattern(_ kind: PatternKind) throws {
        for ink in [Fill.solid(blue), .linearGradient(Gradient(from: red, to: .clear)), .iridescent(Iridescence())] {
            let plain = P.layer(P.pattern(kind) { $0.ink = ink })
            var faded = plain
            (faded.opacity, faded.blendMode) = (0.5, .multiply)
            for (name, layer) in [("plain", plain), ("faded", faded), ("in a faded group", RenderProbe.group([plain], opacity: 0.6))] {
                var design = RenderProbe.design([layer])
                let one = CardRenderer.pdfData(of: [.front], in: design, assets: AssetStore()).count
                design.back = design.front
                let two = CardRenderer.pdfData(of: [.front, .back], in: design, assets: AssetStore()).count
                #expect(two - one < 4_000, "\(kind) \(name): \(one) bytes, and \(two) with two pages")
            }
        }
    }

    /// More of the finest patterns than are kept for the whole program: each page would push out what the next one needs.
    @Test func pagesShareMorePatternsThanAreKept() {
        let words = ["COPY", "VOID", "STOP", "FAKE"].map { word in P.layer(P.pattern(.copyMark) { ($0.string, $0.spacing, $0.lineWidth) = (word, 0.2, 0.1) }) }
        var design = RenderProbe.design(words)
        let one = CardRenderer.pdfData(of: [.front], in: design, assets: AssetStore()).count
        design.back = design.front
        let two = CardRenderer.pdfData(of: [.front, .back], in: design, assets: AssetStore()).count
        #expect(two - one < 4_000, "\(one) bytes, and \(two) with two pages")
    }

    /// Two PDFs drawn at the same time can both work out a pattern. Here one is done while the other is still at it: both go on with that one.
    /// In a cache of its own, since what other tests draw has to stay in the shared one.
    @Test func aPatternDrawnTwiceAtOnceIsKeptOnce() throws {
        let cache = PatternCache(), pattern = P.pattern(.fineLines), size = CGSize(width: 20, height: 20)
        let shape = try #require(PatternShape(pattern, size: size))
        let key = PatternCache.LayerKey(source: PatternFigure.Source(pattern, shape: shape, dots: nil), ink: pattern.ink, light: .room)
        var quicker: CGLayer?
        let slower = cache.layer(key, cost: 1, size: size) { _ in quicker = cache.layer(key, cost: 1, size: size) { _ in } }
        #expect(quicker != nil && slower === quicker)
        #expect(cache.layer(key, cost: 1, size: size) { _ in Issue.record("made again") } === quicker)
    }

    @Test func theFirstOfTwoIsKept() {
        let cache = RecentCache<Int, String>(countLimit: 2)
        #expect(cache.keepFirst("first", for: 1) == "first")
        #expect(cache.keepFirst("second", for: 1) == "first")
        #expect(cache[1] == "first")
        #expect(cache.count == 1 && cache.cost == 1)
    }

    /// A PDF's patterns are the picture's, the strongest colors and the finest edges too.
    @Test(arguments: PatternKind.allCases) func pdfsLookLikePictures(_ kind: PatternKind) throws {
        // A copy mark's dots fall elsewhere on a page that has no dots of its own.
        guard kind != .copyMark else { return }
        for ink in [Fill.solid(RGBAColor(red: 0, green: 0, blue: 1)), .linearGradient(Gradient(from: blue, to: RGBAColor(red: 1, green: 0, blue: 0, alpha: 0.2), angle: 30)), .iridescent(Iridescence())] {
            for opacity in [1, 0.5] {
                var layer = P.layer(P.pattern(kind) { $0.ink = ink })
                layer.opacity = opacity
                let design = RenderProbe.design([layer]), picture = try #require(RenderProbe.render(design, dpi: 300))
                let data = CardRenderer.pdfData(of: [.front], in: design, assets: AssetStore())
                let page = try #require(CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init)?.page(at: 1)), box = page.getBoxRect(.mediaBox)
                let context = try #require(CGContext(data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                                     bitmapInfo: CardRenderer.bitmapInfo))
                context.scaleBy(x: Double(picture.width) / box.width, y: Double(picture.height) / box.height)
                context.drawPDFPage(page)
                let drawn = try #require(context.makeImage().flatMap { RenderProbe.Bitmap($0, dpi: 300) })
                // By squares of 8 dots: an edge can fall a hair elsewhere.
                var total = 0, most = 0, count = 0
                for top in stride(from: 40, to: 600, by: 24) {
                    for left in stride(from: 40, to: 960, by: 24) {
                        var apart = [0, 0, 0]
                        for y in top..<top + 8 { for x in left..<left + 8 {
                            let (one, other) = (drawn.pixel(x, y), picture.pixel(x, y))
                            apart = [apart[0] + one.red - other.red, apart[1] + one.green - other.green, apart[2] + one.blue - other.blue]
                        } }
                        let worst = apart.map { abs($0) / 64 }.max() ?? 0
                        (total, most, count) = (total + worst, max(most, worst), count + 1)
                    }
                }
                #expect(Double(total) / Double(count) < 0.6 && most <= 14, "\(kind) \(opacity): \(Double(total) / Double(count)) and at most \(most)")
            }
        }
    }

    /// The word and what's around it have the same ink on a real printer's dots, in color and in resin.
    @Test(arguments: [300.0, 600]) func aCopyMarksTintsMatch(_ dpi: Double) throws {
        for (spacing, width) in [(0.5, 0.5), (0.9, 0.9), (0.6, 0.75)] {
            // An "I" is a plain upright bar, wide enough to look inside of.
            let frame = CGRect(x: 10, y: 5, width: 60, height: 44)
            let pattern = P.pattern(.copyMark) { ($0.string, $0.spacing, $0.lineWidth) = ("I", spacing, width) }
            let scale = dpi / Units.millimetersPerInch, size = CGSize(width: P.card.width, height: P.card.height)
            let raster = CardRaster(card: size, dotsPerInch: dpi)
            let dots = try #require(RenderDots(perMillimeter: scale, transform: CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: 10, y: 5), size: frame.size))
            let shape = try #require(PatternShape(pattern, size: frame.size)), letter = try #require(PatternWord(pattern))
            let mark = shape.copyMark(of: letter, dots: dots)
            let coarse = mark.coarse.reduce(CGRect.null) { $0.union($1) }, cell = mark.finePitch * 2
            // As many whole squares of each.
            let box = CGRect(x: coarse.minX + cell, y: coarse.minY + cell * 3, width: ((coarse.width / cell).rounded(.down) - 2) * cell, height: ((coarse.height / cell).rounded(.down) - 6) * cell)
                .offsetBy(dx: frame.minX, dy: frame.minY)
            let beside = box.offsetBy(dx: -((box.width / cell).rounded() + 3) * cell, dy: 0)
            #expect(box.width > 3 && box.height > 20 && beside.minX > frame.minX)
            let drawn = try #require(RenderProbe.render(RenderProbe.design([P.layer(pattern, frame)]), dpi: dpi))
            let word = darkness(drawn, in: box), around = darkness(drawn, in: beside)
            #expect(abs(word - around) < around * 0.02 && abs(around - mark.tint) < mark.tint * 0.03, "\(word) and \(around) for \(mark.tint)")

            let resin = try #require(CardProbe.page(RenderProbe.design([P.layer(pattern, frame, .resinBlack)]), CardProbe.resinAlone, raster: raster))
            func ink(in rect: CGRect) -> Double {
                let rows = Int((rect.minY * scale).rounded())..<Int((rect.maxY * scale).rounded()), columns = Int((rect.minX * scale).rounded())..<Int((rect.maxX * scale).rounded())
                return Double(rows.reduce(0) { sum, y in sum + columns.count { resin.dot($0, y) == 0 } }) / Double(rows.count * columns.count)
            }
            #expect(abs(ink(in: box) - ink(in: beside)) < ink(in: beside) * 0.02 && ink(in: beside) > 0.05, "\(ink(in: box)) and \(ink(in: beside))")
        }
    }

    // MARK: One shade of ink

    @Test(arguments: PatternKind.allCases) func resinHasNoGray(_ kind: PatternKind) throws {
        for ink in [Fill.solid(.black), .solid(RGBAColor(red: 0.6, green: 0.7, blue: 0.9)), Self.fade, .solid(RGBAColor(white: 0, alpha: 0.6))] {
            for (width, turned, opacity) in [(0.25, 0.0, 1.0), (0.02, 17, 1), (1, 0, 0.6)] {
                var layer = P.layer(P.pattern(kind) { ($0.ink, $0.lineWidth) = (ink, width) }, CGRect(x: 15, y: 10, width: 50, height: 35), .resinBlack)
                layer.placement.rotation = turned
                layer.opacity = opacity
                let page = try #require(CardProbe.page(RenderProbe.design([layer]), CardProbe.resinAlone))
                #expect(page.shades == [0, 0xFF_FFFF], "\(kind) \(ink) \(width)")
                #expect(page.black(in: CGRect(x: 16, y: 11, width: 48, height: 33)) > 0.03, "\(kind) \(ink) \(width)")
            }
        }
    }

    /// Lines thinner than a dot are a dot wide, and none is broken.
    @Test func resinLinesAreWhole() throws {
        for width in [0.02, 0.1, 0.24] {
            let layer = P.layer(P.pattern(.fineLines) { ($0.lineWidth, $0.depth, $0.spacing) = (width, 0.3, 2) }, CGRect(origin: .zero, size: P.card), .resinBlack)
            let page = try #require(CardProbe.page(RenderProbe.design([layer]), CardProbe.resinAlone))
            for x in stride(from: 40, to: page.width - 40, by: 1) {
                let column = (0..<page.height).map { page.dot(x, $0) == 0 }, runs = zip(column, column.dropFirst()).count { !$0 && $1 }
                guard (24...31).contains(runs) else {
                    Issue.record("\(runs) lines at \(x), \(width) pt thick")
                    break
                }
            }
        }
    }

    /// A gradient's lines are solid until they'd be as good as white, and end there.
    @Test func resinLinesEndWhereAGradientFades() throws {
        let page = try #require(CardProbe.page(RenderProbe.design([P.layer(P.pattern(.fineLines) { $0.ink = Self.fade }, CGRect(origin: .zero, size: P.card), .resinBlack)]), CardProbe.resinAlone))
        let start = page.black(in: CGRect(x: 2, y: 5, width: 20, height: 40)), later = page.black(in: CGRect(x: 45, y: 5, width: 20, height: 40))
        #expect(start > 0.08 && abs(later - start) < start * 0.2 && page.black(in: CGRect(x: 76, y: 5, width: 9, height: 40)) == 0)
    }

    @Test func whiteLinesOnABlackBandStayWhite() throws {
        let band = CardProbe.box(.black, CGRect(x: 0, y: 10, width: 85.6, height: 20)), frame = CGRect(x: 0, y: 10, width: 85.6, height: 20)
        let page = try #require(CardProbe.page(RenderProbe.design([band, P.layer(P.pattern(.ribbon) { $0.ink = .solid(.white) }, frame, .resinBlack)]), CardProbe.resinAlone))
        #expect((0.4...0.95).contains(page.black(in: frame)) && page.shades == [0, 0xFF_FFFF])
        // On the bare card there's nothing of them.
        let bare = try #require(CardProbe.page(RenderProbe.design([P.layer(P.pattern(.ribbon) { $0.ink = .solid(.white) }, frame, .resinBlack)]), CardProbe.resinAlone))
        #expect(bare.shades == [0xFF_FFFF])
    }

    // MARK: Keeping them

    /// Once it's been drawn, a pattern that fills the card takes next to no time.
    @Test func patternsAreDrawnAgainQuickly() throws {
        let context = try context(width: 2000, height: 1261, scale: 2000 / P.card.width)
        for kind in PatternKind.allCases {
            for ink in [Fill.solid(blue), .linearGradient(Gradient(from: red, to: blue))] {
                let design = RenderProbe.design([P.layer(P.pattern(kind) { ($0.ink, $0.seed) = (ink, 4242) })]), assets = AssetStore()
                func draw() { CardRenderer.draw(.front, of: design, assets: assets, in: context, options: .screen) }
                let first = WorkTimer.seconds(draw)
                #expect(first < 2, "\(kind): \(first)")
                // Another test's patterns can push these out in between.
                let again = (0..<4).map { _ in WorkTimer.seconds(draw) }.min() ?? 1
                #expect(again < 0.005, "\(kind): \(again)")
            }
        }
    }

    /// Zoomed far in, only what's seen is drawn, and scrolling a little draws from the same picture.
    @Test func patternsZoomedInOnAreDrawnQuickly() throws {
        let context = try context(width: 1500, height: 1000, scale: 1), assets = AssetStore()
        let design = RenderProbe.design([P.layer(P.pattern(.rays) { ($0.ink, $0.seed) = (.linearGradient(Gradient(from: red, to: blue)), 4243) })])
        func draw(_ x: Double) -> Data? {
            context.saveGState()
            context.scaleBy(x: 150, y: 150)
            context.translateBy(x: x - 60, y: -30)
            CardRenderer.draw(.front, of: design, assets: assets, in: context, options: .screen)
            context.restoreGState()
            return context.makeImage()?.dataProvider?.data as Data?
        }
        let first = draw(0)
        let again = (1...4).map { step in WorkTimer.seconds { _ = draw(Double(step) / 50) } }.min() ?? 1
        // The picture is read back each time too.
        #expect(again < 0.02, "\(again)")
        #expect(first != nil && draw(0) == first && Set(first ?? Data()).count > 20)
    }

    @Test func whatsKeptIsBounded() throws {
        let cache = PatternCache(costLimit: 20_000, byteLimit: 10 << 20)
        for seed in 0..<60 {
            let pattern = P.pattern(.fineLines) { ($0.seed, $0.spacing) = (seed, seed % 20 == 7 ? 0.3 : 3) }, shape = try #require(PatternShape(pattern, size: P.card))
            let source = PatternFigure.Source(pattern, shape: shape, dots: nil), figure = cache.figure(source, pattern: pattern)
            // One that's more than there's room for is made and not kept.
            #expect((cache.figure(source, pattern: pattern) === figure) == (figure.cost <= cache.costLimit))
            let key = PatternCache.PictureKey(source: source, a: 1, b: 0, c: 0, d: 1, x: 0, y: 0, width: 1000, height: 1000)
            _ = cache.picture(key) { CGContext(data: nil, width: 1000, height: 1000, bitsPerComponent: 8, bytesPerRow: 1000, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)?.makeImage() }
            let kept = cache.contents
            #expect(kept.cost <= cache.costLimit && kept.bytes <= cache.byteLimit && kept.figures > 0 && kept.pictures > 0)
        }
    }

    @Test func manyThreadsDrawTheSame() throws {
        let designs = PatternKind.allCases.map { kind in RenderProbe.design([P.layer(P.pattern(kind) { ($0.seed, $0.string) = (99, "Bo Chen") }, CGRect(x: 5, y: 5, width: 40, height: 30))]) }
        @Sendable func draw(_ design: BadgeDesign) -> Data? { CardRenderer.image(of: .front, in: design, assets: AssetStore(), dpi: 200)?.dataProvider?.data as Data? }
        let alone = designs.map(draw), results = Results()
        DispatchQueue.concurrentPerform(iterations: 42) { index in
            let data = draw(designs[index % designs.count])
            if data == nil || data != alone[index % alone.count] { results.fail() }
        }
        #expect(results.failures == 0)
    }

    private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func fail() { lock.withLock { count += 1 } }
        var failures: Int { lock.withLock { count } }
    }

    /// Settings from a damaged file, all at once and at any size, are drawn or left out and stop nothing.
    @Test(arguments: PatternKind.allCases) func hostileSettingsAreDrawn(_ kind: PatternKind) throws {
        var dice = PatternDice(seed: 11, stream: 11)
        let numbers = [0, -1, .nan, .infinity, -.infinity, 1e300, 1e-300, 0.01, 1, 90, 1e5]
        func number() -> Double { numbers[dice.whole(0...numbers.count - 1)] }
        for _ in 0..<10 {
            let pattern = P.pattern(kind) {
                ($0.lineWidth, $0.spacing, $0.depth, $0.angle) = (number(), number(), number(), number())
                ($0.repeats, $0.seed) = (dice.next() & 1 == 0 ? .max : .min, Int(truncatingIfNeeded: dice.next()))
                $0.ink = dice.next() & 1 == 0 ? .solid(RGBAColor(red: number(), green: number(), blue: number(), alpha: number())) : Self.fade
            }
            let layer = P.layer(pattern, CGRect(x: 0, y: 0, width: number(), height: number()), dice.next() & 1 == 0 ? .color : .resinBlack)
            _ = CardRenderer.image(of: .front, in: RenderProbe.design([layer]), assets: AssetStore(), dpi: 100)
            _ = CardProbe.page(RenderProbe.design([layer]), CardProbe.resinAlone, raster: CardRaster(card: P.card, dotsPerInch: 100))
            let context = try context(width: 200, height: 120, scale: 2.3)
            CardRenderer.draw(.front, of: RenderProbe.design([layer]), assets: AssetStore(), in: context, options: .screen)
        }
    }
}
