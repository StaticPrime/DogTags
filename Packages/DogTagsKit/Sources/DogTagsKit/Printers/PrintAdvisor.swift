import CoreGraphics
import Foundation

extension BadgeDesign {
    /// What to know before printing the design on a printer, each thing once.
    ///
    /// Give it a badge merged with a record to leave out what that person's doesn't show. In a design that isn't, a layer with a rule
    /// is looked at like any other: it shows for someone. A printer that isn't known gets only what's true of all of them. Signed codes are
    /// made with the keys in `keyring`.
    public func advice(for profile: PrinterProfile, choices: PrinterChoices, sides: [SideKind]? = nil, keyring: SigningKeyring = .shared) -> [PrintAdvice] {
        // Of a printer whose driver says nothing about sides, it isn't said that it can't turn cards over.
        advice(for: profile, plan: profile.plan(for: choices, sides: sides ?? self.sides),
               turnsCards: profile.printsBothSides(with: choices) || !profile.knowsHowSidesPrint, sides: sides, keyring: keyring)
    }

    /// The codes to be signed that would be left empty on the design as it is, printed or exported on any printer, because they can't be
    /// signed or don't fit in their kind of code once they are; none when all is well. For a badge with people in it, `problems(for:)` says it
    /// of each of them.
    public func unsignedCodes(on sides: [SideKind]? = nil, keyring: SigningKeyring = .shared) -> [PrintAdvice] {
        PrintAdvisor(design: self, profile: PrinterProfile(name: ""), plan: nil, turnsCards: true, sides: self.sides.filter { sides?.contains($0) ?? true },
                     keyring: keyring).unsignedCodes
    }

    func advice(for profile: PrinterProfile, plan: CardPlan?, turnsCards: Bool, sides: [SideKind]? = nil, keyring: SigningKeyring = .shared) -> [PrintAdvice] {
        PrintAdvisor(design: self, profile: profile, plan: plan, turnsCards: turnsCards, sides: self.sides.filter { sides?.contains($0) ?? true },
                     keyring: keyring).all
    }
}

/// Looks through a design for what a printer will do differently from the screen.
struct PrintAdvisor {
    let design: BadgeDesign
    let profile: PrinterProfile
    let plan: CardPlan?
    /// Whether the printer turns cards over by itself.
    let turnsCards: Bool
    let sides: [SideKind]
    var keyring = SigningKeyring.shared

    /// A layer that isn't a group, as it's printed.
    private struct Part {
        var layer: Layer
        /// The panel it's for, its own or a group's, and the layer that says so.
        var use: RenderChannel
        var owner: Layer
        /// Where it paints on the card.
        var box: CGRect
        /// Whether neither it nor a group it's in is faded.
        var isSolid: Bool
        /// Whether it prints on a panel of its own: the clear coat, with a driver of DogTags' own that can shape it.
        var isReached = false
        var isPrinted: Bool { !use.channel.isSpecial || use.fallback == .printInColor || isReached }
        var isResin: Bool { use.channel == .resinBlack }
        /// Whether it's something to read or recognize, and not decoration.
        var isContent: Bool { layer.kind == .text || layer.kind == .barcode || layer.kind == .placeholder || layer.kind == .image }
    }

    var all: [PrintAdvice] {
        [cardSize, turning, stripe].compactMap(\.self) + sides.flatMap { side in
            let parts = parts(of: side), printed = parts.filter(\.isPrinted), inked = printed.filter { !$0.isReached }
            var advice = special(parts, side)
            advice += ribbon(inked, side)
            advice += coat(printed, side)
            advice += zones(printed, side)
            advice += unsigned(printed, side)
            advice += [fine(printed, side)].compactMap(\.self)
            advice += microtext(printed, side)
            advice += [edge(printed, side), black(inked, side)].compactMap(\.self)
            return advice
        }
    }

    // MARK: The card

