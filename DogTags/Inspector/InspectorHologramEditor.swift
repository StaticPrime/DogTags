import AppKit
import DogTagsKit
import SwiftUI

// The hologram half of `FillEditor`, and the ready-made blends of its gradient editor.

/// A hologram's look: its colors, its texture, which way the bands of color run and how many there are, on a swatch that moves under the pointer.
/// Rows of a form.
struct InspectorHologramEditor: View {
    @Binding var shine: Iridescence
    /// Called as each drag ends, and around each change made at once (see `FillEditor`).
    var endEdit: @MainActor () -> Void = {}
    /// Called as each drag begins; `endEdit` if there's none.
    var beginDrag: (@MainActor () -> Void)?

    var body: some View {
        let shine = $shine, begin = beginDrag ?? endEdit
        InspectorHologramSwatch(shine: self.shine)
        InspectorPopUp(title: "Colors", value: self.shine.palette, choices: IridescencePalette.allCases, label: \.title) { palette in
            change { $0.palette = palette }
        }
        InspectorPopUp(title: "Texture", value: self.shine.texture, choices: IridescenceTexture.allCases, label: \.title) { texture in
            change { $0.texture = texture }
        }
        if self.shine.texture != .smooth {
            InspectorPercentRow(title: "Strength", value: Binding(get: { shine.wrappedValue.strength }, set: { if let strength = $0 { shine.wrappedValue.strength = strength } }),
                                start: self.shine.strength, beginDrag: begin, endEdit: endEdit)
                .help("How strong the texture is")
        }
        InspectorAngleRow(title: "Direction", dialTitle: "Direction of the colors",
                          degrees: Binding(get: { shine.wrappedValue.angle }, set: { if let angle = $0 { shine.wrappedValue.angle = angle } }), beginDrag: begin, endEdit: endEdit)
        LabeledContent("Bands") {
            InspectorNumberField(title: "Bands", value: Binding(get: { shine.wrappedValue.bands }, set: { if let bands = $0 { shine.wrappedValue.bands = bands } }),
                                 step: 0.5, range: 0.1...20, decimals: 1, fieldWidth: 48)
        }
        .help("How many times the colors come round across the shape")
        if self.shine.texture != .smooth {
            InspectorVariationRow(number: Binding(get: { Double(shine.wrappedValue.seed) },
                                                  set: { if let seed = $0.flatMap(InspectorVariations.seed) { shine.wrappedValue.seed = seed } })) {
                change { $0.seed = InspectorVariations.next(after: $0.seed) }
            }
        }
        FieldNote("Ink that looks like a hologram. It moves only on screen.")
    }

    /// A change made at once, as an undo step of its own.
    private func change(_ edit: (inout Iridescence) -> Void) {
        var changed = shine
        edit(&changed)
        guard changed != shine else { return }
        endEdit()
        shine = changed
        endEdit()
    }
}

/// A strip painted with a hologram's look, drawn as the card is. It tilts under the pointer; left alone, it's just as it prints.
struct InspectorHologramSwatch: View {
    let shine: Iridescence
    @State private var tilt = CGVector.zero

    static let height: CGFloat = 40
    /// How wide the strip is as a piece of card, in millimeters: about a hologram shape's size, so its texture looks as it does there.
    private static let width = 36.0

