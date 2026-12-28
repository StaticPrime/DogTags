import Foundation

/// Something about a record that would print wrong.
public struct RecordProblem: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// A barcode that can't be made of the record's value, or can't be signed, so its place is left empty.
        case barcode(BarcodeError)
        /// A barcode whose bars or squares would print too fine to scan (see `BarcodeFineness.isTooFine`).
        case barcodeTooFine
        /// A barcode that isn't clearly darker than what's behind it: few scanners read light bars on dark.
        case barcodeTooLight
        /// No picture for a placeholder, or one whose file the badge has lost.
        case missingPicture
        /// A field shown on the card is empty.
        case emptyField(FieldID)
        /// Text that doesn't fit its box, even at its smallest size.
        case textOverflows
        /// Microtext that's longer than its line, so the end of it is left off, or all of it.
        case microtextCut
        /// A name in braces that isn't a field's, which prints as it's typed: "{Full Nmae}".
        case unknownField(String)
        /// A field shown on the card has a formula this version of DogTags doesn't know, so it's blank.
        case unknownFormula(FieldID)
        /// A track of the magnetic stripe that can't hold the record's value.
        case stripe(StripeError)
        /// Something that can't be written to the record's smart card.
        case chip(ChipError)
        /// Something about the record's Wallet pass (see `BadgeDesign.passProblems`).
        case pass(WalletPassProblem)
        /// The layer's rule is one this version of DogTags doesn't know, so the layer is left out.
        case unknownRule
    }

    public var record: RecordID
    public var side: SideKind
    /// Nil when it's about the magnetic stripe or the smart card, which are written whichever sides are printed, or about the Wallet pass.
    public var layer: LayerID?
    public var kind: Kind
    /// A sentence for the print sheet: "Ana Silva has no photo."
    public var message: String

    public init(record: RecordID, side: SideKind, layer: LayerID?, kind: Kind, message: String) {
        self.record = record
        self.side = side
        self.layer = layer
        self.kind = kind
        self.message = message
    }

    /// Whether it's a problem when only these sides are printed.
    public func matters(on sides: [SideKind]) -> Bool { sides.contains(side) || (layer == nil && !sides.isEmpty) }
}

extension BadgeDesign {
    /// What would print wrong for a record, on `sides` (all of them by default). Layers that are hidden for the record are
    /// passed over, and so are ones that are never printed. What's wrong with the magnetic stripe is there whichever sides are
    /// asked about, since it's written as the card goes through: it's on the side with the stripe's zone, or the back. So is what's
    /// wrong with the smart card, on the side with the chip's zone, or the front. A field that's to have the card's number is taken as
    /// having one, since it's read before anything's written. What's wrong with the Wallet pass isn't here, since it's no part of the
    /// card: see `passProblems`.
    ///
    /// With the badge's `assets`, a person's picture that isn't among them (a damaged file's) is found too.
    ///
    /// With the printer's resolution in `dotsPerInch`, so are barcodes it would print too fine to scan; `scale` is how much
    /// smaller than designed the card is printed (`SheetLayout.scale`). Signed codes are made with the keys in `keyring`.
    public func problems(for record: BadgeRecord, on sides: [SideKind]? = nil, context: ValueContext = ValueContext(),
                         assets: AssetStore? = nil, dotsPerInch: Double? = nil, scale: Double = 1, keyring: SigningKeyring = .shared) -> [RecordProblem] {
        var finder = ProblemFinder(data: data, record: record, context: context, assets: assets, dotsPerInch: dotsPerInch, scale: scale, keyring: keyring)
        for side in self.sides where sides?.contains(side) ?? true { finder.look(through: self[side], on: side) }
        if let stripe, sides?.isEmpty != true { finder.check(stripe, on: stripeSide) }
        if let chip, sides?.isEmpty != true { finder.check(chip, on: chipSide) }
        return finder.problems
    }

    /// The side the card's magnetic stripe is on: the one with a zone for it, or else the back, where cards have theirs.
    public var stripeSide: SideKind {
        front.zones.contains { $0.kind == .magneticStripe || $0.kind == .magneticStripeTwoTrack } ? .front : .back
    }

    /// The side the card's chip is on: the one with a zone for its contacts, or else the front. One that's read through the air has none.
    public var chipSide: SideKind { back?.zones.contains { $0.kind == .contactChip } == true && !front.zones.contains { $0.kind == .contactChip } ? .back : .front }
}

struct ProblemFinder {
    let data: BadgeData
    let context: ValueContext
    let merger: RecordMerger
    let assets: AssetStore?
    /// Nil when the printer isn't known.
    let dotsPerInch: Double?
    let scale: Double
    let keyring: SigningKeyring
    var problems: [RecordProblem] = []
    /// The side's background, and the layers drawn on it so far, which can be behind a barcode.
    private var background = Fill.none
    private var drawn: [Layer] = []
    /// Worked out when there's a problem to name it in.
    lazy var title = data.title(of: merger.record, context: context)

