import AppKit
import DogTagsKit
import SwiftUI

/// Card ▸ Card Size ▸ Custom Size…: a card's width, height and corner radius, typed in the window's units.
struct CustomCardSizeSheet: View {
    let unit: LengthUnit
    /// Called with the size in millimeters, as the card is designed (width across).
    let apply: (_ width: Double, _ height: Double, _ cornerRadius: Double) -> Void
    let dismiss: () -> Void
    @State private var width: String
    @State private var height: String
    @State private var cornerRadius: String

    /// The sizes a custom card can be, in millimeters along each edge.
    static let sizes: ClosedRange<Double> = 10...300

    init(size: CGSize, cornerRadius: Double, unit: LengthUnit,
         apply: @escaping (_ width: Double, _ height: Double, _ cornerRadius: Double) -> Void, dismiss: @escaping () -> Void) {
        self.unit = unit
        self.apply = apply
        self.dismiss = dismiss
        _width = State(initialValue: unit.format(size.width, withSymbol: false))
        _height = State(initialValue: unit.format(size.height, withSymbol: false))
        _cornerRadius = State(initialValue: unit.format(cornerRadius, withSymbol: false))
    }

    var body: some View {
        let result = checked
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

    /// The size typed, in millimeters, or what's wrong with it.
    private var checked: (size: (width: Double, height: Double, cornerRadius: Double)?, problem: String?) {
        guard let width = millimeters(width) else { return (nil, "Type a number for the width.") }
        guard let height = millimeters(height) else { return (nil, "Type a number for the height.") }
        guard let radius = millimeters(cornerRadius) else { return (nil, "Type a number for the corner radius.") }
        guard Self.sizes.contains(width), Self.sizes.contains(height) else {
            let range = "\(unit.format(Self.sizes.lowerBound, withSymbol: false)) to \(unit.format(Self.sizes.upperBound))"
            return (nil, "The width and height can be from \(range).")
        }
        let largest = min(width, height) / 2
        guard radius >= 0, radius <= largest + 1e-9 else {
            return (nil, "The corner radius can be up to half the shorter edge, \(unit.format(largest)).")
        }
        return ((width, height, min(radius, largest)), nil)
    }

    /// A length typed in the window's units, in millimeters. Either decimal mark works.
    private func millimeters(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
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
