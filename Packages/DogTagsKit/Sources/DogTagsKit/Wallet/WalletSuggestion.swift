import CoreGraphics
import Foundation

extension WalletPass {
    /// A first pass for a badge, to change from there: whose it is, their name with their photo beside it, a few of the things the card says of them,
    /// its code and its colors. Only what's written on the card is on it, so nothing else that the badge keeps about people gets out by itself.
    public static func suggestion(for design: BadgeDesign) -> WalletPass {
        let layers = design.sides.flatMap { side in CardLayer.all(of: design[side], on: side) }
        let texts = layers.compactMap { layer in layer.layer.text.map { (layer: layer, text: $0) } }
        var pass = WalletPass()
        pass.organization = organization(from: texts.map { ($0.layer, $0.text) })
        pass.title = pass.organization
        pass.summary = pass.organization.isEmpty ? "Badge" : "\(pass.organization) badge"

        // The fields that the card's text names, in the badge's order.
        let named = Set(texts.flatMap { FieldTokens.tokens(in: $0.text.string) }.map { BadgeData.key(for: $0.name) })
        let fields = design.data.fields.filter { $0.kind != .picture && named.contains(BadgeData.key(for: $0.name)) }
        func first(_ roles: FieldNames.Role...) -> DataField? { roles.lazy.compactMap { role in fields.first { FieldNames.role(of: $0.name) == role } }.first }
        func entry(_ field: DataField, _ place: WalletEntry.Place) -> WalletEntry { WalletEntry(place: place, label: field.name, words: FieldTokens.token(for: field)) }
        var taken = Set<FieldID>()
        func take(_ field: DataField?) -> DataField? { field.flatMap { taken.insert($0.id).inserted ? $0 : nil } }

        if let name = take(first(.fullName, .name)) {
            pass.entries.append(entry(name, .main))
        } else if let given = take(first(.firstName)) {
            let words = [given, take(first(.lastName))].compactMap(\.self).map { FieldTokens.token(for: $0) }
            pass.entries.append(WalletEntry(place: .main, label: "Name", words: words.joined(separator: " ")))
        } else if let largest = texts.filter({ text in fields.contains { FieldTokens.names($0.name, in: text.text.string) } }).max(by: { $0.text.font.size < $1.text.font.size }),
                  let field = take(fields.first { FieldTokens.names($0.name, in: largest.text.string) }) {
            pass.entries.append(entry(field, .main))
        }
        for field in [first(.jobTitle), first(.department), first(.company), first(.location)].compactMap(take).prefix(2) { pass.entries.append(entry(field, .below)) }
        let expiry = design.data.fields.first { FieldNames.role(of: $0.name) == .expiryDate && $0.isDate && named.contains(BadgeData.key(for: $0.name)) }
        let number = first(.badgeID, .employeeID, .memberID, .studentID, .id) ?? fields.first { $0.kind == .serial }
        for field in [number, expiry].compactMap(take) { pass.entries.append(entry(field, .bottom)) }
        pass.expiryField = expiry?.id

        let photos = layers.filter { layer in
            layer.layer.placeholder?.kind == .photo && layer.layer.placeholder?.field.flatMap(design.data.field(id:))?.kind == .picture
        }
        // A ghost image is a smaller copy of the photo.
        pass.photoField = photos.max { $0.area < $1.area }?.layer.placeholder?.field
        // The one that says who they are comes before their contact card.
        let codes = layers.compactMap(\.layer.barcode).filter { !$0.value.trimmed.isEmpty }
        pass.code = (codes.filter { $0.contact == nil } + codes.filter { $0.contact != nil }).lazy.compactMap(code).first
        pass.logo = logo(from: layers, card: design.size)
        (pass.background, pass.ink, pass.labelInk) = colors(of: design, layers: layers)
        return pass
    }

    /// A layer that's printed, and which side it's on.
    private struct CardLayer {
        var layer: Layer
        var side: SideKind
        var area: Double { max(layer.placement.width, 0) * max(layer.placement.height, 0) }

        /// A side's layers, the ones in groups too, without what's hidden.
        static func all(of card: CardSide, on side: SideKind) -> [CardLayer] {
            func all(_ layers: [Layer]) -> [CardLayer] {
                layers.filter { !$0.isHidden && $0.channel != .previewOnly && $0.opacity > 0 }.flatMap { [CardLayer(layer: $0, side: side)] + all($0.children) }
            }
            return all(card.layers)
        }
    }