    private var cardSize: PrintAdvice? {
        guard let model = profile.match?.model, !model.cards.isEmpty else { return nil }
        let known = model.cards.compactMap(CardStock.standard(id:))
        let fits = model.cards.contains(design.stock.id) || known.contains {
            // A size someone typed in, or a shop's own, can be the same card.
            abs($0.width - design.stock.width) <= 0.6 && abs($0.height - design.stock.height) <= 0.6
        }
        guard !fits else { return nil }
        func short(_ name: String) -> String { name.components(separatedBy: " (").first ?? name }
        let taken = model.cards.map { id in CardStock.standard(id: id).map { short($0.name) } ?? id.uppercased() }
        let size = design.stock, isNamed = !size.isCustom && !size.name.trimmed.isEmpty
        let own = isNamed ? size.name.shortened(to: 40)
            : "\(LengthUnit.millimeters.format(size.width, withSymbol: false)) × \(LengthUnit.millimeters.format(size.height))"
        return PrintAdvice(kind: .cardSize, message: "This printer takes \(Self.list(taken)) cards, and the badge is made for \(own), so it won’t fit.")
    }

    private var turning: PrintAdvice? {
        guard profile.isCardPrinter, !turnsCards, sides.contains(.front), sides.contains(.back), !isBlank(.back) else { return nil }
        return PrintAdvice(side: .back, kind: .needsTurning,
                           message: "This printer doesn’t turn cards over. The backs print in a second pass, once the cards are put back in turned over.")
    }

    private var stripe: PrintAdvice? {
        guard let stripe = design.stripe, !stripe.isEmpty else { return nil }
        // One the catalog's driver can write isn't sent through another driver.
        let missing = StripeTrack.allCases.filter { !stripe[$0].isEmpty && !profile.writes($0) }
        guard !missing.isEmpty else { return nil }
        let used = StripeTrack.allCases.filter { !stripe[$0].isEmpty }
        let what = missing == used ? "The magnetic stripe’s data" : Self.list(missing.map(\.title)) + " of the magnetic stripe"
        return PrintAdvice(kind: .stripeNotWritten, message: "\(what) won’t be written: DogTags has no way to with this printer. The card prints without it.")
    }

    // MARK: Panels

    private func special(_ parts: [Part], _ side: SideKind) -> [PrintAdvice] {
        var seen = Set<LayerID>()
        return parts.filter { $0.use.channel.isSpecial && !$0.isReached && seen.insert($0.owner.id).inserted }.map { part in
            let name = Self.name(part.owner), leaves = part.use.fallback == .leaveOut
            let end = leaves ? "so it’s left out." : "so it prints in color."
            let message = switch part.use.channel {
            case .overlayMask where plan?.shapes?.contains(.overlay) == true:
                "\(name) is for the clear coat, which \(plan?.gaps(on: side).contains(.everything) == true ? "is turned off" : "the ribbon doesn’t have"), \(end)"
            case .overlayMask: "\(name) is for the clear coat, which this printer can’t be told to shape, \(end)"
            case .metallic: "\(name) is for a metallic panel, which this printer can’t print, \(end)"
            default: "\(name) is for a UV panel, which this printer can’t print, \(end)"
            }
            return PrintAdvice(side: side, layer: part.owner.id, kind: .panelNotReached(part.use.channel, part.use.fallback), message: message)
        }
    }

    /// The panels a side is printed with. A printer that doesn't turn cards over prints both sides as fronts, though with a driver of DogTags'
    /// own, each with the clear coat chosen for it.
    private func ribbon(for side: SideKind) -> Set<Panel>? {
        plan.map { turnsCards || $0.shapes != nil ? $0.panels(on: side) : $0.front }
    }