    var body: some View {
        let shine = shine, light: RenderLight = tilt == .zero ? .room : .tilted(across: tilt.dx, down: tilt.dy)
        GeometryReader { proxy in
            Canvas(opaque: false) { context, size in
                context.withCGContext { Self.draw(shine, light: light, size: size, in: $0) }
            }
            .onContinuousHover { phase in
                switch phase {
                case let .active(point): tilt = CardTilt.under(point, of: proxy.size) ?? .zero
                case .ended: tilt = .zero
                }
            }
        }
        .frame(height: Self.height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
        .help("Move the pointer over it to see it as it looks on screen when the card is tilted")
        .accessibilityElement()
        .accessibilityLabel("Hologram look")
        .accessibilityValue("\(shine.palette.title), \(shine.texture.title.lowercased())")
        .accessibilityAddTraits(.isImage)
    }

    private static func draw(_ shine: Iridescence, light: RenderLight, size: CGSize, in context: CGContext) {
        guard size.width >= 1, size.height >= 1 else { return }
        let scale = size.width / width
        let card = BadgeDesign(stock: .custom(width: width, height: size.height / scale), orientation: .landscape, front: CardSide(background: .iridescent(shine)))
        var options = RenderOptions(clipsToCard: false)
        options.light = light
        // A strip taller than it's wide would lie on its side: the card's own size says how it's drawn.
        context.scaleBy(x: size.width / card.size.width, y: size.height / card.size.height)
        CardRenderer.draw(.front, of: card, assets: AssetStore(), in: context, options: options)
    }
}

// MARK: Rainbow blends

/// Two or three inks blending into each other across the artwork, as when a press is run with more than one in its fountain: hard to match with a copier or
/// by mixing one ink.
nonisolated struct InspectorBlend: Hashable, Identifiable {
    let name: String
    let colors: [RGBAColor]

    var id: String { name }

    init(_ name: String, _ colors: [String]) {
        self.name = name
        self.colors = colors.compactMap(RGBAColor.init(hex:))
    }

    /// Its inks spread evenly from end to end.
    var stops: [GradientStop] {
        colors.enumerated().map { GradientStop(color: $1, location: Double($0) / Double(max(colors.count - 1, 1))) }
    }

    static let all = [
        InspectorBlend("Blue and Rose", ["#3F6FB5", "#C65A86"]),
        InspectorBlend("Teal and Amber", ["#2E8F8A", "#D39A3A"]),
        InspectorBlend("Violet and Sky", ["#7A5BB8", "#4DA3CF"]),
        InspectorBlend("Green and Blue", ["#5E9E4A", "#2F73B0"]),
        InspectorBlend("Amber in Rose", ["#C9587C", "#DDA23C", "#C9587C"]),
        InspectorBlend("Violet in Blue", ["#3B74B8", "#9A5BB5", "#3B74B8"]),
        InspectorBlend("Gold in Green", ["#3F8F5E", "#CFA63A", "#3F8F5E"]),
        InspectorBlend("Teal to Violet", ["#2F9C95", "#3F74BE", "#7F58B5"]),
    ]

    /// The blend a gradient's stops are, if they're one's.
    static func matching(_ stops: [GradientStop]) -> InspectorBlend? { all.first { $0.stops == stops } }

    /// A small strip of it, for a menu.
    @MainActor var swatch: NSImage {
        if let made = Self.swatches[name] { return made }
        let stops = stops, size = NSSize(width: 44, height: 14)
        let image = NSImage(size: size, flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
            let colors = stops.compactMap { NSColor(cgColor: $0.color.cgColor) }
            var locations = stops.map { CGFloat($0.location) }
            NSGradient(colors: colors, atLocations: &locations, colorSpace: .sRGB)?.draw(in: path, angle: 0)
            return true
        }
        Self.swatches[name] = image
        return image
    }

    @MainActor private static var swatches: [String: NSImage] = [:]
}

/// A menu of ready-made blends, which change a gradient's colors and leave its angle or center. A form row.
struct InspectorBlendMenu: View {
    @Binding var gradient: DogTagsKit.Gradient
    let choose: @MainActor (InspectorBlend) -> Void

    var body: some View {
        // A plain row rather than `LabeledContent`, which breaks the title in two beside a long name in a narrow inspector.
        HStack(spacing: 0) {
            Text("Rainbow").fixedSize()
            Spacer(minLength: 4)
            Menu(InspectorBlend.matching(gradient.stops)?.name ?? "Choose") {
                ForEach(InspectorBlend.all) { blend in
                    Button { choose(blend) } label: {
                        Label { Text(blend.name) } icon: { Image(nsImage: blend.swatch).renderingMode(.original) }
                    }
                }
            }
            .fixedSize()
            .accessibilityLabel("Rainbow")
            .accessibilityValue(InspectorBlend.matching(gradient.stops)?.name ?? "Another blend")
        }
        .help("Two or three inks that blend into each other, which a single ink can’t match")
    }
}
