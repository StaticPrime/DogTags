import Foundation

/// Fields named in text: "{Full Name}", or with a format, "{Expires|MMM d, yyyy}". Text in braces that names no field is
/// left as it was typed.
public enum FieldTokens {
    /// A token in some text.
    public struct Token: Hashable, Sendable {
        /// Where it is, braces included.
        public var range: Range<String.Index>
        public var name: String
        /// What follows the bar; nil without one.
        public var format: String?

        public init(range: Range<String.Index>, name: String, format: String? = nil) {
            self.range = range
            self.name = name
            self.format = format
        }
    }

    /// The tokens in `text`, whether or not a field has their name. Names come without the spaces around them. A token is
    /// on one line, and holds no other brace: of "{{Name}}", the inner "{Name}" is the token.
    public static func tokens(in text: String) -> [Token] {
        let bytes = text.utf8
        guard bytes.contains(UInt8(ascii: "{")) else { return [] }
        var tokens: [Token] = []
        var open: String.Index?, bar: String.Index?
        var position = bytes.startIndex
        while position != bytes.endIndex {
            let next = bytes.index(after: position)
            switch bytes[position] {
            case UInt8(ascii: "{"):
                open = position
                bar = nil
            case UInt8(ascii: "|"):
                if open != nil, bar == nil { bar = position }
            case UInt8(ascii: "\n"), UInt8(ascii: "\r"):
                open = nil
            case UInt8(ascii: "}"):
                if let start = open {
                    let name = String(text[bytes.index(after: start)..<(bar ?? position)]).trimmed
                    if isValidName(name) {
                        tokens.append(Token(range: start..<next, name: name, format: bar.map { String(text[bytes.index(after: $0)..<position]) }))
                    }
                }
                open = nil
            default:
                break
            }
            position = next
        }
        return tokens
    }

    /// How a field is typed in text.
    public static func token(for field: DataField, format: String? = nil) -> String {
        "{\(field.name)\(format.map { "|\($0)" } ?? "")}"
    }

    /// Whether a token in `text` names the field called `name`.
    static func names(_ name: String, in text: String) -> Bool {
        let wanted = BadgeData.key(for: name)
        return tokens(in: text).contains { BadgeData.key(for: $0.name) == wanted }
    }

    /// `text` with the tokens naming the field `old` naming it `new`, their formats kept. Unchanged when `new` can't be a
    /// field's name.
    public static func renaming(_ old: String, to new: String, in text: String) -> String {
        let new = new.trimmed
        guard isValidName(new) else { return text }
        let wanted = BadgeData.key(for: old)
        var result = "", position = text.startIndex
        for token in tokens(in: text) where BadgeData.key(for: token.name) == wanted {
            result += text[position..<token.range.lowerBound]
            result += "{\(new)\(token.format.map { "|\($0)" } ?? "")}"
            position = token.range.upperBound
        }
        return position == text.startIndex ? text : result + text[position...]
    }

    /// Whether a field can have this name: something in it, and no braces, bars or line breaks, which would end its tokens
    /// early.
    public static func isValidName(_ name: String) -> Bool {
        var hasSomething = false
        for scalar in name.unicodeScalars {
            switch scalar {
            case "{", "}", "|", "\n", "\r", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}": return false
            default:
                if !hasSomething, !scalar.properties.isWhitespace, !scalar.properties.isDefaultIgnorableCodePoint { hasSomething = true }
            }
        }
        return hasSomething
    }
}

extension String {
    /// Without the spaces and line breaks around it.
    var trimmed: String {
        // Most values have none: their first and last characters are printing ASCII.
        let bytes = utf8
        guard let first = bytes.first, let last = bytes.last else { return self }
        if (0x21...0x7E).contains(first), (0x21...0x7E).contains(last) { return self }
        return trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// On one line and no longer than `limit` characters, for a message or a list.
    func shortened(to limit: Int) -> String {
        // A limit on the bytes first, so an enormous value isn't gone through.
        let start = String(prefix(limit * 4))
        let line = start.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard line.count > limit || start.utf8.count < utf8.count else { return line }
        return line.prefix(max(limit - 1, 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}
