#if DEBUG
import AppKit
import DogTagsKit
import ImageIO
import UniformTypeIdentifiers

/// A made-up person for debug checks and snapshots: a simple drawing, near enough to a face for the Mac's face finder.
nonisolated enum SyntheticPerson {
    /// Where the drawing's eyes are, as fractions of the picture from its top left.
    static let eyes = CGPoint(x: 700.0 / 1200, y: 379.0 / 900)

    /// The person, a little right of the middle, in front of a plain wall.
    static func picture(width: Int = 1200, height: Int = 900) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(color(0.72, 0.79, 0.86))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // From here the head is about 1 tall, its middle at the origin, and y runs up.
        let size = min(Double(width) * 320 / 1200, Double(height) * 320 / 900)
        context.translateBy(x: Double(width) * eyes.x, y: Double(height) * (1 - eyes.y) - 0.066 * size)
        context.scaleBy(x: size, y: size)
        draw(in: context, space: space)
        return context.makeImage()!
    }

    private static func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    private static func draw(in context: CGContext, space: CGColorSpace) {
        /// An oval lit from one side.
        func glow(_ colors: [CGColor], in rect: CGRect, focus: CGPoint) {
            context.saveGState()
            context.addEllipse(in: rect)
            context.clip()
            context.translateBy(x: rect.midX, y: rect.midY)
            context.scaleBy(x: rect.width / 2, y: rect.height / 2)
            if let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) {
                context.drawRadialGradient(gradient, startCenter: focus, startRadius: 0, endCenter: .zero, endRadius: 1.05, options: [.drawsAfterEndLocation])
            }
            context.restoreGState()
        }
        // Shoulders, neck, hair and ears.
        glow([color(0.25, 0.33, 0.5), color(0.16, 0.2, 0.34)], in: CGRect(x: -0.95, y: -1.75, width: 1.9, height: 1.25), focus: CGPoint(x: -0.2, y: 0.4))
        context.setFillColor(color(0.78, 0.58, 0.46))
        context.fill(CGRect(x: -0.17, y: -0.72, width: 0.34, height: 0.4))
        glow([color(0.2, 0.13, 0.09), color(0.12, 0.07, 0.05)], in: CGRect(x: -0.46, y: -0.35, width: 0.92, height: 1.02), focus: .zero)
        for side in [-1.0, 1.0] as [CGFloat] {
            glow([color(0.85, 0.64, 0.52), color(0.7, 0.48, 0.38)], in: CGRect(x: side * 0.385 - 0.055, y: -0.1, width: 0.11, height: 0.22),
                 focus: .zero)
        }
        // The face, with hair over the forehead.
        glow([color(0.95, 0.77, 0.65), color(0.9, 0.69, 0.56), color(0.72, 0.5, 0.39)],
             in: CGRect(x: -0.38, y: -0.5, width: 0.76, height: 1.02), focus: CGPoint(x: -0.15, y: 0.2))
        context.setFillColor(color(0.16, 0.1, 0.07))
        context.saveGState()
        context.addEllipse(in: CGRect(x: -0.4, y: -0.52, width: 0.8, height: 1.08))
        context.clip()
        context.addEllipse(in: CGRect(x: -0.42, y: 0.3, width: 0.84, height: 0.45))
        context.fillPath()
        context.restoreGState()
        // Eyes, brows and cheeks.
        for side in [-1.0, 1.0] as [CGFloat] {
            let x = side * 0.165
            glow([color(0.7, 0.48, 0.38, 0.55), color(0.8, 0.58, 0.46, 0)], in: CGRect(x: x - 0.12, y: -0.02, width: 0.24, height: 0.16), focus: .zero)
            context.setFillColor(color(0.96, 0.95, 0.93))
            context.fillEllipse(in: CGRect(x: x - 0.075, y: 0.03, width: 0.15, height: 0.07))
            context.saveGState()
            context.addEllipse(in: CGRect(x: x - 0.075, y: 0.03, width: 0.15, height: 0.07))
            context.clip()
            context.setFillColor(color(0.33, 0.22, 0.14))
            context.fillEllipse(in: CGRect(x: x - 0.036, y: 0.03, width: 0.072, height: 0.072))
            context.setFillColor(color(0.03, 0.02, 0.02))
            context.fillEllipse(in: CGRect(x: x - 0.017, y: 0.049, width: 0.034, height: 0.034))
            context.setFillColor(color(1, 1, 1))
            context.fillEllipse(in: CGRect(x: x - 0.016, y: 0.072, width: 0.012, height: 0.012))
            context.restoreGState()
            context.setStrokeColor(color(0.2, 0.12, 0.08))
            context.setLineCap(.round)
            context.setLineWidth(0.013)
            context.move(to: CGPoint(x: x - 0.08, y: 0.06))
            context.addQuadCurve(to: CGPoint(x: x + 0.08, y: 0.06), control: CGPoint(x: x, y: 0.14))
            context.strokePath()
            context.setLineWidth(0.03)
            context.move(to: CGPoint(x: x - 0.095, y: 0.155))
            context.addQuadCurve(to: CGPoint(x: x + 0.095, y: 0.155), control: CGPoint(x: x, y: 0.215))
            context.strokePath()
            glow([color(0.93, 0.6, 0.52, 0.45), color(0.93, 0.6, 0.52, 0)], in: CGRect(x: side * 0.2 - 0.1, y: -0.22, width: 0.2, height: 0.16), focus: .zero)
        }
        // Nose and mouth.
        glow([color(0.98, 0.84, 0.74, 0.8), color(0.9, 0.7, 0.58, 0)], in: CGRect(x: -0.04, y: -0.13, width: 0.08, height: 0.26), focus: .zero)
        glow([color(0.7, 0.46, 0.36, 0.6), color(0.8, 0.56, 0.45, 0)], in: CGRect(x: -0.085, y: -0.17, width: 0.17, height: 0.07), focus: .zero)
        context.setFillColor(color(0.4, 0.2, 0.15))
        for side in [-1.0, 1.0] as [CGFloat] { context.fillEllipse(in: CGRect(x: side * 0.035 - 0.014, y: -0.145, width: 0.028, height: 0.016)) }
        context.setFillColor(color(0.76, 0.36, 0.34))
        context.move(to: CGPoint(x: -0.13, y: -0.265))
        context.addQuadCurve(to: CGPoint(x: 0.13, y: -0.265), control: CGPoint(x: 0, y: -0.21))
        context.addQuadCurve(to: CGPoint(x: -0.13, y: -0.265), control: CGPoint(x: 0, y: -0.38))
        context.fillPath()
        context.setStrokeColor(color(0.4, 0.14, 0.13))
        context.setLineWidth(0.01)
        context.move(to: CGPoint(x: -0.13, y: -0.265))
        context.addQuadCurve(to: CGPoint(x: 0.13, y: -0.265), control: CGPoint(x: 0, y: -0.295))
        context.strokePath()
    }

    /// A photo file, as a camera would make it.
    static func jpeg(_ image: CGImage) -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : Data()
    }

    /// A made-up signature in black on a white page.
    static func sketch() -> CGImage {
        let context = CGContext(data: nil, width: 1000, height: 700, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(color(1, 1, 1))
        context.fill(CGRect(x: 0, y: 0, width: 1000, height: 700))
        let ink = SignatureInk()
        func point(_ t: Double) -> CGPoint { CGPoint(x: 250 + t * 480 + sin(t * 36) * 20, y: 340 + cos(t * 36) * (70 - 40 * t)) }
        ink.beginStroke(at: point(0), time: 0)
        for step in 1...240 { ink.continueStroke(to: point(Double(step) / 240), time: Double(step) / 120) }
        ink.draw(in: context, color: color(0.05, 0.05, 0.08))
        return context.makeImage()!
    }
}
#endif
