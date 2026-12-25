import AppKit
import DogTagsKit
import SwiftUI

// The gradient half of `FillEditor`: the stops on a bar, the chosen stop, the angle or center, and the arithmetic.

/// The kinds of fill the fill pop-up offers.
enum InspectorFillKind: Hashable, Sendable {
    case noFill, color, linear, radial, hologram

    init(_ fill: Fill) {
        switch fill {
        case .none: self = .noFill
        case .solid: self = .color
        case .linearGradient: self = .linear
        case .radialGradient: self = .radial
        case .iridescent: self = .hologram
        }
    }

    var title: String {
        switch self {
        case .noFill: "None"
        case .color: "Color"
        case .linear: "Linear Gradient"
        case .radial: "Radial Gradient"
        case .hologram: "Hologram Look"
        }
    }
}

/// A gradient's stops on a bar, the chosen stop's color and place, and its angle or center: rows of a form.
struct InspectorGradientEditor: View {
    @Binding var gradient: DogTagsKit.Gradient
    let isRadial: Bool
    @Binding var selection: Int
    /// Called as each drag ends, and around each stop added or taken away (see `FillEditor`).
    var endEdit: @MainActor () -> Void = {}
    /// Called as each drag begins; `endEdit` if there's none.
    var beginDrag: (@MainActor () -> Void)?

    var body: some View {
        let stops = gradient.stops
        let index = min(max(selection, 0), max(stops.count - 1, 0))
        HStack(spacing: 6) {
            InspectorGradientBar(gradient: $gradient, selection: $selection, endEdit: endEdit, beginDrag: beginDrag)
            Button {
                let (added, newIndex) = InspectorGradients.addingStop(to: stops)
                endEdit()
                gradient.stops = added
                endEdit()
                selection = newIndex
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.borderless)
            .help("Add a stop where the colors are furthest apart. Or click the bar.")
            .accessibilityLabel("Add Stop")
            Button {
                guard stops.count > 2, stops.indices.contains(index) else { return }
                endEdit()
                gradient.stops.remove(at: index)
                endEdit()
                selection = max(index - 1, 0)
            } label: {
                Image(systemName: "minus")
            }
            .buttonStyle(.borderless)
            .disabled(stops.count <= 2)
            .help("Remove the chosen stop")
            .accessibilityLabel("Remove Stop")
        }
        if stops.indices.contains(index) {
            LabeledContent("Stop") {
                HStack(spacing: 6) {
                    ColorPicker("Stop color", selection: stopColor(index), supportsOpacity: true)
                        .labelsHidden()
                    InspectorNumberField(title: "Stop location", value: stopLocation(index), suffix: "%", step: 1, range: 0...100,
                                         decimals: 0, fieldWidth: 48)
                }
            }
        }
        if isRadial {
            LabeledContent("Center") {
                HStack(spacing: 6) {
                    InspectorRadialCenterPad(gradient: $gradient, endEdit: endEdit, beginDrag: beginDrag)
                    InspectorCaptioned("X") {
                        InspectorNumberField(title: "Center X", value: center(\.centerX), suffix: "%", step: 5, range: 0...100,
                                             decimals: 0, fieldWidth: 46, showsStepper: false)
                    }
                    InspectorCaptioned("Y") {
                        InspectorNumberField(title: "Center Y", value: center(\.centerY), suffix: "%", step: 5, range: 0...100,
                                             decimals: 0, fieldWidth: 46, showsStepper: false)
                    }
                }
            }
        } else {
            let binding = $gradient
            LabeledContent("Angle") {
                HStack(spacing: 6) {
                    InspectorAngleDial(title: "Gradient angle", degrees: gradient.angle, onBegin: beginDrag ?? endEdit,
                                       onChange: { binding.wrappedValue.angle = $0 }, onEnd: endEdit)
                    InspectorNumberField(title: "Angle",
                                         value: Binding(get: { binding.wrappedValue.angle },
                                                        set: { if let angle = $0 { binding.wrappedValue.angle = Layer.normalized(angle) } }),
                                         suffix: "°", step: 15, range: -360...360, decimals: 1, fieldWidth: 54)
                }
            }
        }
    }

