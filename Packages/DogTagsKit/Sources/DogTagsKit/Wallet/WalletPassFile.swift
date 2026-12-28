import CoreGraphics
import CryptoKit
import Foundation

/// Who passes are given out by, as Apple's certificate for them says.
public struct WalletIssuer: Hashable, Sendable {
    /// "pass.com.example.badge".
    public var passType: String
    public var team: String

    public init(passType: String, team: String) {
        self.passType = passType
        self.team = team
    }
}

/// Signs passes with an organization's own certificate from Apple. The certificate's private half stays with whatever is behind this.
public protocol WalletSigning: Sendable {
    var issuer: WalletIssuer { get }
    /// The detached signature (CMS) of a pass's manifest, with the certificates that lead from the organization's to Apple's.
    func signature(for manifest: Data, on date: Date) throws -> Data
}

/// Why a pass couldn't be made.
public enum WalletPassError: Error, Hashable, Sendable {
    /// Nothing on the badge says what goes on the pass.
    case noPass
    case noOrganization
    /// The code has nothing in it for this person, or something its kind can't hold, or it can't be signed: a sentence or two on which.
    case badCode(String)
    /// The field it's good until has no date for this person. Without one it would be good forever.
    case noExpiry
    /// There's more text on it than any pass should have.
    case tooMuch
    /// It isn't a certificate that signs passes: why not.
    case badCertificate(String)
    case noPrivateKey
    case certificateExpired(Date)
    case certificateNotYetGood(Date)
    /// macOS or the person said no to using the certificate's private key. Asking again for the next pass is no use.
    case refused
    case cantSign(String)
    /// More passes, or larger ones, than go in one file (see `WalletPassBundle`).
    case tooManyPasses
}

extension WalletPassError: LocalizedError {
    public var errorDescription: String? {
        func day(_ date: Date) -> String { date.formatted(date: .long, time: .omitted) }
        return switch self {
        case .noPass: "There’s no Wallet pass on this badge. Choose Card ▸ Wallet Pass to make one."
        case .noOrganization: "The pass doesn’t say who gives it out. Choose Card ▸ Wallet Pass, and type the organization’s name."
        case let .badCode(reason): reason
        case .noExpiry: "There’s no date for the pass to run out on. Put the date in the person’s record right, or let the pass be good forever."
        case .tooMuch: "There’s too much on the pass. Shorten what’s on its back."
        case let .badCertificate(reason): reason
        case .noPrivateKey:
            "The certificate’s private key isn’t with it, so it can’t sign. Choose the certificate on the Mac that asked Apple for it, or a .p12 file from there."
        case let .certificateExpired(date): "The certificate ran out on \(day(date)). Get a new one from Apple’s developer site, and choose that."
        case let .certificateNotYetGood(date): "The certificate isn’t good until \(day(date)). Check this Mac’s date, or choose another certificate."
        case .refused: "macOS didn’t let DogTags use the certificate’s private key. Try again, and allow it when you’re asked."
        case let .cantSign(reason): "The pass couldn’t be signed. \(reason)"
        case .tooManyPasses: "That’s more than Wallet takes in one file. Put fewer passes in it."
        }
    }
}

/// The `.pkpass` files Apple Wallet opens.
public enum WalletPassFile {
    public static let fileExtension = "pkpass"
    public static let typeIdentifier = "com.apple.pkpass-data"