    init(data: BadgeData, record: BadgeRecord, context: ValueContext, assets: AssetStore? = nil, dotsPerInch: Double? = nil, scale: Double = 1,
         keyring: SigningKeyring = .shared) {
        self.data = data
        self.context = context
        self.assets = assets
        self.dotsPerInch = dotsPerInch.flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
        self.scale = scale > 0 && scale.isFinite ? scale : 1
        self.keyring = keyring
        merger = RecordMerger(data, record: record, context: context)
    }

    mutating func look(through card: CardSide, on side: SideKind) {
        background = card.background
        drawn = []
        look(through: card.layers, on: side, isBlended: false)
    }

    /// `isBlended` is whether the layers are in a group that's faded or blended with what's under it.
    private mutating func look(through layers: [Layer], on side: SideKind, isBlended: Bool) {
        for layer in layers where !layer.isHidden && layer.channel != .previewOnly {
            if let rule = layer.rule {
                let verdict = rule.verdict(by: merger.text)
                if verdict == nil {
                    let message = "“\(layer.name.shortened(to: 40))” is left off \(title)’s badge: this version of DogTags doesn’t know when it shows."
                    add(.unknownRule, message, layer, side)
                }
                guard verdict == true else { continue }
            }
            switch layer.content {
            case let .group(group):
                look(through: group.layers, on: side, isBlended: isBlended || layer.opacity < 1 || layer.blendMode != .normal)
                continue
            case let .text(text): check(text, of: layer, on: side)
            case let .barcode(barcode): check(barcode, of: layer, on: side, isBlended: isBlended)
            case let .placeholder(placeholder):
                // Merging makes a picture of a placeholder that has one.
                if let image = merger.merged(layer).image {
                    if let assets, assets[image.asset] == nil { addMissingPicture(placeholder, isLost: true, of: layer, on: side) }
                } else {
                    addMissingPicture(placeholder, isLost: false, of: layer, on: side)
                }
            case let .pattern(pattern):
                if pattern.kind.hasWords { checkTokens(in: pattern.string, includingEmpty: true, of: layer, on: side) }
            case let .microtext(microtext): check(microtext, of: layer, on: side)
            case .image, .shape: break
            }
            drawn.append(layer)
        }
    }

    /// Finds the names in braces that aren't fields', in text (a layer's, or a track's or a chip's with no layer) or in the computed
    /// fields it shows, and with `includingEmpty`, the fields that are empty. The values are the record's, unless there's another reader.
    /// `thing` is what the text is on.
    mutating func checkTokens(in text: String, includingEmpty: Bool, of layer: Layer?, on side: SideKind, by reader: RecordReader? = nil, thing: String = "badge") {
        let reader = reader ?? merger.text, index = reader.index
        var seen = Set<Int>(), unknown = Set<String>(), unworkable = Set<Int>()
        func noteUnknown(in text: String) -> [String] {
            FieldTokens.tokens(in: text).filter { index.index(named: $0.name) == nil && Self.isMeantAsField($0.name) }
                .map(\.name).filter { unknown.insert(BadgeData.key(for: $0)).inserted }
        }
        var strays = noteUnknown(in: text)
        for token in FieldTokens.tokens(in: text) {
            guard let place = index.index(named: token.name), seen.insert(place).inserted else { continue }
            let field = index.fields[place]
            if field.kind == .computed {
                for step in index.steps(for: place) {
                    if case let .combined(text)? = index.fields[step].formula { strays += noteUnknown(in: text) }
                }
            }
            let causes = reader.unknownFormulas(of: place)
            for cause in causes where unworkable.insert(cause).inserted {
                let field = index.fields[cause]
                add(.unknownFormula(field.id), "\(title)’s \(field.name) is blank: this version of DogTags can’t work it out.", layer, side)
            }
            guard causes.isEmpty else { continue }
            // A picture's field has no text for anyone, so it says nothing about this record.
            if includingEmpty, field.kind != .picture, reader.isBlank(place) {
                add(.emptyField(field.id), "\(title)’s \(field.name) is empty.", layer, side)
            }
        }
        for name in strays {
            let name = name.shortened(to: 40)
            add(.unknownField(name), "\(title)’s \(thing) has “{\(name)}” in it, but there’s no field with that name.", layer, side)
        }
    }

    /// Whether braces are round what could be a field's name, and not a piece of data for a machine to read: {"site":4}.
    private static func isMeantAsField(_ name: String) -> Bool { !name.contains("\"") }

