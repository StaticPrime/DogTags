import CoreGraphics
import Foundation

/// A card that shows what a printer does: its edges, colors, blacks, finest lines and smallest text, with nothing on it that
/// needs a record.
///
/// It's made of ordinary layers, so it prints, previews and saves like any badge. Its steps of color and gray are the one thing out of
/// the ordinary: they reach the printer exactly as they're labeled, where any other layer's dark shades are kept off the resin
/// panel. That way the card itself shows which shades the driver takes for resin.
public enum TestCard {
    /// The card to print for a printer: its name and settings, rulers from each edge, color steps, dark steps around the resin
    /// threshold, black text and bars in resin and in color, and lines and type of falling size. Two sides when the printer does both.
    public static func design(for profile: PrinterProfile, choices: PrinterChoices, stock: CardStock = .cr80) -> BadgeDesign {
        design(for: profile, choices: choices, plan: profile.plan(for: choices), stock: stock)
    }

    static func design(for profile: PrinterProfile, choices: PrinterChoices, plan: CardPlan?, stock: CardStock) -> BadgeDesign {
        let model = profile.match?.model
        let plan = plan ?? CardPlan(dotsPerInch: model?.dotsPerInch ?? 300)
        let name = [profile.name, model?.name].compactMap(\.self).first { !$0.trimmed.isEmpty } ?? "Printer"
        var front = TestCardSide(size: stock.size(in: .landscape), plan: plan)
        var design = BadgeDesign(stock: stock, orientation: .landscape)
        design.front = front.side(title: name, details: settings(of: profile, choices: choices, dotsPerInch: plan.dotsPerInch))
        if profile.printsBothSides(with: choices) {
            front.isBack = true
            design.back = front.side(title: "Back", details: "This edge and the front’s top edge should be the same one.")
        }
        return design
    }

    /// The choices a card is printed with, in words: "Ribbon: Color, black and clear coat (YMCKO) · Quality: Best · 300 dots to the inch".
    /// Only those that are sent, or the driver's defaults for the others, and the back's only when it's printed too.
    static func settings(of profile: PrinterProfile, choices: PrinterChoices, dotsPerInch: Double) -> String {
        let hasBack = profile.printsBothSides(with: choices)
        var parts = profile.settings.compactMap { setting -> String? in
            let choice: DriverChoice? = switch setting.role {
            case .track1, .track2, .track3: nil
            case .backCoat: hasBack ? profile.choice(.backCoat, in: choices) : nil
            case .backColors: hasBack ? profile.backColors(in: choices) : nil
            default: profile.choice(setting.role, in: choices)
            }
            return choice.map { "\(setting.role.title): \($0.title)" }
        }
        if parts.isEmpty { parts = ["The driver’s own settings"] }
        if let dots = Int(exactly: dotsPerInch.rounded()) { parts.append("\(dots) dots to the inch") }
        return parts.joined(separator: " · ")
    }

    // MARK: Exact shades

    /// The first half of the ids that a test card's steps have, wherever it's saved and opened again.
    private static let mark: [UInt8] = [0x7E, 0x57, 0xCA, 0x4D, 0x00, 0x00, 0x40, 0x00]

    static func exactID(_ number: Int, isBack: Bool) -> LayerID {
        UUID(uuid: (mark[0], mark[1], mark[2], mark[3], mark[4], mark[5], mark[6], mark[7], 0x80, isBack ? 1 : 0, 0, 0, 0, 0,
                    UInt8(truncatingIfNeeded: number >> 8), UInt8(truncatingIfNeeded: number)))
    }

    /// Whether a layer is one of a test card's steps, whose dark shades are to reach the driver as they are.
    static func isExact(_ layer: Layer) -> Bool {
        layer.shape != nil && layer.channel == .color && !layer.isHidden && withUnsafeBytes(of: layer.id.uuid) { $0.prefix(mark.count).elementsEqual(mark) }
    }
}

/// Lays out a side of the test card.
struct TestCardSide {
    private typealias P = TemplateParts

    let size: CGSize
    let plan: CardPlan
    var isBack = false
    private var steps = 0

    init(size: CGSize, plan: CardPlan) {
        self.size = size
        self.plan = plan
    }

    /// One of the printer's dots, in millimeters.
    private var dot: Double {
        let dots = plan.dotsPerInch
        return Units.millimetersPerInch / (dots.isFinite && dots > 0 ? dots : 300)
    }

