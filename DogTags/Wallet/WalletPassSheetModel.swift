import DogTagsKit
import Foundation
import ImageIO
import Observation

/// The Wallet Pass sheet's state: the pass as it's edited, whose details the picture shows, and how it comes out for everyone. Nothing reaches the
/// badge until Done.
@Observable
final class WalletPassSheetModel {
    /// The pass as it's typed, with fields in its words.
    var pass: WalletPass {
        didSet {
            if pass != oldValue { pass = Self.within(pass) }
            if !pass.showsCard, side == .older { side = .front }
        }
    }
    /// How it comes out for everyone, once that's been looked at.
    private(set) var report: PassReport?
    /// Whose code scanners may misread: the first person's, once everybody's been looked at. It has no name when there are no records.
    private var misread: (name: String?, code: WalletCode)?
    /// The lines that somebody's pass has no room for where they are, and whose: the first person's, once everybody's been looked at.
    private var withoutRoom: [UUID: (name: String, place: WalletEntry.Place)] = [:]
    /// The pictures on the pass, once they're read: by which one it was made from.
    private(set) var logo: (asset: AssetID, image: CGImage)?
    private(set) var photo: (key: RecordPictureKey, image: CGImage)?
    /// Why a picture somebody chose for the logo can't be it.
    var logoProblem: String?
    /// What the picture shows.
    var side = PassSide.front
    /// The badge as the pass shows it, once it's drawn.
    private(set) var artwork: CGImage?

    /// The badge's pass as the sheet opened; nil when it has none.
    @ObservationIgnored let original: WalletPass?
    @ObservationIgnored let data: BadgeData
    /// The badge, for its card.
    @ObservationIgnored private let badge: BadgeDesign
    /// Whose pass is shown: the person on the card, or else the first. An invented one when there are no records.
    @ObservationIgnored let person: BadgeRecord
    /// Nil for the invented one.
    @ObservationIgnored let personName: String?
    @ObservationIgnored let context: ValueContext
    /// The badge's files, with any logo chosen here.
    @ObservationIgnored private(set) var assets: AssetStore
    /// The logos chosen from files here, which the badge doesn't have yet.
    @ObservationIgnored private var chosenLogos: [AssetID: LogoPicture] = [:]
    /// Pictures on the card that could be the logo.
    @ObservationIgnored let cardPictures: [(name: String, asset: AssetID)]
    /// How the card's own code is signed, or the pass's was: the pass's can be signed the same way. Nil when neither is.
    @ObservationIgnored private let usualSigning: CodeSigning?
    /// How often the keys that codes are signed with have changed since the sheet opened.
    private var keyRevision = 0
    /// The code as it was before it was turned off, to have it back as it was.
    @ObservationIgnored private var formerCode: WalletCode?

    /// The most that's kept of what's typed or pasted, for one of the pass's own words and for one of its lines.
    static let longest = (short: 200, line: 2_000)
    static let mostEntries = 40

    init(design: BadgeDesign, shown: BadgeRecord?, assets: AssetStore, context: ValueContext = ValueContext()) {
        var first = design.pass ?? .suggestion(for: design)
        if let field = first.photoField, design.data.field(id: field) == nil { first.photoField = nil }
        original = design.pass
        pass = first
        data = design.data
        badge = design
        self.assets = assets
        self.context = context
        let real = shown ?? design.data.records.first
        person = real ?? design.data.exampleRecord(context: context)
        personName = real.map { Self.name(of: $0, in: design.data, context: context) }
        let layers = design.sides.flatMap { design[$0].allLayers }
        usualSigning = design.pass?.code?.signing ?? layers.lazy.compactMap { $0.barcode?.signing }.first
        var seen = Set<AssetID>()
        cardPictures = layers.compactMap { layer in
            guard let image = layer.image, assets[image.asset] != nil, seen.insert(image.asset).inserted else { return nil }
            return (layer.name, image.asset)
        }
    }

    private static func name(of person: BadgeRecord, in data: BadgeData, context: ValueContext) -> String {
        let title = data.title(of: person, context: context)
        return title.count > 40 ? title.prefix(39) + "…" : title
    }

