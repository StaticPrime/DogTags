import AppKit
import DogTagsKit
import SwiftUI

/// Card ▸ Card Size ▸ Custom Size…: a card's width, height and corner radius, typed in the window's units.
struct CustomCardSizeSheet: View {
    let unit: LengthUnit
    /// Called with the size in millimeters, as the card is designed (width across).
    let apply: (_ width: Double, _ height: Double, _ cornerRadius: Double) -> Void
    let dismiss: () -> Void
    /// The card's lengths when the sheet opened.
    private let original: Lengths
    @State private var width: String
    @State private var height: String
    @State private var cornerRadius: String

    /// The sizes a custom card can be, in millimeters along each edge.
    static let sizes: ClosedRange<Double> = 10...300

    /// A card's width, height and corner radius, in millimeters.
    struct Lengths: Equatable {
        var width: Double
        var height: Double
        var cornerRadius: Double
    }

    init(size: CGSize, cornerRadius: Double, unit: LengthUnit,
         apply: @escaping (_ width: Double, _ height: Double, _ cornerRadius: Double) -> Void, dismiss: @escaping () -> Void) {
        self.unit = unit
        self.apply = apply
        self.dismiss = dismiss
        original = Lengths(width: size.width, height: size.height, cornerRadius: cornerRadius)
        _width = State(initialValue: Self.text(size.width, in: unit))
        _height = State(initialValue: Self.text(size.height, in: unit))
        _cornerRadius = State(initialValue: Self.text(cornerRadius, in: unit))
    }

    var body: some View {
        let result = Self.checked(width: width, height: height, cornerRadius: cornerRadius, original: original, unit: unit)
        VStack(alignment: .leading, spacing: 14) {
            Text("Custom Card Size").font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 10) {
                row("Width:", $width)
                row("Height:", $height)
                row("Corner radius:", $cornerRadius)
            }
            Text(result.problem ?? "A card taller than it is wide is designed in portrait.")
                .font(.callout)
                .foregroundStyle(result.problem == nil ? Color.secondary : Color.red)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: dismiss)
                    .keyboardShortcut(.cancelAction)
                Button("Set Size") {
                    guard let size = result.size else { return }
                    apply(size.width, size.height, size.cornerRadius)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(result.size == nil)
            }
        }
        .padding(20)
        .frame(width: 340)
    }

    private func row(_ title: String, _ text: Binding<String>) -> some View {
        GridRow {
            Text(title).gridColumnAlignment(.trailing)
            TextField(title.replacingOccurrences(of: ":", with: ""), text: text)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
            Text(unit.symbol).foregroundStyle(.secondary)
        }
    }

    /// A length as the sheet shows it, in `unit` without its symbol, as precisely as the inspector shows lengths:
    /// "53.98", "2.125".
    static func text(_ millimeters: Double, in unit: LengthUnit) -> String {
        InspectorNumbers.format(unit.value(fromMillimeters: millimeters), decimals: unit == .millimeters ? 2 : 3)
    }

    /// The size typed, in millimeters, or what's wrong with it. A length whose text is still what the sheet showed for
    /// it keeps its exact length, so changing one length doesn't round the others. A length that reads as a limit
    /// shown counts as that limit.
    static func checked(width: String, height: String, cornerRadius: String, original: Lengths, unit: LengthUnit,
                        locale: Locale = .current) -> (size: Lengths?, problem: String?) {
        func read(_ text: String, _ original: Double) -> Double? {
            text.trimmingCharacters(in: .whitespaces) == Self.text(original, in: unit) ? original : millimeters(text, in: unit, locale: locale)
        }
        guard let width = read(width, original.width) else { return (nil, "Type a number for the width.") }
        guard let height = read(height, original.height) else { return (nil, "Type a number for the height.") }
        guard let radius = read(cornerRadius, original.cornerRadius) else { return (nil, "Type a number for the corner radius.") }
        // Half the last decimal shown.
        let slack = unit.millimeters(from: unit == .millimeters ? 0.005 : 0.0005)
        let sizes = Self.sizes
        let allowed = (sizes.lowerBound - slack)...(sizes.upperBound + slack)
        guard allowed.contains(width), allowed.contains(height) else {
            let range = "\(Self.text(sizes.lowerBound, in: unit)) to \(Self.text(sizes.upperBound, in: unit)) \(unit.symbol)"
            return (nil, "The width and height can be from \(range).")
        }
        let size = Lengths(width: min(max(width, sizes.lowerBound), sizes.upperBound),
                           height: min(max(height, sizes.lowerBound), sizes.upperBound), cornerRadius: 0)
        let largest = min(size.width, size.height) / 2
        guard radius >= 0, radius <= largest + slack else {
            return (nil, "The corner radius can be up to half the shorter edge, \(Self.text(largest, in: unit)) \(unit.symbol).")
        }
        return (Lengths(width: size.width, height: size.height, cornerRadius: min(radius, largest)), nil)
    }

    /// A length typed in `unit`, in millimeters. Either decimal mark works, whatever the language: a point or a comma
    /// is never taken to separate thousands, so "2.125" is 2.125.
    static func millimeters(_ text: String, in unit: LengthUnit, locale: Locale = .current) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        guard let value = formatter.number(from: trimmed)?.doubleValue
            ?? Double(trimmed.replacingOccurrences(of: ",", with: ".")), value.isFinite else { return nil }
        return unit.millimeters(from: value)
    }
}

extension CustomCardSizeSheet {
    /// Shows the sheet on `window`; `apply` gets the size chosen, in millimeters, once the sheet has gone.
    static func present(on window: NSWindow, size: CGSize, cornerRadius: Double, unit: LengthUnit,
                        apply: @escaping (_ width: Double, _ height: Double, _ cornerRadius: Double) -> Void) {
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 200), styleMask: [.titled],
                             backing: .buffered, defer: true)
        let close = { [weak window, weak sheet] in
            guard let window, let sheet else { return }
            window.endSheet(sheet)
        }
        let view = CustomCardSizeSheet(size: size, cornerRadius: cornerRadius, unit: unit, apply: { width, height, radius in
            close()
            apply(width, height, radius)
        }, dismiss: close)
        let host = NSHostingController(rootView: view)
        sheet.contentViewController = host
        let ideal = host.view.fittingSize
        if ideal.width > 0, ideal.height > 0 { sheet.setContentSize(ideal) }
        window.beginSheet(sheet)
    }
}
