import Foundation

/// A person's contact details as a code holds them, for a phone that scans it to offer to save. It's the text of a vCard (RFC 2426), which phones
/// have long read, with fields' tokens in it: "TEL;TYPE=WORK:{Phone}".
///
/// A code that holds one keeps it as its value, so everything that goes through a badge's words finds the fields in it, and a version of DogTags
/// that knows nothing of contact cards still makes the code. Lines it doesn't know, in one that came from somewhere else, stay as they are.
public struct ContactCard: Hashable, Sendable {
    /// What a person can fill in.
    public enum Part: String, CaseIterable, Sendable {
        case name, jobTitle, company, phone, email, website, address, notes

        public var title: String {
            switch self {
            case .name: "Name"
            case .jobTitle: "Job title"
            case .company: "Company"
            case .phone: "Phone"
            case .email: "Email"
            case .website: "Website"
            case .address: "Address"
            case .notes: "Notes"
            }
        }

        /// Whether it can have more than one line in it.
        public var isMultiline: Bool { self == .address || self == .notes }

        /// The line that has it, and what a new one begins with.
        fileprivate var property: String {
            switch self {
            case .name: "FN"
            case .jobTitle: "TITLE"
            case .company: "ORG"
            case .phone: "TEL"
            case .email: "EMAIL"
            case .website: "URL"
            case .address: "ADR"
            case .notes: "NOTE"
            }
        }
        fileprivate var head: String { self == .phone || self == .address ? "\(property);TYPE=WORK" : property }
    }

    private struct Line: Hashable {
        /// What's before the colon: the property's name, with whatever goes with it.
        var head: String
        /// What's after it, escaped.
        var value: String

        /// "TEL" of "item1.TEL;TYPE=WORK".
        var property: String {
            let name = head.prefix { $0 != ";" }
            return (name.split(separator: ".").last.map(String.init) ?? "").uppercased()
        }
        /// Whether there's something in it besides what holds its parts apart.
        var isBlank: Bool { value.allSatisfy { $0 == ";" || $0 == "," || $0.isWhitespace } }
    }

    private var lines: [Line]

    /// One with nothing in it.
    public init() { lines = [Line(head: "VERSION", value: "3.0")] }

