import DogTagsKit
import SwiftUI

/// The zones of the side shown: a switch for each kind, and where the hand-placed ones go.
extension CardInspector {
    @ViewBuilder
    func zonesSection(units: LengthUnit) -> some View {
        let side = controller.side
        Section {
            ForEach(ZoneKind.allCases, id: \.self) { kind in
                Toggle(kind.title, isOn: zoneSwitch(kind))
                if !kind.isStandard, side.zones.contains(where: { $0.kind == kind }) {
                    Group {
                        LengthField(title: "X", millimeters: zoneLength(kind, \.x, actionName: "Move Zone"), unit: units)
                        LengthField(title: "Y", millimeters: zoneLength(kind, \.y, actionName: "Move Zone"), unit: units)
                        LengthField(title: "Width", millimeters: zoneLength(kind, \.width, actionName: "Resize Zone"), unit: units)
                        LengthField(title: "Height", millimeters: zoneLength(kind, \.height, actionName: "Resize Zone"), unit: units)
                    }
                    .padding(.leading, 12)
                }
            }
        } header: {
            sideHeader("Zones")
        } footer: {
            Text("Zones mark where a card’s stripe, chip, slot or patch goes, so artwork can keep clear of them.")
                .foregroundStyle(.secondary)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func zoneSwitch(_ kind: ZoneKind) -> Binding<Bool> {
        Binding(get: { controller.hasZone(kind) }, set: { Self.setZone(kind, on: $0, in: controller) })
    }

    /// Adds or takes away a zone on the side shown. A card has one magnetic stripe, so adding one kind of stripe
    /// takes the other away, in the same undo step.
    static func setZone(_ kind: ZoneKind, on isOn: Bool, in controller: DesignController) {
        guard isOn != controller.hasZone(kind) else { return }
        if isOn, let other = otherStripe(kind), controller.hasZone(other) {
            controller.editCurrentSide("Add \(kind.title)") { side in
                side.zones.removeAll { $0.kind == other }
                side.zones.append(Zone(kind: kind))
            }
        } else {
            controller.toggleZone(kind)
        }
    }

    private static func otherStripe(_ kind: ZoneKind) -> ZoneKind? {
        switch kind {
        case .magneticStripe: .magneticStripeTwoTrack
        case .magneticStripeTwoTrack: .magneticStripe
        default: nil
        }
    }

    /// One side of a hand-placed zone's frame, kept on the card. A value typed for the side shown now and committed
    /// once the other side shows is dropped.
    private func zoneLength(_ kind: ZoneKind, _ edge: WritableKeyPath<Rect, Double>, actionName: String) -> Binding<Double> {
        let side = shown.side
        return Binding(get: { zoneFrame(kind, on: side)[keyPath: edge] },
                       set: { value in
                           guard controller.currentSide == side else { return }
                           var frame = zoneFrame(kind, on: side)
                           frame[keyPath: edge] = value
                           let fitted = Self.fitted(frame, on: controller.design.size)
                           controller.editCurrentSide(actionName) { side in
                               guard let index = side.zones.firstIndex(where: { $0.kind == kind }) else { return }
                               side.zones[index].frame = fitted
                           }
                       })
    }

    /// Where a hand-placed zone is, or where it starts if it has no frame of its own yet.
    private func zoneFrame(_ kind: ZoneKind, on side: SideKind) -> Rect {
        controller.design[side].zones.first { $0.kind == kind }?.frame
            ?? Rect(DesignController.defaultFrame(for: kind, on: controller.design.size))
    }

    /// A zone's frame at least 1 mm across, no larger than the card, and moved back onto it if it ran off.
    static func fitted(_ frame: Rect, on card: CGSize) -> Rect {
        var frame = frame
        frame.width = min(max(frame.width, 1), card.width)
        frame.height = min(max(frame.height, 1), card.height)
        frame.x = min(max(frame.x, 0), card.width - frame.width)
        frame.y = min(max(frame.y, 0), card.height - frame.height)
        return frame
    }
}