    private mutating func check(_ text: TextContent, of layer: Layer, on side: SideKind) {
        checkTokens(in: text.string, includingEmpty: true, of: layer, on: side)
        var merged = text
        merged.string = merger.text.merge(text.string)
        if !Self.fits(merged, in: layer.placement) {
            add(.textOverflows, "\(title)’s text doesn’t fit: “\(merged.displayString.shortened(to: 40))”.", layer, side)
        }
    }

    /// Whether text fits its box at the size it's drawn at (`CardRenderer.fittedFontSize`), which for text that shrinks is its
    /// smallest when no other does. So there are only two sizes to try. They're laid out here, not through the cache the
    /// canvas draws from: thousands of records' texts would push the card's own out of it.
    static func fits(_ text: TextContent, in placement: Placement) -> Bool {
        guard !text.displayString.trimmed.isEmpty else { return true }
        guard placement.width.isFinite, placement.height.isFinite else { return false }
        let width = max(placement.width, 0) * Units.pointsPerMillimeter, height = max(placement.height, 0) * Units.pointsPerMillimeter
        let size = text.font.size.isFinite && text.font.size > 0 ? text.font.size : FontSpec.default.size
        func fits(at size: Double) -> Bool {
            FontRequests.shared.one { RenderTextLayout(text, fontSize: size, width: width).fits(height: height) }
        }
        if fits(at: size) { return true }
        let smallest = max(text.minimumFontSize.isFinite ? text.minimumFontSize : 1, 1)
        return text.fit == .shrinkToFit && smallest < size && fits(at: smallest)
    }

    private mutating func check(_ microtext: MicrotextContent, of layer: Layer, on side: SideKind) {
        checkTokens(in: microtext.string, includingEmpty: true, of: layer, on: side)
        // What everyone's says, the printer's advice is about.
        guard !FieldTokens.tokens(in: microtext.string).isEmpty else { return }
        var merged = microtext
        merged.string = merger.text.merge(microtext.string)
        if RenderMicrotext.isCut(merged, size: CGSize(width: layer.placement.width, height: layer.placement.height)) {
            add(.microtextCut, "\(title)’s microtext is too long for its line: “\(merged.string.shortened(to: 40))”.", layer, side)
        }
    }

    private mutating func check(_ barcode: BarcodeContent, of layer: Layer, on side: SideKind, isBlended: Bool) {
        let own = barcode.merged(by: merger.code)
        do {
            let symbol = try own.symbol(with: keyring)
            if let dotsPerInch {
                let size = CGSize(width: layer.placement.width, height: layer.placement.height)
                if barcode.fineness(of: symbol, in: size, dotsPerInch: dotsPerInch, scale: scale).isTooFine {
                    add(.barcodeTooFine, "\(title)’s \(barcode.symbology.title) would print too fine to scan. Make it larger, or \(barcode.contact == nil ? "its value shorter" : "leave something out of the contact card").",
                        layer, side)
                }
            }
            if let contrast = contrast(of: barcode, in: layer, isBlended: isBlended), contrast < Self.leastContrast {
                add(.barcodeTooLight, "\(title)’s \(barcode.symbology.title) may not scan: it has to be clearly darker than what’s behind it.",
                    layer, side)
            }
            if let contact = barcode.contact {
                // Whatever else somebody doesn't have is just not on their card.
                checkTokens(in: contact[.name], includingEmpty: true, of: layer, on: side)
                checkTokens(in: contact.textBesidesName, includingEmpty: false, of: layer, on: side)
            } else {
                // It scans, but as "E-" for everyone without a number.
                checkTokens(in: barcode.value, includingEmpty: true, of: layer, on: side)
            }
        } catch {
            checkTokens(in: barcode.value, includingEmpty: false, of: layer, on: side)
            let error = error as? BarcodeError ?? .unsupportedCharacters(own.value.shortened(to: 40), barcode.symbology)
            let message = switch error {
            case .empty: "\(title)’s \(barcode.symbology.title) has no value."
            case let .cannotSign(problem): unsigned(barcode, problem)
            default: "\(title)’s barcode can’t be made. \(error.localizedDescription)"
            }
            add(.barcode(error), message, layer, side)
        }
    }

    /// Why someone's code is left off their badge, and what to do about it.
    private mutating func unsigned(_ barcode: BarcodeContent, _ problem: BarcodeError.SigningProblem) -> String {
        var reason = BarcodeError.cannotSign(problem).localizedDescription, remedy = problem.remedy
        if problem == .noExpiry, let expires = barcode.signing?.expires {
            if let field = data.field(id: expires) {
                reason = "There’s no date in \(field.name.shortened(to: 40)) for it to expire."
            } else {
                reason = "The field with the day it expires isn’t in the badge any more."
                remedy = "Choose another for the barcode, or let the code be good forever."
            }
        }
        return "\(title)’s \(barcode.symbology.title) can’t be signed, so it’s left off the badge. \(reason) \(remedy)"
    }