    /// The card that `text` is; nil when it isn't one, or isn't one that would come out the same.
    public init?(_ text: String) {
        // Most codes hold a number.
        guard text.utf8.count >= 20, text.contains("BEGIN:") || text.contains("begin:") || text.contains("Begin:") else { return nil }
        var rows: [String] = []
        for row in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            // A long line goes on in the next one, after a space.
            if row.first == " " || row.first == "\t", !rows.isEmpty { rows[rows.count - 1] += row.dropFirst() } else if !row.allSatisfy(\.isWhitespace) { rows.append(String(row)) }
        }
        func isRow(_ row: String?, _ words: String) -> Bool { row?.trimmed.uppercased() == words }
        guard rows.count >= 3, isRow(rows.first, "BEGIN:VCARD"), isRow(rows.last, "END:VCARD") else { return nil }
        lines = []
        for row in rows.dropFirst().dropLast() {
            guard let colon = Self.colon(in: row) else { return nil }
            lines.append(Line(head: String(row[..<colon]), value: String(row[row.index(after: colon)...])))
        }
        // Several people, or a kind that writes its text another way.
        guard !lines.contains(where: { ["BEGIN", "END"].contains($0.property) }),
              let version = lines.first(where: { $0.property == "VERSION" })?.value.trimmed, version == "3.0" || version == "4.0" else { return nil }
    }

    /// The card as a code holds it. Lines end as they do on a Mac: phones read those as well as the longer endings, and the code is finer for each letter.
    public var text: String { (["BEGIN:VCARD"] + lines.map { "\($0.head):\($0.value)" } + ["END:VCARD"]).joined(separator: "\n") }

    /// What the lines say that don't have the name in them.
    var textBesidesName: String { lines.filter { !["N", "FN"].contains($0.property) }.map(\.value).joined(separator: "\n") }

    /// Whether there's anything in it that a person filled in.
    public var isEmpty: Bool { Part.allCases.allSatisfy { self[$0].isEmpty } }

    /// What a part says, as it's typed: with tokens in it, and nothing escaped.
    public subscript(part: Part) -> String {
        get {
            guard let line = lines.first(where: { $0.property == part.property }) else {
                guard part == .name, let names = lines.first(where: { $0.property == "N" }) else { return "" }
                // "Silva;Ana;Maria;Dr." is said the other way round.
                let parts = Self.parts(of: names.value).map(Self.unescaped)
                return [3, 1, 2, 0, 4].compactMap { $0 < parts.count && !parts[$0].isEmpty ? parts[$0] : nil }.joined(separator: " ")
            }
            switch part {
            case .company: return Self.unescaped(Self.parts(of: line.value).first ?? "")
            case .address: return Self.parts(of: line.value).map(Self.unescaped).filter { !$0.isEmpty }.joined(separator: ", ")
            default: return Self.unescaped(line.value)
            }
        }
        set {
            let words = newValue.trimmed
            guard words != self[part] else { return }
            var value = Self.escaped(words)
            switch part {
            case .name:
                put(words.isEmpty ? nil : Self.names(in: words), in: "N", head: "N")
            case .website:
                value = Self.outsideTokens(of: words) { Self.link($0) }
            case .company:
                let units = lines.first { $0.property == "ORG" }.map { Self.parts(of: $0.value).dropFirst() } ?? []
                if !words.isEmpty { value = ([value] + units).joined(separator: ";") }
            case .address:
                // A post box, a suite, the street, the city, the region, the code and the country: all of it goes where the street does, which phones
                // show as it's written.
                value = ";;\(value);;;;"
            default:
                break
            }
            put(words.isEmpty ? nil : value, in: part.property, head: part.head)
        }
    }

    /// Where lines go that aren't there yet.
    private static let order = ["VERSION", "N", "FN", "ORG", "TITLE", "TEL", "EMAIL", "URL", "ADR", "NOTE"]

    private mutating func put(_ value: String?, in property: String, head: String) {
        let place = lines.firstIndex { $0.property == property }
        guard let value else {
            if let place { lines.remove(at: place) }
            return
        }
        if let place { return lines[place].value = value }
        let rank = Self.order.firstIndex(of: property) ?? Self.order.count
        let next = lines.firstIndex { line in Self.order.firstIndex(of: line.property).map { $0 > rank } ?? true } ?? lines.count
        lines.insert(Line(head: head, value: value), at: next)
    }

    // MARK: For a person

    /// The text for one person: their values where the tokens are, and no lines for what they don't have. The reader is one for machines.
    func merged(by reader: RecordReader) -> String {
        var card = self
        card.lines = lines.compactMap { line in
            var own = line
            let isLink = line.property == Part.website.property
            own.value = reader.merge(line.value) { isLink ? Self.link($0) : Self.escapedWords($0) }
            // Every card has to have a name.
            return own.isBlank && !["N", "FN"].contains(own.property) ? nil : own
        }
        // Without a person's, it's the company's.
        if let name = card.lines.firstIndex(where: { $0.property == "FN" }), card.lines[name].isBlank { card.lines[name].value = Self.escaped(card[.company]) }
        return card.text
    }

    /// Something of the same length, for where nobody's own can be shown.
    var standIn: String {
        let sample = "Sample contact card. "
        return String(String(repeating: sample, count: text.utf8.count / sample.utf8.count + 1).prefix(text.utf8.count))
    }

    // MARK: A first one

    /// A card for a badge, to change from there: the person's name, job title, company, work phone and email, from the fields that are called that.
    /// Nothing else that's kept about people is in it until it's put there: anybody who scans the code can read it.
    public static func suggestion(for design: BadgeDesign) -> ContactCard {
        let fields = design.data.fields.filter { $0.kind != .picture && FieldTokens.isValidName($0.name) }
        func token(_ roles: FieldNames.Role...) -> String? {
            roles.lazy.compactMap { role in fields.first { FieldNames.role(of: $0.name) == role } }.first.map { FieldTokens.token(for: $0) }
        }
        var card = ContactCard()
        let given = [token(.firstName), token(.lastName)].compactMap(\.self).joined(separator: " ")
        // Two fields say which name is which.
        card[.name] = token(.firstName) != nil && token(.lastName) != nil ? given : token(.fullName, .name) ?? given
        card[.jobTitle] = token(.jobTitle) ?? ""
        card[.company] = token(.company) ?? WalletPass.suggestion(for: design).organization
        card[.phone] = token(.phone) ?? ""
        card[.email] = token(.email) ?? ""
        return card
    }

    // MARK: Its writing

    /// The colon after a property's name: the first that isn't in quotes.
    private static func colon(in row: String) -> String.Index? {
        var isQuoted = false
        for index in row.indices {
            if row[index] == "\"" { isQuoted.toggle() } else if row[index] == ":", !isQuoted { return index == row.startIndex ? nil : index }
        }
        return nil
    }

    /// `text` changed everywhere but in its tokens, which hold fields' names as they are.
    private static func outsideTokens(of text: String, _ change: (Substring) -> String) -> String {
        var result = "", position = text.startIndex
        for token in FieldTokens.tokens(in: text) {
            result += change(text[position..<token.range.lowerBound]) + text[token.range]
            position = token.range.upperBound
        }
        return result + change(text[position...])
    }

    private static func escapedWords(_ words: some StringProtocol) -> String {
        var result = ""
        for character in words {
            switch character {
            case "\\", ";", ",": result += "\\\(character)"
            case _ where character.isNewline: result += "\\n"
            default: result.append(character)
            }
        }
        return result
    }

    /// An address on the web is written as it is, but for what would end it early on an iPhone, and the mark that keeps that from it.
    private static func link(_ words: some StringProtocol) -> String { words.split(whereSeparator: \.isNewline).joined().replacing("\\", with: "\\\\").replacing(";", with: "\\;") }

    private static func escaped(_ text: String) -> String { outsideTokens(of: text) { escapedWords($0) } }

    private static func unescaped(_ text: String) -> String {
        outsideTokens(of: text) { words in
            var result = "", isEscaped = false
            for character in words {
                if isEscaped {
                    result += character == "n" || character == "N" ? "\n" : String(character)
                    isEscaped = false
                } else if character == "\\" {
                    isEscaped = true
                } else {
                    result.append(character)
                }
            }
            return isEscaped ? result + "\\" : result
        }
    }

    /// The parts of a value that has several, still escaped.
    private static func parts(of value: String) -> [String] {
        // The marks between parts are told from the ones in names by a character that no text has.
        let mark: Character = "\u{0}"
        return outsideTokens(of: value.filter { $0 != mark }) { words in
            var result = "", isEscaped = false
            for character in words {
                result.append(character == ";" && !isEscaped ? mark : character)
                isEscaped = character == "\\" && !isEscaped
            }
            return result
        }.split(separator: mark, omittingEmptySubsequences: false).map(String.init)
    }

    /// "{Last Name};{First Name};;;" for "{First Name} {Last Name}", going by what the fields are called. A name in one field is all the given one:
    /// which word of it is the family's can't be told, and guessed wrong, phones would show it the wrong way round.
    private static func names(in words: String) -> String {
        var rest = words, family = "", middle = ""
        for token in FieldTokens.tokens(in: words).reversed() {
            let own = String(words[token.range])
            switch FieldNames.role(of: token.name) {
            case .lastName? where family.isEmpty: family = own
            case .middleName? where middle.isEmpty: middle = own
            default: continue
            }
            if let range = rest.range(of: own, options: .backwards) { rest.removeSubrange(range) }
        }
        let given = rest.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ", "))
        return [family, escaped(given), middle, "", ""].joined(separator: ";")
    }
}

extension BarcodeContent {
    /// The contact card it holds; nil when it holds something else, or is a kind with no room for one.
    public var contact: ContactCard? {
        get { symbology.isTwoDimensional ? ContactCard(value) : nil }
        set { if let newValue { value = newValue.text } }
    }
}