    private func stopColor(_ index: Int) -> Binding<Color> {
        let binding = $gradient
        return Binding(get: { InspectorGradients.stop(index, of: binding.wrappedValue)?.color.swiftUIColor ?? .black },
                       set: { color in
                           guard let color = RGBAColor(color), binding.wrappedValue.stops.indices.contains(index) else { return }
                           binding.wrappedValue.stops[index].color = color
                       })
    }

    private func stopLocation(_ index: Int) -> Binding<Double?> {
        let binding = $gradient, selection = $selection
        return Binding(get: { InspectorGradients.stop(index, of: binding.wrappedValue).map { $0.location * 100 } },
                       set: { percent in
                           guard let percent, binding.wrappedValue.stops.indices.contains(index) else { return }
                           var stops = binding.wrappedValue.stops
                           stops[index].location = InspectorNumbers.rounded(percent / 100, decimals: 3)
                           let sorted = InspectorGradients.sorted(stops, following: index)
                           binding.wrappedValue.stops = sorted.stops
                           selection.wrappedValue = sorted.index
                       })
    }

    private func center(_ keyPath: WritableKeyPath<DogTagsKit.Gradient, Double>) -> Binding<Double?> {
        let binding = $gradient
        return Binding(get: { binding.wrappedValue[keyPath: keyPath] * 100 },
                       set: { if let percent = $0 { binding.wrappedValue[keyPath: keyPath] = InspectorNumbers.rounded(percent / 100, decimals: 3) } })
    }
}

/// The stops of a gradient on a bar that shows it, left to right: drag a stop to move it, click a stop to choose it,
/// or click the bar to add a stop there.
struct InspectorGradientBar: View {
    @Binding var gradient: DogTagsKit.Gradient
    @Binding var selection: Int
    /// Called as each drag ends (see `FillEditor`).
    var endEdit: @MainActor () -> Void = {}
    /// Called as each drag begins; `endEdit` if there's none.
    var beginDrag: (@MainActor () -> Void)?

    /// The stop being dragged, and how far from its center it was picked up.
    @State private var dragged: (index: Int, offset: CGFloat)?

    private static let barHeight: CGFloat = 18
    private static let knob: CGFloat = 13