    private func ribbon(_ parts: [Part], _ side: SideKind) -> [PrintAdvice] {
        guard let ribbon = ribbon(for: side), !isBlank(side) else { return [] }
        let title = side.title.lowercased()
        guard !ribbon.isDisjoint(with: [.color, .dyeBlack, .resinBlack]) else {
            return [PrintAdvice(side: side, kind: .ribbonLacks(.color), message: "The ribbon has no panel to print the \(title) with.")]
        }
        var advice: [PrintAdvice] = []
        let isDyed = ribbon.contains(.color) || ribbon.contains(.dyeBlack)
        if !ribbon.contains(.color) {
            // Nothing keeps its color in a ribbon's that isn't black.
            let ink = isDyed ? nil : plan?.ink
            let changed = parts.filter { part in
                guard ink == nil else { return !Self.isBare(part.layer) }
                guard !part.isResin else { return false }
                return Self.colors(of: part.layer)?.contains { !Self.isKept($0, inGray: isDyed) } ?? true
            }
            let isBackgroundChanged = Self.colors(of: design[side].background).contains { !Self.isKept($0, inGray: isDyed) }
            if let ink, isBackgroundChanged || !changed.isEmpty {
                advice.append(PrintAdvice(side: side, layer: isBackgroundChanged ? nil : changed.first?.owner.id, kind: .ribbonLacks(.color),
                                          message: "The ribbon has one color, so the \(title) prints in that alone, with light colors and pictures made of dots."
                                              + (RenderInk.isPaper(ink) ? " White can’t be seen on a white card." : "")))
            } else if isBackgroundChanged || !changed.isEmpty {
                let how = isDyed ? "in shades of gray" : "in black alone, with light colors and pictures made of dots"
                advice.append(PrintAdvice(side: side, layer: isBackgroundChanged ? nil : changed.first?.owner.id, kind: .ribbonLacks(.color),
                                          message: "The ribbon has no color, so the \(title) prints \(how)."))
            }
        }
        let resin = parts.filter(\.isResin).map(\.layer)
        if isDyed, !ribbon.contains(.resinBlack), let first = resin.first {
            let it = resin.count == 1 ? "it prints" : "they print"
            let how = ribbon.contains(.color) ? "with the colors: softer, and a brownish black" : "in dye: a little softer"
            // The ribbon can have it and the printer be set not to use it.
            let why = plan?.black == .color ? "but black is set to print in color" : "which the ribbon doesn’t have"
            advice.append(PrintAdvice(side: side, layer: first.id, kind: .ribbonLacks(.resinBlack),
                                      message: "\(Self.names(resin)) \(resin.count == 1 ? "is" : "are") for resin black, \(why), so \(it) \(how)."))
        }
        if isDyed, !ribbon.contains(.overlay), profile.match?.model?.method == .dyeSublimation {
            advice.append(PrintAdvice(side: side, kind: .ribbonLacks(.overlay),
                                      message: "The \(title) gets no clear coat, so its colors can fade and rub off."))
        }
        return advice
    }

    /// What a clear coat that's in the shape of some layers leaves without one.
    private func coat(_ parts: [Part], _ side: SideKind) -> [PrintAdvice] {
        let shaped = parts.filter { $0.isReached && $0.use.channel == .overlayMask && !Self.isBare($0.layer) }
        guard let first = shaped.first, profile.match?.model?.method == .dyeSublimation, let ribbon = ribbon(for: side), !ribbon.isDisjoint(with: [.color, .dyeBlack]),
              !shaped.contains(where: coversCard) else { return [] }
        var seen = Set<LayerID>()
        let layers = shaped.map(\.owner).filter { seen.insert($0.id).inserted }
        return [PrintAdvice(side: side, layer: first.owner.id, kind: .coatOnlyThere,
                            message: "The clear coat goes only where \(Self.names(layers)) \(layers.count == 1 ? "marks" : "mark") it. Colors on the rest of the \(side.title.lowercased()) get none, so they can fade and rub off.")]
    }

    /// Whether a part is a plain shape over all of the card.
    private func coversCard(_ part: Part) -> Bool {
        guard let shape = part.layer.shape, shape.kind == .rectangle || shape.kind == .roundedRectangle, part.isSolid, part.layer.placement.rotation == 0,
              case let .solid(color) = shape.fill, RenderInk.isOpaque(color.alpha), !RenderInk.isBare(color) else { return false }
        return part.box.insetBy(dx: -1, dy: -1).contains(design.bounds)
    }

    /// The colors a layer is made of; nil when they can't be told, as in a picture.
    private static func colors(of layer: Layer) -> [RGBAColor]? {
        switch layer.content {
        case let .text(text): [text.color] + (text.outline.map { [$0.color] } ?? [])
        case let .shape(shape): colors(of: shape.fill) + (shape.stroke.map { [$0.color] } ?? [])
        case let .barcode(barcode): [barcode.color] + (barcode.background.map { [$0] } ?? [])
        case .image, .placeholder: nil
        case let .pattern(pattern): colors(of: pattern.ink)
        case let .microtext(microtext): [microtext.color]
        case .group: []
        }
    }

    private static func colors(of fill: Fill) -> [RGBAColor] {
        if case let .solid(color) = fill { return [color] }
        if case let .iridescent(iridescence) = fill { return [iridescence.representativeColor] }
        return fill.gradient?.stops.map(\.color) ?? []
    }

