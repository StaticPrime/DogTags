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
    static func idNumber(_ field: DataField, _ frame: CGRect, font: FontSpec, alignment: TextAlignment = .left) -> Layer {
        text("ID Number", "ID \(FieldTokens.token(for: field))", frame, font: font, color: .black, alignment: alignment, channel: .resinBlack)
    }

    // MARK: Fields

    static var fullName: DataField { DataField(name: "Full Name") }
    static var jobTitle: DataField { DataField(name: "Job Title") }
    static var photo: DataField { DataField(name: "Photo", kind: .picture) }

    /// ID numbers given in order: 000001 and on.
    static var number: DataField { DataField(name: "ID Number", kind: .serial, serial: SerialFormat(digits: 6)) }

    /// When the badge runs out, shown as "12/2028": so many years after it's printed, or with none, a date for each person.
    static func expires(years: Int? = nil) -> DataField {
        DataField(name: "Expires", kind: years == nil ? .date : .computed,
                  formula: years.map { .dateAfter(field: nil, years: $0, months: 0, days: 0) }, format: "MM/yyyy")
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

    /// Where each person's photo goes, on a panel with a border that shows round it, and in its place for someone without one.
    /// `round` makes it a circle (give it a square frame).
    static func photo(_ field: DataField, _ frame: CGRect, background: String, border: Stroke, cornerRadius: Double = 1.5,
                      round: Bool = false) -> [Layer] {
        // The photo reaches a little under halfway into the border, so nothing shows between them.
        let inset = Units.millimeters(fromPoints: border.width) * 0.45
        let content = PlaceholderContent(kind: .photo, field: field.id, mask: round ? .ellipse : .roundedRectangle,
                                         maskCornerRadius: max(cornerRadius - inset, 0))
        return [
            shape("Photo Frame", round ? .ellipse : .roundedRectangle, frame, fill: .solid(color(background)), stroke: border,
                  cornerRadius: cornerRadius),
            Layer(name: "Photo", content: .placeholder(content), placement: Placement(frame: frame.insetBy(dx: inset, dy: inset))),
        ]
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
