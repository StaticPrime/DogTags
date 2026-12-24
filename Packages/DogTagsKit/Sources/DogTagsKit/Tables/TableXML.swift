import Foundation

/// A part of a spreadsheet that isn't well-formed XML, or that says something it can't.
struct MalformedTablePart: Error {}

/// Reads a part of a spreadsheet as a stream of elements. Subclasses take what they need from `start`, `end` and
/// `characters`; an error thrown there ends the reading.
///
/// Nothing outside the part is ever followed, and a part that declares a document type is refused, since entities can be
/// declared there that expand without end. (Spreadsheets never have one.)
class TablePartReader: NSObject, XMLParserDelegate {
    private let elementLimit: Int
    /// Whether names come without their prefixes: "x:row" as "row".
    private let dropsPrefixes: Bool
    private var elementCount = 0
    private var failure: Error?

    init(elementLimit: Int = TableLimits.partElements, dropsPrefixes: Bool = true) {
        self.elementLimit = elementLimit
        self.dropsPrefixes = dropsPrefixes
    }

    func start(_ name: String, _ attributes: [String: String]) throws {}
    func end(_ name: String) throws {}
    func characters(_ text: String) throws {}

    final func read(_ part: Data) throws {
        guard !Self.declaresDocumentType(part) else { throw MalformedTablePart() }
        let parser = XMLParser(data: part)
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        let isWellFormed = parser.parse()
        if let failure { throw failure }
        guard isWellFormed else { throw MalformedTablePart() }
    }

    private func attempt(_ parser: XMLParser, _ work: () throws -> Void) {
        guard failure == nil else { return }
        do {
            try work()
        } catch {
            failure = error
            parser.abortParsing()
        }
    }

    private func name(_ name: String) -> String {
        guard dropsPrefixes, let colon = name.utf8.firstIndex(of: UInt8(ascii: ":")) else { return name }
        return String(name[name.utf8.index(after: colon)...])
    }

    final func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
                      attributes: [String: String] = [:]) {
        attempt(parser) {
            elementCount += 1
            guard elementCount <= elementLimit else { throw TableFileError.tooLarge }
            try start(name(elementName), attributes)
        }
    }

    final func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        attempt(parser) { try end(name(elementName)) }
    }

    final func parser(_ parser: XMLParser, foundCharacters string: String) {
        attempt(parser) { try characters(string) }
    }

    final func parser(_ parser: XMLParser, foundCDATA block: Data) {
        attempt(parser) { try characters(String(decoding: block, as: UTF8.self)) }
    }

    final func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        attempt(parser) { throw MalformedTablePart() }
    }

    final func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) {
        attempt(parser) { throw MalformedTablePart() }
    }

    /// Whether something other than comments and processing instructions, such as `<!DOCTYPE`, comes before the first
    /// element. NUL bytes are passed over, so UTF-16 is checked too.
    static func declaresDocumentType(_ part: Data) -> Bool {
        part.withUnsafeBytes { bytes in
            var position = 0
            func next() -> UInt8? {
                while position < bytes.count {
                    defer { position += 1 }
                    if bytes[position] != 0 { return bytes[position] }
                }
                return nil
            }
            /// Moves past "?>", or "-->" for a comment.
            func skipToEnd(ofComment isComment: Bool) -> Bool {
                var last: UInt8 = 0, beforeLast: UInt8 = 0
                while let byte = next() {
                    if byte == UInt8(ascii: ">"), isComment ? last == 0x2D && beforeLast == 0x2D : last == UInt8(ascii: "?") { return true }
                    (beforeLast, last) = (last, byte)
                }
                return false
            }
            while let byte = next() {
                guard byte == UInt8(ascii: "<") else { continue }
                switch next() {
                case UInt8(ascii: "?"): guard skipToEnd(ofComment: false) else { return true }
                case UInt8(ascii: "!"): guard next() == 0x2D, next() == 0x2D, skipToEnd(ofComment: true) else { return true }
                default: return false
                }
            }
            return false
        }
    }
}

extension UInt8 {
    /// What XML counts as white space: a space, a tab or a line break.
    var isXMLSpace: Bool { self == 0x20 || self == 0x09 || self == 0x0A || self == 0x0D }
}

extension [String: String] {
    /// An attribute's value whatever its prefix: "r:id" for "id".
    func value(withoutPrefix name: String) -> String? {
        self[name] ?? first { $0.key.hasSuffix(":" + name) }?.value
    }

    /// Whether an attribute is there and says yes.
    func isTrue(_ name: String) -> Bool {
        self[name] == "1" || self[name] == "true"
    }
}

/// Builds an XML document as UTF-8. Markup given to `raw` is written as is; text and attributes' values are escaped, and
/// the characters XML can't hold (most control characters, U+FFFE and U+FFFF) are left out.
struct TableXMLWriter {
    private var bytes: [UInt8] = []

    init(capacity: Int = 1024) {
        bytes.reserveCapacity(capacity)
        raw("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n")
    }

    var data: Data { Data(bytes) }

    mutating func raw(_ markup: String) {
        bytes.append(contentsOf: markup.utf8)
    }

    /// ` name="value"`.
    mutating func attribute(_ name: String, _ value: String) {
        raw(" \(name)=\"")
        text(value)
        raw("\"")
    }

    /// Text inside an element or an attribute.
    mutating func text(_ value: some StringProtocol) {
        var previous: (UInt8, UInt8) = (0, 0)
        for byte in value.utf8 {
            switch byte {
            case UInt8(ascii: "&"): raw("&amp;")
            case UInt8(ascii: "<"): raw("&lt;")
            case UInt8(ascii: ">"): raw("&gt;")
            case UInt8(ascii: "\""): raw("&quot;")
            // Written plainly, reading would turn these into other white space.
            case 0x09: raw("&#9;")
            case 0x0A: raw("&#10;")
            case 0x0D: raw("&#13;")
            case 0x00..<0x20: break
            // U+FFFE and U+FFFF are EF BF BE and EF BF BF.
            case 0xBE where previous == (0xEF, 0xBF), 0xBF where previous == (0xEF, 0xBF): bytes.removeLast(2)
            default: bytes.append(byte)
            }
            previous = (previous.1, byte)
        }
    }
}
