#if DEBUG
import AppKit
import DogTagsKit

/// The badge `-DTSample YES` fills new documents with: something of every kind on the front, and a back with a
/// magnetic stripe, for checking the canvas, panels and output by eye.
enum SampleDesign {
    static func make() -> BadgeDesign {
        let blue = RGBAColor(hex: "#1F5FAD")!, teal = RGBAColor(hex: "#2BB3A3")!
        let header = Layer(name: "Header", content: .shape(ShapeContent(kind: .rectangle,
                                                                          fill: .linearGradient(Gradient(from: blue, to: teal, angle: 0)))),
                           placement: Placement(x: 0, y: 0, width: 85.6, height: 14))
        let organization = Layer(name: "Organization", content: .text(TextContent(string: "Organization Name", font: .bold.withSize(11),
                                                                                  color: .white, alignment: .left)),
                                 placement: Placement(x: 5, y: 3, width: 60, height: 8))
        let photo = Layer(name: "Photo Frame", content: .shape(ShapeContent(kind: .roundedRectangle, fill: .solid(RGBAColor(white: 0.88)),
                                                                            stroke: Stroke(color: RGBAColor(white: 0.6), width: 0.75))),
                          placement: Placement(x: 5, y: 18, width: 24, height: 30))
        let name = Layer(name: "Name", content: .text(TextContent(string: "Full Name", font: .bold.withSize(14), alignment: .left)),
                         placement: Placement(x: 33, y: 20, width: 48, height: 9))
        let title = Layer(name: "Title", content: .text(TextContent(string: "Job Title", font: .default.withSize(9),
                                                                    color: RGBAColor(white: 0.3), alignment: .left)),
                          placement: Placement(x: 33, y: 29, width: 48, height: 6))
        let number = Layer(name: "ID Number", content: .text(TextContent(string: "ID 000123", font: .bold.withSize(8), alignment: .left)),
                           placement: Placement(x: 33, y: 40, width: 30, height: 5), channel: .resinBlack)
        let seal = Layer(name: "Seal", content: .shape(ShapeContent(kind: .star, fill: .radialGradient(Gradient(from: .white, to: teal)), sides: 8)),
                         placement: Placement(x: 68, y: 36, width: 13, height: 13, rotation: 12), opacity: 0.8, blendMode: .multiply)
        let front = CardSide(layers: [header, organization, photo, name, title, number, seal], zones: [Zone(kind: .slotPunch)])

        let note = Layer(name: "Return Note", content: .text(TextContent(string: "If found, please return to the front desk.",
                                                                         font: .default.withSize(8), fit: .shrinkToFit)),
                         placement: Placement(x: 8, y: 30, width: 69.6, height: 10))
        let back = CardSide(background: .solid(RGBAColor(hex: "#F3F6FA")!), layers: [note], zones: [Zone(kind: .magneticStripe)])
        return BadgeDesign(front: front, back: back, guides: [Guide(axis: .vertical, position: 33)])
    }
}
#endif
