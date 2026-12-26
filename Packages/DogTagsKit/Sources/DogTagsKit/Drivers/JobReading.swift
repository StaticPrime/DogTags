import CoreGraphics
import Foundation

/// What a printer would make of a job, read back from its bytes: for the tests, and for the virtual card printer. A reader knows the
/// language and nothing of how DogTags writes it, so a mistake made in both places can't hide.
public struct JobReading: Hashable, Sendable {
    public struct Side: Hashable, Sendable {
        public var side: SideKind
        /// What each panel prints, turned the way the card is looked at.
        public var yellow: PanelDots?
        public var magenta: PanelDots?
        public var cyan: PanelDots?
        public var resinBlack: PanelDots?
        /// Where the clear coat goes; nil when the job leaves that to the printer.
        public var overlay: PanelDots?

        public init(_ side: SideKind) { self.side = side }
    }

    public var sides: [Side] = []
    /// What each track of the stripe is to hold, without its marks.
    public var tracks: [StripeTrack: String] = [:]
    public var coercivity: MagneticStripe.Coercivity?
    public var copies = 1
    /// The job's other words, in order, as they were sent: "HKT1", "Pr;ymcko".
    public var commands: [String] = []
    /// What's wrong with the job. A good one has nothing here.
    public var problems: [String] = []

    public init() {}

    /// Reads the first job in some bytes. Gives back nil until all of it has come, and otherwise how many bytes it took. The bytes can be
    /// anything: nothing here stops on them.
    public static func read(_ data: Data, as language: DirectLanguage) -> (job: JobReading, length: Int)? {
        switch language {
        case .magicard: MagicardJobReader.read(data)
        case .evolis: EvolisJobReader.read(data)
        }
    }
}

extension JobReading.Side {
    /// The side as it would look: the dyes over white card, resin on top.
    public func picture() -> CGImage? {
        guard let size = [yellow, magenta, cyan, resinBlack].compactMap(\.self).first,
              let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let dots = DotBuffer(context) else { return nil }
        for y in 0..<size.height {
            let row = dots.row(y)
            for x in 0..<size.width {
                let light = 255 - UInt32(resinBlack?[x, y] ?? 0)
                func shade(_ dye: PanelDots?) -> UInt32 { min(255 - UInt32(dye?[x, y] ?? 0), light) }
                row[x] = 0xFF00_0000 | shade(cyan) << 16 | shade(magenta) << 8 | shade(yellow)
            }
        }
        return context.makeImage()
    }
}