    /// Whether a color comes out as it looks without color on the ribbon: any gray in dye, only black and white in resin.
    private static func isKept(_ color: RGBAColor, inGray: Bool) -> Bool {
        guard color.alpha > 0 else { return true }
        let most = max(color.red, color.green, color.blue), least = min(color.red, color.green, color.blue)
        return inGray ? most - least < 0.05 : most < 0.15 && color.alpha == 1 || least > 0.97
    }

    // MARK: Zones

    private func zones(_ parts: [Part], _ side: SideKind) -> [PrintAdvice] {
        var seen = Set<ZoneKind>()
        return design[side].zones.compactMap { zone in
            guard [.magneticStripe, .magneticStripeTwoTrack, .contactChip, .slotPunch].contains(zone.kind), seen.insert(zone.kind).inserted,
                  let place = ZoneGeometry.rect(for: zone, in: design, side: side) else { return nil }
            let over = parts.filter { part in
                let shared = part.box.intersection(place)
                return !shared.isNull && shared.width > 0.2 && shared.height > 0.2 && !Self.isBare(part.layer)
            }
            if zone.kind == .slotPunch {
                // Nobody minds a hole in a band of color.
                let lost = over.filter { $0.isContent && !isBackdrop($0, for: place) }.map(\.layer)
                guard let first = lost.first else { return nil }
                return PrintAdvice(side: side, layer: first.id, kind: .coversZone(zone.kind),
                                   message: "\(Self.names(lost)) \(lost.count == 1 ? "is" : "are") where the slot is punched.")
            }
            // A driver that can leave the clear coat off it still prints the colors there.
            let isLeftBare = plan?.gaps(on: side).contains(zone.kind == .contactChip ? .chip : .magneticStripe) == true
            let covering = over.filter { !($0.isReached && isLeftBare) }.map(\.layer), isUnderBackground = Self.colors(of: design[side].background).contains { !RenderInk.isBare($0) }
            guard isUnderBackground || !covering.isEmpty else { return nil }
            let subject = isUnderBackground ? "The \(side.title.lowercased())’s background" : Self.names(covering)
            let verb = isUnderBackground || covering.count == 1 ? "covers" : "cover"
            let object = zone.kind == .contactChip ? "the chip, whose contacts have to stay clean" : "the magnetic stripe, which has to stay clean to be read"
            return PrintAdvice(side: side, layer: isUnderBackground ? nil : covering.first?.id, kind: .coversZone(zone.kind), message: "\(subject) \(verb) \(object).")
        }
    }

    /// Whether a layer is a background for a place on the card: a shape or a picture that runs right across the card there, or
    /// covers all of the place.
    private func isBackdrop(_ part: Part, for place: CGRect) -> Bool {
        guard part.layer.kind == .shape || part.layer.kind == .image else { return false }
        let box = part.box.insetBy(dx: -0.3, dy: -0.3), card = design.bounds
        return box.contains(place) || box.minX <= card.minX && box.maxX >= card.maxX || box.minY <= card.minY && box.maxY >= card.maxY
    }

    /// Whether a layer puts nothing on the card where it is: a white box.
    private static func isBare(_ layer: Layer) -> Bool { colors(of: layer)?.allSatisfy(RenderInk.isBare) ?? false }

    // MARK: Signed codes

    var unsignedCodes: [PrintAdvice] { sides.flatMap { side in unsigned(parts(of: side).filter(\.isPrinted), side) } }

    /// The codes to be signed whose places are left empty, because they can't be or because there's no code for what they'd hold once they
    /// are. It's the code that's printed that is asked for, so what's said is what happens.
    private func unsigned(_ parts: [Part], _ side: SideKind) -> [PrintAdvice] {
        parts.compactMap { part in
            guard let barcode = part.layer.barcode, let signing = barcode.signing,
                  case let .failure(error) = RenderBarcodes.printedCode(of: barcode, keyring: keyring) else { return nil }
            let name = Self.name(part.layer), message = switch error {
            case .empty: "\(name) has no value, so its place is left empty."
            case .cannotSign(.noExpiry) where signing.expiry == nil:
                "\(name) can’t be signed, so its place is left empty. The day it expires comes from a person’s record, and the design by itself has none."
            case let .cannotSign(problem): "\(name) can’t be signed, so its place is left empty. \(error.localizedDescription) \(problem.remedy)"
            default: "\(name) can’t be made, so its place is left empty. \(error.localizedDescription)"
            }
            return PrintAdvice(side: side, layer: part.layer.id, kind: .cannotSign, message: message)
        }
    }

    // MARK: Fineness

