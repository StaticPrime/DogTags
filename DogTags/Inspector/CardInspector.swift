import DogTagsKit
import SwiftUI

/// The inspector when nothing is selected: the card's size and sides, the background and zones of the side shown, and
/// the margins printing works to. Lengths are shown in the window's units.
struct CardInspector: View {
    let controller: DesignController
    /// What the inspector shows; the card inspector is drawn again when it changes.
    let shown: InspectorShown

    var body: some View {
        let units = shown.units
        Form {
            cardSection(units: units)
            backgroundSection
            zonesSection(units: units)
            marginsSection(units: units)
        }
        .formStyle(.grouped)
    }

    // MARK: Card

    /// The stock's id for sizes typed in.
    private static let customID = "custom"

    @ViewBuilder
    private func cardSection(units: LengthUnit) -> some View {
        let design = controller.design
        Section("Card") {
            Picker("Size", selection: stockSelection) {
                ForEach(CardStock.standard) { stock in
                    Text(stock.name).tag(stock.id)
                }
                // A stock from a newer DogTags, kept as it was.
                if !design.stock.isCustom, CardStock.standard(id: design.stock.id) == nil {
                    Text(design.stock.name).tag(design.stock.id)
                }
                Divider()
                Text("Custom…").tag(Self.customID)
            }
            // The names are long for the inspector's width, so the pop-up takes the whole row.
            .labelsHidden()
            .accessibilityLabel("Size")
            .help("The card or badge stock")
            if design.stock.isCustom {
                LengthField(title: "Width", millimeters: customLength(\.width), unit: units)
                LengthField(title: "Height", millimeters: customLength(\.height), unit: units)
                LengthField(title: "Corner radius", millimeters: cornerRadius, unit: units)
            } else {
                LabeledContent("Dimensions", value: Self.dimensions(of: design.size, in: units))
            }
            Picker("Orientation", selection: Binding(get: { controller.design.orientation },
                                                     set: { controller.setOrientation($0) })) {
                ForEach(Orientation.allCases, id: \.self) { orientation in
                    Text(orientation.title).tag(orientation)
                }
            }
            .pickerStyle(.segmented)
            Toggle("Print on both sides", isOn: Binding(get: { controller.design.isDoubleSided },
                                                        set: { controller.setDoubleSided($0) }))
        }
    }

    /// "85.6 × 54 mm": the card as it's designed, width first.
    static func dimensions(of size: CGSize, in units: LengthUnit) -> String {
        "\(units.format(size.width, withSymbol: false)) × \(units.format(size.height))"
    }

    /// The size pop-up: a standard stock, or Custom…, which keeps the card's size and lets it be typed.
    private var stockSelection: Binding<String> {
        Binding(get: { controller.design.stock.id },
                set: { Self.pickStock($0, in: controller) })
    }

    /// Picks a standard stock by id, or (for Custom…) makes the card's own size a custom one.
    static func pickStock(_ id: String, in controller: DesignController) {
        let stock = controller.design.stock
        if id == customID {
            guard !stock.isCustom else { return }
            controller.setStock(.custom(width: stock.width, height: stock.height, cornerRadius: stock.cornerRadius))
        } else if let picked = CardStock.standard(id: id) {
            controller.setStock(picked)
        }
    }

    /// A custom card's width or height as it's designed (after its orientation).
    private func customLength(_ edge: WritableKeyPath<CGSize, CGFloat>) -> Binding<Double> {
        Binding(get: { controller.design.size[keyPath: edge] },
                set: { value in
                    var size = controller.design.size
                    size[keyPath: edge] = value
                    Self.setCustomSize(size, in: controller)
                })
    }

    /// Makes the card a custom size, width and height as it's designed, each from 10 to 300 mm. A height greater than
    /// the width turns the card upright (and the other way round), in the same undo step.
    static func setCustomSize(_ size: CGSize, in controller: DesignController) {
        let design = controller.design
        let width = min(max(size.width, 10), 300), height = min(max(size.height, 10), 300)
        let radius = min(design.stock.cornerRadius, min(width, height) / 2)
        let stock = CardStock.custom(width: width, height: height, cornerRadius: radius)
        let orientation: Orientation = width == height ? design.orientation : width > height ? .landscape : .portrait
        if orientation == design.orientation {
            controller.setStock(stock)
        } else {
            controller.perform("Change Card Size", update: [.card, .content]) { design in
                design.stock = stock
                design.orientation = orientation
            }
        }
    }

    private var cornerRadius: Binding<Double> {
        Binding(get: { controller.design.stock.cornerRadius },
                set: { value in
                    let stock = controller.design.stock
                    let radius = min(max(value, 0), stock.height / 2)
                    controller.setStock(.custom(width: stock.width, height: stock.height, cornerRadius: radius))
                })
    }

    // MARK: Background

    private var backgroundSection: some View {
        let controller = controller, side = shown.side
        return Section {
            // A value typed for this side and committed once the other side shows is dropped.
            FillEditor(title: "Fill",
                       fill: Binding(get: { controller.design[side].background },
                                     set: { if controller.currentSide == side { controller.setBackground($0, continuously: true) } }),
                       allowsNone: true, endEdit: { controller.stopContinuousEdit() }, beginDrag: { controller.beginContinuousGesture() })
        } header: {
            sideHeader("Background")
        }
    }

    /// A section title, with the side it's about when the card has two.
    func sideHeader(_ title: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            if controller.design.isDoubleSided {
                Text(controller.currentSide.title)
                    .foregroundStyle(.secondary)
                    .fontWeight(.regular)
            }
        }
    }

    // MARK: Margins

    @ViewBuilder
    private func marginsSection(units: LengthUnit) -> some View {
        Section {
            LengthField(title: "Safe area", millimeters: margin(\.safe), unit: units)
            LengthField(title: "Bleed", millimeters: margin(\.bleed), unit: units)
        } header: {
            Text("Margins")
        } footer: {
            Text("Keep text and anything important inside the safe area. Bleed is how far artwork that runs off the edge should reach past it.")
                .foregroundStyle(.secondary)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The safe area (up to a little under half the card) or the bleed (up to 10 mm).
    private func margin(_ edge: WritableKeyPath<CardMargins, Double>) -> Binding<Double> {
        Binding(get: { controller.design.margins[keyPath: edge] },
                set: { value in
                    let design = controller.design
                    let limit = edge == \CardMargins.safe ? min(design.size.width, design.size.height) / 2 - 1 : 10
                    var margins = design.margins
                    margins[keyPath: edge] = min(max(value, 0), limit)
                    controller.setMargins(margins)
                })
    }
}
