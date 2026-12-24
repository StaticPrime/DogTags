import Foundation

/// Works out how a text file's characters are stored, and reads them. A byte order mark says it for certain; otherwise text
/// that's valid UTF-8 is UTF-8, and anything else comes from an older app: Windows-1252 or Mac Roman, whichever makes more
/// sense of the accents, unless the letters are clearly those of other languages.
enum TableTextEncoding {
    /// The text of a file, or nil when it isn't text at all. Whatever makes no sense in an encoding that was chosen is U+FFFD.
    static func decode(_ data: Data, as chosen: TableEncoding? = nil) -> String? {
        let bytes = [UInt8](data)
        let text = decode(bytes, as: chosen ?? detect(bytes))
        // No text has NUL in it; pictures, workbooks and the like do.
        return text.utf8.contains(0) ? nil : text
    }

    /// The encoding `decode` works out for a file, or nil when it isn't text at all.
    static func detect(_ data: Data) -> TableEncoding? {
        let bytes = [UInt8](data), encoding = detect(bytes)
        return (encoding == .utf16 ? decode(bytes, as: .utf16).utf8.contains(0) : bytes.contains(0)) ? nil : encoding
    }

    private static func decode(_ bytes: [UInt8], as encoding: TableEncoding) -> String {
        switch encoding {
        case .utf8:
            return String(decoding: bytes.starts(with: utf8Mark) ? bytes[3...] : bytes[...], as: UTF8.self)
        case .utf16:
            if bytes.starts(with: [0xFF, 0xFE]) { return utf16(bytes[2...], isLittleEndian: true) }
            if bytes.starts(with: [0xFE, 0xFF]) { return utf16(bytes[2...], isLittleEndian: false) }
            return utf16(bytes[...], isLittleEndian: unmarkedUTF16(bytes) ?? true)
        case .japanese, .korean, .simplifiedChinese, .traditionalChinese:
            return multiByte(bytes, encoding.foundation)
        default:
            return ByteTable(encoding).text(bytes)
        }
    }

