import CoreGraphics
import Foundation

/// How much of a dye's ink each shade takes: the printer's level, from 0 to 127, for each value of a color that's missing from the card.
///
/// Nobody has measured what these printers make of a level, so shades go to them in even steps. All three dyes get the same, and a gray
/// that's the same in all three stays so. A printer's own correction can go here once somebody has printed one.
struct EvolisTone: Hashable, Sendable {
    var yellow: [UInt8]
    var magenta: [UInt8]
    var cyan: [UInt8]

    static let plain: EvolisTone = {
        let even = (0...255).map { UInt8(($0 * 127 + 127) / 255) }
        return EvolisTone(yellow: even, magenta: even, cyan: even)
    }()
}

/// A side as an Evolis printer takes it: a bitmap for each panel, 1016 lines of 648 dots.
///
/// A line is across the card, and lines follow each other along it. The first is a landscape card's left edge, from the bottom up: the
/// card turned a quarter clockwise, which is just how a portrait design lies. A printer that turns cards over does it end for end, so the
/// back starts at the other end. Turned like a page, a landscape card has that end on its left, and its back lies as the front does. A
/// portrait one has it at the bottom, so its back goes the other way up.
struct EvolisSheet {
    static let across = 648, along = 1016, dotsPerInch = 300.0

    /// Where a card is on the printer's dots, turned the way it's designed. They reach a little past its edges all round.
    static func raster(for card: CGSize) -> CardRaster {
        let short = Double(across) * 72 / dotsPerInch, long = Double(along) * 72 / dotsPerInch
        let paper = card.width >= card.height ? CGSize(width: long, height: short) : CGSize(width: short, height: long)
        return CardRaster(card: card, paper: paper, dotsPerInch: dotsPerInch)
    }

    /// The panels it's printed with, in the ribbon's order: the printer's letter for each, how many levels a dot has, and its dots.
    private(set) var bitmaps: [(panel: String, levels: Int, dots: Data)] = []

    /// `isTurnedOver` is for a back that prints after its front, once the printer has turned the card.
    init(_ panels: CardPanels, of side: SideKind, isTurnedOver: Bool, plan: CardPlan, tone: EvolisTone) throws {
        let isLandscape = panels.color.width > panels.color.height, orientation: Orientation = isLandscape ? .landscape : .portrait
        let (width, height) = isLandscape ? (Self.along, Self.across) : (Self.across, Self.along)
        func dots(of picture: CGImage?) throws -> PanelDots? {
            guard let picture else { return nil }
            guard picture.width == width, picture.height == height, let dots = PanelDots(picture) else { throw DirectError.wrongDots }
            return dots
        }
        func turned(_ dots: PanelDots) -> PanelDots { dots.turned(quarters: isLandscape ? 1 : isTurnedOver ? 2 : 0) }

        guard panels.color.width == width, panels.color.height == height, let bare = PanelDots(width: width, height: height) else { throw DirectError.wrongDots }
        let printed = plan.panels(on: side)
        let resin = printed.contains(.resinBlack) ? turned(try dots(of: panels.others[.resinBlack]) ?? bare) : nil
        if printed.contains(.color) {
            guard let dyes = PanelDots.dyes(of: panels.color) else { throw DirectError.wrongDots }
            // Resin by itself has nothing under it.
            let alone = plan.black == .resinOnly ? resin : nil
            for (panel, dye, levels) in [("y", dyes.yellow, tone.yellow), ("m", dyes.magenta, tone.magenta), ("c", dyes.cyan, tone.cyan)] {
                bitmaps.append((panel, 128, Self.packed(turned(dye), levels: levels, bareUnder: alone)))
            }
        }
        if let resin { bitmaps.append(("k", 2, resin.bits)) }
        if printed.contains(.overlay) {
            let gaps = plan.gaps(on: side).compactMap { Self.frame(of: $0, orientation: orientation, side: side) }
            bitmaps.append(("o", 2, turned(try Self.coat(dots(of: panels.others[.overlay]), width: width, height: height, gaps: gaps)).bits))
        }
    }

    // MARK: Dots

    /// Seven bits a dot, one after another from the highest: eight dots in seven bytes.
    static func packed(_ dots: PanelDots, levels: [UInt8], bareUnder resin: PanelDots? = nil) -> Data {
        guard levels.count == 256, dots.width.isMultiple(of: 8), resin.map({ $0.values.count == dots.values.count }) ?? true else { return Data() }
        var packed = Data(count: dots.values.count / 8 * 7)
        packed.withUnsafeMutableBytes { packed in
            dots.values.withUnsafeBufferPointer { values in
                levels.withUnsafeBufferPointer { levels in
                    var from = 0, to = 0
                    while from < values.count {
                        var eight: UInt64 = 0
                        for index in from..<from + 8 { eight = eight << 7 | UInt64(levels[Int(values[index])] & 0x7F) }
                        for byte in 0..<7 { packed[to + byte] = UInt8(truncatingIfNeeded: eight >> UInt64(48 - byte * 8)) }
                        from += 8
                        to += 7
                    }
                }
            }
            // Resin is only ever there or not. There's little of it, so its dots are cleared one by one.
            guard let resin else { return }
            for (index, ink) in resin.values.enumerated() where ink >= 128 {
                let bit = index * 7
                for place in bit..<bit + 7 { packed[place / 8] &= ~(0x80 >> UInt8(place % 8)) }
            }
        }
        return packed
    }

    /// Where the clear coat goes: what's drawn for it, or all of the card and past its edges, less the gaps.
    private static func coat(_ art: PanelDots?, width: Int, height: Int, gaps: [CGRect]) throws -> PanelDots {
        var values = art?.values ?? [UInt8](repeating: 255, count: width * height)
        for gap in gaps {
            let columns = max(Int(gap.minX), 0)..<min(Int(gap.maxX), width), rows = max(Int(gap.minY), 0)..<min(Int(gap.maxY), height)
            for y in rows { for x in columns { values[y * width + x] = 0 } }
        }
        guard let coat = PanelDots(width: width, height: height, values: values) else { throw DirectError.wrongDots }
        return coat
    }

    /// The dots a gap takes up, whole ones, on a side as it's designed. One that reaches the card's edge goes on past it, so a card that's
    /// a little to one side has no thin line of coat there.
    static func frame(of gap: CoatGap, orientation: Orientation, side: SideKind) -> CGRect? {
        let stock = CardStock.cr80, size = stock.size(in: orientation), raster = raster(for: size)
        let sheet = CGRect(x: 0, y: 0, width: raster.width, height: raster.height), kind: ZoneKind
        switch gap {
        case .everything: return sheet
        case .magneticStripe: kind = .magneticStripe
        case .chip: kind = .contactChip
        }
        guard let zone = ZoneGeometry.standardRect(for: kind, stock: stock, orientation: orientation, side: side) else { return nil }
        let slack = 0.01, scale = dotsPerInch / Units.millimetersPerInch
        let left = zone.minX <= slack ? 0 : ((zone.minX + raster.origin.x) * scale).rounded(.down)
        let top = zone.minY <= slack ? 0 : ((zone.minY + raster.origin.y) * scale).rounded(.down)
        let right = zone.maxX >= size.width - slack ? sheet.maxX : ((zone.maxX + raster.origin.x) * scale).rounded(.up)
        let bottom = zone.maxY >= size.height - slack ? sheet.maxY : ((zone.maxY + raster.origin.y) * scale).rounded(.up)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}
