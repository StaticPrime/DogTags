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
