import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// Where new patterns, microtext, ghost images and hologram shapes go, how large they are, and what they're drawn in.
struct SecurityLayersTests {
    private static let cards: [BadgeDesign] = CardStock.standard.flatMap { stock in
        [Orientation.landscape, .portrait].map { BadgeDesign.blank(stock: stock, orientation: $0) }
    }
    private static let dark = RGBAColor(red: 0.08, green: 0.12, blue: 0.25)

    private func new(_ design: BadgeDesign, _ side: SideKind = .front) -> SecurityLayers {
        SecurityLayers(design: design, side: side, assets: AssetStore())
    }

    private func box(_ frame: CGRect, _ content: LayerContent, _ name: String = "Layer") -> Layer {
        Layer(name: name, content: content, placement: Placement(frame: frame))
    }

    private func shape(_ frame: CGRect, _ color: RGBAColor = RGBAColor(red: 0.1, green: 0.3, blue: 0.7)) -> Layer {
        box(frame, .shape(ShapeContent(kind: .rectangle, fill: .solid(color))))
    }

    private func photo(_ frame: CGRect, field: UUID = UUID()) -> Layer {
        box(frame, .placeholder(PlaceholderContent(kind: .photo, field: field, maskCornerRadius: 2)), "Photo")
    }

    private func isNear(_ one: Double, _ other: Double, _ most: Double = 0.01) -> Bool { abs(one - other) <= most }

    // MARK: Every card size

    @Test(arguments: PatternKind.allCases)
    func patternsSuitEveryCard(_ kind: PatternKind) throws {
        for design in Self.cards {
            let added = new(design).pattern(kind), frame = added.layer.placement.boundingBox, card = design.bounds
            let pattern = try #require(added.layer.pattern)
            #expect(pattern.kind == kind && added.layer.name == kind.title && added.index == 0)
            switch kind {
            case .fineLines, .rays, .words, .copyMark:
                #expect(frame.contains(card) && isNear(frame.width, card.width + design.margins.bleed * 2))
            case .frame:
                #expect(card.contains(frame) && frame.width > card.width * 0.9 && frame.height > card.height * 0.9)
            case .ribbon:
                #expect(frame.minX <= 0 && frame.maxX >= card.width && frame.minY > 0 && frame.maxY < card.height)
                #expect((2...24).contains(pattern.repeats))
            case .rosette:
                #expect(card.contains(frame) && isNear(frame.width, frame.height) && isNear(frame.midX, card.midX) && isNear(frame.midY, card.midY))
            }
            // It's seen, and doesn't shout.
            let ink = try #require(pattern.ink.representativeColor)
            #expect((0.1...0.7).contains(RenderInk.darkness(ink)), "\(kind): \(RenderInk.darkness(ink))")
        }
    }

    @Test func microtextGoesRoundEveryCard() throws {
        for design in Self.cards {
            let added = new(design).microtext(), microtext = try #require(added.layer.microtext), frame = added.layer.placement.boundingBox
            #expect(isNear(frame.minX, design.margins.safe) && isNear(frame.maxY, design.size.height - design.margins.safe))
            #expect(microtext.path == .frame && microtext.color == .black && added.layer.channel == .resinBlack)
            let fit = CardRenderer.microtextFit(of: microtext, width: frame.width, height: frame.height)
            #expect(fit.repeats >= 1 && !fit.isCut && !fit.leavesOutCharacters)
        }
    }

    @Test func hologramsAndGhostsFitEveryCard() throws {
        for var design in Self.cards {
            let hologram = new(design).hologram(), edge = min(design.size.width, design.size.height)
            let frame = hologram.layer.placement.boundingBox
            #expect(design.bounds.insetBy(dx: design.margins.safe, dy: design.margins.safe).contains(frame) && frame.width < edge * 0.3)
            guard case .iridescent = hologram.layer.shape?.fill else { Issue.record("Not a hologram's look"); continue }

            design.front.layers = [photo(CGRect(x: 5, y: 5, width: edge * 0.4, height: edge * 0.5))]
            let ghost = try #require(new(design).ghost(selected: [])), own = design.front.layers[0].placement, size = ghost.layer.placement
            #expect(design.bounds.contains(size.boundingBox) && !size.boundingBox.intersects(own.boundingBox))
            #expect(size.height < own.height && isNear(size.width / size.height, own.width / own.height, 0.001))
            #expect(ghost.index == 1)
        }
    }

