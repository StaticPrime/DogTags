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

    /// PLACEHOLDER (data worker): the tokens in `text`, whether or not a field has their name.
    public static func tokens(in text: String) -> [Token] { [] }

    /// How a field is typed in text.
    public static func token(for field: DataField, format: String? = nil) -> String {
        "{\(field.name)\(format.map { "|\($0)" } ?? "")}"
    }

    /// PLACEHOLDER (data worker): `text` with the tokens naming the field `old` naming it `new`.
    public static func renaming(_ old: String, to new: String, in text: String) -> String { text }

    /// PLACEHOLDER (data worker): whether a field can have this name: something in it, and no braces, bars or line breaks,
    /// which would end its tokens early.
    public static func isValidName(_ name: String) -> Bool { !name.isEmpty }
}