    var body: some View {
        GeometryReader { proxy in
            let inset = Self.knob / 2, width = max(proxy.size.width - Self.knob, 1)
            ZStack(alignment: .topLeading) {
                InspectorCheckerboard()
                    .frame(width: width, height: Self.barHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .offset(x: inset)
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(stops: gradient.stops.map { SwiftUI.Gradient.Stop(color: $0.color.swiftUIColor, location: $0.location) },
                                         startPoint: .leading, endPoint: .trailing))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(nsColor: .separatorColor)))
                    .frame(width: width, height: Self.barHeight)
                    .offset(x: inset)
                ForEach(gradient.stops.indices, id: \.self) { index in
                    knob(index)
                        .position(x: inset + gradient.stops[index].location * width, y: Self.barHeight + Self.knob / 2)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag($0, inset: inset, width: width) }
                .onEnded { _ in
                    dragged = nil
                    endEdit()
                })
        }
        .frame(height: Self.barHeight + Self.knob + 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Gradient stops")
    }

    private func knob(_ index: Int) -> some View {
        let stop = gradient.stops[index], isSelected = index == selection
        return Circle()
            .fill(stop.color.swiftUIColor)
            .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
            .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 0.5))
            .padding(isSelected ? 0 : 1)
            .overlay(Circle().strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2).padding(-2))
            .frame(width: Self.knob, height: Self.knob)
            .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
            .accessibilityElement()
            .accessibilityLabel("Stop \(index + 1)")
            .accessibilityValue("\(InspectorNumbers.whole(stop.location * 100))%")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction { selection = index }
            .accessibilityAdjustableAction { direction in
                let delta = direction == .increment ? 0.01 : -0.01
                move(index, to: stop.location + delta)
            }
    }

    private func drag(_ value: DragGesture.Value, inset: CGFloat, width: CGFloat) {
        let stops = gradient.stops
        guard var picked = dragged else {
            (beginDrag ?? endEdit)()
            // Pick up the stop under the pointer, or add one where the bar was clicked.
            let x = value.startLocation.x
            let nearest = stops.indices.min { abs(inset + stops[$0].location * width - x) < abs(inset + stops[$1].location * width - x) }
            if let nearest, abs(inset + stops[nearest].location * width - x) <= Self.knob / 2 + 2 {
                selection = nearest
                dragged = (nearest, inset + stops[nearest].location * width - x)
            } else {
                let location = InspectorNumbers.rounded(Self.clamp((x - inset) / width), decimals: 3)
                let (added, index) = InspectorGradients.addingStop(at: location, to: stops)
                gradient.stops = added
                selection = index
                dragged = (index, 0)
            }
            return
        }
        let location = Self.clamp((value.location.x + picked.offset - inset) / width)
        picked.index = move(picked.index, to: location)
        dragged = picked
    }

    /// Moves a stop, keeping the stops in order; returns where the stop is now.
    @discardableResult
    private func move(_ index: Int, to location: Double) -> Int {
        guard gradient.stops.indices.contains(index) else { return index }
        var stops = gradient.stops
        stops[index].location = InspectorNumbers.rounded(Self.clamp(location), decimals: 3)
        let sorted = InspectorGradients.sorted(stops, following: index)
        if sorted.stops != gradient.stops { gradient.stops = sorted.stops }
        selection = sorted.index
        return sorted.index
    }

    private static func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }
}

/// A small square showing a radial gradient, with a dot to drag its center.
struct InspectorRadialCenterPad: View {
    @Binding var gradient: DogTagsKit.Gradient
    /// Called as each drag ends (see `FillEditor`).
    var endEdit: @MainActor () -> Void = {}
    /// Called as each drag begins; `endEdit` if there's none.
    var beginDrag: (@MainActor () -> Void)?
    @State private var isDragging = false

    private static let size: CGFloat = 30

    var body: some View {
        let center = UnitPoint(x: gradient.centerX, y: gradient.centerY)
        ZStack(alignment: .topLeading) {
            InspectorCheckerboard()
            RoundedRectangle(cornerRadius: 4)
                .fill(RadialGradient(stops: gradient.stops.map { SwiftUI.Gradient.Stop(color: $0.color.swiftUIColor, location: $0.location) },
                                     center: center, startRadius: 0, endRadius: Self.size * 0.75))
            Circle()
                .strokeBorder(Color.white, lineWidth: 1.5)
                .background(Circle().fill(Color.black.opacity(0.25)))
                .frame(width: 8, height: 8)
                .position(x: gradient.centerX * Self.size, y: gradient.centerY * Self.size)
        }
        .frame(width: Self.size, height: Self.size)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(nsColor: .separatorColor)))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !isDragging {
                    isDragging = true
                    (beginDrag ?? endEdit)()
                }
                let x = InspectorNumbers.rounded(min(max(value.location.x / Self.size, 0), 1), decimals: 2)
                let y = InspectorNumbers.rounded(min(max(value.location.y / Self.size, 0), 1), decimals: 2)
                guard x != gradient.centerX || y != gradient.centerY else { return }
                gradient.centerX = x
                gradient.centerY = y
            }
            .onEnded { _ in
                isDragging = false
                endEdit()
            })
        .help("Drag to move the gradient’s center")
        .accessibilityLabel("Gradient center")
    }
}

/// Gray and white squares, to show through colors that aren't opaque.
struct InspectorCheckerboard: View {
    var body: some View {
        Canvas { context, size in
            let side: CGFloat = 5
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            for row in 0..<Int((size.height / side).rounded(.up)) {
                for column in 0..<Int((size.width / side).rounded(.up)) where (row + column).isMultiple(of: 2) {
                    context.fill(Path(CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side)),
                                 with: .color(Color(white: 0.82)))
                }
            }
        }
    }
}