    /// Room at the left and right for the rulers there, and above and below for corners and bare edges.
    private static let sides = 6.6, ends = 3.4
    /// How far in the rulers read, and how wide the ones at the top and bottom are.
    private static let reach = 5, rulerWidth = 5.0
    /// The type sizes shown.
    private static let sizes = [4.0, 5, 6, 7, 8]

    mutating func side(title: String, details: String) -> CardSide {
        steps = 0
        let area = CGRect(x: Self.sides, y: Self.ends, width: size.width - Self.sides * 2, height: size.height - Self.ends * 2)
        // What the smallest card has room for; a larger one gets taller steps and bars, and then more air.
        let heights = [6.2, 9.6, 9.4, 6.6], least = heights.reduce(0, +)
        let extra = max(area.height - least, 0)
        let stretch = min(extra * 0.3, 10), gap = min((extra - stretch * 2) / 3, 5)
        var y = area.minY + (extra - stretch * 2 - gap * 3) / 2
        func row(_ height: Double) -> CGRect {
            defer { y += height + gap }
            return CGRect(x: area.minX, y: y, width: area.width, height: height)
        }
        // The rulers at the top and bottom are at the right, past the ends of the first and last rows.
        let short = Self.rulerWidth + 3
        var layers = heading(title, details, in: row(heights[0]).trimmed(right: short))
        let shades = row(heights[1] + stretch), blacks = row(heights[2] + stretch), type = row(heights[3]).trimmed(right: short)
        layers.append(colors(in: shades.part(0, 0.44)))
        layers.append(grays(in: shades.part(0.48, 1)))
        layers.append(sample("Resin Black", channel: .resinBlack, in: blacks.part(0, 0.27)))
        layers.append(sample("Color Black", channel: .color, in: blacks.part(0.30, 0.57)))
        layers.append(lines(in: blacks.part(0.61, 1)))
        layers.append(self.type(in: type))
        layers.append(rulers(topAt: area.maxX - Self.rulerWidth))
        return CardSide(layers: layers)
    }

    // MARK: Words

    private func label(_ string: String, _ frame: CGRect, size: Double = 4.5, bold: Bool = false, alignment: TextAlignment = .left,
                       vertical: VerticalAlignment = .middle, channel: PrintChannel = .resinBlack) -> Layer {
        let font = bold ? P.font("HelveticaNeue-Bold", "Helvetica Neue", size) : P.font("HelveticaNeue-Medium", "Helvetica Neue", size)
        var layer = P.text(string, string, frame, font: font, color: .black, alignment: alignment, vertical: vertical, channel: channel)
        layer.text?.minimumFontSize = min(4, size)
        return layer
    }