    /// A key tag strip, a sliver, a wall and a card from a damaged file: nothing traps, and what comes back can be drawn.
    @Test func oddCardsAreSafe() throws {
        for (width, height) in [(10.0, 10.0), (400, 5), (5, 400), (1000, 1000), (1, 1)] {
            var design = BadgeDesign.blank(stock: CardStock(id: "custom", name: "Custom", width: width, height: height, cornerRadius: 3))
            for hasPhoto in [false, true] {
                if hasPhoto {
                    design.front.layers = [photo(CGRect(x: 0, y: 0, width: 1e6, height: 1e-6)),
                                           box(CGRect(x: -1e9, y: 0, width: 1e12, height: .infinity), .text(TextContent(string: "{Full Name}")))]
                }
                let maker = new(design), added = PatternKind.allCases.map(maker.pattern) + [maker.microtext(), maker.hologram()] + [maker.ghost(selected: [])].compactMap(\.self)
                #expect(added.count == PatternKind.allCases.count + (hasPhoto ? 3 : 2))
                for one in added {
                    let place = one.layer.placement
                    #expect([place.x, place.y, place.width, place.height].allSatisfy(\.isFinite) && place.width >= 0 && place.height >= 0, "\(one.layer.name) \(width) × \(height)")
                    #expect((0...design.front.layers.count).contains(one.index))
                }
            }
        }
    }

    // MARK: What's there already

    /// Above a picture or a shape that fills the card, and under everything else.
    @Test func patternsGoOverTheBackground() {
        var design = BadgeDesign.blank()
        let full = design.bounds.insetBy(dx: -1, dy: -1)
        var varnish = shape(full), hidden = shape(CGRect(x: 5, y: 5, width: 5, height: 5))
        varnish.channel = .overlayMask
        hidden.isHidden = true
        let header = shape(CGRect(x: 0, y: 0, width: 86, height: 12)), name = box(CGRect(x: 5, y: 20, width: 40, height: 8), .text(TextContent(string: "Name")))
        let cases: [([Layer], Int)] = [([header, name], 0), ([shape(full), header, name], 1), ([box(full, .image(ImageContent(asset: AssetID(rawValue: "a"), pixelWidth: 400, pixelHeight: 200))), name], 1),
                                ([varnish, hidden, shape(full), name], 3), ([shape(full), shape(full), name, shape(full)], 2), ([], 0)]
        for (layers, place) in cases {
            design.front.layers = layers
            #expect(new(design).pattern(.fineLines).index == place, "\(layers.map(\.name))")
            #expect(new(design).hologram().index == layers.count && new(design).microtext().index == layers.count)
        }
    }

    @Test func newLayersKeepOffWhatsThere() {
        for template in BadgeTemplates.all {
            for side in template.design.sides {
                let maker = new(template.design, side)
                // What people read, by the letters and not by the box they're in.
                let words = template.design[side].layers.filter { $0.text != nil || $0.kind == .barcode || $0.kind == .placeholder }.map { layer in
                    guard let text = layer.text else { return layer.placement.boundingBox }
                    return CardRenderer.textLayout(of: text, width: layer.placement.width, height: layer.placement.height).bounds.applying(layer.placement.transform)
                }
                for added in [maker.hologram(), maker.ghost(selected: [])].compactMap(\.self) {
                    let frame = added.layer.placement.boundingBox, own = frame.width * frame.height
                    let covered = words.map { $0.intersection(frame) }.filter { !$0.isNull }.reduce(0) { $0 + $1.width * $1.height }
                    #expect(covered < own * 0.12, "\(added.layer.name) covers \(covered / own) on \(template.id) \(side)")
                }
            }
        }
    }

    @Test func nothingGoesOnAMagneticStripe() throws {
        for orientation in [Orientation.landscape, .portrait] {
            var design = BadgeDesign.blank(orientation: orientation)
            design.back = CardSide(zones: [Zone(kind: .magneticStripe)])
            let stripe = try #require(ZoneGeometry.rect(for: design[.back].zones[0], in: design, side: .back))
            let maker = new(design, .back)
            for added in PatternKind.allCases.map(maker.pattern) + [maker.microtext(), maker.hologram()] {
                #expect(!added.layer.placement.boundingBox.intersects(stripe), "\(added.layer.name) \(orientation)")
            }
        }
    }

    // MARK: Colors

    @Test func colorsSuitTheCard() throws {
        var design = BadgeDesign.blank()
        design.front.background = .solid(Self.dark)
        let onDark = try #require(new(design).pattern(.rosette).layer.pattern?.ink.representativeColor), microtext = new(design).microtext().layer
        #expect(RenderInk.darkness(onDark) < RenderInk.darkness(Self.dark) - 0.15)
        // White isn't on the black panel.
        #expect(microtext.microtext?.color == .white && microtext.channel == .color)
        // The badge's own color.
        design.front.background = .solid(.white)
        design.front.layers = [shape(CGRect(x: 0, y: 0, width: 86, height: 12), RGBAColor(red: 0.8, green: 0.1, blue: 0.1))]
        let red = try #require(new(design).pattern(.fineLines).layer.pattern?.ink.representativeColor)
        #expect(red.red > red.green + 0.1 && red.red > red.blue + 0.1)
        // What's to be read under heavy words is under paler ones.
        let words = try #require(new(design).pattern(.words).layer.pattern?.ink.representativeColor)
        #expect(RenderInk.darkness(words) < RenderInk.darkness(red))
    }

