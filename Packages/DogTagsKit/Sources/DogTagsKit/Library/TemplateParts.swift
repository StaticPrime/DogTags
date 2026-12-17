import CoreGraphics
import Foundation

/// The building blocks of DogTags' own templates: shapes, gradients and text, placed in millimeters.
enum TemplateParts {
    /// A color from "#RRGGBB" or "#RRGGBBAA", so it reads back from a file exactly as it was made.
    static func color(_ hex: String) -> RGBAColor {
        RGBAColor(hex: hex) ?? .black
    }

    static func font(_ name: String, _ family: String, _ size: Double) -> FontSpec {
        FontSpec(name: name, family: family, size: size)
    }

    /// A gradient from one color to another; `angle` 0 runs left to right, 90 top to bottom.
    static func linear(_ start: String, _ end: String, angle: Double) -> Fill {
        .linearGradient(Gradient(from: color(start), to: color(end), angle: angle))
    }

    static func text(_ name: String, _ string: String, _ frame: CGRect, font: FontSpec, color: RGBAColor,
                     alignment: TextAlignment = .left, vertical: VerticalAlignment = .middle, textCase: TextCase = .asTyped,
                     letterSpacing: Double = 0, lineSpacing: Double = 1, rotation: Double = 0, channel: PrintChannel = .color) -> Layer {
        let content = TextContent(string: string, font: font, color: color, alignment: alignment, verticalAlignment: vertical,
                                  minimumFontSize: min(5, font.size), lineSpacing: lineSpacing, letterSpacing: letterSpacing,
                                  textCase: textCase)
        return Layer(name: name, content: .text(content), placement: Placement(frame: frame, rotation: rotation), channel: channel)
    }

    /// An ID number: pure black on the resin black panel, so card printers print it sharp.
    static func idNumber(_ frame: CGRect, font: FontSpec, alignment: TextAlignment = .left, string: String = "ID 000123") -> Layer {
        text("ID Number", string, frame, font: font, color: .black, alignment: alignment, channel: .resinBlack)
    }

    static func shape(_ name: String, _ kind: ShapeKind, _ frame: CGRect, fill: Fill, stroke: Stroke? = nil,
                      cornerRadius: Double = 2, sides: Int = 5, rotation: Double = 0, opacity: Double = 1,
                      blendMode: BlendMode = .normal) -> Layer {
        Layer(name: name, content: .shape(ShapeContent(kind: kind, fill: fill, stroke: stroke, cornerRadius: cornerRadius, sides: sides)),
              placement: Placement(frame: frame, rotation: rotation), opacity: opacity, blendMode: blendMode)
    }

    static func group(_ name: String, _ layers: [Layer]) -> Layer {
        var group = Layer(name: name, content: .group(GroupContent(layers: layers)), placement: Placement(x: 0, y: 0, width: 0, height: 0))
        group.refreshGroupBounds()
        return group
    }

    /// Where a photo goes: a panel with a head-and-shoulders figure, grouped so it's replaced in one go. `round` makes
    /// it a circle (give it a square frame).
    static func photo(_ frame: CGRect, background: String, figure: String, border: Stroke? = nil, cornerRadius: Double = 1.5,
                      round: Bool = false) -> Layer {
        let panel = shape("Photo Background", round ? .ellipse : .roundedRectangle, frame, fill: .solid(color(background)),
                          cornerRadius: cornerRadius)
        let head = CGRect(x: frame.midX - frame.width * 0.17, y: frame.minY + frame.height * (round ? 0.2 : 0.22),
                          width: frame.width * 0.34, height: frame.width * 0.34)
        let shoulderWidth = frame.width * (round ? 0.56 : 0.68)
        let shoulders = CGRect(x: frame.midX - shoulderWidth / 2, y: head.maxY + frame.height * 0.04, width: shoulderWidth,
                               height: frame.maxY - head.maxY - frame.height * (round ? 0.16 : 0.04))
        var layers = [
            panel,
            shape("Head", .ellipse, head, fill: .solid(color(figure))),
            shape("Shoulders", .roundedRectangle, shoulders, fill: .solid(color(figure)), cornerRadius: shoulderWidth * 0.4),
        ]
        if let border {
            layers.append(shape("Photo Border", round ? .ellipse : .roundedRectangle, frame, fill: .none, stroke: border,
                                cornerRadius: cornerRadius))
        }
        return group("Photo", layers)
    }

    /// A panel to sign on, with its caption underneath, and the zone that keeps it clear.
    static func signaturePanel(_ frame: CGRect, caption: String, captionColor: String, font: FontSpec) -> (layers: [Layer], zone: Zone) {
        let panel = shape("Signature Panel", .roundedRectangle, frame, fill: .solid(.white),
                          stroke: Stroke(color: color("#B8C2CC"), width: 0.5), cornerRadius: 0.8)
        let label = text("Signature Caption", caption, CGRect(x: frame.minX, y: frame.maxY + 0.6, width: frame.width, height: 3.4),
                         font: font, color: color(captionColor))
        return ([panel, label], Zone(kind: .signaturePanel, frame: Rect(frame)))
    }
}
