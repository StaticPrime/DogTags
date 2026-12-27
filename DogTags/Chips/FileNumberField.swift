import DogTagsKit
import SwiftUI

/// How the numbers of applications and files are written. Door systems don't agree on one way.
enum FileNumbering: Hashable, CaseIterable {
    case hexadecimal, decimal

    var title: String { self == .hexadecimal ? "Hexadecimal" : "Decimal" }
    var other: FileNumbering { self == .hexadecimal ? .decimal : .hexadecimal }

    /// A number as it's shown.
    ///
    /// - Parameter digits: How many hexadecimal digits it has at the least.
    func text(for number: Int, digits: Int) -> String {
        guard self == .hexadecimal else { return "\(number)" }
        let text = String(number, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(digits - text.count, 0)) + text
    }

    /// A number as it's typed, with what people put around digits left out; nil for one that isn't in the range.
    func number(from text: String, in range: ClosedRange<Int>) -> Int? {
        var digits = text.filter { !$0.isWhitespace && !",.:-_’'".contains($0) }.uppercased()
        if self == .hexadecimal {
            if digits.hasPrefix("0X") { digits.removeFirst(2) } else if digits.hasPrefix("$") || digits.hasPrefix("#") { digits.removeFirst() }
            if digits.hasSuffix("H") { digits.removeLast() }
        }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && (self == .hexadecimal ? $0.isHexDigit : $0.isNumber) }) else { return nil }
        guard let number = Int(digits, radix: self == .hexadecimal ? 16 : 10), range.contains(number) else { return nil }
        return number
    }
}

/// The number of an application or a file, typed the way it's shown. What isn't a number there can be stays red until it is one, and goes when
/// the field's left.
struct FileNumberField: View {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    let numbering: FileNumbering
    /// How many hexadecimal digits it's shown with.
    let digits: Int
    let width: CGFloat
    let set: (Int) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var shown: String { numbering.text(for: value, digits: digits) }

    var body: some View {
        TextField(title, text: $text)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .monospaced()
            .autocorrectionDisabled()
            .foregroundStyle(isFocused && numbering.number(from: text, in: range) == nil ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
            .frame(width: width)
            .focused($isFocused)
            .accessibilityLabel(title)
            .onAppear { text = shown }
            .onChange(of: text) { _, new in
                if new.count > 20 { return text = String(new.prefix(20)) }
                guard isFocused, let number = numbering.number(from: new, in: range), number != value else { return }
                set(number)
            }
            .onChange(of: shown) { _, new in
                if !isFocused || numbering.number(from: text, in: range) != value { text = new }
            }
            .onChange(of: numbering) { text = shown }
            .onChange(of: isFocused) { _, focused in if !focused { text = shown } }
    }
}
