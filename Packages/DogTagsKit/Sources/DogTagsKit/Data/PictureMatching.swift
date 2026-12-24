import Foundation
import UniformTypeIdentifiers

/// Finding whose picture each file is, by its name.
public enum PictureMatching {
    public struct Match: Hashable, Sendable {
        /// The file's place in the names given.
        public var file: Int
        /// The record it belongs to; nil when no record, or more than one, fits.
        public var record: RecordID?

        public init(file: Int, record: RecordID?) {
            self.file = file
            self.record = record
        }
    }

    /// Matches files to records by comparing their names (without extensions) with the records' values: an ID number, "Ana
    /// Silva", "silva_ana", "Silva, Ana 2"; a field that itself holds file names counts too. A name that could be two
    /// people's matches neither.
    public static func match(_ fileNames: [String], to data: BadgeData, context: ValueContext = ValueContext()) -> [Match] {
        guard !fileNames.isEmpty, !data.records.isEmpty else { return fileNames.indices.map { Match(file: $0, record: nil) } }
        let matcher = PictureMatcher(data, context: context)
        return fileNames.enumerated().map { file, name in
            Match(file: file, record: matcher.record(forFileNamed: name).map { data.records[$0].id })
        }
    }
}

/// The records' names and numbers as file names are compared with them.
private struct PictureMatcher {
    /// Values, and the records that have each, in order.
    private struct Values {
        private var owners: [String: [Int]] = [:]

        mutating func add(_ value: String, of record: Int) {
            guard !value.isEmpty, owners[value]?.last != record else { return }
            owners[value, default: []].append(record)
        }

        subscript(value: String) -> [Int] { owners[value] ?? [] }
    }

    /// Names of files, in fields that hold them.
    private var files = Values()
    /// What tells one person from another: names, whatever the order of their words, and ID numbers.
    private var identities = Values()
    /// The same without separators, or an ID number's zeros and prefix: "anasilva", "124" for "E-000124".
    private var looseIdentities = Values()
    /// Other values with more than one word or a digit in them, for badges whose fields have names of their own.
    private var others = Values()

    init(_ data: BadgeData, context: ValueContext) {
        let index = FieldIndex.index(for: data.fields)
        let roles = data.fields.map { FieldNames.role(of: $0.name) }
        let columns = data.fields.indices.filter { data.fields[$0].kind != .picture && data.fields[$0].kind != .date }
        for (place, record) in data.records.enumerated() {
            let reader = RecordReader(index, record: record, context: context)
            var first: [String] = [], last: [String] = [], middle: [String] = []
            for column in columns {
                let value = reader.value(column)
                guard !value.isEmpty, value.utf8.count <= 300, !reader.isDate(column) else { continue }
                let role = roles[column], isSerial = data.fields[column].kind == .serial
                if role == .photo || role == .signature || FileName.isPicture(value) {
                    files.add(FileName(value).words.joined(separator: " "), of: place)
                    continue
                }
                let words = FileName.words(in: value)
                switch role {
                case .firstName: first = words
                case .lastName: last = words
                case .middleName: middle = words
                default: break
                }
                if isSerial || role?.isIdentity == true {
                    addIdentity(words, of: place)
                    if isSerial, let digits = data.fields[column].serial?.number(in: value) { looseIdentities.add(String(digits), of: place) }
                    if words.count == 1, words[0].utf8.allSatisfy(FileName.isDigit) {
                        looseIdentities.add(FileName.withoutZeros(words[0]), of: place)
                    }
                    // "ana.silva" of "ana.silva@example.com".
                    if let at = value.firstIndex(of: "@") { addIdentity(FileName.words(in: String(value[..<at])), of: place) }
                } else if words.count > 1 || value.contains(where: \.isNumber) || role == .firstName || role == .lastName {
                    others.add(Self.inOrder(words), of: place)
                    if Self.isName(words) { others.add(Self.sorted(words), of: place) }
                }
            }
            if !first.isEmpty, !last.isEmpty {
                addIdentity(first + last, of: place)
                looseIdentities.add((last + first).joined(), of: place)
                if !middle.isEmpty { addIdentity(first + middle + last, of: place) }
            }
        }
    }