    private func heading(_ title: String, _ details: String, in frame: CGRect) -> [Layer] {
        [label(title, CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 3), size: 7, bold: true),
         label(details, CGRect(x: frame.minX, y: frame.minY + 2.9, width: frame.width, height: 3.3), size: 4.5, vertical: .top)]
    }

    // MARK: Colors

    private mutating func step(_ name: String, _ color: RGBAColor, _ frame: CGRect) -> Layer {
        steps += 1
        var layer = P.shape(name, .rectangle, onDots(frame), fill: .solid(color))
        layer.id = TestCard.exactID(steps, isBack: isBack)
        return layer
    }

    private mutating func colors(in frame: CGRect) -> Layer {
        let inks: [(String, RGBAColor)] = [
            // The longest name first, where there's room at its left, and the others with short ones beside long ones.
            ("Magenta", RGBAColor(red: 1, green: 0, blue: 1)), ("Red", RGBAColor(red: 1, green: 0, blue: 0)), ("Yellow", RGBAColor(red: 1, green: 1, blue: 0)),
            ("Cyan", RGBAColor(red: 0, green: 1, blue: 1)), ("Green", RGBAColor(red: 0, green: 1, blue: 0)), ("Blue", RGBAColor(red: 0, green: 0, blue: 1)),
        ]
        let strengths = [1.0, 0.6, 0.3]
        let grid = CGRect(x: frame.minX + 4.4, y: frame.minY + 1.8, width: frame.width - 4.4, height: frame.height - 1.8)
        let width = grid.width / Double(inks.count), height = grid.height / Double(strengths.count)
        var layers: [Layer] = []
        for (row, strength) in strengths.enumerated() {
            layers.append(label("\(Int(strength * 100))%", CGRect(x: frame.minX, y: grid.minY + Double(row) * height, width: 4.1, height: height), size: 4.2,
                                alignment: .right))
        }
        for (column, ink) in inks.enumerated() {
            let x = grid.minX + Double(column) * width
            layers.append(label(ink.0, CGRect(x: x - (column == 0 ? 1.8 : 1), y: frame.minY, width: width + 2, height: 1.7), size: 4.2, alignment: .center))
            for (row, strength) in strengths.enumerated() {
                func tint(_ value: Double) -> Double { 1 - (1 - value) * strength }
                let color = RGBAColor(red: tint(ink.1.red), green: tint(ink.1.green), blue: tint(ink.1.blue))
                layers.append(step("\(ink.0) \(Int(strength * 100))%", color, CGRect(x: x, y: grid.minY + Double(row) * height, width: width, height: height)))
            }
        }
        return P.group("Colors", layers)
    }

    /// Shades of gray, and under them dark ones on both sides of what the driver takes for resin.
    private mutating func grays(in frame: CGRect) -> Layer {
        let caption = 1.9, height = (frame.height - caption) / 2
        var layers = row([88, 112, 136, 160, 184, 208, 232], name: "Gray", in: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: height))
        layers += row(darkShades, name: "Dark", in: CGRect(x: frame.minX, y: frame.minY + height, width: frame.width, height: height))
        layers.append(label(rule, CGRect(x: frame.minX, y: frame.maxY - caption, width: frame.width, height: caption), size: 4.2))
        return P.group("Grays", layers)
    }

    private mutating func row(_ values: [Int], name: String, in frame: CGRect) -> [Layer] {
        let width = frame.width / Double(values.count), text = 1.7
        return values.enumerated().flatMap { index, value -> [Layer] in
            let x = frame.minX + Double(index) * width
            return [label("\(value)", CGRect(x: x, y: frame.minY, width: width, height: text), size: 4.2, alignment: .center),
                    step("\(name) \(value)", RGBAColor(white: Double(value) / 255), CGRect(x: x, y: frame.minY + text, width: width, height: frame.height - text - 0.3))]
        }
    }

    /// What becomes of the dark shades on this side, by its panels.
    private var rule: String {
        guard let resin = RibbonUse(plan, side: isBack ? .back : .front).resin else { return "None of these should be resin black." }
        // A driver of DogTags' own takes nothing for resin by itself.
        if plan.shapes != nil { return resin == .resin(everything: true) ? "From 127 down, these should be solid\(plan.ink == nil ? " black" : "")." : "None of these should be resin black." }
        guard let threshold = plan.resin?.threshold else { return "The ones in solid black are resin." }
        // Black alone is solid from half dark on, and dots for anything lighter.
        return resin == .resin(everything: true) ? "From 127 down, these should be solid black." : "From \(threshold) down, these should be resin black."
    }

    /// Seven shades, darkest first: black, some that are to be resin, and from just past the threshold on, some that aren't. When
    /// it isn't known, they're spread out to find it.
    var darkShades: [Int] {
        guard let threshold = plan.resin?.threshold else { return [0, 10, 20, 30, 45, 60, 80] }
        var shades: [Int] = []
        for value in [0, threshold / 2, threshold - 5, threshold, threshold + 1, threshold + 5, threshold + 15] {
            // Close to black there aren't as many below the threshold, so the ones after it move up.
            shades.append(min(max(value, (shades.last ?? -1) + 1), 255))
        }
        return shades
    }

    // MARK: Blacks

    /// The same black text and bars for each way of printing them.
    private func sample(_ name: String, channel: PrintChannel, in frame: CGRect) -> Layer {
        let code = BarcodeContent(symbology: .code128, value: "123456789012", background: nil, showsText: false, includesQuietZone: false)
        let bars = CGRect(x: frame.minX, y: frame.minY + 3.2, width: frame.width, height: frame.height - 3.2)
        return P.group(name, [
            label(name, CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 3), size: 7, alignment: .center, channel: channel),
            Layer(name: "Barcode", content: .barcode(code), placement: Placement(frame: bars), channel: channel),
        ])
    }

    /// Three lines each of one to four dots, with gaps as wide, down the card and across it.
    private func lines(in frame: CGRect) -> Layer {
        let gap = 1.6, cell = (frame.width - gap) / 8, text = 1.8
        var layers = [label("Lines of 1 to 4 dots", CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: text), size: 4.2)]
        let top = frame.minY + text * 2, length = frame.height - text * 2
        for dots in 1...4 {
            let width = Double(dots) * dot
            let down = CGRect(x: frame.minX + Double(dots - 1) * cell, y: top, width: cell, height: length)
            let across = down.offsetBy(dx: cell * 4 + gap, dy: 0)
            for cell in [down, across] { layers.append(label("\(dots)", CGRect(x: cell.minX, y: top - text, width: cell.width - 0.6, height: text), size: 4.2)) }
            for index in 0..<3 {
                let offset = Double(index * 2) * width
                layers.append(line("\(dots) Down", CGRect(x: down.minX + offset, y: down.minY, width: width, height: length)))
                layers.append(line("\(dots) Across", CGRect(x: across.minX, y: across.minY + offset, width: cell - 0.6, height: width)))
            }
        }
        return P.group("Lines", layers)
    }

    /// A line in resin black, its edges on dots.
    private func line(_ name: String, _ frame: CGRect) -> Layer {
        var layer = P.shape(name, .rectangle, onDots(frame), fill: .solid(.black))
        layer.channel = .resinBlack
        return layer
    }

    private func type(in frame: CGRect) -> Layer {
        // Two rows, each text as wide as it's large.
        let rows = [Array(Self.sizes.prefix(3)), Array(Self.sizes.dropFirst(3))]
        var layers: [Layer] = [], y = frame.minY
        for row in rows {
            // All on one baseline: what's under it is about a fifth of the type's size.
            let total = row.reduce(0, +), largest = row.max() ?? 0, height = Units.millimeters(fromPoints: largest * 1.25)
            var x = frame.minX
            for size in row {
                let width = frame.width * size / total, below = Units.millimeters(fromPoints: (largest - size) * 0.21)
                layers.append(label("\(Int(size)) pt Quick fox 0123", CGRect(x: x, y: y, width: width, height: height - below), size: size, vertical: .bottom))
                x += width
            }
            y += height
        }
        return P.group("Type", layers)
    }

    // MARK: Rulers

    /// A line at each millimeter in from the middle of each edge, or for the top and bottom, from `topAt` on. The first one that's
    /// there shows how much of the edge the printer leaves bare.
    private func rulers(topAt x: Double) -> Layer {
        var layers: [Layer] = []
        let width = dot * 2, middle = size.height / 2
        for millimeter in 1...Self.reach {
            let isNumbered = millimeter % 2 == 1, length = isNumbered ? 2.4 : 1.6, inward = Double(millimeter)
            layers.append(line("Left \(millimeter)", CGRect(x: inward, y: middle - 2, width: width, height: length)))
            layers.append(line("Right \(millimeter)", CGRect(x: size.width - inward - width, y: middle - 2, width: width, height: length)))
            layers.append(line("Top \(millimeter)", CGRect(x: x, y: inward, width: length, height: width)))
            layers.append(line("Bottom \(millimeter)", CGRect(x: x, y: size.height - inward - width, width: length, height: width)))
            guard isNumbered else { continue }
            func number(centeredOn point: CGPoint) -> Layer {
                label("\(millimeter)", CGRect(x: point.x - 0.9, y: point.y - 0.9, width: 1.8, height: 1.8), size: 4, alignment: .center)
            }
            layers.append(number(centeredOn: CGPoint(x: inward + width / 2, y: middle + 1.5)))
            layers.append(number(centeredOn: CGPoint(x: size.width - inward - width / 2, y: middle + 1.5)))
            layers.append(number(centeredOn: CGPoint(x: x + 3.4, y: inward + width / 2)))
            layers.append(number(centeredOn: CGPoint(x: x + 3.4, y: size.height - inward - width / 2)))
        }
        return P.group("Rulers in Millimeters", layers)
    }

    /// A frame with its edges moved to the nearest of the printer's dots, which start at the card's corner; at least one dot each way.
    private func onDots(_ frame: CGRect) -> CGRect {
        func dots(_ value: Double) -> Double { (value / dot).rounded() }
        let x = dots(frame.minX), y = dots(frame.minY)
        return CGRect(x: x * dot, y: y * dot, width: max(dots(frame.maxX) - x, 1) * dot, height: max(dots(frame.maxY) - y, 1) * dot)
    }
}

private extension CGRect {
    /// Part of the way across, from 0 to 1.
    func part(_ start: Double, _ end: Double) -> CGRect { CGRect(x: minX + width * start, y: minY, width: width * (end - start), height: height) }
    func trimmed(right: Double) -> CGRect { CGRect(x: minX, y: minY, width: width - right, height: height) }
}
