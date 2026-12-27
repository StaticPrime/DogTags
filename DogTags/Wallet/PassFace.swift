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

    /// `pass` has the person's own details in it already.
    init(_ pass: WalletPass) {
        organization = Self.oneLine(pass.organization)
        title = Self.oneLine(pass.title)
        lines = pass.layout.shown.mapValues { $0.map { Line(id: $0.id, label: Self.oneLine($0.label), words: $0.place == .back ? String($0.words.prefix(1_000)) : Self.oneLine($0.words)) } }
        code = pass.code
        symbol = pass.code.flatMap { try? BarcodeEncoder.encode($0.message(), as: $0.kind.symbology) }
        background = pass.background
        ink = pass.ink
        labelInk = pass.labelInk
        canBeShared = pass.canBeShared
    }

    /// Words of several lines on one, as a pass has them on its front, and as many as there's any use drawing.
    static func oneLine(_ words: String) -> String { words.prefix(200).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ") }

    /// Everything on it in words, for whoever can't see the picture.
    func spoken(for name: String?, showsBack: Bool) -> String {
        func said(_ place: WalletEntry.Place) -> [String] { (lines[place] ?? []).map { [$0.label, $0.words].filter { !$0.isBlank }.joined(separator: ": ") } }
        let whose = name.map { "\($0)’s pass" } ?? "an example of the pass"
        guard !showsBack else { return (["Picture of the back of \(whose)"] + (said(.back).isEmpty ? ["Nothing on the back"] : said(.back))).joined(separator: ". ") }
        var parts = ["Picture of the front of \(whose)"]
        if !title.isBlank { parts.append(title) }
        parts += [.corner, .main, .below, .bottom].flatMap(said)
        if let code { parts.append(symbol == nil ? "The \(code.kind.title) can’t be made" : "\(code.kind.title)" + (code.showsWords ? " with \(code.words) under it" : "")) }
        return parts.joined(separator: ". ")
    }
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