    /// The least difference in light between the bars and what's behind them that scanners are made to read: the symbol contrast
    /// that ISO/IEC 15416 and 15415 ask for.
    private static let leastContrast = 0.2

    /// How much lighter than its bars what's behind a barcode is: from 1 for black on white to -1 for white on black. Nil when
    /// that can't be told, as over a picture, or doesn't matter: resin prints black, and the other panels aren't for scanners.
    private func contrast(of barcode: BarcodeContent, in layer: Layer, isBlended: Bool) -> Double? {
        guard layer.channel == .color, layer.blendMode == .normal else { return nil }
        let back = barcode.background ?? RGBAColor(white: 1, alpha: 0)
        guard back.alpha < 1 || layer.opacity < 1 else { return back.luminance - barcode.color.over(back).luminance }
        guard !isBlended, let beneath = colorBeneath(layer) else { return nil }
        let behind = back.over(beneath)
        return behind.faded(layer.opacity, over: beneath).luminance
            - barcode.color.over(behind).faded(layer.opacity, over: beneath).luminance
    }

    /// The one color under a layer; nil when there are more, or may be.
    private func colorBeneath(_ layer: Layer) -> RGBAColor? {
        let place = layer.placement.boundingBox
        guard !drawn.contains(where: { $0.placement.boundingBox.intersects(place) }) else { return nil }
        // Cards are white.
        return switch background {
        case .none: .white
        case let .solid(color): color.over(.white)
        case .linearGradient, .radialGradient, .iridescent: nil
        }
    }

    /// Finds the tracks that can't be written for the person.
    mutating func check(_ stripe: MagneticStripe, on side: SideKind) {
        let merged = merger.merged(stripe)
        for track in StripeTrack.allCases {
            do {
                _ = try track.marked(merged[track])
                // It's written, but as "=20281231" for someone without a number, or not at all.
                checkTokens(in: stripe[track], includingEmpty: true, of: nil, on: side)
            } catch {
                checkTokens(in: stripe[track], includingEmpty: false, of: nil, on: side)
                guard let error = error as? StripeError else { continue }
                add(.stripe(error), "\(title)’s magnetic stripe can’t be written. \(error.localizedDescription)", nil, side)
            }
        }
    }

    /// Finds what can't be written to the person's smart card, whichever card it is.
    mutating func check(_ chip: ChipRecipe, on side: SideKind) {
        var merger = merger
        // The card's number is read before anything's written, so what it's for won't be empty. Most have seven bytes.
        if let field = chip.numberField.flatMap(data.field(id:)), field.kind.isTyped, merger.record[field.id].trimmed.isEmpty {
            var record = merger.record
            record[field.id] = chip.numberFormat.text(for: Data([4, 1, 2, 3, 4, 5, 6]))
            merger = RecordMerger(data, record: record, context: context)
        }
        let found = merger.merged(chip).problems
        checkTokens(in: chip.allWords, includingEmpty: found.isEmpty, of: nil, on: side, by: merger.text)
        for error in found { add(.chip(error), "\(title)’s smart card can’t be written. \(error.localizedDescription)", nil, side) }
    }

    private mutating func addMissingPicture(_ placeholder: PlaceholderContent, isLost: Bool, of layer: Layer, on side: SideKind) {
        let picture = placeholder.kind == .photo ? "photo" : "signature"
        let hasField = placeholder.field.flatMap(data.field(id:))?.kind == .picture
        let message = if isLost {
            "\(title)’s \(picture) is missing from the badge’s file."
        } else if hasField {
            "\(title) has no \(picture)."
        } else {
            "\(title)’s \(picture) can’t show: no field is chosen for it."
        }
        add(.missingPicture, message, layer, side)
    }

    mutating func add(_ kind: RecordProblem.Kind, _ message: String, _ layer: Layer?, _ side: SideKind) {
        problems.append(RecordProblem(record: merger.record.id, side: side, layer: layer?.id, kind: kind, message: message))
    }
}

private extension RGBAColor {
    /// The color with an opaque one showing through it, as they're drawn.
    func over(_ other: RGBAColor) -> RGBAColor { RGBAColor(red: red, green: green, blue: blue).faded(alpha, over: other) }

    func faded(_ opacity: Double, over other: RGBAColor) -> RGBAColor {
        func mix(_ top: Double, _ under: Double) -> Double { top * opacity + under * (1 - opacity) }
        return RGBAColor(red: mix(red, other.red), green: mix(green, other.green), blue: mix(blue, other.blue))
    }

    /// How much light it reflects, from 0 for black to 1 for white.
    var luminance: Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
