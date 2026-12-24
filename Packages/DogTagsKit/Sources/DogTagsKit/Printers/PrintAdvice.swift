import Foundation

/// Something about a design that a printer will print differently from how it looks on screen.
public struct PrintAdvice: Hashable, Identifiable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// A layer for a panel this printer can't be told to use: left out, or printed in color.
        case panelNotReached(PrintChannel, ChannelFallback)
        /// The ribbon has no color, resin or clear panel for what's on this side.
        case ribbonLacks(Panel)
        /// Artwork on a zone that must stay clear: the stripe, the chip, the slot.
        case coversZone(ZoneKind)
        /// Text too small, or lines too thin, for the printer's dots.
        case tooFine
        /// Important things in the edge the printer leaves bare.
        case inBareEdge
        /// The card isn't a size the printer takes.
        case cardSize
        /// The badge has two sides and the printer turns no cards over: the backs print in a second pass.
        case needsTurning
        /// The stripe has data and nothing here can write it with this printer.
        case stripeNotWritten
    }

    public var side: SideKind?
    public var layer: LayerID?
    public var kind: Kind
    /// A sentence for the screen: "“Seal” is for a UV panel, which this printer can’t print, so it’s left out."
    public var message: String

    public var id: Self { self }

    public init(side: SideKind? = nil, layer: LayerID? = nil, kind: Kind, message: String) {
        self.side = side
        self.layer = layer
        self.kind = kind
        self.message = message
    }
}

extension BadgeDesign {
    // PLACEHOLDER (panels worker)
    /// What to know before printing the design on a printer, each thing once.
    public func advice(for profile: PrinterProfile, choices: PrinterChoices, sides: [SideKind]? = nil) -> [PrintAdvice] { [] }
}
