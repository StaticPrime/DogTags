import CoreGraphics
import Foundation

/// Drawing microtext layers, in a layer's own space: millimeters from its frame's top-left corner, y running down.
enum RenderMicrotext {
    /// Layouts kept while they're drawn: at most about a million letters.
    private static let layouts = RecentCache<LayoutKey, MicrotextLayout>(costLimit: 1_000_000, countLimit: 256)

    static func forgetLayouts() { layouts.removeAll() }

    private struct LayoutKey: Hashable {
        /// Whatever its color.
        var microtext: MicrotextContent
        /// Its words byte by byte: text that counts as the same can be written with other forms of a letter, which look different.
        var bytes: [[UInt8]]
        var width: Double
        var height: Double
    }

    /// The type size on screen, in pixels, under which letters are only a gray line, and are drawn as one.
    static let leastPixels = 4.0

    static func layout(_ microtext: MicrotextContent, size: CGSize) -> MicrotextLayout {
        var plain = microtext
        plain.color = .black
        let key = LayoutKey(microtext: plain, bytes: [Array(plain.string.utf8), Array(plain.separator.utf8)], width: Double(size.width), height: Double(size.height))
        if let known = layouts[key] { return known }
        let layout = FontRequests.shared.one { MicrotextLayout(plain, size: size) }
        layouts.keep(layout, for: key, cost: layout.cost)
        return layout
    }

    /// Whether text is longer than there's room for, worked out for thousands of people without keeping any of their layouts: those would
    /// push the card's own out of what's kept.
    static func isCut(_ microtext: MicrotextContent, size: CGSize) -> Bool {
        FontRequests.shared.one { MicrotextLayout.isCut(microtext, size: size) }
    }

    /// Draws microtext as it looks.
    static func draw(_ microtext: MicrotextContent, size: CGSize, pass: RenderPass, in context: CGContext) {
        guard microtext.color.alpha > 0 else { return }
        let layout = layout(microtext, size: size), transform = context.userSpaceToDeviceSpaceTransform
        let pixels = abs(transform.a * transform.d - transform.b * transform.c).squareRoot() / Units.pointsPerMillimeter * layout.fontSize
        FontRequests.shared.one {
            if pass.options.screenSizedPictures, pixels < leastPixels {
                layout.drawTone(microtext.color, in: context)
            } else {
                layout.draw(RenderPaint.color(microtext.color), in: context)
            }
        }
    }

    /// Draws what one shade of ink makes of it (see `RenderInk`): the same as of any letters, and always with edges as sharp as the dots.
    static func drawInk(_ microtext: MicrotextContent, as part: RenderPart, size: CGSize, pass: RenderPass) {
        guard microtext.color.alpha > 0 else { return }
        let layout = layout(microtext, size: size)
        guard !layout.placed.isEmpty else { return }
        RenderInk.drawLetters(microtext.color, as: part, bounds: CGRect(origin: .zero, size: size), pass: pass) { color, context in
            FontRequests.shared.one { layout.draw(RenderPaint.color(color), snaps: part == .cover || part == .ink(isHard: true), in: context) }
        }
    }
}
