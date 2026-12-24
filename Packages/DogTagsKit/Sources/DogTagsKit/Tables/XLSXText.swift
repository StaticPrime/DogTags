import Foundation

/// How workbooks hold characters XML can't: "_x0001_" stands for U+0001.
enum XLSXText {
    /// A cell's text with those escapes turned into their characters, and every kind of line break into "\n". (NUL stays
    /// escaped: nothing good comes of it in text.)
    static func decode(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 == UInt8(ascii: "_") || $0 == 0x0D }) else { return text }
        let scalars = Array(text.unicodeScalars)
        var units: [UInt16] = []
        units.reserveCapacity(scalars.count)
        var index = 0
        while index < scalars.count {
            if let unit = escapedUnit(scalars, at: index), unit != 0 {
                units.append(unit)
                index += 7
            } else {
                units.append(contentsOf: UTF16.encode(scalars[index])!)
                index += 1
            }
        }
        return withPlainLineBreaks(String(decoding: units, as: UTF16.self))
    }

    /// The other way around. Text that looks like an escape already has its underscore escaped.
    static func encode(_ text: String) -> String {
        let isPlain = text.utf8.allSatisfy { $0 >= 0x20 && $0 != UInt8(ascii: "_") && $0 != 0xEF }
        if isPlain { return text }
        let scalars = Array(withPlainLineBreaks(text).unicodeScalars)
        var result = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            let isUnwritable = (scalar.value < 0x20 && scalar != "\t" && scalar != "\n") || scalar.value == 0xFFFE || scalar.value == 0xFFFF
            if isUnwritable || escapedUnit(scalars, at: index) != nil {
                result.append(contentsOf: "_x\(String(format: "%04X", scalar.value))_".unicodeScalars)
            } else {
                result.append(scalar)
            }
        }
        return String(result)
    }

    static func withPlainLineBreaks(_ text: String) -> String {
        guard text.utf8.contains(0x0D) else { return text }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// Text loses the white space around it unless its element says to keep it.
    static func trimmed(_ text: String) -> String {
        guard hasSpaceAround(text) else { return text }
        guard let first = text.utf8.firstIndex(where: { !$0.isXMLSpace }), let last = text.utf8.lastIndex(where: { !$0.isXMLSpace }) else {
            return ""
        }
        return String(text[first...last])
    }

    static func hasSpaceAround(_ text: String) -> Bool {
        guard let first = text.utf8.first, let last = text.utf8.last else { return false }
        return first.isXMLSpace || last.isXMLSpace
    }

    /// The UTF-16 unit an escape starting at `index` stands for.
    private static func escapedUnit(_ scalars: [Unicode.Scalar], at index: Int) -> UInt16? {
        guard index + 6 < scalars.count, scalars[index] == "_", scalars[index + 1] == "x", scalars[index + 6] == "_" else { return nil }
        let digits = scalars[(index + 2)...(index + 5)]
        guard digits.allSatisfy(\.properties.isASCIIHexDigit) else { return nil }
        return UInt16(String(String.UnicodeScalarView(digits)), radix: 16)
    }
}

/// The text of a shared or inline string: its runs joined, and the pronunciation guides of East Asian text left out.
struct XLSXRichText {
    private(set) var text = ""
    private var run = ""
    private var isInRun = false
    private var keepsSpace = false
    private var guideDepth = 0

    mutating func start(_ name: String, _ attributes: [String: String]) {
        if name == "rPh" { guideDepth += 1 }
        guard name == "t", guideDepth == 0 else { return }
        isInRun = true
        run = ""
        keepsSpace = attributes["xml:space"] == "preserve"
    }

    mutating func end(_ name: String) {
        if name == "rPh" { guideDepth = max(guideDepth - 1, 0) }
        guard name == "t", isInRun else { return }
        isInRun = false
        text += keepsSpace ? run : XLSXText.trimmed(run)
    }

    /// Throws when there's more than a cell may hold, before it's gone through any further.
    mutating func characters(_ characters: String) throws {
        guard isInRun else { return }
        run += characters
        guard text.utf8.count + run.utf8.count <= TableLimits.cellText else { throw TableFileError.tooLarge }
    }
}