    /// The smallest type that prints clearly, in dots to its em, and in points however fine the dots are.
    private static let leastResinType = 16.0, leastColorType = 20.0, leastType = 3.0
    /// The thinnest line, in dots.
    private static let leastResinLine = 1.0, leastColorLine = 1.5

    private func fine(_ parts: [Part], _ side: SideKind) -> PrintAdvice? {
        guard let dots = plan?.dotsPerInch ?? profile.match?.model?.dotsPerInch, dots.isFinite, dots > 0 else { return nil }
        let isResinPrinted = ribbon(for: side)?.contains(.resinBlack) ?? false
        let found = parts.filter { part in
            let isHard = part.isResin || (isResinPrinted && ribbon(for: side)?.isDisjoint(with: [.color, .dyeBlack]) == true), layer = part.layer
            switch layer.content {
            case let .text(text):
                guard !text.displayString.trimmed.isEmpty else { return false }
                let size = CardRenderer.fittedFontSize(for: text, width: layer.placement.width, height: layer.placement.height)
                return size < max((isHard ? Self.leastResinType : Self.leastColorType) * 72 / dots, Self.leastType)
            case let .shape(shape):
                guard let width = Self.thinnestLine(of: shape, in: layer.placement) else { return false }
                return width / Units.millimetersPerInch * dots < (isHard ? Self.leastResinLine : Self.leastColorLine) - 0.01
            case let .barcode(barcode):
                // One that takes its value from a record is looked at with each person's (`BadgeDesign.problems`).
                guard FieldTokens.tokens(in: barcode.value).isEmpty else { return false }
                let size = CGSize(width: layer.placement.width, height: layer.placement.height)
                return (try? barcode.fineness(in: size, dotsPerInch: dots, keyring: keyring))?.isTooFine ?? false
            case let .pattern(pattern):
                return Self.isTooFine(pattern, in: layer.placement, isHard: isHard, dots: dots)
            // Microtext has advice of its own.
            case .image, .placeholder, .microtext, .group:
                return false
            }
        }.map(\.layer)
        guard let first = found.first else { return nil }
        if let needs = Self.needs(of: found, dots: dots) {
            let isColored = profile.isCardPrinter && ribbon(for: side)?.contains(.color) == true && parts.contains { part in
                !part.isResin && !part.isReached && found.contains { $0.id == part.layer.id } && Self.colors(of: part.layer)?.contains { !Self.isKept($0, inGray: true) } == true
            }
            return PrintAdvice(side: side, layer: first.id, kind: .tooFine,
                               message: "\(Self.names(found)) \(needs)" + (isColored ? " Colors get softer edges too: their panels don’t land exactly on each other." : ""))
        }
        let (verb, what) = switch first.kind {
        case .text: (found.count == 1 ? "is" : "are", "too small for this printer to print clearly")
        case .barcode: (found.count == 1 ? "has" : "have", "bars too fine for this printer to print so they scan")
        default: (found.count == 1 ? "is" : "are", "thinner than this printer can print whole")
        }
        // Different things found together get the words that suit them all.
        let isMixed = Set(found.map(\.kind)).count > 1 || first.kind == .pattern
        return PrintAdvice(side: side, layer: first.id, kind: .tooFine,
                           message: isMixed ? "\(Self.names(found)) are too fine for this printer to print clearly." : "\(Self.names(found)) \(verb) \(what).")
    }

    /// Whether a pattern's lines are thinner than a dot, or come closer together than one; and the same of its words and its dots.
    private static func isTooFine(_ pattern: PatternContent, in placement: Placement, isHard: Bool, dots: Double) -> Bool {
        guard RenderPaint.isVisible(pattern.ink), !pattern.kind.hasWords || !pattern.string.trimmed.isEmpty,
              let shape = PatternShape(pattern, size: CGSize(width: placement.width, height: placement.height)) else { return false }
        let dot = Units.millimetersPerInch / dots * 0.99
        switch pattern.kind {
        case .words: return shape.spacing < leastRows(isHard: isHard, dots: dots) * 0.99
        case .copyMark: return shape.lineWidth < dot * 2 || shape.spacing - shape.lineWidth < dot * 2
        case .fineLines, .rosette, .ribbon, .frame, .rays: return shape.lineWidth < dot || shape.closest - shape.lineWidth < dot
        }
    }

