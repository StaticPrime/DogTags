import CoreImage
import Foundation

// UTF-8 text laid out as Aztec's and PDF417's codewords, marked as UTF-8, for Core Image to draw (see `CoreImageCodes`).

enum AztecText {
    /// Phones often can't read a code with only one layer round its bull's-eye.
    static let fewestLayers = 2

    /// The smallest Aztec code that holds `bytes` and leaves `correctionPercent` of itself, and three codewords, to correct
    /// damage; nil when none does.
    static func descriptor(for bytes: [UInt8], correctionPercent: Int) -> CIAztecCodeDescriptor? {
        let bits = bits(forUTF8: bytes)
        // The compact kind first, up to its four layers; past that, the full kind is the one that grows.
        for (isCompact, layers) in (fewestLayers...4).map({ (true, $0) }) + (4...32).map({ (false, $0) }) {
            let size = switch layers {
            case ...2: 6
            case ...8: 8
            case ...22: 10
            default: 12
            }
            let total = ((isCompact ? 88 : 112) + 16 * layers) * layers / size
            guard bits.count <= total * size else { continue }
            let codewords = codewords(bits, size: size)
            // The code's own note of how many there are has six bits, or eleven.
            guard codewords.count <= (isCompact ? 64 : 2048),
                  codewords.count + (total * correctionPercent + 99) / 100 + 3 <= total else { continue }
            return CIAztecCodeDescriptor(payload: packed(codewords, size: size), isCompact: isCompact, layerCount: layers,
                                         dataCodewordCount: codewords.count)
        }
        return nil
    }

    /// The marker for UTF-8, then the bytes as they are.
    private static func bits(forUTF8 bytes: [UInt8]) -> [Bool] {
        var bits: [Bool] = []
        func append(_ value: Int, _ count: Int) {
            for bit in stride(from: count - 1, through: 0, by: -1) { bits.append(value >> bit & 1 == 1) }
        }
        // One character of punctuation, the flag; two digits follow it, 2 and 6.
        append(0, 5)
        append(0, 5)
        append(2, 3)
        append(4, 4)
        append(8, 4)
        // Bytes come in runs: up to 31, or with a longer count, up to 2,078.
        var rest = bytes[...]
        while !rest.isEmpty {
            let run = rest.prefix(2078)
            append(31, 5)
            if run.count <= 31 {
                append(run.count, 5)
            } else {
                append(0, 5)
                append(run.count - 31, 11)
            }
            for byte in run { append(Int(byte), 8) }
            rest = rest.dropFirst(run.count)
        }
        return bits
    }

    /// The bits in codewords of `size`, filled out with ones. None may be all alike, so one whose bits but the last are has its
    /// last bit turned the other way, and the bit it held goes in the next.
    private static func codewords(_ bits: [Bool], size: Int) -> [Int] {
        var result: [Int] = [], index = 0
        let high = (1 << size) - 2
        while index < bits.count {
            let word = (0..<size).reduce(0) { $0 << 1 | (index + $1 >= bits.count || bits[index + $1] ? 1 : 0) }
            switch word & high {
            case high:
                result.append(high)
                index += size - 1
            case 0:
                result.append(1)
                index += size - 1
            default:
                result.append(word)
                index += size
            }
        }
        return result
    }

    /// The codewords end to end in bytes, the highest bit first.
    private static func packed(_ codewords: [Int], size: Int) -> Data {
        var data = Data(count: (codewords.count * size + 7) / 8), place = 0
        for codeword in codewords {
            for bit in stride(from: size - 1, through: 0, by: -1) {
                if codeword >> bit & 1 == 1 { data[place / 8] |= 0x80 >> UInt8(place % 8) }
                place += 1
            }
        }
        return data
    }
}

enum PDF417Text {
    static let columns = 1...30
    static let rows = 3...90
    /// The most codewords a code has, correction included.
    private static let mostCodewords = 928

    /// How many rows `codewords` take in `columns`; nil when that's more than a code can have.
    static func rowCount(for codewords: Int, columns: Int) -> Int? {
        let rows = max((codewords + columns - 1) / columns, rows.lowerBound)
        return rows <= Self.rows.upperBound && rows * columns <= mostCodewords ? rows : nil
    }

    // MARK: Correction

    static func correctionCount(level: Int) -> Int { 2 << level }

    /// The level the standard recommends for this much text, or one below it, or one or two above.
    static func correctionLevel(for bytes: [UInt8], correction: ErrorCorrection) -> Int {
        // About how many codewords it takes: 2.9 digits to one, 1.8 letters, or 1.2 bytes.
        let perCodeword = if bytes.allSatisfy({ (48...57).contains($0) }) { 2.9 } else if bytes.allSatisfy({ $0 < 128 }) { 1.8 } else { 1.2 }
        let recommended = switch Double(bytes.count) / perCodeword {
        case ...40: 2
        case ...160: 3
        case ...320: 4
        default: 5
        }
        return switch correction {
        case .low: recommended - 1
        case .medium: recommended
        case .high: recommended + 1
        case .highest: recommended + 2
        }
    }

    /// The correction codewords for `data`: Reed–Solomon over the 929 values codewords have, the divisor's roots the first
    /// powers of 3.
    static func correction(for data: [Int], level: Int) -> [Int] {
        let count = correctionCount(level: level)
        var divisor = [1], root = 1
        for _ in 0..<count {
            root = root * 3 % 929
            var product = divisor + [0]
            for (index, coefficient) in divisor.enumerated() { product[index + 1] = (product[index + 1] + coefficient * (929 - root)) % 929 }
            divisor = product
        }
        divisor.removeFirst()
        var remainder = [Int](repeating: 0, count: count)
        for codeword in data {
            let factor = (codeword + remainder[0]) % 929
            for index in 0..<count {
                remainder[index] = ((index + 1 < count ? remainder[index + 1] : 0) + (929 - divisor[index]) * factor) % 929
            }
        }
        return remainder.map { (929 - $0) % 929 }
    }

    // MARK: Text

    /// The marker for UTF-8, then the bytes, six to five codewords and those left over one each.
    static func codewords(forUTF8 bytes: [UInt8]) -> [Int] {
        var result = [927, 26, bytes.count.isMultiple(of: 6) ? 924 : 901]
        var rest = bytes[...]
        while rest.count >= 6 {
            var number = rest.prefix(6).reduce(0) { $0 << 8 | Int($1) }
            var group = [Int](repeating: 0, count: 5)
            for index in stride(from: 4, through: 0, by: -1) {
                group[index] = number % 900
                number /= 900
            }
            result += group
            rest = rest.dropFirst(6)
        }
        return result + rest.map(Int.init)
    }

    /// A code of `columns` holding `data`, after the codeword that counts them.
    static func descriptor(for data: [Int], level: Int, columns: Int) -> CIPDF417CodeDescriptor? {
        let correctionCount = correctionCount(level: level)
        guard let rows = rowCount(for: data.count + 1 + correctionCount, columns: columns) else { return nil }
        let count = rows * columns - correctionCount
        // 900 fills it out.
        var codewords = [count] + data
        codewords += [Int](repeating: 900, count: count - codewords.count)
        codewords += correction(for: codewords, level: level)
        let payload = Data(codewords.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        return CIPDF417CodeDescriptor(payload: payload, isCompact: false, rowCount: rows, columnCount: columns)
    }
}