    /// Each new one has its own variation, and it's the layer's: made again from the file, it's the same.
    @Test func variationsDiffer() {
        let maker = new(.blank()), seeds = Set((0..<40).compactMap { _ in maker.pattern(.rosette).layer.pattern?.seed })
        #expect(seeds.count > 30 && seeds.allSatisfy { (1...65_536).contains($0) })
    }

    // MARK: Names

    @Test func microtextNamesThePerson() {
        func words(_ fields: [DataField]) -> String? {
            var design = BadgeDesign.blank()
            design.data = BadgeData(fields: fields)
            return new(design).microtext().layer.microtext?.string
        }
        #expect(words([]) == SecurityLayers.plainWords)
        #expect(words([DataField(name: "Department"), DataField(name: "Photo", kind: .picture)]) == SecurityLayers.plainWords)
        #expect(words([DataField(name: "ID Number"), DataField(name: "Full Name")]) == "{Full Name}")
        #expect(words([DataField(name: "Last Name"), DataField(name: "First Name")]) == "{First Name} {Last Name}")
        #expect(words([DataField(name: "Surname")]) == "{Surname}")
    }

    // MARK: Ghost images

    @Test func ghostsComeFromThePhoto() throws {
        let field = UUID(), own = photo(CGRect(x: 5, y: 10, width: 20, height: 25), field: field), other = photo(CGRect(x: 60, y: 10, width: 10, height: 12))
        let picture = box(CGRect(x: 30, y: 5, width: 20, height: 10), .image(ImageContent(asset: AssetID(rawValue: "logo"), pixelWidth: 400, pixelHeight: 200)), "Logo")
        var design = BadgeDesign.blank()
        #expect(new(design).ghost(selected: []) == nil)
        // With no photo, a picture has to be chosen.
        design.front.layers = [picture]
        #expect(new(design).ghost(selected: []) == nil)
        #expect(new(design).ghost(selected: [picture.id])?.layer.image?.asset == AssetID(rawValue: "logo"))
        // The photo's is used before a picture's, the one chosen before the first.
        design.front.layers = [picture, own, other]
        #expect(new(design).ghostSource(selected: [picture.id])?.id == own.id)
        #expect(new(design).ghostSource(selected: [other.id])?.id == other.id)
        let ghost = try #require(new(design).ghost(selected: [])).layer
        #expect(ghost.id != own.id && ghost.name == "Ghost Image" && ghost.placeholder?.field == field)
        #expect(ghost.look?.isPlain == false && ghost.opacity == Layer.ghostOpacity && ghost.blendMode == .multiply)
        #expect(try #require(ghost.placeholder?.maskCornerRadius) < 2)
        // A ghost isn't made of a ghost.
        design.front.layers = [ghost]
        #expect(new(design).ghost(selected: [ghost.id]) == nil)
        // The other side's photo will do.
        design.front.layers = [own]
        design.back = CardSide()
        #expect(new(design, .back).ghost(selected: [])?.layer.placeholder?.field == field)
        #expect(new(design, .back).ghost(selected: [])?.index == 0)
    }

    @Test func looksComeAndGo() {
        var layer = photo(CGRect(x: 0, y: 0, width: 10, height: 10))
        layer.makeGhost()
        #expect(layer.look == .ghost && layer.opacity == Layer.ghostOpacity)
        layer.removeLook()
        #expect(layer.look == .plain && layer.opacity == 1)
        layer.opacity = 0.3
        layer.makeGhost()
        layer.removeLook()
        #expect(layer.look == .plain && layer.opacity == 0.3)
        var words = shape(CGRect(x: 0, y: 0, width: 10, height: 10))
        let before = words
        words.makeGhost()
        words.look = .ghost
        words.removeLook()
        #expect(words == before && words.look == nil)
    }

    // MARK: Speed

    @Test func aFullCardIsQuick() {
        var design = BadgeDesign.blank()
        design.front.layers = (0..<300).map { place in
            box(CGRect(x: Double(place % 20) * 4, y: Double(place / 20) * 3.5, width: 6, height: 3), .text(TextContent(string: "Word \(place)")))
        }
        let maker = new(design)
        #expect(WorkTimer.seconds { _ = maker.pattern(.rosette); _ = maker.pattern(.ribbon); _ = maker.hologram(); _ = maker.microtext() } < 2)
    }
}
