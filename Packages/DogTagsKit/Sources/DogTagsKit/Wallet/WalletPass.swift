import Foundation

/// The pass each person can keep in Apple Wallet beside their card: what's on it, and where. Words have fields in them as text layers do: who gives
/// it out, what it is, its title, its entries and what they're called, and its code.
///
/// It's a pass to show and to scan, as printed badges are. Phones that open doors take a pass only Apple's partners can make, and this isn't one.
public struct WalletPass: Hashable, Sendable {
    /// Who gives it out. It's on the lock screen and in Wallet's settings.
    public var organization: String
    /// What it is in a few words, which VoiceOver reads: "Staff badge".
    public var summary: String
    /// Beside the logo, at the top.
    public var title: String
    public var logo: AssetID?
    /// The picture field with the person's photo; nil for none.
    public var photoField: FieldID?
    public var entries: [WalletEntry]
    public var code: WalletCode?
    public var background: RGBAColor
    /// The color of what entries say, and of what they're called.
    public var ink: RGBAColor
    public var labelInk: RGBAColor
    /// The date field it's good until, to the end of that day; nil for a pass that doesn't run out. When the badge has no such field any more, or
    /// it has no days in it, there's no pass for anybody until another is chosen.
    public var expiryField: FieldID?
    /// Whether Wallet offers to send it to somebody else. It only takes the button away: nothing keeps a pass from being passed on.
    public var canBeShared: Bool
    /// Whether it has a picture of the person's card on it, on phones that show one: those with iOS 27 or later. The others show the pass without.
    public var showsCard: Bool

    public init(organization: String = "", summary: String = "", title: String = "", logo: AssetID? = nil, photoField: FieldID? = nil,
                entries: [WalletEntry] = [], code: WalletCode? = nil, background: RGBAColor = .white, ink: RGBAColor = .black,
                labelInk: RGBAColor = .black, expiryField: FieldID? = nil, canBeShared: Bool = false, showsCard: Bool = false) {
        self.organization = organization
        self.summary = summary
        self.title = title
        self.logo = logo
        self.photoField = photoField
        self.entries = entries
        self.code = code
        self.background = background
        self.ink = ink
        self.labelInk = labelInk
        self.expiryField = expiryField
        self.canBeShared = canBeShared
        self.showsCard = showsCard
    }
}

/// Something a pass says, with what it's called in small letters over it.
public struct WalletEntry: Hashable, Identifiable, Sendable {
    public enum Place: String, Codable, CaseIterable, Sendable {
        /// The top corner, which shows when passes are stacked.
        case corner
        /// Large, beside the photo.
        case main
        case below
        case bottom
        /// The back, for as much as anybody likes.
        case back
    }

    public var id: UUID
    public var place: Place
    public var label: String
    public var words: String

    public init(id: UUID = UUID(), place: Place = .below, label: String = "", words: String = "") {
        self.id = id
        self.place = place
        self.label = label
        self.words = words
    }
}

/// The code on a pass, to scan.
public struct WalletCode: Hashable, Sendable {
    /// The kinds Wallet draws.
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case qr, aztec, pdf417, code128
    }

    public var kind: Kind
    public var words: String
    /// Whether what's in it is written under it too, for a scanner that can't read a screen.
    public var showsWords: Bool
    /// The key it's signed with, as a barcode on the card can be; nil for a code that isn't signed. A Code 128 has no room for a signature.
    public var signing: CodeSigning?

    public init(kind: Kind = .qr, words: String = "", showsWords: Bool = false, signing: CodeSigning? = nil) {
        self.kind = kind
        self.words = words
        self.showsWords = showsWords
        self.signing = signing
    }
}

// MARK: Reading and writing

extension WalletPass: Codable {
    private enum CodingKeys: String, CodingKey {
        case organization, summary, title, logo, photoField, entries, code, background, ink, labelInk, expiryField, canBeShared, showsCard
    }

    /// The most entries read from a file: far more than a pass shows.
    static let mostEntries = 200

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(organization: container.decode(.organization, or: ""), summary: container.decode(.summary, or: ""), title: container.decode(.title, or: ""),
                  logo: container.decode(.logo, or: nil), photoField: container.decode(.photoField, or: nil),
                  entries: Array(container.decodeLossyArray(.entries).prefix(Self.mostEntries)), code: container.decode(.code, or: nil),
                  background: container.decode(.background, or: .white), ink: container.decode(.ink, or: .black),
                  labelInk: container.decode(.labelInk, or: .black),
                  // One that can't be read isn't passed over: the passes would be good forever.
                  expiryField: try container.decodeIfPresent(FieldID.self, forKey: .expiryField),
                  canBeShared: container.decode(.canBeShared, or: false), showsCard: container.decode(.showsCard, or: false))
        // They're found by their ids, so ones that share one (in a damaged file) each get their own.
        var seen = Set<UUID>()
        for index in entries.indices where !seen.insert(entries[index].id).inserted { entries[index].id = UUID() }
    }
}

extension WalletEntry: Codable {
    private enum CodingKeys: String, CodingKey { case id, place, label, words }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: container.decode(.id, or: UUID()), place: container.decode(.place, or: .back), label: container.decode(.label, or: ""),
                  words: container.decode(.words, or: ""))
    }
}

extension WalletCode: Codable {
    private enum CodingKeys: String, CodingKey { case kind, words, showsWords, signing }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A signature that can't be read isn't passed over: the code would be made without one.
        self.init(kind: container.decode(.kind, or: .qr), words: container.decode(.words, or: ""), showsWords: container.decode(.showsWords, or: false),
                  signing: try container.decodeIfPresent(CodeSigning.self, forKey: .signing))
    }
}