    /// The pass without more than anybody types: a book can be pasted.
    private static func within(_ pass: WalletPass) -> WalletPass {
        func cut(_ words: String, _ most: Int = longest.short) -> String { words.count > most ? String(words.prefix(most)) : words }
        var pass = pass
        pass.organization = cut(pass.organization)
        pass.summary = cut(pass.summary)
        pass.title = cut(pass.title)
        for index in pass.entries.indices { (pass.entries[index].label, pass.entries[index].words) = (cut(pass.entries[index].label), cut(pass.entries[index].words, longest.line)) }
        if let words = pass.code?.words { pass.code?.words = cut(words, longest.line) }
        return pass
    }

    // MARK: Lines

    func entry(_ id: UUID) -> WalletEntry? { pass.entries.first { $0.id == id } }

    /// Lines as the sheet lists them: by place, from the top of the pass down.
    var entries: [WalletEntry] { WalletEntry.Place.allCases.flatMap { place in pass.entries.filter { $0.place == place } } }

    func addEntry() {
        guard pass.entries.count < Self.mostEntries else { return }
        // Where there's still room, or else the back, which has no end.
        var trial = pass
        let new = WalletEntry(place: [.main, .below, .bottom].first { place in
            trial.entries = pass.entries + [WalletEntry(place: place, words: "x")]
            return trial.layout.left.isEmpty
        } ?? .back)
        pass.entries.append(new)
    }

    func change(_ id: UUID, _ change: (inout WalletEntry) -> Void) {
        guard let index = pass.entries.firstIndex(where: { $0.id == id }) else { return }
        change(&pass.entries[index])
    }

    func removeEntry(_ id: UUID) { pass.entries.removeAll { $0.id == id } }

    /// Moves a line among those in its place.
    func canMove(_ id: UUID, by offset: Int) -> Bool { neighbor(of: id, by: offset) != nil }

    func move(_ id: UUID, by offset: Int) {
        guard let other = neighbor(of: id, by: offset), let index = pass.entries.firstIndex(where: { $0.id == id }) else { return }
        pass.entries.swapAt(index, other)
    }

    private func neighbor(of id: UUID, by offset: Int) -> Int? {
        guard let place = entry(id)?.place else { return nil }
        let there = pass.entries.indices.filter { pass.entries[$0].place == place }
        guard let index = there.firstIndex(where: { pass.entries[$0].id == id }), there.indices.contains(index + offset) else { return nil }
        return there[index + offset]
    }

    /// What's wrong with a line, for whoever it's for or for the person shown.
    func problems(of entry: WalletEntry) -> [String] {
        let strays = strays(in: entry.words)
        guard strays.isEmpty else { return strays }
        if shownPass.layout.left.contains(where: { $0.id == entry.id }) { return ["There’s no room for this there, so Wallet leaves it off. Move it, or put it on the back."] }
        if let other = withoutRoom[entry.id], other.place == entry.place {
            return ["There’s no room for this on \(other.name)’s pass, so Wallet leaves it off there. Move it, or put it on the back."] + blanks(in: entry.words)
        }
        return blanks(in: entry.words)
    }

    // MARK: The code

    var codeKind: WalletCode.Kind? {
        get { pass.code?.kind }
        set {
            guard let newValue else {
                formerCode = pass.code
                pass.code = nil
                return
            }
            var code = pass.code ?? formerCode ?? WalletCode(words: data.usualBarcodeValue(for: newValue.symbology, context: context))
            code.kind = newValue
            pass.code = code
        }
    }

    /// Whether signing the code is anything to choose here. How it's signed is said on the card, with Insert ▸ Signed Code.
    var offersSigning: Bool { pass.code.map { $0.signing != nil || usualSigning != nil && $0.kind.symbology.canBeSigned } ?? false }

    var isSigned: Bool {
        get { pass.code?.signing != nil }
        set { pass.code?.signing = newValue ? usualSigning : nil }
    }