    private static func detect(_ bytes: [UInt8]) -> TableEncoding {
        if bytes.starts(with: utf8Mark) { return .utf8 }
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) || unmarkedUTF16(bytes) != nil { return .utf16 }
        let repaired = String(decoding: bytes, as: UTF8.self)
        // UTF-8 cut short or damaged in a few places is still UTF-8: accents in the older encodings are hardly ever
        // valid in it by chance.
        var valid = 0, damaged = 0
        for scalar in repaired.unicodeScalars where scalar.value >= 0x80 {
            if scalar == "\u{FFFD}" { damaged += 1 } else { valid += 1 }
        }
        return damaged == 0 || valid > damaged ? .utf8 : older(bytes)
    }

    private static let utf8Mark: [UInt8] = [0xEF, 0xBB, 0xBF]

    /// Unpaired halves of characters become U+FFFD, and an odd last byte is dropped.
    private static func utf16(_ bytes: ArraySlice<UInt8>, isLittleEndian: Bool) -> String {
        let units = stride(from: bytes.startIndex, to: bytes.endIndex - 1, by: 2).lazy.map { index in
            let first = UInt16(bytes[index]), second = UInt16(bytes[index + 1])
            return isLittleEndian ? first | second << 8 : first << 8 | second
        }
        return String(decoding: Array(units), as: UTF16.self)
    }

    /// Whether text without a byte order mark is UTF-16 (true for little-endian, false for big-endian): its unaccented
    /// letters each have a NUL beside them, all on the same side.
    private static func unmarkedUTF16(_ bytes: [UInt8]) -> Bool? {
        let sample = bytes.prefix(2_000)
        guard sample.count >= 4 else { return nil }
        var even = 0, odd = 0
        for (index, byte) in sample.enumerated() where byte == 0 {
            if index % 2 == 0 { even += 1 } else { odd += 1 }
        }
        let enough = sample.count * 3 / 10
        if odd > enough, even == 0 { return true }
        if even > enough, odd == 0 { return false }
        return nil
    }

    // MARK: Older encodings

    /// The most bytes from 0x80 up that are looked at: plenty, and it keeps large files quick.
    private static let enough = 10_000

    private static func older(_ bytes: [UInt8]) -> TableEncoding {
        let isWindows = score(bytes, .westernWindows) >= score(bytes, .westernMac)
        let western = isWindows ? TableEncoding.westernWindows : .westernMac
        let sample = sample(of: bytes)
        if isAnotherAlphabet(sample) {
            if isKorean(sample) { return .korean }
            if let found = ask(sample, [.cyrillicWindows, .greekWindows] + eastAsian) { return found }
        }

        let places = AccentedPlace.all(in: sample, limit: enough), count = places.reduce(0) { $0 + $1.count }
        let own = AccentedLetters.western.likelihood(of: places, in: isWindows ? .westernWindows : .westernMac)
        let central = AccentedLetters.centralEuropean.likelihood(of: places, in: .centralEuropean)
        let turkish = AccentedLetters.turkish.likelihood(of: places, in: .turkish)
        let best = max(central, turkish)
        // Nothing makes sense of it as accents: Japanese and Chinese also have bytes below 0x80 in their characters, which
        // hides them from the check above.
        if count > 1, max(best, own) < -15 * Double(count), let found = ask(sample, eastAsian) { return found }
        // Most files are Western, so the others have to be clearly better.
        guard best > own + 6 else { return western }
        return central >= turkish ? .centralEuropeanWindows : .turkishWindows
    }

    private static let eastAsian: [TableEncoding] = [.japanese, .korean, .simplifiedChinese, .traditionalChinese]

    /// The first lines with something past ASCII in them.
    private static func sample(of bytes: [UInt8]) -> [UInt8] {
        var sample: [UInt8] = [], seen = 0, start = 0, inLine = 0
        for (index, byte) in bytes.enumerated() {
            if byte >= 0x80 { inLine += 1 }
            let isEnd = byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r")
            // A line without an end is taken in pieces.
            guard isEnd || index == bytes.count - 1 || inLine == enough else { continue }
            if inLine > 0 { sample += bytes[start...index].suffix(4 * enough) }
            seen += inLine
            if seen >= enough { break }
            start = index + 1
            inLine = 0
        }
        return sample
    }

    /// Whether much of the text is words with nothing but bytes from 0x80 up, which no language in the Latin alphabet has.
    /// A no-break space ends a word, and a row of one mark isn't one.
    private static func isAnotherAlphabet(_ bytes: [UInt8]) -> Bool {
        var inWords = 0, seen = 0, index = 0
        func isPart(_ byte: UInt8) -> Bool { byte >= 0x80 && byte != 0xA0 }
        while index < bytes.count {
            guard isPart(bytes[index]) else {
                index += 1
                continue
            }
            var end = index, isVaried = false
            while end < bytes.count, isPart(bytes[end]) {
                if bytes[end] != bytes[index] { isVaried = true }
                end += 1
            }
            seen += end - index
            if end - index >= 4, isVaried { inWords += end - index }
            index = end
        }
        return inWords * 3 > seen
    }

    /// Whether the text's pairs of bytes are nearly all Korean syllables, which Foundation takes for Chinese at times.
    private static func isKorean(_ bytes: [UInt8]) -> Bool {
        var syllables = 0, pairs = 0, index = 0
        while index + 1 < bytes.count {
            guard bytes[index] >= 0x80 else {
                index += 1
                continue
            }
            pairs += 1
            if (0xB0...0xC8).contains(bytes[index]), bytes[index + 1] >= 0xA1 { syllables += 1 }
            index += 2
        }
        return pairs >= 6 && syllables * 20 >= pairs * 19
    }

    /// Which of some encodings Foundation takes the text for. Text with a few damaged characters is only tried when it's
    /// whole in none of them.
    private static func ask(_ bytes: [UInt8], _ choices: [TableEncoding]) -> TableEncoding? {
        let data = Data(bytes), suggested = choices.map { NSNumber(value: $0.foundation.rawValue) }
        for allowsLoss in [false, true] {
            let options: [StringEncodingDetectionOptionsKey: Any] = [
                .suggestedEncodingsKey: suggested, .useOnlySuggestedEncodingsKey: true, .allowLossyKey: allowsLoss
            ]
            let found = NSString.stringEncoding(for: data, encodingOptions: options, convertedString: nil, usedLossyConversion: nil)
            if let encoding = choices.first(where: { $0.foundation.rawValue == found }) { return encoding }
        }
        return nil
    }

    /// Text in an encoding with one to four bytes a character. A byte that starts none is U+FFFD, and the next is tried, so
    /// a character cut in half never takes the separator after it along.
    private static func multiByte(_ bytes: [UInt8], _ encoding: String.Encoding) -> String {
        if let text = String(bytes: bytes, encoding: encoding) { return text }
        var result = "", known: [UInt32: String?] = [:]
        result.reserveCapacity(bytes.count)
        func character(at index: Int, length: Int) -> String? {
            guard index + length <= bytes.count else { return nil }
            let code = bytes[index..<(index + length)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            if let character = known[code] { return character }
            let character = String(bytes: bytes[index..<(index + length)], encoding: encoding)
            known[code] = .some(character)
            return character
        }
        var index = 0
        while index < bytes.count {
            if bytes[index] < 0x80 {
                result.unicodeScalars.append(Unicode.Scalar(bytes[index]))
                index += 1
            } else if let length = [2, 1, 4].first(where: { character(at: index, length: $0) != nil }) {
                result += character(at: index, length: length) ?? ""
                index += length
            } else {
                result.unicodeScalars.append("\u{FFFD}")
                index += 1
            }
        }
        return result
    }

    private static let commonLetters = Set("áàâäãåéèêëíìîïóòôöõøúùûüñçßæÁÀÂÄÃÅÉÈÊËÍÌÎÏÓÒÔÖÕØÚÙÛÜÑÇÆ".unicodeScalars)
    private static let commonMarks = Set("‘’“”–—…•€£©®™°ªº¿¡«»·\u{A0}".unicodeScalars)

    /// How much sense a table makes of a Western file: accented letters count for it, and capitals or symbols in the middle
    /// of words count against it.
    private static func score(_ bytes: [UInt8], _ table: ByteTable) -> Int {
        var score = 0, seen = 0
        for (index, byte) in bytes.enumerated() where byte >= 0x80 {
            let scalar = table[byte].scalar, character = scalar.properties
            let before = index > 0 ? table[bytes[index - 1]].scalar.properties : nil
            let after = index + 1 < bytes.count ? table[bytes[index + 1]].scalar.properties : nil
            let isInsideWord = before?.isAlphabetic == true && after?.isAlphabetic == true
            if character.isAlphabetic {
                let isOddCapital = character.isUppercase && before?.isLowercase == true
                    || character.isUppercase && before?.isUppercase == true && after?.isLowercase == true
                score += isOddCapital ? -2 : commonLetters.contains(scalar) ? 3 : 1
            } else if scalar == "’" {
                score += 1
            } else {
                score += (commonMarks.contains(scalar) ? 1 : -1) - (isInsideWord ? 3 : 0)
            }
            seen += 1
            if seen == enough { break }
        }
        return score
    }
}
