import CoreGraphics
import DogTagsKit
import Foundation

/// A pass as the picture of it shows it: what's on it for one person, in the places Wallet has room for.
nonisolated struct PassFace: Equatable, Sendable {
    struct Line: Equatable, Identifiable, Sendable {
        let id: UUID
        let label: String
        let words: String
    }

    let organization: String
    let title: String
    /// The front's lines by place, only those that Wallet shows.
    let lines: [WalletEntry.Place: [Line]]
    let code: WalletCode?
    /// Nil when the code can't be made of what's in it.
    let symbol: BarcodeSymbol?
    let background: RGBAColor
    let ink: RGBAColor
    let labelInk: RGBAColor
    let canBeShared: Bool
    /// What's on the front and the back of one with the card on it; nil for one without.
    let card: Card?

    struct Card: Equatable, Sendable {
        let corner: Line?
        /// In the band along the bottom.
        let lines: [Line]
        let back: [Line]
    }

    /// `pass` has the person's own details in it already.
    init(_ pass: WalletPass) {
        organization = Self.oneLine(pass.organization)
        title = Self.oneLine(pass.title)
        lines = pass.layout.shown.mapValues { $0.map { Self.line($0, isBack: $0.place == .back) } }
        card = pass.showsCard ? { Card(corner: $0.corner.map { Self.line($0) }, lines: $0.lines.map { Self.line($0) }, back: $0.back.map { Self.line($0, isBack: true) }) }(pass.cardLayout) : nil
        code = pass.code
        symbol = pass.code.flatMap { try? BarcodeEncoder.encode($0.message(), as: $0.kind.symbology) }
        background = pass.background
        ink = pass.ink
        labelInk = pass.labelInk
        canBeShared = pass.canBeShared
    }

    private static func line(_ entry: WalletEntry, isBack: Bool = false) -> Line {
        Line(id: entry.id, label: oneLine(entry.label), words: isBack ? String(entry.words.prefix(1_000)) : oneLine(entry.words))
    }

    /// Words of several lines on one, as a pass has them on its front, and as many as there's any use drawing.
    static func oneLine(_ words: String) -> String { words.prefix(200).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ") }

    /// Everything on it in words, for whoever can't see the picture.
    func spoken(for name: String?, side: PassSide) -> String {
        func said(_ lines: [Line]) -> [String] { lines.map { [$0.label, $0.words].filter { !$0.isBlank }.joined(separator: ": ") } }
        func said(_ place: WalletEntry.Place) -> [String] { said(lines[place] ?? []) }
        let whose = name.map { "\($0)’s pass" } ?? "an example of the pass", card = side == .older ? nil : card
        guard side != .back else {
            let back = card.map { said($0.back) } ?? said(.back)
            return (["Picture of the back of \(whose)"] + (back.isEmpty ? ["Nothing on the back"] : back)).joined(separator: ". ")
        }
        var parts = ["Picture of the front of \(whose)" + (side == .older ? " on an older iPhone" : "")]
        if !title.isBlank { parts.append(title) }
        if let card { parts += said([card.corner].compactMap(\.self)) + ["The badge"] + said(card.lines) } else { parts += [.corner, .main, .below, .bottom].flatMap(said) }
        if let code { parts.append(symbol == nil ? "The \(code.kind.title) can’t be made" : "\(code.kind.title)" + (code.showsWords ? " with \(code.words) under it" : "")) }
        return parts.joined(separator: ". ")
    }
}

/// What the picture of a pass shows of it.
nonisolated enum PassSide: Hashable, Sendable {
    case front, back
    /// The front of one with the card on it, on a phone that doesn't show cards.
    case older
}

extension WalletCode.Kind {
    nonisolated var title: String { symbology.title }
}

extension WalletEntry.Place {
    nonisolated var title: String {
        switch self {
        case .corner: "Top Corner"
        case .main: "Main"
        case .below: "Middle"
        case .bottom: "Bottom"
        case .back: "Back"
        }
    }
}

extension WalletCode {
    /// Whether scanners may take its letters for others. Nothing in a pass tells them which letters a code is written in. They take a QR code for any,
    /// but these for the letters of Western Europe.
    nonisolated var mayBeMisread: Bool { (kind == .aztec || kind == .pdf417) && words.unicodeScalars.contains { $0.value > 255 } }
}