    /// What the key was called when the code was made.
    var signerName: String { (usualSigning?.keyName).map { CodeAnswer.shown($0) } ?? "" }

    /// The key the code is signed with is still being read, so nothing's known yet of whether it can be.
    var isWaitingForKey: Bool { isSigned && SigningKeys.shared.isWaiting }

    /// Keys have come, gone or been read: the code is made again.
    func keysChanged() { keyRevision += 1 }

    var codeProblems: [String] {
        _ = keyRevision
        guard let code = pass.code else { return [] }
        if code.words.isBlank { return ["There’s nothing in the code yet."] }
        let strays = strays(in: code.words)
        guard strays.isEmpty, let own = shownPass.code else { return strays }
        if own.words.isBlank { return blanks(in: code.words) }
        guard !isWaitingForKey else { return [] }
        do {
            _ = try BarcodeEncoder.encode(own.message(), as: own.kind.symbology)
            return blanks(in: code.words)
        } catch let BarcodeError.cannotSign(problem) {
            return ["It can’t be signed, so no pass can be made. \(BarcodeError.cannotSign(problem).localizedDescription) \(problem.remedy)"]
        } catch {
            return [(personName.map { "\($0): " } ?? "") + error.localizedDescription]
        }
    }

    /// What's no problem for making passes, and may be one for reading them.
    var codeNote: String? {
        guard let code = pass.code, let misread, misread.code == code else { return nil }
        return "\(misread.name.map { "\($0)’s" } ?? "The") code has letters that some scanners misread in this kind. A QR Code is safer."
    }

    // MARK: The photo and the day it runs out

    var photoFields: [DataField] { data.fields.filter { $0.kind == .picture } }
    /// The fields with a day in them, and one that was chosen before it became something else.
    var dayFields: [DataField] { data.fields.filter { $0.isDate || $0.id == pass.expiryField } }
    /// The chosen one, when the badge has no such field any more. It stays chosen: without a word, passes would be good forever.
    var lostDayField: FieldID? { pass.expiryField.flatMap { data.field(id: $0) == nil ? $0 : nil } }

    /// What the Kit says is wrong with the pass of the person shown.
    private func problem(_ isWanted: (WalletPassProblem) -> Bool) -> String? {
        guard personName != nil else { return nil }
        return shownTrouble.first { if case let .pass(problem) = $0.kind { isWanted(problem) } else { false } }?.message
    }

    var photoNote: String? { problem { $0 == .missingPhoto } }

    var expiryProblem: String? {
        guard let id = pass.expiryField else { return nil }
        guard let field = data.field(id: id) else { return "The date it runs out on isn’t a field of this badge any more. \(Self.choice)" }
        guard field.isDate else { return "“\(field.name)” isn’t for dates any more. \(Self.choice)" }
        return problem { $0 == .noExpiry || $0 == .hasRunOut }
    }

    private static let choice = "No pass can be made until you choose another, or that it doesn’t run out."

    /// What no date comes to, which is easy to choose without thinking of somebody who leaves.
    var expiryNote: String? { pass.expiryField == nil ? "Without a date, people’s passes are good forever." : nil }

    // MARK: The logo

    /// Takes a picture on the card for the logo, or none.
    func useLogo(_ asset: AssetID?) {
        logoProblem = nil
        pass.logo = asset
    }

    /// Takes a picture file for the logo.
    func useLogo(from url: URL) {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        guard let file = ImageImport.read(url) else {
            logoProblem = "“\(url.lastPathComponent)” isn’t a picture that DogTags can read."
            return
        }
        // A small picture of it is all a pass has a use for.
        guard let picture = LogoPicture(file.data, fileExtension: file.fileExtension) else {
            logoProblem = "“\(url.lastPathComponent)” couldn’t be read. Try another, or save it as a PNG."
            return
        }
        logoProblem = nil
        let id = assets.add(picture.png, fileExtension: "png")
        chosenLogos[id] = picture
        pass.logo = id
    }

    // MARK: What it comes to

