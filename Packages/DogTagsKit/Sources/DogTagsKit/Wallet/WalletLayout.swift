import CoreGraphics
import Foundation

/// What of a pass shows on its front, and where, by what Apple says a generic pass has room for. Nobody has seen how every iPhone draws one: a
/// long text is made smaller there, and then cut.
public struct WalletLayout: Hashable, Sendable {
    /// What shows in each place, in order. Entries with nothing in them are left out, and the ones after them move up.
    public private(set) var shown: [WalletEntry.Place: [WalletEntry]] = [:]
    /// What there's no room for, in order. It isn't put in the pass at all.
    public private(set) var left: [WalletEntry] = []

    public subscript(place: WalletEntry.Place) -> [WalletEntry] { shown[place] ?? [] }

    /// The most entries that show in a place; nil for the back, which has no end.
    public static func most(in place: WalletEntry.Place) -> Int? {
        switch place {
        case .corner: 3
        case .main: 1
        case .below, .bottom: 4
        case .back: nil
        }
    }

    /// The most entries below the photo and at the bottom together, with a code of this kind: a square one takes some of their room.
    public static func mostBelow(with code: WalletCode.Kind?) -> Int { code?.isSquare == true ? 4 : 8 }

    /// The largest a logo is shown, in points.
    public static let logoSize = CGSize(width: 160, height: 50)
    /// The largest a photo is shown, in points, and how wide it may be for its height, by Apple's design guidelines for Wallet: 90 points high, and 60
    /// to 90 wide. More than that is cut off at the edges, so one that's wider than it's tall becomes a square.
    public static let photoSize = CGSize(width: 90, height: 90)
    public static let photoAspects: ClosedRange<Double> = 2.0 / 3...1
    /// The picture on the lock screen and in mail, in points, by Apple's design guidelines for Wallet. It was 29 once, and is made smaller where it
    /// still is.
    public static let iconSize = CGSize(width: 38, height: 38)

    init(_ entries: [WalletEntry], code: WalletCode.Kind?) {
        for entry in entries where !WalletPassFile.plain(entry.words).isEmpty {
            if let most = Self.most(in: entry.place), self[entry.place].count >= most { left.append(entry) } else { shown[entry.place, default: []].append(entry) }
        }
        // What's below comes before what's at the bottom.
        let room = max(Self.mostBelow(with: code) - self[.below].count, 0)
        guard self[.bottom].count > room else { return }
        let cut = Set(self[.bottom].dropFirst(room).map(\.id)).union(left.map(\.id))
        shown[.bottom] = Array(self[.bottom].prefix(room))
        left = entries.filter { cut.contains($0.id) }
    }
}

extension WalletCode.Kind {
    /// Whether it's as tall as it's wide, rather than a strip across the pass.
    public var isSquare: Bool { self == .qr || self == .aztec }
}

extension WalletPass {
    /// What shows of it, and what there's no room for. For one person's pass, take the pass of `BadgeDesign.merged(with:)`.
    public var layout: WalletLayout { WalletLayout(entries, code: code?.kind) }
}

// MARK: With the card on it

/// Where things go on a pass that has a picture of the card on it, which Apple calls a poster generic pass. Its artwork fills it, and Wallet draws the
/// rest over that: a title and a corner at the top, a band along the bottom with lines in it, and the code, which hangs over the band's edge.
///
/// Apple's guidelines give the artwork's size and no more. The rest was measured on what iOS 27 draws, on phones from the narrowest to the widest,
/// with room to spare for the one that leaves the least.
public struct WalletCardLayout: Hashable, Sendable {
    /// The artwork, in points.
    public static let artworkSize = CGSize(width: 358, height: 448)
    /// Phones narrower than the artwork is for cut off up to 20 points at each side of it.
    static let sides: ClosedRange<Double> = 28...330
    /// Where the card may begin, when there's nothing over it, and under a title or a corner.
    static let top = 12.0, belowTitle = 48.0
    /// Where it has to end: the band begins at 336.
    static let bottom = 326.0
    /// How much higher the code begins with words under it.
    static let codeWords = 14.0

    /// At the top right.
    public let corner: WalletEntry?
    /// In the band, beside one another. There's room for four, but a name needs half of it.
    public let lines: [WalletEntry]
    /// On the back: what a pass without the card has room for on its front, and then what's on the back of that one. Most of it is on the card.
    public let back: [WalletEntry]
    let hasTop: Bool
    private let end: Double

    static let mostLines = 2

    /// `pass` has the person's own details in it.
    public init(_ pass: WalletPass) {
        let entries = pass.entries.filter { !WalletPassFile.plain($0.words).isEmpty }
        func all(_ places: WalletEntry.Place...) -> [WalletEntry] { places.flatMap { place in entries.filter { $0.place == place } } }
        let corners = all(.corner), band = all(.main, .below)
        corner = corners.first
        lines = Array(band.prefix(Self.mostLines))
        back = corners.dropFirst() + band.dropFirst(Self.mostLines) + all(.bottom, .back)
        hasTop = corner != nil || !WalletPassFile.oneLine(pass.title).isEmpty
        end = pass.code.map { Self.codeTop($0.kind) - ($0.showsWords ? Self.codeWords : 0) } ?? Self.bottom
    }

    /// Where the card has to end above a code. Square ones reach higher.
    private static func codeTop(_ kind: WalletCode.Kind) -> Double {
        switch kind {
        case .qr: 198
        case .aztec: 182
        case .pdf417: 267
        case .code128: 272
        }
    }

    /// Where a card of this size goes on the artwork, from its top left: as large as there's room for, the right way up, in the middle of the room.
    public func frame(of card: CGSize) -> CGRect {
        guard card.width.isFinite, card.height.isFinite, card.width > 0, card.height > 0 else { return .zero }
        let start = hasTop ? Self.belowTitle : Self.top, room = CGSize(width: Self.sides.upperBound - Self.sides.lowerBound, height: end - start)
        let scale = min(room.width / card.width, room.height / card.height), size = CGSize(width: card.width * scale, height: card.height * scale)
        return CGRect(x: Self.sides.lowerBound + (room.width - size.width) / 2, y: start + (room.height - size.height) / 2, width: size.width, height: size.height)
    }
}

extension WalletPass {
    /// What of it shows with the card, and where. For one person's pass, take the pass of `BadgeDesign.merged(with:)`.
    public var cardLayout: WalletCardLayout { WalletCardLayout(self) }
}