    /// The least from one row of a pattern's words to the next, in millimeters, for the smallest type that prints clearly.
    private static func leastRows(isHard: Bool, dots: Double) -> Double {
        Units.millimeters(fromPoints: max((isHard ? leastResinType : leastColorType) * 72 / dots, leastType)) / PatternShape.rowsType
    }

    /// What patterns that are too fine are, and what they'd need to be, to go after their names; nil for layers that aren't patterns, or not
    /// alike.
    private static func needs(of layers: [Layer], dots: Double) -> String? {
        let kinds = Set(layers.map { $0.pattern?.kind }), isOne = layers.count == 1
        guard !kinds.contains(nil) else { return nil }
        /// Rounded up, so what it says is enough.
        func atLeast(_ length: Double) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), (length * 100 - 0.001).rounded(.up) / 100) }
        let point = 72 / dots, dot = Units.millimetersPerInch / dots
        if kinds == [.words] {
            return "\(isOne ? "is" : "are") too small for this printer to print clearly. Rows of words have to be at least "
                + "\(LengthUnit.millimeters.format((leastRows(isHard: false, dots: dots) * 10).rounded(.up) / 10)) apart."
        }
        if kinds == [.copyMark] {
            return "\(isOne ? "has" : "have") dots too fine for this printer. They have to be at least \(atLeast(point * 2)) pt wide, with gaps of "
                + "\(atLeast(dot * 2)) mm."
        }
        guard kinds.allSatisfy({ $0?.hasWords == false }) else { return nil }
        return "\(isOne ? "is" : "are") too fine for this printer to print whole. Lines have to be at least \(atLeast(point)) pt thick, with gaps of "
            + "\(atLeast(dot)) mm."
    }

    /// How thick a shape's thinnest line is, in millimeters: its stroke, or a filled shape so flat it's a line. Nil when it's neither.
    private static func thinnestLine(of shape: ShapeContent, in placement: Placement) -> Double? {
        let stroke = shape.stroke.flatMap { $0.color.alpha > 0 && $0.width > 0 ? Units.millimeters(fromPoints: $0.width) : nil }
        if shape.kind == .line { return stroke ?? Units.millimeters(fromPoints: 1) }
        let isFilled = RenderPaint.isVisible(shape.fill)
        return [stroke, isFilled ? min(placement.width, placement.height) : nil].compactMap(\.self).min()
    }

    // MARK: Microtext

    /// The smallest microtext a magnifier reads, in dots to its em, judged from the dots it's made of. Under `leastResinType` and
    /// `leastColorType`, some of its letters aren't clear. In color it takes more: the dyes spread, and most colors are two or three
    /// panels printed over each other, which never line up exactly.
    private static let leastResinMicrotext = 10.0, leastColorMicrotext = 12.0

    /// Microtext too small for the printer's dots, with the size that isn't, and text that's longer than its path.
    private func microtext(_ parts: [Part], _ side: SideKind) -> [PrintAdvice] {
        var advice: [PrintAdvice] = []
        if let dots = plan?.dotsPerInch ?? profile.match?.model?.dotsPerInch, dots.isFinite, dots > 0 {
            let small = parts.compactMap { part in Self.smallMicrotext(part.layer, dotsPerInch: dots, inResin: printsInResin(part, side)) }
            advice = small.isEmpty ? [] : smallMicrotext(small, side)
        }
        return advice + cutMicrotext(parts, side)
    }

    /// Whether resin prints a layer. Black is made of colors too without any on the ribbon, or when the printer is set to do that.
    private func printsInResin(_ part: Part, _ side: SideKind) -> Bool {
        guard let ribbon = ribbon(for: side) else { return part.isResin }
        guard ribbon.contains(.resinBlack) else { return false }
        return ribbon.isDisjoint(with: [.color, .dyeBlack]) || part.isResin && plan?.black != .color
    }

    /// Microtext that isn't all clear: whether hardly any of it can be read, and the size in points at which all of it can.
    private struct SmallMicrotext {
        var layer: Layer
        var isLost: Bool
        var clear: Double
    }

    private static func smallMicrotext(_ layer: Layer, dotsPerInch: Double, inResin: Bool) -> SmallMicrotext? {
        guard let microtext = layer.microtext else { return nil }
        let size = microtext.font.size * dotsPerInch / 72, clear = inResin ? leastResinType : leastColorType
        guard size < clear - 0.01 else { return nil }
        return SmallMicrotext(layer: layer, isLost: size < (inResin ? leastResinMicrotext : leastColorMicrotext) - 0.01, clear: clear * 72 / dotsPerInch)
    }

    private func smallMicrotext(_ small: [SmallMicrotext], _ side: SideKind) -> [PrintAdvice] {
        var advice: [PrintAdvice] = []
        for isLost in [true, false] {
            let found = small.filter { $0.isLost == isLost }, layers = found.map(\.layer)
            guard let first = layers.first, let clear = found.map(\.clear).max() else { continue }
            let what = isLost ? "too small for this printer to print so \(layers.count == 1 ? "it" : "they") can be read: even a magnifier shows little more than a line."
                : "about as small as this printer can print: a magnifier shows the words, but some letters blur or fill in."
            advice.append(PrintAdvice(side: side, layer: first.id, kind: .tooFine,
                                      message: "\(Self.names(layers)) \(layers.count == 1 ? "is" : "are") \(what) From \(Self.points(clear)), microtext should be clear."))
        }
        return advice
    }

    private func cutMicrotext(_ parts: [Part], _ side: SideKind) -> [PrintAdvice] {
        let cut = parts.compactMap { part -> (layer: Layer, fit: MicrotextFit)? in
            // Text that takes something from a record is as long as each person's is.
            guard let microtext = part.layer.microtext, FieldTokens.tokens(in: microtext.string).isEmpty else { return nil }
            let fit = CardRenderer.microtextFit(of: microtext, width: part.layer.placement.width, height: part.layer.placement.height)
            return fit.isCut ? (part.layer, fit) : nil
        }
        var advice: [PrintAdvice] = []
        for isGone in [true, false] {
            let layers = cut.filter { ($0.fit.letters == 0) == isGone }.map(\.layer)
            guard let first = layers.first else { continue }
            let isOne = layers.count == 1
            let what = isGone ? "\(isOne ? "has" : "have") no room for letters of \(isOne ? "its" : "their") size, so nothing of \(isOne ? "it" : "them") prints."
                : "\(isOne ? "is" : "are") longer than \(isOne ? "its frame has" : "their frames have") room for, so the end is cut off."
            advice.append(PrintAdvice(side: side, layer: first.id, kind: .microtextCut, message: "\(Self.names(layers)) \(what)"))
        }
        return advice
    }

    /// A type size that's no smaller than it has to be: "3.9 pt".
    private static func points(_ size: Double) -> String {
        let tenths = Int((min(size, 1_000) * 10 - 0.001).rounded(.up))
        return tenths % 10 == 0 ? "\(tenths / 10) pt" : "\(tenths / 10).\(tenths % 10) pt"
    }

    // MARK: Edges

    private func edge(_ parts: [Part], _ side: SideKind) -> PrintAdvice? {
        guard let margin = plan?.margin, margin.isFinite, margin > 0.05 else { return nil }
        let card = design.bounds, printed = card.insetBy(dx: margin, dy: margin)
        let cut = parts.filter { part in
            // Around the card's edge, microtext would lose a whole side of it. A background of lines of it only loses the ends.
            let isBorder = part.layer.microtext.map { $0.path != .lines } ?? false
            guard part.isContent || isBorder, !printed.insetBy(dx: -0.05, dy: -0.05).contains(part.box), part.box.intersects(card) else { return false }
            // A picture that runs off the card is meant to be cut by its edge.
            return part.layer.kind != .image || card.insetBy(dx: 0.3, dy: 0.3).contains(part.box)
        }.map(\.layer)
        guard let first = cut.first else { return nil }
        return PrintAdvice(side: side, layer: first.id, kind: .inBareEdge,
                           message: "\(Self.names(cut)) \(cut.count == 1 ? "runs" : "run") into the \(LengthUnit.millimeters.format(margin)) at the card’s edge that this printer leaves bare.")
    }

    // MARK: Black

    /// Black text and barcodes left to the color panels of a ribbon that has resin black too. A page keeps everything but resin layers
    /// clear of what the driver takes for resin, so these come out in dye. It's said only where the driver's rule is known: without
    /// it, nobody can say which panel their black lands on.
    private func black(_ parts: [Part], _ side: SideKind) -> PrintAdvice? {
        // A driver of DogTags' own is sent each panel by itself, so there it's always known.
        guard let plan, let rule = plan.resin ?? (plan.shapes == nil ? nil : ResinRule(threshold: 254)), let ribbon = ribbon(for: side), ribbon.contains(.resinBlack), !ribbon.isDisjoint(with: [.color, .dyeBlack]),
              // A test card has black printed both ways, to compare.
              !design[side].allLayers.contains(where: TestCard.isExact) else { return nil }
        let soft = parts.filter { part in
            let color: RGBAColor? = switch part.layer.content {
            case let .text(text): text.color
            case let .barcode(barcode): barcode.color
            case let .microtext(microtext): microtext.color
            case .image, .placeholder, .shape, .pattern, .group: nil
            }
            guard let color, !part.isResin, part.isSolid, part.layer.blendMode == .normal || part.layer.blendMode == .multiply else { return false }
            return Self.isBlack(color, for: rule)
        }.map(\.layer)
        guard let first = soft.first else { return nil }
        let isOne = soft.count == 1, how = ribbon.contains(.color) ? "with the colors" : "in dye"
        return PrintAdvice(side: side, layer: first.id, kind: .blackInColor,
                           message: "\(Self.names(soft)) \(isOne ? "is black but prints" : "are black but print") \(how), as a soft dark gray. "
                               + "Print \(isOne ? "it" : "them") with Resin Black for solid black and sharp edges.")
    }

    /// Whether a color is black to the eye, and so dark that a page has to lift it off the resin panel. A dark blue or a slate gray is
    /// meant to be just that.
    private static func isBlack(_ color: RGBAColor, for rule: ResinRule) -> Bool {
        let most = max(color.red, color.green, color.blue), least = min(color.red, color.green, color.blue)
        return RenderInk.isOpaque(color.alpha) && most < 0.15 && most - least < 0.06 && (most * 255).rounded() <= Double(rule.threshold)
    }

    // MARK: Layers

    /// The layers printing would come to, groups opened up, back to front.
    private func parts(of side: SideKind) -> [Part] {
        var found: [Part] = []
        func look(_ layers: [Layer], in group: RenderChannel, owner: Layer?, isSolid: Bool) {
            for layer in layers where !layer.isHidden && layer.channel != .previewOnly && layer.opacity > 0 {
                let own = group.inside(layer), owner = layer.channel == .color ? owner : layer
                let isSolid = isSolid && RenderInk.isOpaque(layer.opacity)
                if layer.group != nil {
                    look(layer.children, in: own, owner: owner, isSolid: isSolid)
                } else if let box = Self.box(of: layer) {
                    found.append(Part(layer: layer, use: own, owner: owner ?? layer, box: box, isSolid: isSolid, isReached: plan?.reaches(own.channel, on: side) == true))
                }
            }
        }
        look(design[side].layers, in: RenderChannel(), owner: nil, isSolid: true)
        return found
    }

    /// The box round what a layer paints: a text's lines and not its frame. Nil when it paints nothing.
    private static func box(of layer: Layer) -> CGRect? {
        let placement = layer.placement
        guard [placement.x, placement.y, placement.width, placement.height, placement.rotation].allSatisfy(\.isFinite) else { return nil }
        if let microtext = layer.microtext, microtext.string.trimmed.isEmpty { return nil }
        guard let text = layer.text else { return placement.boundingBox }
        guard !text.displayString.trimmed.isEmpty else { return nil }
        let lines = CardRenderer.textLayout(of: text, width: placement.width, height: placement.height).bounds
        return lines.isNull ? nil : lines.applying(placement.transform)
    }

    /// Whether nothing on a side prints.
    private func isBlank(_ side: SideKind) -> Bool {
        parts(of: side).allSatisfy { !$0.isPrinted } && Self.colors(of: design[side].background).allSatisfy(RenderInk.isBare)
    }

    // MARK: Words

    private static func name(_ layer: Layer) -> String { "“\(layer.name.shortened(to: 40))”" }

    /// "“Photo”", "“Photo” and “Name”", "“Photo” and 3 more layers".
    private static func names(_ layers: [Layer]) -> String {
        guard let first = layers.first else { return "" }
        if layers.count == 1 { return name(first) }
        return layers.count == 2 ? "\(name(first)) and \(name(layers[1]))" : "\(name(first)) and \(layers.count - 1) more layers"
    }

    private static func list(_ words: [String]) -> String {
        words.count < 2 ? words.first ?? "" : words.dropLast().joined(separator: ", ") + " and " + words[words.count - 1]
    }
}
