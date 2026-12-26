import Foundation

/// Something about a design that a printer will print differently from how it looks on screen.
public struct PrintAdvice: Hashable, Identifiable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// A layer for a panel this printer can't be told to use: left out, or printed in color.
        case panelNotReached(PrintChannel, ChannelFallback)
        /// The ribbon has no color, resin or clear panel for what's on this side.
        case ribbonLacks(Panel)
        /// Layers for the clear coat, printed as they're drawn: the rest of the side gets none.
        case coatOnlyThere
        /// Black text or a barcode that's set to print with the colors, though the ribbon has resin black: a soft dark gray.
        case blackInColor
        /// Artwork on a zone that must stay clear: the stripe, the chip, the slot.
        case coversZone(ZoneKind)
        /// Text too small, or lines too thin, for the printer's dots.
        case tooFine
        /// Microtext that's longer than its path, so the end of it isn't there.
        case microtextCut
        /// Important things in the edge the printer leaves bare.
        case inBareEdge
        /// The card isn't a size the printer takes.
        case cardSize
        /// The badge has two sides and the printer turns no cards over: the backs print in a second pass.
        case needsTurning
        /// The stripe has data and nothing here can write it with this printer.
        case stripeNotWritten
        /// A barcode that's to be signed and can't be, or can't be made once it is, so its place is left empty.
        case cannotSign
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
