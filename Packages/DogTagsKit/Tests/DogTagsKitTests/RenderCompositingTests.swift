import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct RenderCompositingTests {
    private let red = RGBAColor(red: 1, green: 0, blue: 0)
    private let blue = RGBAColor(red: 0, green: 0, blue: 1)

    @Test func cr80BitmapsHaveExactPixelSizes() throws {
        let design = BadgeDesign.blank()
        let at300 = try #require(CardRenderer.image(of: .front, in: design, assets: AssetStore(), dpi: 300))
        #expect(at300.width == 1011 && at300.height == 638)
        let at600 = try #require(CardRenderer.image(of: .front, in: design, assets: AssetStore(), dpi: 600))
        #expect(at600.width == 2022 && at600.height == 1275)
        #expect(at300.alphaInfo == .premultipliedFirst)
        #expect(at300.colorSpace?.name == CGColorSpace.sRGB)
    }

    @Test func cornersOutsideTheCardStayTransparent() throws {
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([], background: .solid(.black))))
        #expect(bitmap.pixel(0, 0).alpha == 0)
        #expect(bitmap.pixel(bitmap.width - 1, bitmap.height - 1).alpha == 0)
        #expect(bitmap.at(42.8, 27) == .black)
        #expect(bitmap.at(0.5, 27) == .black)
    }

    @Test func bleedGrowsTheBitmapAndTheBackground() throws {
        var options = RenderOptions.print
        options.bleed = 2
        let design = RenderProbe.design([], background: .solid(.black))
        let bitmap = try #require(RenderProbe.render(design, options: options))
        #expect(bitmap.width == 896 && bitmap.height == 580)
        #expect(bitmap.at(-1.5, 27) == .black)
        #expect(bitmap.pixel(0, 0).alpha == 0)
    }

    @Test func pureBlackStaysExactlyBlack() throws {
        let design = RenderProbe.design([RenderProbe.rectangle(.black, CGRect(x: 10, y: 10, width: 30, height: 20))])
        let bitmap = try #require(RenderProbe.render(design))
        for (x, y) in [(11.0, 11.0), (25, 20), (39.5, 29.5)] {
            #expect(bitmap.at(x, y) == RenderPixel(0, 0, 0, 255))
        }
        #expect(bitmap.at(45, 20) == .white)
    }

    @Test func halfWhiteOverBlackIsMiddleGray() throws {
        let design = RenderProbe.design([RenderProbe.rectangle(.white, CGRect(x: 10, y: 10, width: 30, height: 20), opacity: 0.5)],
                                        background: .solid(.black))
        let bitmap = try #require(RenderProbe.render(design))
        #expect(bitmap.at(25, 20).isClose(to: RenderPixel(128, 128, 128), tolerance: 1))
    }

    @Test func fillAndStrokeFadeTogether() throws {
        // Where the stroke overlaps the fill, a faded shape shows once, not twice.
        let stroke = Stroke(color: .white, width: 4)
        let design = RenderProbe.design([RenderProbe.rectangle(.white, CGRect(x: 10, y: 10, width: 30, height: 20), opacity: 0.5, stroke: stroke)],
                                        background: .solid(.black))
        let bitmap = try #require(RenderProbe.render(design))
        #expect(bitmap.at(10.3, 20).isClose(to: RenderPixel(128, 128, 128), tolerance: 1))
        #expect(bitmap.at(9.7, 20).isClose(to: RenderPixel(128, 128, 128), tolerance: 1))
        #expect(bitmap.at(25, 20).isClose(to: RenderPixel(128, 128, 128), tolerance: 1))
    }

    @Test func multiplyAndScreenBlend() throws {
        let gray = Fill.solid(RGBAColor(hex: "#808080")!)
        let orange = RGBAColor(hex: "#FF8000")!
        let frame = CGRect(x: 10, y: 10, width: 30, height: 20)
        let multiply = try #require(RenderProbe.render(RenderProbe.design([RenderProbe.rectangle(orange, frame, blendMode: .multiply)], background: gray)))
        #expect(multiply.at(25, 20).isClose(to: RenderPixel(128, 64, 0)))
        let screen = try #require(RenderProbe.render(RenderProbe.design([RenderProbe.rectangle(orange, frame, blendMode: .screen)], background: gray)))
        #expect(screen.at(25, 20).isClose(to: RenderPixel(255, 192, 128)))
        // A shape with a stroke blends as a whole the same way.
        let stroked = RenderProbe.rectangle(orange, frame, blendMode: .multiply, stroke: Stroke(color: .black, width: 1))
        let whole = try #require(RenderProbe.render(RenderProbe.design([stroked], background: gray)))
        #expect(whole.at(25, 20).isClose(to: RenderPixel(128, 64, 0)))
    }

    @Test func quarterTurnLandsClockwise() throws {
        // A triangle pointing up, turned a quarter clockwise, points right: its base runs down the left.
        let triangle = Layer(name: "Triangle", content: .shape(ShapeContent(kind: .triangle, fill: .solid(red))),
                             placement: Placement(x: 32.8, y: 17, width: 20, height: 20, rotation: 90))
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([triangle])))
        #expect(bitmap.at(33.5, 18).isClose(to: RenderPixel(255, 0, 0)))
        #expect(bitmap.at(51.5, 18) == .white)
        #expect(bitmap.at(51.5, 27).isClose(to: RenderPixel(255, 0, 0)))

        let bar = Layer(name: "Bar", content: .shape(ShapeContent(kind: .rectangle, fill: .solid(red))),
                        placement: Placement(x: 22.8, y: 25, width: 40, height: 4, rotation: 90))
        let turned = try #require(RenderProbe.render(RenderProbe.design([bar])))
        #expect(turned.at(42.8, 10).isClose(to: RenderPixel(255, 0, 0)))
        #expect(turned.at(27.8, 27) == .white)
    }

    @Test func flipsMirrorWithinTheFrame() throws {
        var triangle = Layer(name: "Triangle", content: .shape(ShapeContent(kind: .triangle, fill: .solid(red))),
                             placement: Placement(x: 20, y: 10, width: 20, height: 20))
        let upright = try #require(RenderProbe.render(RenderProbe.design([triangle])))
        #expect(upright.at(20.5, 29.5).isClose(to: RenderPixel(255, 0, 0)))
        #expect(upright.at(20.5, 10.5) == .white)
        triangle.placement.flipsVertically = true
        let flipped = try #require(RenderProbe.render(RenderProbe.design([triangle])))
        #expect(flipped.at(20.5, 10.5).isClose(to: RenderPixel(255, 0, 0)))
        #expect(flipped.at(20.5, 29.5) == .white)

        var gradient = Layer(name: "Gradient", content: .shape(ShapeContent(kind: .rectangle, fill: .linearGradient(Gradient(from: red, to: blue, angle: 0)))),
                             placement: Placement(x: 10, y: 10, width: 60, height: 30))
        gradient.placement.flipsHorizontally = true
        let mirrored = try #require(RenderProbe.render(RenderProbe.design([gradient])))
        #expect(mirrored.at(10.2, 25).isClose(to: RenderPixel(0, 0, 255), tolerance: 4))
        #expect(mirrored.at(69.8, 25).isClose(to: RenderPixel(255, 0, 0), tolerance: 4))
    }

    @Test func groupOpacityAppliesOnceToTheWholeGroup() throws {
        let left = CGRect(x: 10, y: 10, width: 30, height: 20), right = CGRect(x: 25, y: 10, width: 30, height: 20)
        // Two half-faded layers in an opaque group: their overlap is lighter.
        let fadedChildren = RenderProbe.group([RenderProbe.rectangle(.white, left, opacity: 0.5), RenderProbe.rectangle(.white, right, opacity: 0.5)])
        let first = try #require(RenderProbe.render(RenderProbe.design([fadedChildren], background: .solid(.black))))
        #expect(first.at(15, 20).isClose(to: RenderPixel(128, 128, 128), tolerance: 1))
        #expect(first.at(32, 20).isClose(to: RenderPixel(191, 191, 191), tolerance: 1))
        // The same layers opaque in a half-faded group: the group fades as one, overlap and all.
        let fadedGroup = RenderProbe.group([RenderProbe.rectangle(.white, left), RenderProbe.rectangle(.white, right)], opacity: 0.5)
        let second = try #require(RenderProbe.render(RenderProbe.design([fadedGroup], background: .solid(.black))))
        #expect(second.at(15, 20).isClose(to: RenderPixel(128, 128, 128), tolerance: 1))
        #expect(second.at(32, 20).isClose(to: RenderPixel(128, 128, 128), tolerance: 1))
        #expect(first.at(32, 20) != second.at(32, 20))
    }

    @Test func fadedGradientsFadeTheirPaint() throws {
        let faded = Layer(name: "Seal", content: .shape(ShapeContent(kind: .ellipse, fill: .radialGradient(Gradient(from: .white, to: .white)))),
                          placement: Placement(x: 10, y: 10, width: 30, height: 30), opacity: 0.5)
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([faded], background: .solid(.black))))
        #expect(bitmap.at(25, 25).isClose(to: RenderPixel(128, 128, 128), tolerance: 1))
        var multiplied = faded
        multiplied.opacity = 1
        multiplied.blendMode = .multiply
        multiplied.shape?.fill = .linearGradient(Gradient(from: RGBAColor(hex: "#FF8000")!, to: RGBAColor(hex: "#FF8000")!))
        let blended = try #require(RenderProbe.render(RenderProbe.design([multiplied], background: .solid(RGBAColor(hex: "#808080")!))))
        #expect(blended.at(25, 25).isClose(to: RenderPixel(128, 64, 0)))
    }

    @Test func groupBlendsAsAWhole() throws {
        let gray = Fill.solid(RGBAColor(hex: "#808080")!)
        let orange = RGBAColor(hex: "#FF8000")!
        let group = RenderProbe.group([RenderProbe.rectangle(orange, CGRect(x: 10, y: 10, width: 30, height: 20))], blendMode: .multiply)
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([group], background: gray)))
        #expect(bitmap.at(25, 20).isClose(to: RenderPixel(128, 64, 0)))
    }

    @Test func hiddenOmittedAndPreviewOnlyLayersAreSkipped() throws {
        let frame = CGRect(x: 10, y: 10, width: 30, height: 20)
        var hidden = RenderProbe.rectangle(red, frame)
        hidden.isHidden = true
        #expect(try #require(RenderProbe.render(RenderProbe.design([hidden]))).at(25, 20) == .white)
        #expect(try #require(RenderProbe.render(RenderProbe.design([RenderProbe.group([hidden])]))).at(25, 20) == .white)

        let shown = RenderProbe.rectangle(red, frame)
        var omitting = RenderOptions.print
        omitting.omittedLayers = [shown.id]
        #expect(try #require(RenderProbe.render(RenderProbe.design([shown]), options: omitting)).at(25, 20) == .white)
        #expect(try #require(RenderProbe.render(RenderProbe.design([RenderProbe.group([shown])]), options: omitting)).at(25, 20) == .white)

        var note = RenderProbe.rectangle(red, frame)
        note.channel = .previewOnly
        #expect(try #require(RenderProbe.render(RenderProbe.design([note]), options: .print)).at(25, 20) == .white)
        #expect(try #require(RenderProbe.render(RenderProbe.design([note]), options: .screen)).at(25, 20).isClose(to: RenderPixel(255, 0, 0)))
    }

    @Test func linearGradientsRunEdgeToEdge() throws {
        let frame = CGRect(x: 10, y: 10, width: 60, height: 30)
        let across = Layer(name: "Across", content: .shape(ShapeContent(kind: .rectangle, fill: .linearGradient(Gradient(from: red, to: blue, angle: 0)))),
                           placement: Placement(frame: frame))
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([across])))
        #expect(bitmap.at(10.2, 25).isClose(to: RenderPixel(255, 0, 0), tolerance: 4))
        #expect(bitmap.at(69.8, 25).isClose(to: RenderPixel(0, 0, 255), tolerance: 4))

        let down = Layer(name: "Down", content: .shape(ShapeContent(kind: .rectangle, fill: .linearGradient(Gradient(from: red, to: blue, angle: 90)))),
                         placement: Placement(frame: frame))
        let vertical = try #require(RenderProbe.render(RenderProbe.design([down])))
        #expect(vertical.at(40, 10.2).isClose(to: RenderPixel(255, 0, 0), tolerance: 6))
        #expect(vertical.at(40, 39.8).isClose(to: RenderPixel(0, 0, 255), tolerance: 6))

        let green = RGBAColor(red: 0, green: 1, blue: 0)
        let stops = [GradientStop(color: blue, location: 1), GradientStop(color: red, location: 0), GradientStop(color: green, location: 0.5)]
        let three = Layer(name: "Three", content: .shape(ShapeContent(kind: .rectangle, fill: .linearGradient(Gradient(stops: stops, angle: 0)))),
                          placement: Placement(frame: frame))
        let multiple = try #require(RenderProbe.render(RenderProbe.design([three])))
        #expect(multiple.at(10.2, 25).isClose(to: RenderPixel(255, 0, 0), tolerance: 4))
        #expect(multiple.at(40.05, 25).isClose(to: RenderPixel(0, 255, 0), tolerance: 4))
        #expect(multiple.at(69.8, 25).isClose(to: RenderPixel(0, 0, 255), tolerance: 4))
    }

    @Test func radialGradientsRunFromTheirCenterToTheFarthestCorner() throws {
        let frame = CGRect(x: 10, y: 10, width: 40, height: 30)
        let centered = Layer(name: "Radial", content: .shape(ShapeContent(kind: .rectangle, fill: .radialGradient(Gradient(from: .white, to: blue)))),
                             placement: Placement(frame: frame))
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([centered], background: .solid(.black))))
        #expect(bitmap.at(30, 25).isClose(to: .white, tolerance: 4))
        #expect(bitmap.at(10.1, 10.1).isClose(to: RenderPixel(0, 0, 255), tolerance: 6))
        #expect(bitmap.at(49.9, 39.9).isClose(to: RenderPixel(0, 0, 255), tolerance: 6))

        var corner = Gradient(from: .white, to: blue)
        corner.centerX = 0
        corner.centerY = 0
        let offCenter = Layer(name: "Corner", content: .shape(ShapeContent(kind: .rectangle, fill: .radialGradient(corner))),
                              placement: Placement(frame: frame))
        let shifted = try #require(RenderProbe.render(RenderProbe.design([offCenter], background: .solid(.black))))
        #expect(shifted.at(10.2, 10.2).isClose(to: .white, tolerance: 6))
        #expect(shifted.at(49.9, 39.9).isClose(to: RenderPixel(0, 0, 255), tolerance: 6))
    }

    @Test func backgroundGradientsSpanTheCard() throws {
        let design = RenderProbe.design([], background: .linearGradient(Gradient(from: red, to: blue, angle: 0)))
        let bitmap = try #require(RenderProbe.render(design))
        #expect(bitmap.at(0.1, 27).isClose(to: RenderPixel(255, 0, 0), tolerance: 4))
        #expect(bitmap.at(85.5, 27).isClose(to: RenderPixel(0, 0, 255), tolerance: 4))
    }

    @Test func shadowsFallByTheirOffset() throws {
        var shape = RenderProbe.rectangle(red, CGRect(x: 20, y: 20, width: 20, height: 10))
        shape.shadow = Shadow(color: .black, offsetX: 0, offsetY: 30, blur: 0)
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([shape])))
        // 30 points is about 10.6 mm down: well past the shape's own box.
        #expect(bitmap.at(30, 38).isClose(to: .black, tolerance: 2))
        #expect(bitmap.at(30, 19.5) == .white)
        #expect(bitmap.at(30, 25).isClose(to: RenderPixel(255, 0, 0)))
        #expect(bitmap.at(19.5, 35) == .white)
    }

    @Test func shapesOfEveryKindDraw() throws {
        let kinds: [ShapeKind] = [.rectangle, .roundedRectangle, .ellipse, .triangle, .star, .polygon]
        for kind in kinds {
            let layer = Layer(name: kind.title, content: .shape(ShapeContent(kind: kind, fill: .solid(red), cornerRadius: 3, sides: 6)),
                              placement: Placement(x: 20, y: 10, width: 30, height: 30))
            let bitmap = try #require(RenderProbe.render(RenderProbe.design([layer])))
            #expect(bitmap.at(35, 25).isClose(to: RenderPixel(255, 0, 0)), "\(kind)")
        }
        // A rounded rectangle leaves its corners; an oval leaves more.
        let rounded = Layer(name: "Rounded", content: .shape(ShapeContent(kind: .roundedRectangle, fill: .solid(red), cornerRadius: 5)),
                            placement: Placement(x: 20, y: 10, width: 30, height: 30))
        let roundedBitmap = try #require(RenderProbe.render(RenderProbe.design([rounded])))
        #expect(roundedBitmap.at(20.3, 10.3) == .white)
        #expect(roundedBitmap.at(20.3, 25).isClose(to: RenderPixel(255, 0, 0)))
        // A star's points reach its frame's top and sides; between them it's empty.
        let star = Layer(name: "Star", content: .shape(ShapeContent(kind: .star, fill: .solid(red), sides: 5)),
                         placement: Placement(x: 20, y: 10, width: 30, height: 30))
        let starBitmap = try #require(RenderProbe.render(RenderProbe.design([star])))
        #expect(starBitmap.at(35, 11.5).isClose(to: RenderPixel(255, 0, 0)))
        #expect(starBitmap.at(21, 11) == .white)
    }

    @Test func linesAreStrokedAcrossTheMiddle() throws {
        let stroked = Layer(name: "Line", content: .shape(ShapeContent(kind: .line, fill: .none, stroke: Stroke(color: red, width: 6))),
                            placement: Placement(x: 10, y: 20, width: 60, height: 10))
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([stroked])))
        #expect(bitmap.at(40, 25).isClose(to: RenderPixel(255, 0, 0)))
        #expect(bitmap.at(40, 21) == .white)
        // With no stroke, a line is drawn a point wide in its fill.
        let filled = Layer(name: "Line", content: .shape(ShapeContent(kind: .line, fill: .solid(blue))),
                           placement: Placement(x: 10, y: 20, width: 60, height: 10))
        let thin = try #require(RenderProbe.render(RenderProbe.design([filled]), dpi: 1270))
        #expect(thin.at(40, 25).isClose(to: RenderPixel(0, 0, 255), tolerance: 4))
        #expect(thin.at(40, 25.5) == .white)
    }

    @Test func dashedStrokesLeaveGaps() throws {
        let dashed = Layer(name: "Line", content: .shape(ShapeContent(kind: .line, fill: .none, stroke: Stroke(color: .black, width: 6, dash: .dashed))),
                           placement: Placement(x: 10, y: 20, width: 60, height: 10))
        let bitmap = try #require(RenderProbe.render(RenderProbe.design([dashed])))
        let row = (0..<600).map { bitmap.at(10 + Double($0) / 10, 25) }
        #expect(row.contains(.white))
        #expect(row.contains(.black))
    }

    /// A line that's filled with a gradient has the soft edges of any other line. Cut out twice, they came out paler.
    @Test func aLineWithAGradientHasTheEdgesOfAnyOther() throws {
        let frame = CGRect(x: 8, y: 7, width: 61, height: 23)
        func line(_ fill: Fill) throws -> RenderProbe.Bitmap {
            let layer = Layer(name: "Line", content: .shape(ShapeContent(kind: .line, fill: fill)), placement: Placement(frame: frame))
            return try #require(RenderProbe.render(RenderProbe.design([layer]), dpi: 300))
        }
        let solid = try line(.solid(blue))
        for fill in [Fill.linearGradient(Gradient(from: blue, to: blue, angle: 20)), .radialGradient(Gradient(from: blue, to: blue))] {
            let gradient = try line(fill)
            var wrong = 0
            for x in 0..<solid.width { for y in 0..<solid.height where !solid.pixel(x, y).isClose(to: gradient.pixel(x, y), tolerance: 4) { wrong += 1 } }
            #expect(wrong == 0)
        }
    }
}