    /// The person's own pass. Everything the picture and the notes say is of this.
    var shownPass: WalletPass { shownOne.pass }
    /// What's wrong with it.
    private var shownTrouble: [RecordProblem] { shownOne.problems }

    /// It's asked for many times as the sheet is drawn, and made once for each change.
    private var shownOne: (pass: WalletPass, problems: [RecordProblem]) {
        let revision = keyRevision
        if let made, made.from == pass, made.revision == revision { return made.one }
        let people = PassPeople(pass, on: badge, assets: assets, context: context), one = (people.pass(for: person), people.trouble(for: person)?.problems ?? [])
        made = (pass, revision, one)
        return one
    }

    @ObservationIgnored private var made: (from: WalletPass, revision: Int, one: (pass: WalletPass, problems: [RecordProblem]))?

    var face: PassFace {
        _ = keyRevision
        return PassFace(shownPass)
    }

    /// The key to the person's photo as the pass shows it.
    var photoKey: RecordPictureKey? { pass.photoField.flatMap { person.pictures[$0] }.map { RecordPictureKey($0, pixels: 270) } }

    func readPhoto(_ key: RecordPictureKey?) async {
        guard let key, let file = assets[key.asset] else { return photo = nil }
        let image = await RecordPictures.picture(key, from: file)
        if !Task.isCancelled { photo = image.map { (key, $0) } }
    }

    func readLogo(_ asset: AssetID?) async {
        guard let asset, let file = assets[asset] else { return logo = nil }
        let image = await Task.detached { LogoPicture.image(file, fileExtension: asset.fileExtension) }.value
        if !Task.isCancelled { logo = image.map { (asset, $0) } }
    }

    /// What the picture of the person's badge depends on; nil when the pass doesn't show it.
    struct ArtworkKey: Equatable {
        let frame: CGRect
        let background: RGBAColor
        let ink: RGBAColor
        let keys: Int
    }
    var artworkKey: ArtworkKey? {
        guard pass.showsCard else { return nil }
        return ArtworkKey(frame: shownPass.cardLayout.frame(of: badge.size), background: pass.background, ink: pass.ink, keys: keyRevision)
    }

    func drawArtwork(_ key: ArtworkKey?) async {
        guard key != nil else { return artwork = nil }
        let badge = badge, person = person, own = shownPass, assets = assets, context = context
        let image = await Task.detached(priority: .userInitiated) {
            var card = badge
            card.pass = own
            card = card.withOnlyItsPass.merged(with: person, context: context)
            // Its words are the person's already, and could have braces in them.
            card.pass = own
            return WalletPassFile.artwork(of: card, assets: assets, scale: 2)
        }.value
        if !Task.isCancelled { artwork = image }
    }

    /// How to have more of the badge, when something on the pass takes its room.
    var cardTip: String? {
        let own = shownPass, title = !PassFace.oneLine(own.title).isBlank, corner = own.cardLayout.corner != nil
        guard title || corner else { return nil }
        return "For a larger badge, leave \(title && corner ? "the title and the top corner" : title ? "the title" : "the top corner") empty."
    }

    /// Whether the words can be told from what's behind them.
    var colorProblem: String? {
        let words = pass.ink.contrast(with: pass.background), labels = pass.labelInk.contrast(with: pass.background)
        guard min(words, labels) < 3 else { return nil }
        return "\(words < 3 && labels < 3 ? "The words are" : words < 3 ? "What the lines say is" : "What the lines are called is") hard to read on that background."
    }

    /// The pass as the badge keeps it, with nothing empty in it.
    var result: WalletPass {
        var pass = pass
        pass.entries.removeAll { $0.words.isBlank && $0.label.isBlank }
        if pass.code?.words.isBlank == true { pass.code = nil }
        return pass
    }

    var actionName: String { original == nil ? "Set Up Wallet Pass" : "Change Wallet Pass" }

    /// The file of a logo that was chosen here and is still on the pass, for the badge to keep.
    var newLogo: Data? { result.logo.flatMap { chosenLogos[$0]?.png } }

