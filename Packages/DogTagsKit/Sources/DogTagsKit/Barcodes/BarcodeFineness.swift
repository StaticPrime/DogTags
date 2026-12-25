import CoreGraphics
import Foundation

/// How finely a barcode prints, to warn of one a printer blurs or a scanner can't make out. It scans on screen all the same.
public struct BarcodeFineness: Hashable, Sendable {
    /// How many of the printer's dots wide the code's narrowest bars or squares are. Where the code falls on the dots can add
    /// one; this is the fewest. At 0 they're narrower than a dot, and the code won't scan.
    public var dotsPerModule: Int
    /// The same in millimeters, as printed.
    public var moduleWidth: Double

    public init(dotsPerModule: Int, moduleWidth: Double) {
        self.dotsPerModule = dotsPerModule
        self.moduleWidth = moduleWidth
    }

    /// The fewest dots, and millimeters, that print and scan dependably. A single dot spreads into the gap beside it, and is
    /// lost in a code that's turned; and few scanners make out bars under 0.15 mm, however fine the printer.
    static let fewestDots = 2, leastWidth = 0.15

    /// The resolution to judge a barcode by before a printer is chosen: most card printers'.
    public static let usualResolution = 300.0

    /// Whether to warn that the code may not scan once it's printed. A larger frame, a shorter value or less correction helps.
    public var isTooFine: Bool { dotsPerModule < Self.fewestDots || moduleWidth < Self.leastWidth }
}

extension BarcodeContent {
    /// How finely this barcode prints in a layer `size` millimeters large, at a printer's resolution. It takes no drawing, and
    /// with a symbol already made hardly any time.
    ///
    /// - Parameters:
    ///   - symbol: What `BarcodeEncoder` makes of what it holds (see `encodedValue`): a record's own, once it's merged.
    ///   - scale: How much smaller than designed the card is printed (`SheetLayout.scale`).
    public func fineness(of symbol: BarcodeSymbol, in size: CGSize, dotsPerInch: Double, scale: Double = 1) -> BarcodeFineness {
        let none = BarcodeFineness(dotsPerModule: 0, moduleWidth: 0)
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite, dotsPerInch > 0, dotsPerInch.isFinite,
              scale > 0, scale.isFinite else { return none }
        let dot = Units.millimetersPerInch / (dotsPerInch * scale)
        guard dot > 0, dot.isFinite else { return none }
        // The first dot starts as far into the frame as it can, which leaves room for the fewest.
        let dots = RenderDots(x: dot * 0.94, y: dot * 0.94, width: dot, height: dot, isAligned: true)
        let layout = RenderBarcodeLayout(symbol, size: size, showsText: showsText, includesQuietZone: includesQuietZone, captionWidths: [], dots: dots)
        let perModule = layout.isOnDots ? Int(exactly: (layout.moduleWidth / dot).rounded()) ?? 0 : 0
        return BarcodeFineness(dotsPerModule: perModule, moduleWidth: layout.moduleWidth * scale)
    }

    /// The same for the value as it is, which is signed, if it's to be, and encoded first. Throws a `BarcodeError` when it can't be.
    public func fineness(in size: CGSize, dotsPerInch: Double, scale: Double = 1, keyring: SigningKeyring = .shared) throws -> BarcodeFineness {
        fineness(of: try symbol(with: keyring), in: size, dotsPerInch: dotsPerInch, scale: scale)
    }
}