    private mutating func addIdentity(_ words: [String], of record: Int) {
        guard !words.isEmpty else { return }
        identities.add(Self.inOrder(words), of: record)
        if Self.isName(words) {
            identities.add(Self.sorted(words), of: record)
            // The family name first, as in "silvaana".
            looseIdentities.add((words.suffix(1) + words.dropLast()).joined(), of: record)
        }
        looseIdentities.add(words.joined(), of: record)
    }

    private static func inOrder(_ words: [String]) -> String { words.joined(separator: " ") }
    /// A name's words in one order, so any order finds them. It's marked, since a number's parts in another order are another
    /// number.
    private static func sorted(_ words: [String]) -> String { "~" + words.sorted().joined(separator: " ") }
    /// Whether words make a person's name: more than one, and no numbers.
    private static func isName(_ words: [String]) -> Bool { words.count > 1 && !words.contains { $0.utf8.contains(where: FileName.isDigit) } }

    // MARK: Finding

    /// The record a file's name says it belongs to: nil for none, and for several.
    func record(forFileNamed name: String) -> Int? {
        let file = FileName(name)
        guard !file.words.isEmpty, name.utf8.count <= 1_000 else { return nil }
        // "Ana Silva 2", "1001 (1)", "Ana Silva copy": without the number only when nobody has the name with it.
        let short = file.wordsWithoutCopyNumber
        for words in short.count < file.words.count ? [file.words, short] : [short] {
            for owners in [files[Self.inOrder(words)], owners(of: words)] where !owners.isEmpty { return Self.only(owners) }
        }
        return Self.only(ownersOfParts(of: short))
    }

    private static func only(_ owners: [Int]) -> Int? { owners.count == 1 ? owners[0] : nil }

    /// The records that have the words, all together, in the values that say the most about who somebody is.
    private func owners(of words: [String]) -> [Int] {
        let exact = Self.owners(of: words, in: identities)
        if !exact.isEmpty { return exact }
        let joined = words.joined()
        var loose = looseIdentities[joined]
        if words.count == 1, joined.utf8.allSatisfy(FileName.isDigit) { loose = Self.union(loose, looseIdentities[FileName.withoutZeros(joined)]) }
        return loose.isEmpty ? Self.owners(of: words, in: others) : loose
    }

    /// The records with a value of these words, or of a name's in any order.
    private static func owners(of words: [String], in values: Values) -> [Int] {
        isName(words) ? union(values[inOrder(words)], values[sorted(words)]) : values[inOrder(words)]
    }

    private static func union(_ first: [Int], _ second: [Int]) -> [Int] {
        if first.isEmpty || first == second { return second }
        return second.isEmpty ? first : Set(first).union(second).sorted()
    }

    /// The records that have every part of the words, for a file named with both a name and a number ("1001_Ana Silva"), or
    /// with a word about the picture after a name ("ana silva photo"). Every word has to be accounted for, and nobody else's.
    private func ownersOfParts(of words: [String]) -> [Int] {
        guard (2...12).contains(words.count) else { return [] }
        var result: [Int]?, isCovered = [Bool](repeating: false, count: words.count), hasName = false
        // Longest first: "ana silva costa" isn't also Ana Silva.
        for length in (1..<words.count).reversed() {
            for start in 0...(words.count - length) {
                let range = start..<(start + length)
                if range.allSatisfy({ isCovered[$0] }) { continue }
                let part = Array(words[range]), owners = Self.owners(of: part, in: identities)
                guard !owners.isEmpty else { continue }
                // Two people with one name are told apart by the number.
                result = result.map { $0.filter(Set(owners).contains) } ?? owners
                if result?.isEmpty == true { return [] }
                hasName = hasName || Self.isName(part)
                for place in range { isCovered[place] = true }
            }
        }
        let rest = words.indices.filter { !isCovered[$0] }.map { words[$0] }
        return rest.isEmpty || (hasName && rest.allSatisfy(FileName.pictureWords.contains)) ? result ?? [] : []
    }
}