    /// The badge's own code, as the kind nearest to it that Wallet draws. One that's signed stays signed. Nil for the codes on products: their last
    /// digit is worked out when it isn't typed, so another kind with the same words could scan as something else than the card.
    private static func code(_ barcode: BarcodeContent) -> WalletCode? {
        let kind: WalletCode.Kind
        switch barcode.symbology {
        case .qr, .dataMatrix: kind = .qr
        case .aztec: kind = .aztec
        case .pdf417: kind = .pdf417
        case .code128, .code39, .code93, .codabar, .interleaved2of5: kind = .code128
        case .ean13, .ean8, .upcA, .upcE: return nil
        }
        return WalletCode(kind: kind, words: barcode.value, showsWords: barcode.showsText && barcode.symbology.canShowText, signing: barcode.signing)
    }

    /// What cards say in large letters of the person rather than of who gives them out.
    private static let kinds: Set<String> = ["access all areas", "all access", "all areas", "attendee", "backstage", "contractor", "crew", "employee", "exhibitor", "faculty",
                                             "guest", "id card", "library card", "member", "membership card", "organizer", "press", "season pass", "security", "speaker",
                                             "sponsor", "staff", "student", "teacher", "temporary", "vip", "visitor", "volunteer"]

    /// The name of whoever gives the badge out: the text in a layer called that, or else the largest on the front that's the same for everybody.
    /// Nothing, for the person to fill in, when all it says is what kind of badge it is.
    private static func organization(from texts: [(layer: CardLayer, text: TextContent)]) -> String {
        let fixed = texts.compactMap { text -> (name: String, layer: CardLayer, size: Double)? in
            let string = WalletPassFile.oneLine(text.text.string)
            guard FieldTokens.tokens(in: string).isEmpty, (2...60).contains(string.count), string.contains(where: \.isLetter), !string.hasSuffix(":"),
                  !kinds.contains(string.lowercased()) else { return nil }
            return (string, text.layer, text.text.font.size)
        }
        func isCalled(_ words: [String], _ layer: Layer) -> Bool { words.contains { layer.name.localizedCaseInsensitiveContains($0) } }
        let named = fixed.first { isCalled(["organization", "organisation", "company", "school", "club", "library", "event"], $0.layer.layer) }
        let front = fixed.filter { $0.layer.side == .front && !isCalled(["label", "caption", "heading"], $0.layer.layer) }
        return (named ?? front.max { $0.size < $1.size })?.name ?? ""
    }

    /// The badge's logo: a picture called one, or else its only small one.
    private static func logo(from layers: [CardLayer], card: CGSize) -> AssetID? {
        let pictures = layers.filter { $0.layer.image != nil }
        if let named = pictures.first(where: { $0.layer.name.localizedCaseInsensitiveContains("logo") || $0.layer.image?.originalName?.localizedCaseInsensitiveContains("logo") == true }) {
            return named.layer.image?.asset
        }
        let small = Set(pictures.filter { $0.side == .front && $0.area < card.width * card.height * 0.25 }.compactMap(\.layer.image?.asset))
        return small.count == 1 ? small.first : nil
    }

    /// The card's strongest color, with words on it that can be read: its background's, or on a pale card, the largest shape's that isn't pale.
    private static func colors(of design: BadgeDesign, layers: [CardLayer]) -> (background: RGBAColor, ink: RGBAColor, label: RGBAColor) {
        func strong(_ fill: Fill?) -> RGBAColor? {
            guard let color = fill?.representativeColor, color.alpha > 0.5 else { return nil }
            let flat = color.flattened(on: .white)
            return flat.contrast(with: .white) >= 1.3 ? flat : nil
        }
        let card = design.size.width * design.size.height
        let shapes = layers.filter { $0.side == .front && $0.layer.opacity > 0.5 && $0.layer.channel == .color && $0.area >= card * 0.08 && strong($0.layer.shape?.fill) != nil }
        let background = strong(design.front.background) ?? strong(shapes.max { $0.area < $1.area }?.layer.shape?.fill) ?? .white
        let ink: RGBAColor = background.contrast(with: .white) >= background.contrast(with: .black) ? .white : .black
        let soft = ink.mixed(with: background, 0.25)
        return (background, ink, soft.contrast(with: background) >= 4.5 ? soft : ink)
    }
}