    /// What the look at everybody depends on.
    struct Checked: Equatable {
        let pass: WalletPass
        let keys: Int
    }
    var checkedFor: Checked { Checked(pass: pass, keys: keyRevision) }

    /// Looks at everybody's pass, a moment after the typing pauses.
    func check() async {
        try? await Task.sleep(for: .milliseconds(250))
        // It isn't called one that can't be made while its key is still being read.
        guard !Task.isCancelled, !isWaitingForKey else { return }
        let people = PassPeople(result, on: badge, assets: assets, context: context), records = data.records, everybody = records.isEmpty ? [person] : records, code = pass.code
        let work = Task.detached(priority: .userInitiated) {
            (troubles: try await people.troubles(of: records, progress: WorkProgress(total: records.count)), misread: try await people.firstMisread(of: everybody),
             withoutRoom: try await people.firstWithoutRoom(of: records))
        }
        let found = await withTaskCancellationHandler { try? await work.value } onCancel: { work.cancel() }
        guard let found, !Task.isCancelled else { return }
        if !records.isEmpty { report = PassReport(found.troubles, of: records.count) }
        withoutRoom = found.withoutRoom.reduce(into: [:]) { lines, one in
            if let place = entry(one.key)?.place { lines[one.key] = (Self.name(of: one.value, in: data, context: context), place) }
        }
        misread = code.flatMap { code in found.misread.map { (records.isEmpty ? nil : Self.name(of: $0, in: data, context: context), code) } }
    }

    // MARK: Fields in the words

    /// Names in braces that aren't fields, and fields with nothing to write.
    func strays(in words: String) -> [String] {
        for token in FieldTokens.tokens(in: words) {
            guard let field = data.field(named: token.name) else { return ["There’s no field called “\(token.name)”."] }
            if field.kind == .picture { return ["“\(field.name)” is a picture, so nothing is written for it."] }
        }
        return []
    }

    /// The person's fields with nothing in them.
    private func blanks(in words: String) -> [String] {
        guard let personName else { return [] }
        var seen = Set<FieldID>()
        return FieldTokens.tokens(in: words).compactMap { token in
            guard let field = data.field(named: token.name), field.kind != .picture, seen.insert(field.id).inserted,
                  data.value(of: field, in: person, context: context).isBlank else { return nil }
            return "\(personName)’s \(field.name) is empty."
        }
    }

    var wordChoices: [InsertFieldChoice] { InsertFieldChoice.choices(for: data.fields, context: context) }
    /// In a code, dates are as readers want them.
    var codeChoices: [InsertFieldChoice] { StripeFields.choices(for: data, context: context) }
}

/// A picture made ready to be a pass's logo: a PNG, upright, no larger than there's use for.
nonisolated struct LogoPicture: Sendable {
    let png: Data

    /// Wallet draws a logo at most 160 points wide, so this is sharp on any phone, with some to spare.
    static let longEdge = 960

    /// Nil when it isn't a picture that can be read.
    init?(_ data: Data, fileExtension: String) {
        guard let image = Self.image(data, fileExtension: fileExtension) else { return nil }
        let made = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(made, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        png = made as Data
    }

    static func image(_ data: Data, fileExtension: String) -> CGImage? {
        guard fileExtension.lowercased() == "pdf" || data.starts(with: Array("%PDF".utf8)) else { return try? RecordPhotoImport.decode(data, longEdge: longEdge) }
        guard let provider = CGDataProvider(data: data as CFData), let page = CGPDFDocument(provider)?.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox), turned = page.rotationAngle % 180 != 0
        let shape = turned ? CGSize(width: box.height, height: box.width) : box.size
        guard shape.width.isFinite, shape.height.isFinite, shape.width > 0, shape.height > 0 else { return nil }
        let scale = Double(longEdge) / max(shape.width, shape.height), width = max(Int(shape.width * scale), 1), height = max(Int(shape.height * scale), 1)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        // The page's own transform never makes it larger, so that's done here.
        context.scaleBy(x: scale, y: scale)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: shape), rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        return context.makeImage()
    }
}