/// A file's name taken apart.
private struct FileName {
    /// Its words, lowercase and without accents. Anything but letters and digits comes between words.
    let words: [String]

    init(_ name: String) {
        // The last part of a path, whichever system it's from.
        let last = name.split { $0 == "/" || $0 == "\\" }.last.map(String.init) ?? name
        words = Self.words(in: Self.withoutExtension(last))
    }

    /// The words without a number or a word for a copy at the end: "2", "(1)", "copy", "copy 3". A longer number is
    /// something else: a date, or somebody's ID.
    var wordsWithoutCopyNumber: [String] {
        var words = words
        while words.count > 1, let last = words.last,
              Self.copyWords.contains(last) || (last.utf8.count <= 2 && last.utf8.allSatisfy(Self.isDigit)) { words.removeLast() }
        return words
    }

    private static let copyWords: Set<String> = ["copy", "kopie", "copie", "copia"]
    static let pictureWords: Set<String> = ["photo", "picture", "pic", "portrait", "headshot", "badge", "id", "cropped", "edited", "final"]

    // MARK: Words

    static func words(in text: String) -> [String] {
        var words: [String] = [], word: [UInt8] = []
        let bytes = text.utf8
        if bytes.allSatisfy({ $0 < 0x80 }) {
            for byte in bytes {
                switch byte {
                case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"): word.append(byte)
                case UInt8(ascii: "A")...UInt8(ascii: "Z"): word.append(byte + 32)
                // "O'Neil" is one word.
                case UInt8(ascii: "'"): break
                default:
                    if !word.isEmpty { words.append(String(decoding: word, as: UTF8.self)) }
                    word.removeAll(keepingCapacity: true)
                }
            }
            if !word.isEmpty { words.append(String(decoding: word, as: UTF8.self)) }
            return words
        }
        var letters = ""
        for scalar in plain(text).unicodeScalars where scalar != "'" && scalar != "’" && scalar != "\u{2BC}" {
            if scalar.properties.isAlphabetic || scalar.properties.numericType != nil || scalar.properties.generalCategory == .nonspacingMark {
                letters.unicodeScalars.append(scalar)
            } else if !letters.isEmpty {
                words.append(letters)
                letters = ""
            }
        }
        if !letters.isEmpty { words.append(letters) }
        return words
    }

    /// Lowercase and without accents, letters such as "ø" and "ß" written "o" and "ss". Other scripts are kept as they are.
    private static func plain(_ text: String) -> String {
        let whole = text.precomposedStringWithCanonicalMapping
        let latin = whole.applyingTransform(StringTransform("Latin-ASCII"), reverse: false) ?? whole
        return latin.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    static func isDigit(_ byte: UInt8) -> Bool { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) }

    static func withoutZeros(_ digits: String) -> String {
        let rest = digits.drop { $0 == "0" }
        return rest.isEmpty ? "0" : String(rest)
    }

    // MARK: Extensions

    private static let extensions: Set<String> = [
        "jpg", "jpeg", "jpe", "jfif", "png", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp", "avif", "pdf", "svg", "psd", "dng", "cr2", "cr3",
        "nef", "arw", "orf", "raf", "rw2", "jp2", "ai", "eps",
    ]

    private static func splitAtExtension(_ name: String) -> (stem: Substring, isPicture: Bool) {
        guard let point = name.lastIndex(of: "."), point != name.startIndex else { return (name[...], false) }
        let ending = name[name.index(after: point)...].lowercased()
        guard (2...5).contains(ending.utf8.count), ending.allSatisfy({ $0.isLetter || $0.isNumber }) else { return (name[...], false) }
        let isPicture = extensions.contains(ending) || UTType(filenameExtension: ending).map { $0.conforms(to: .image) } ?? false
        return (isPicture ? name[..<point] : name[...], isPicture)
    }

    private static func withoutExtension(_ name: String) -> String { String(splitAtExtension(name).stem) }

    /// Whether a value is the name of a picture's file: "ana.jpg".
    static func isPicture(_ value: String) -> Bool { value.utf8.contains(UInt8(ascii: ".")) && splitAtExtension(value).isPicture }
}
