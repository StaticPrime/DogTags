import AppKit
import DogTagsKit
import SwiftUI

/// A small dial for an angle in degrees, turning clockwise from pointing right, as angles run on the card (y down):
/// 90° points down. A knob at its rim points at the angle, as on the Mac's own round sliders; there's none while the
/// layers it turns don't share an angle. Dragging turns it in whole degrees, or in steps of 15° with Shift held. While
/// it's dragged it shows the angle it's dragged to, even if the layers don't share one.
struct InspectorAngleDial: View {
    let title: String
    /// Nil when the angles differ.
    let degrees: Double?
    var onBegin: @MainActor () -> Void = {}
    let onChange: @MainActor (Double) -> Void
    var onEnd: @MainActor () -> Void = {}

    @State private var dragged: Double?

    private static let size: CGFloat = 24
    private static let knob: CGFloat = 6
    /// How far the knob's middle is from the dial's: just inside the rim.
    static let knobReach = size / 2 - knob / 2 - 2

    var body: some View {
        let shown = dragged ?? degrees
        ZStack {
            Circle().fill(Color(nsColor: .controlBackgroundColor))
            Circle().strokeBorder(Color(nsColor: .separatorColor))
            if let shown {
                let radians = shown * .pi / 180
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: Self.knob, height: Self.knob)
                    .offset(x: cos(radians) * Self.knobReach, y: sin(radians) * Self.knobReach)
            }
        }
        .frame(width: Self.size, height: Self.size)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                let dx = value.location.x - Self.size / 2, dy = value.location.y - Self.size / 2
                guard dx * dx + dy * dy > 9 else { return }
                if dragged == nil { onBegin() }
                let step: Double = NSEvent.modifierFlags.contains(.shift) ? 15 : 1
                let angle = Layer.normalized((atan2(dy, dx) * 180 / .pi / step).rounded() * step)
                guard angle != dragged else { return }
                dragged = angle
                onChange(angle)
            }
            .onEnded { _ in
                guard dragged != nil else { return }
                dragged = nil
                onEnd()
            })
        .help("Drag to turn. Hold Shift to turn in steps of 15°.")
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(degrees.map { "\(InspectorNumbers.format($0, decimals: 1)) degrees" } ?? "Mixed")
        .accessibilityAdjustableAction { direction in
            let current = degrees ?? 0
            switch direction {
            case .increment: onChange(Layer.normalized(current + 1))
            case .decrement: onChange(Layer.normalized(current - 1))
            @unknown default: break
            }
        }
    }
}
