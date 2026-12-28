import Foundation

/// What's wrong with one person's Wallet pass.
public enum WalletPassProblem: Hashable, Sendable {
    /// Nothing says who gives it out, which Wallet asks for.
    case noOrganization
    /// The code has nothing in it for the person, or something its kind can't hold, or it can't be signed.
    case code(BarcodeError)
    /// A Code 128 with bars too fine on a phone's screen for most scanners.
    case codeTooFine
    /// There's no date in the field it's good until.
    case noExpiry
    /// That day is past, so Wallet would put it with the ones that have run out.
    case hasRunOut
    /// The person has no photo, or the badge's file has lost it.
    case missingPhoto
    /// It says more than any pass should.
    case tooMuch

    /// Whether there can't be a pass until it's put right. With the others there's one, but not as it was meant.
    public var keepsPassFromBeingMade: Bool {
        switch self {
        case .noOrganization, .code, .noExpiry, .tooMuch: true
        case .codeTooFine, .hasRunOut, .missingPhoto: false
        }
    }
}

extension RecordProblem {
    /// Whether it keeps the record's Wallet pass from being made. `WalletPassFile` throws for it.
    public var keepsPassFromBeingMade: Bool { if case let .pass(problem) = kind { problem.keepsPassFromBeingMade } else { false } }
}

extension BadgeDesign {
    /// What's wrong with a record's Wallet pass, the worst first; none when the badge has no pass. They're apart from `problems(for:)`: a pass that can't be
    /// made doesn't keep a card from being printed, nor the other way round. With the badge's `assets`, a photo that isn't among them is found too.
    ///
    /// An entry that's left off because it's empty is no problem, but for the main one: that's the name. What there's no room for on a person's pass is
    /// in the `layout` of theirs: an entry that's empty for one leaves its room to the others.
    ///
    /// When the pass has the card on it, what's wrong with the front of that is here too, and keeps no pass from being made.
    public func passProblems(for record: BadgeRecord, context: ValueContext = ValueContext(), assets: AssetStore? = nil,
                             keyring: SigningKeyring = .shared) -> [RecordProblem] {
        guard let pass else { return [] }
        var finder = ProblemFinder(data: data, record: record, context: context, assets: assets, keyring: keyring)
        finder.check(pass)
        // What's wrong with the picture of the card is what would print wrong, but for the stripe and the chip, which nobody sees.
        if pass.showsCard { finder.look(through: front, on: .front) }
        return finder.problems.filter(\.keepsPassFromBeingMade) + finder.problems.filter { !$0.keepsPassFromBeingMade }
    }
}

extension ProblemFinder {
    mutating func check(_ pass: WalletPass) {
        let own = OwnPass(pass, merger: merger)
        /// Words with names in braces that aren't fields', once for all of them.
        let shown = [pass.organization, pass.summary, pass.title] + pass.entries.flatMap { [$0.label, $0.words] } + [pass.code?.words].compactMap(\.self)
        checkTokens(in: shown.joined(separator: "\n"), includingEmpty: false, of: nil, on: .front, thing: "Wallet pass")
        for entry in pass.entries where entry.place == .main { checkTokens(in: entry.words, includingEmpty: true, of: nil, on: .front, thing: "Wallet pass") }
        var seen = Set<RecordProblem>()
        problems.removeAll { !seen.insert($0).inserted }

        if WalletPassFile.oneLine(own.pass.organization).isEmpty {
            add(.noOrganization, "\(title)’s Wallet pass can’t be made: it doesn’t say who gives it out.")
        }
        if own.isTooMuch { add(.tooMuch, "\(title)’s Wallet pass can’t be made: there’s too much on it. Shorten what’s on the back.") }
        do {
            if let code = try own.code(with: keyring), code.kind == .code128, code.symbol.columns > Self.widestCode {
                add(.codeTooFine, "\(title)’s Code 128 is long for a phone’s screen, so it may not scan. A QR code holds more.")
            }
        } catch {
            let error = error as? BarcodeError ?? .tooLong(pass.code?.kind.symbology ?? .qr)
            let reason = switch error {
            case .empty: "its code has nothing in it."
            case let .cannotSign(problem): "its code can’t be signed. \(error.localizedDescription) \(problem.remedy)"
            default: "its code can’t hold what it’s given. \(error.localizedDescription)"
            }
            add(.code(error), "\(title)’s Wallet pass can’t be made: \(reason)")
        }
        if pass.expiryField != nil {
            if let day = own.expiry {
                if let today = CivilDate(context.date, in: context.timeZone), day < today {
                    add(.hasRunOut, "\(title)’s Wallet pass ran out on \(OwnPass.words(for: day, locale: context.locale)).")
                }
            } else {
                add(.noExpiry, "\(title)’s Wallet pass can’t be made: there’s no date for it to run out on.")
            }
        }
        if let field = pass.photoField {
            if let picture = merger.record.pictures[field], data.field(id: field)?.kind == .picture {
                if let assets, !RenderImageCache.shared.source(picture.asset, in: assets).isReadable {
                    add(.missingPhoto, "\(title)’s photo is missing from the badge’s file, so the Wallet pass has none.")
                }
            } else {
                add(.missingPhoto, "\(title) has no photo for the Wallet pass.")
            }
        }
    }

    private mutating func add(_ problem: WalletPassProblem, _ message: String) { add(.pass(problem), message, nil, .front) }

    /// The most bars and spaces a Code 128 can be across and still have a point of the screen for each: a pass is some 350 points wide on most
    /// iPhones, and 320 or so without its edges.
    static let widestCode = 300
}

/// One person's pass, worked out from the badge's.
struct OwnPass {
    /// With the person's values in its words.
    let pass: WalletPass
    let context: ValueContext
    /// The last day it's good for; nil when it has none, though it should when it has a field for it.
    let expiry: CivilDate?
    /// The person's picture, if they have one and the pass shows it.
    let photo: RecordPicture?

    /// The most text in a pass, in bytes: some fifty pages, all but a little of which would be on the back.
    static let mostText = 100_000

    init(_ pass: WalletPass, merger: RecordMerger) {
        self.pass = merger.merged(pass)
        context = merger.text.context
        let index = merger.text.index
        expiry = pass.expiryField.flatMap(index.index(of:)).flatMap(merger.text.day)
        photo = pass.photoField.flatMap { field in index.index(of: field).flatMap { index.fields[$0].kind == .picture ? merger.record.pictures[field] : nil } }
    }

    var isTooMuch: Bool { pass.allWords.utf8.count > Self.mostText }

    /// The person's code: what a scanner reads, and how it's drawn, which shows that its kind holds it. Nil for a pass with no code. Throws a
    /// `BarcodeError` when there can't be one.
    func code(with keyring: SigningKeyring) throws -> (kind: WalletCode.Kind, message: String, symbol: BarcodeSymbol)? {
        guard let code = pass.code else { return nil }
        let message = try code.message(with: keyring)
        return (code.kind, message, try BarcodeEncoder.encode(message, as: code.kind.symbology))
    }

    static func words(for day: CivilDate, locale: Locale) -> String { LocaleFormats.formats(for: locale).text(for: day, as: .style(.medium)) }
}
