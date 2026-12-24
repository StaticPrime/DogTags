import Foundation

/// Works out how a text file's characters are stored. A byte order mark says it for certain; otherwise text that's valid
/// UTF-8 is UTF-8, and anything else comes from an older app and is Windows-1252 or Mac Roman, whichever makes more
/// sense of the accents.
enum TableTextEncoding {
    /// The text of a file, or nil when it isn't text at all.
    static func decode(_ data: Data) -> String? {
        let bytes = [UInt8](data)
        let text = decode(bytes)
        // No text has NUL in it; pictures, workbooks and the like do.
        return text.utf8.contains(0) ? nil : text
    }

    private static func decode(_ bytes: [UInt8]) -> String {
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: bytes[3...], as: UTF8.self) }
        if bytes.starts(with: [0xFF, 0xFE]) { return utf16(bytes[2...], isLittleEndian: true) }
        if bytes.starts(with: [0xFE, 0xFF]) { return utf16(bytes[2...], isLittleEndian: false) }
        if let isLittleEndian = unmarkedUTF16(bytes) { return utf16(bytes[...], isLittleEndian: isLittleEndian) }
        if let text = String(bytes: bytes, encoding: .utf8) { return text }
        // UTF-8 cut short or damaged in a few places is still UTF-8: accents in the older encodings are hardly ever
        // valid in it by chance.
        let repaired = String(decoding: bytes, as: UTF8.self)
        var valid = 0, damaged = 0
        for scalar in repaired.unicodeScalars where scalar.value >= 0x80 {
            if scalar == "\u{FFFD}" { damaged += 1 } else { valid += 1 }
        }
        if valid > damaged { return repaired }
        let table = score(bytes, windows1252) >= score(bytes, macRoman) ? windows1252 : macRoman
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(bytes.count)
        for byte in bytes { scalars.append(scalar(byte, table)) }
        return String(scalars)
    }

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

    /// What the bytes from 0x80 up stand for. (The five that Windows-1252 leaves out are U+FFFD.)
    private static let windows1252 = Array(("€\u{FFFD}‚ƒ„…†‡ˆ‰Š‹Œ\u{FFFD}Ž\u{FFFD}\u{FFFD}‘’“”•–—˜™š›œ\u{FFFD}žŸ").unicodeScalars)
        + (0xA0...0xFF).map { Unicode.Scalar(UInt8($0)) }
    private static let macRoman = (0x80...0xFF).map { byte in
        String(bytes: [UInt8(byte)], encoding: .macOSRoman)?.unicodeScalars.first ?? "\u{FFFD}"
    }

    private static func scalar(_ byte: UInt8, _ table: [Unicode.Scalar]) -> Unicode.Scalar {
        byte < 0x80 ? Unicode.Scalar(byte) : table[Int(byte) - 0x80]
    }

    private static let commonLetters = Set("áàâäãåéèêëíìîïóòôöõøúùûüñçßæÁÀÂÄÃÅÉÈÊËÍÌÎÏÓÒÔÖÕØÚÙÛÜÑÇÆ".unicodeScalars)
    private static let commonMarks = Set("‘’“”–—…•€£©®™°ªº¿¡«»·\u{A0}".unicodeScalars)

    /// How much sense a table makes of a file: accented letters count for it, and capitals or symbols in the middle of
    /// words count against it.
    private static func score(_ bytes: [UInt8], _ table: [Unicode.Scalar]) -> Int {
        var score = 0, seen = 0
        for (index, byte) in bytes.enumerated() where byte >= 0x80 {
            let character = scalar(byte, table).properties
            let before = index > 0 ? scalar(bytes[index - 1], table).properties : nil
            let after = index + 1 < bytes.count ? scalar(bytes[index + 1], table).properties : nil
            let isInsideWord = before?.isAlphabetic == true && after?.isAlphabetic == true
            if character.isAlphabetic {
                let isOddCapital = character.isUppercase && before?.isLowercase == true
                    || character.isUppercase && before?.isUppercase == true && after?.isLowercase == true
                score += isOddCapital ? -2 : commonLetters.contains(scalar(byte, table)) ? 3 : 1
            } else if scalar(byte, table) == "’" {
                score += 1
            } else {
                score += (commonMarks.contains(scalar(byte, table)) ? 1 : -1) - (isInsideWord ? 3 : 0)
            }
            seen += 1
            if seen == 10_000 { break }
        }
        return score
    }
}