/// Changing gradients: the color between stops, adding stops, and fills of another kind.
enum InspectorGradients {
    /// The stop at `index`, if there's one there.
    static func stop(_ index: Int, of gradient: DogTagsKit.Gradient) -> GradientStop? {
        gradient.stops.indices.contains(index) ? gradient.stops[index] : nil
    }

    /// The color a gradient has at `location`, between the stops either side of it.
    static func color(at location: Double, in stops: [GradientStop]) -> RGBAColor {
        guard let first = stops.first, let last = stops.last else { return .black }
        if location <= first.location { return first.color }
        for (before, after) in zip(stops, stops.dropFirst()) where location <= after.location {
            let span = after.location - before.location
            return mix(before.color, after.color, span > 0 ? (location - before.location) / span : 0)
        }
        return last.color
    }

    /// `amount` of the way from `start` to `end`, kept to 8 bits a channel.
    static func mix(_ start: RGBAColor, _ end: RGBAColor, _ amount: Double) -> RGBAColor {
        func between(_ a: Double, _ b: Double) -> Double { a + (b - a) * amount }
        return RGBAColor(red: between(start.red, end.red), green: between(start.green, end.green),
                         blue: between(start.blue, end.blue), alpha: between(start.alpha, end.alpha))
    }

    /// The stops in order of location; `index` follows the stop it named there.
    static func sorted(_ stops: [GradientStop], following index: Int) -> (stops: [GradientStop], index: Int) {
        let order = stops.indices.sorted { stops[$0].location < stops[$1].location || (stops[$0].location == stops[$1].location && $0 < $1) }
        return (order.map { stops[$0] }, order.firstIndex(of: index) ?? 0)
    }

    /// The stops with a new one at `location`, colored as the gradient is there, and where it went.
    static func addingStop(at location: Double, to stops: [GradientStop]) -> (stops: [GradientStop], index: Int) {
        let stop = GradientStop(color: color(at: location, in: stops), location: location)
        return sorted(stops + [stop], following: stops.count)
    }

    /// The stops with a new one halfway across the widest gap between them, and where it went.
    static func addingStop(to stops: [GradientStop]) -> (stops: [GradientStop], index: Int) {
        let edges = [0.0] + stops.map(\.location) + [1.0]
        var widest = (start: 0.0, length: -1.0)
        for (start, end) in zip(edges, edges.dropFirst()) where end - start > widest.length {
            widest = (start, end - start)
        }
        return addingStop(at: InspectorNumbers.rounded(widest.start + widest.length / 2, decimals: 3), to: stops)
    }

    /// `fill` made into a fill of another kind, keeping what it can: a gradient keeps its stops between linear and
    /// radial, a color starts a gradient from itself to a lighter or darker shade, and a gradient's first stop gives
    /// a color.
    static func fill(_ fill: Fill?, as kind: InspectorFillKind) -> Fill {
        let color = fill?.representativeColor ?? RGBAColor(white: 0.85)
        let gradient = fill?.gradient ?? DogTagsKit.Gradient(from: color, to: partner(for: color))
        switch kind {
        case .noFill: return .none
        case .color: return .solid(color)
        case .linear: return .linearGradient(gradient)
        case .radial: return .radialGradient(gradient)
        case .hologram:
            if case let .iridescent(shine)? = fill { return .iridescent(shine) }
            return .iridescent(Iridescence())
        }
    }

    /// A shade to blend a color into: lighter for a dark color, darker for a light one.
    static func partner(for color: RGBAColor) -> RGBAColor {
        let luminance = 0.299 * color.red + 0.587 * color.green + 0.114 * color.blue
        return mix(color, luminance < 0.6 ? .white : .black, 0.6).withAlpha(color.alpha)
    }
}
