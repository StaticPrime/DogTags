import CoreGraphics
import Foundation

/// Drawing the place for a person's picture before there's one to show: a soft gray figure for a photo, a line to sign on for
/// a signature. On screen only: a badge printed without the picture leaves the place empty.
enum RenderPlaceholders {
    static func draw(_ placeholder: PlaceholderContent, size: CGSize, in context: CGContext) {
        guard size.width > 0, size.height > 0 else { return }
        let frame = CGRect(origin: .zero, size: size)
        // Toned as each person's picture will be.
        let toning = RenderLooks.Toning(placeholder.look)
        func color(_ white: Double) -> CGColor { RenderPaint.color(toning?.color(RGBAColor(white: white)) ?? RGBAColor(white: white)) }
        let ink = color(0.62), paper = color(0.9)
        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(outline(placeholder, frame: frame))
        context.clip()
        // Faded as a whole: the figure over what's behind it, and then the two of them together.
        let isFaded = RenderLooks.isFaded(placeholder.look)
        if isFaded {
            RenderLooks.fadeEdges(of: frame, by: placeholder.look, mask: placeholder.mask, cornerRadius: placeholder.maskCornerRadius, in: context)
            context.beginTransparencyLayer(in: frame, auxiliaryInfo: nil)
        }
        defer { if isFaded { context.endTransparencyLayer() } }
        switch placeholder.kind {
        case .photo:
            context.setFillColor(paper)
            context.fill(frame)
            // A head and shoulders, sized to the short edge and standing on the frame's bottom edge.
            let unit = min(size.width, size.height * 0.8)
            let head = CGRect(x: frame.midX - unit * 0.19, y: frame.maxY - unit * 0.98, width: unit * 0.38, height: unit * 0.46)
            let shoulders = CGRect(x: frame.midX - unit * 0.38, y: frame.maxY - unit * 0.44, width: unit * 0.76, height: unit * 0.88)
            context.setFillColor(ink)
            context.fillEllipse(in: head)
            context.fillEllipse(in: shoulders)
        case .signature:
            context.setFillColor(paper)
            context.fill(frame)
            let line = max(min(size.height * 0.03, 0.3), 0.1), inset = size.width * 0.08
            context.setFillColor(ink)
            context.fill(CGRect(x: inset, y: size.height * 0.78, width: max(size.width - inset * 2, 0), height: line))
        }
    }

    /// The frame, cut to the placeholder's mask.
    private static func outline(_ placeholder: PlaceholderContent, frame: CGRect) -> CGPath {
        switch placeholder.mask {
        case .none: return CGPath(rect: frame, transform: nil)
        case .ellipse: return CGPath(ellipseIn: frame, transform: nil)
        case .roundedRectangle:
            let radius = min(max(placeholder.maskCornerRadius, 0), min(frame.width, frame.height) / 2)
            return CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
    }
}