    /// One person's pass, signed. The same person, badge and day make the same pass, all but the signature, and Wallet puts it in the place of the
    /// one with the same record and pass type that it had.
    ///
    /// Throws a `WalletPassError`, or whatever the signer does. Pictures that pass after pass has are kept, so it's quick for thousands, and it's
    /// safe from any thread. Signed codes are made with the keys in `keyring`.
    public static func data(for record: BadgeRecord, in design: BadgeDesign, assets: AssetStore, signer: any WalletSigning, date: Date = Date(),
                            context: ValueContext = ValueContext(), keyring: SigningKeyring = .shared) throws -> Data {
        guard let pass = design.pass else { throw WalletPassError.noPass }
        let own = OwnPass(pass, merger: RecordMerger(design.data, record: record, context: context))
        var files = WalletPictures.common(of: own.pass, assets: assets)
        files["pass.json"] = try json(for: own, record: record.id, wantsExpiry: pass.expiryField != nil, issuer: signer.issuer, keyring: keyring)
        if let photo = own.photo { files.merge(WalletPictures.thumbnail(of: photo, assets: assets)) { $1 } }
        if pass.showsCard { files.merge(WalletPictures.artwork(of: design.merged(with: record, context: context), assets: assets)) { $1 } }
        let manifest = try encoder.encode(files.mapValues { Insecure.SHA1.hash(data: $0).map { String(format: "%02x", $0) }.joined() })
        files["manifest.json"] = manifest
        files["signature"] = try signer.signature(for: manifest, on: date)
        return try archive(files.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
    }

    /// What fills the front of a pass with the card on it, as a phone gets it, `scale` dots to a point: the card on the pass's color, with nothing yet of
    /// what Wallet draws over that. `design` has the person's own details in it. Nil when it has no pass, or can't be drawn.
    public static func artwork(of design: BadgeDesign, assets: AssetStore, scale: Double) -> CGImage? {
        WalletPictures.artworkImage(of: design, assets: assets, scale: scale)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    /// Files in an archive that says nothing of when it was made.
    static func archive(_ files: [(name: String, data: Data)]) throws -> Data {
        // The first day there is for one, wherever the Mac is.
        let start = Calendar(identifier: .gregorian).date(from: DateComponents(year: 1980, month: 1, day: 1)) ?? Date(timeIntervalSince1970: 315_532_800)
        var writer = ZipWriter(date: start)
        // Pictures and passes are as small as they get.
        for file in files { try writer.add(file.name, file.data, compress: file.name.hasSuffix(".json")) }
        return try writer.finish()
    }
}

// MARK: What a pass says

extension WalletPassFile {
    /// `pass.json`, as Apple's Wallet documentation has it.
    private struct Contents: Encodable {
        struct Entry: Encodable {
            var key: String
            var label: String?
            var value: String
        }

        struct Generic: Encodable {
            var headerFields: [Entry]?
            var primaryFields: [Entry]?
            var secondaryFields: [Entry]?
            var auxiliaryFields: [Entry]?
            var backFields: [Entry]?
        }

        /// With the card's picture behind it.
        struct Poster: Encodable {
            var headerFields: [Entry]?
            var primaryFields: [Entry]?
            var backFields: [Entry]?
        }

        struct Barcode: Encodable {
            var format: String
            var message: String
            var messageEncoding: String
            var altText: String?
        }

        var formatVersion = 1
        var passTypeIdentifier: String
        var teamIdentifier: String
        var serialNumber: String
        var organizationName: String
        var description: String
        var logoText: String?
        var backgroundColor: String
        var foregroundColor: String
        var labelColor: String
        var expirationDate: String?
        var sharingProhibited: Bool
        var barcodes: [Barcode]?
        /// Phones that don't know the other kind show this one.
        var generic: Generic
        var posterGeneric: Poster?
        /// The band along the bottom of that, and whether the top of its picture is left as light as it is.
        var footerBackgroundColor: String?
        var suppressHeaderDarkening: Bool?
    }

    static func json(for own: OwnPass, record: RecordID, wantsExpiry: Bool, issuer: WalletIssuer, keyring: SigningKeyring) throws -> Data {
        let pass = own.pass, organization = oneLine(pass.organization), title = oneLine(pass.title), summary = oneLine(pass.summary)
        guard !organization.isEmpty else { throw WalletPassError.noOrganization }
        guard !own.isTooMuch else { throw WalletPassError.tooMuch }
        if wantsExpiry, own.expiry == nil { throw WalletPassError.noExpiry }
        let message: String?
        do {
            message = try own.code(with: keyring)?.message
        } catch BarcodeError.empty {
            throw WalletPassError.badCode("The pass’s code has nothing in it for this person.")
        } catch let BarcodeError.cannotSign(problem) {
            throw WalletPassError.badCode("The pass’s code can’t be signed. \(BarcodeError.cannotSign(problem).localizedDescription) \(problem.remedy)")
        } catch {
            throw WalletPassError.badCode("The pass’s code can’t hold what it’s given. \(error.localizedDescription)")
        }
        let layout = pass.layout, card = pass.showsCard ? pass.cardLayout : nil
        func fields(_ entries: [WalletEntry], _ place: WalletEntry.Place) -> [Contents.Entry]? {
            let fields = entries.enumerated().map { number, entry in
                let label = oneLine(entry.label)
                return Contents.Entry(key: "\(place.rawValue)\(number + 1)", label: label.isEmpty ? nil : label,
                                      value: place == .back ? plain(entry.words) : oneLine(entry.words))
            }
            return fields.isEmpty ? nil : fields
        }
        func entries(_ place: WalletEntry.Place) -> [Contents.Entry]? { fields(layout[place], place) }
        let background = pass.background.flattened(on: .white)
        let contents = Contents(
            passTypeIdentifier: issuer.passType, teamIdentifier: issuer.team, serialNumber: record.uuidString, organizationName: organization,
            description: summary.isEmpty ? title.isEmpty ? organization : title : summary, logoText: title.isEmpty ? nil : title,
            backgroundColor: background.wallet, foregroundColor: pass.ink.flattened(on: background).wallet,
            labelColor: pass.labelInk.flattened(on: background).wallet,
            expirationDate: own.expiry.map { lastMoment(of: $0, in: own.context.timeZone) }, sharingProhibited: !pass.canBeShared,
            barcodes: pass.code.flatMap { code in
                message.map { message in
                    // As the card's own codes are written, since nothing in a pass tells scanners which it is: they take QR codes for UTF-8, and
                    // read "£12" in the other as something else, but the other kinds for Latin-1, which has room for the most.
                    let isLatin = message.unicodeScalars.allSatisfy { $0.value < (code.kind == .qr ? 128 : 256) }
                    return [Contents.Barcode(format: code.kind.wallet, message: message, messageEncoding: isLatin ? "iso-8859-1" : "utf-8",
                                             altText: code.showsWords ? oneLine(code.words) : nil)]
                }
            },
            generic: Contents.Generic(headerFields: entries(.corner), primaryFields: entries(.main), secondaryFields: entries(.below),
                                      auxiliaryFields: entries(.bottom), backFields: entries(.back)),
            posterGeneric: card.map { Contents.Poster(headerFields: fields([$0.corner].compactMap(\.self), .corner), primaryFields: fields($0.lines, .main), backFields: fields($0.back, .back)) },
            footerBackgroundColor: card == nil ? nil : background.wallet, suppressHeaderDarkening: card == nil ? nil : true)
        return try encoder.encode(contents)
    }

    /// Text without the characters that only machines have a use for, its lines apart as they were.
    static func plain(_ text: String) -> String {
        let scalars = text.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars.compactMap { scalar -> Unicode.Scalar? in
            switch scalar {
            case "\t": " "
            // The other line breaks, such as the one some databases and spreadsheets have inside a value.
            case "\n", "\r", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}": "\n"
            default: scalar.properties.generalCategory == .control ? nil : scalar
            }
        }
        return String(String.UnicodeScalarView(scalars)).trimmed
    }

    /// The same on one line, as the front of a pass has it.
    static func oneLine(_ text: String) -> String { plain(text).split(whereSeparator: \.isNewline).map { String($0).trimmed }.joined(separator: " ") }

    /// The last second of a day somewhere, with how far that is from Greenwich then: "2026-12-24T23:59:59+01:00".
    static func lastMoment(of day: CivilDate, in zone: TimeZone) -> String {
        let end = Double(day.daysSince1970 + 1) * 86_400 - 1
        func offset(at seconds: Double) -> Int { zone.secondsFromGMT(for: Date(timeIntervalSince1970: seconds)) }
        // The clocks can change that night, so it's one of the offsets around then. When they go back at midnight the last hour comes twice, and
        // the day is over after the second, which is the one farther behind Greenwich.
        let near = [offset(at: end + 86_400), offset(at: end - 86_400)]
        let offset = near.filter { offset(at: end - Double($0)) == $0 }.min() ?? near[0]
        let minutes = abs(offset) / 60
        func two(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
        return "\(day.stored)T23:59:59\(offset < 0 ? "-" : "+")\(two(minutes / 60)):\(two(minutes % 60))"
    }
}

private extension WalletCode.Kind {
    var wallet: String {
        switch self {
        case .qr: "PKBarcodeFormatQR"
        case .aztec: "PKBarcodeFormatAztec"
        case .pdf417: "PKBarcodeFormatPDF417"
        case .code128: "PKBarcodeFormatCode128"
        }
    }
}

extension RGBAColor {
    /// "rgb(31, 111, 235)": passes have no colors that let others through.
    var wallet: String {
        func byte(_ component: Double) -> Int { Int((component * 255).rounded()) }
        return "rgb(\(byte(red)), \(byte(green)), \(byte(blue)))"
    }

    /// The color as it looks on an opaque one.
    func flattened(on other: RGBAColor) -> RGBAColor { other.mixed(with: self, alpha) }

    /// The color with so much of another in it, from 0 to 1.
    func mixed(with other: RGBAColor, _ share: Double) -> RGBAColor {
        func mix(_ from: Double, _ to: Double) -> Double { from + (to - from) * share }
        return RGBAColor(red: mix(red, other.red), green: mix(green, other.green), blue: mix(blue, other.blue))
    }

    /// How well two opaque colors are told apart, from 1 for the same one to 21 for black on white. Words take 4.5 to be read easily.
    public func contrast(with other: RGBAColor) -> Double {
        func light(_ color: RGBAColor) -> Double {
            func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
        }
        let one = light(self), two = light(other)
        return (max(one, two) + 0.05) / (min(one, two) + 0.05)
    }
}

// MARK: Several passes in one file

/// Several passes in one file (`.pkpasses`), which an iPhone adds all at once: for one person's, or to hand out from one phone.
public enum WalletPassBundle {
    public static let fileExtension = "pkpasses"
    public static let typeIdentifier = "com.apple.pkpasses-data"
    /// The most Apple says go in one, by their number and by the size of them all in bytes.
    public static let mostPasses = 10
    public static let mostBytes = 150_000_000

    /// `passes` are what `WalletPassFile.data` made, with a name for each. Names that can't be a file's, or that two have, are changed.
    /// Throws `WalletPassError.tooManyPasses` for more than there's room for, and `.noPass` for none.
    public static func data(of passes: [(name: String, pass: Data)]) throws -> Data {
        guard !passes.isEmpty else { throw WalletPassError.noPass }
        guard passes.count <= mostPasses, passes.reduce(0, { $0 + $1.pass.count }) <= mostBytes else { throw WalletPassError.tooManyPasses }
        var taken = Set<String>()
        return try WalletPassFile.archive(passes.map { pass in
            let name = fileName(pass.name)
            // One more than there are passes, so one of them is free.
            let free = ([name] + (2...passes.count + 1).map { "\(name) \($0)" }).first { taken.insert($0.lowercased()).inserted } ?? name
            return ("\(free).\(WalletPassFile.fileExtension)", pass.pass)
        })
    }

    /// A name with nothing in it that means something else to a file system, and no ending.
    static func fileName(_ name: String) -> String {
        var name = String(String.UnicodeScalarView(name.unicodeScalars.map { "/\\:".unicodeScalars.contains($0) ? "-" : $0 }
            .filter { $0.properties.generalCategory != .control })).trimmed
        if name.lowercased().hasSuffix(".\(WalletPassFile.fileExtension)") { name = String(name.dropLast(WalletPassFile.fileExtension.count + 1)).trimmed }
        name = String(name.prefix(80).drop { $0 == "." })
        return name.isEmpty ? "Pass" : name
    }
}
