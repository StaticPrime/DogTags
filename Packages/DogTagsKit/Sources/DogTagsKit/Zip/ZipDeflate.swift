import Foundation

/// Raw DEFLATE (RFC 1951), the ZIP "deflate" method.
///
/// Compressing goes through Foundation, whose zlib algorithm writes raw DEFLATE (no zlib header). Expanding is done
/// here, by `ZipInflater`, so the output can be checked as it grows: a stream that would expand past the size the
/// archive declares is refused without being expanded, which keeps lying size fields (zip bombs) harmless.
enum ZipDeflate {
    /// The compressed bytes, or nil when compressing doesn't make the data smaller.
    static func compress(_ data: Data) -> Data? {
        guard !data.isEmpty, let compressed = try? (data as NSData).compressed(using: .zlib) as Data,
              !compressed.isEmpty, compressed.count < data.count else { return nil }
        return compressed
    }

    /// Expands `source`, which must expand to exactly `expectedSize` bytes.
    static func decompress(_ source: UnsafeRawBufferPointer, expectedSize: Int) throws -> Data {
        try ZipInflater.inflate(source, expectedSize: expectedSize)
    }
}

/// Expands raw DEFLATE data: stored blocks, and blocks coded with the fixed or with their own (dynamic) Huffman codes.
///
/// It writes into a buffer exactly as large as the archive says the entry is, and throws `ZipError.damaged` the moment
/// the data would run past it, refer back before its start, run out, or use a code DEFLATE doesn't allow. So a lying
/// size costs no more memory than the size declared, and broken data fails cleanly rather than crashing.
struct ZipInflater {
    private let input: UnsafeRawBufferPointer
    private let output: UnsafeMutableBufferPointer<UInt8>
    /// The next input byte to load into `bits`.
    private var position = 0
    /// Bits loaded from the input but not used yet, the next one lowest.
    private var bits: UInt64 = 0
    private var bitCount = 0
    /// How many bytes have been written to `output`.
    private var written = 0

    private init(input: UnsafeRawBufferPointer, output: UnsafeMutableBufferPointer<UInt8>) {
        self.input = input
        self.output = output
    }

    /// Expands `input`, which must expand to exactly `expectedSize` bytes.
    static func inflate(_ input: UnsafeRawBufferPointer, expectedSize: Int) throws -> Data {
        guard expectedSize >= 0 else { throw ZipError.damaged }
        var result = Data(count: expectedSize)
        let written = try result.withUnsafeMutableBytes { raw -> Int in
            var inflater = ZipInflater(input: input, output: raw.bindMemory(to: UInt8.self))
            try inflater.run()
            return inflater.written
        }
        guard written == expectedSize else { throw ZipError.damaged }
        return result
    }

    private mutating func run() throws {
        var isLast = false
        while !isLast {
            isLast = try take(1) == 1
            switch try take(2) {
            case 0:
                try copyStoredBlock()
            case 1:
                try expandBlock(literals: ZipHuffman.fixedLiterals, distances: ZipHuffman.fixedDistances)
            case 2:
                let codes = try readDynamicCodes()
                try expandBlock(literals: codes.literals, distances: codes.distances)
            default:
                throw ZipError.damaged
            }
        }
    }

    // MARK: Bits

    /// Loads whole bytes into `bits` while there's room and input left.
    private mutating func refill() {
        while bitCount <= 56, position < input.count {
            bits |= UInt64(input[position]) << UInt64(bitCount)
            position += 1
            bitCount += 8
        }
    }

    /// The next `count` bits (at most 32), the first one lowest, as DEFLATE packs everything but Huffman codes.
    private mutating func take(_ count: Int) throws -> Int {
        if bitCount < count {
            refill()
            guard bitCount >= count else { throw ZipError.damaged }
        }
        let value = Int(truncatingIfNeeded: bits & ((UInt64(1) << UInt64(count)) - 1))
        bits >>= UInt64(count)
        bitCount -= count
        return value
    }

    /// The next symbol in `code`.
    private mutating func decode(_ code: ZipHuffman) throws -> Int {
        if bitCount < ZipHuffman.lookupBits { refill() }
        if bitCount >= ZipHuffman.lookupBits {
            let entry = Int(code.lookup[Int(truncatingIfNeeded: bits) & ZipHuffman.lookupMask])
            if entry != 0 {
                let length = entry >> 9
                bits >>= UInt64(length)
                bitCount -= length
                return entry & 0x1FF
            }
        }
        // A code longer than the table covers, or the stream's last few bits: one bit at a time. Codes arrive first bit
        // highest; at each length, the codes from `first` on (and `count` of them) stand for the next symbols in order.
        var value = 0, first = 0, index = 0
        for length in 1...ZipHuffman.maxBits {
            value |= try take(1)
            let count = code.counts[length]
            if value - first < count { return code.symbols[index + value - first] }
            index += count
            first = (first + count) << 1
            value <<= 1
        }
        throw ZipError.damaged
    }

    // MARK: Blocks

    private mutating func copyStoredBlock() throws {
        // A stored block starts at a byte boundary, so the bits still loaded are then whole bytes.
        let partial = bitCount % 8
        bits >>= UInt64(partial)
        bitCount -= partial
        let length = try take(16)
        guard try take(16) == length ^ 0xFFFF, length <= output.count - written else { throw ZipError.damaged }
        var remaining = length
        while remaining > 0, bitCount >= 8 {
            output[written] = UInt8(truncatingIfNeeded: bits)
            bits >>= 8
            bitCount -= 8
            written += 1
            remaining -= 1
        }
        guard remaining > 0 else { return }
        guard remaining <= input.count - position, let source = input.baseAddress, let target = output.baseAddress else {
            throw ZipError.damaged
        }
        UnsafeMutableRawPointer(target + written).copyMemory(from: source + position, byteCount: remaining)
        position += remaining
        written += remaining
    }

    private mutating func expandBlock(literals: ZipHuffman, distances: ZipHuffman) throws {
        while true {
            let symbol = try decode(literals)
            if symbol < 256 {
                guard written < output.count else { throw ZipError.damaged }
                output[written] = UInt8(truncatingIfNeeded: symbol)
                written += 1
            } else if symbol == 256 {
                return
            } else {
                let index = symbol - 257
                guard index < Self.lengthBases.count else { throw ZipError.damaged }
                let length = Self.lengthBases[index] + (try take(Self.lengthExtraBits[index]))
                let code = try decode(distances)
                guard code < Self.distanceBases.count else { throw ZipError.damaged }
                let distance = Self.distanceBases[code] + (try take(Self.distanceExtraBits[code]))
                guard distance <= written, length <= output.count - written else { throw ZipError.damaged }
                // Byte by byte: the copy may overlap what it writes, repeating a short run.
                var from = written - distance
                for _ in 0..<length {
                    output[written] = output[from]
                    written += 1
                    from += 1
                }
            }
        }
    }

    /// The codes a dynamic block's header describes (RFC 1951 3.2.7).
    private mutating func readDynamicCodes() throws -> (literals: ZipHuffman, distances: ZipHuffman) {
        let literalCount = try take(5) + 257
        let distanceCount = try take(5) + 1
        let codeLengthCount = try take(4) + 4
        guard literalCount <= 286, distanceCount <= 30 else { throw ZipError.damaged }
        var codeLengths = [Int](repeating: 0, count: 19)
        for index in 0..<codeLengthCount { codeLengths[Self.codeLengthOrder[index]] = try take(3) }
        guard let lengthCode = ZipHuffman(lengths: codeLengths), lengthCode.isComplete else { throw ZipError.damaged }

        let total = literalCount + distanceCount
        var lengths: [Int] = []
        lengths.reserveCapacity(total)
        while lengths.count < total {
            let symbol = try decode(lengthCode)
            let value: Int, times: Int
            switch symbol {
            case 0...15:
                value = symbol
                times = 1
            case 16:
                guard let previous = lengths.last else { throw ZipError.damaged }
                value = previous
                times = 3 + (try take(2))
            case 17:
                value = 0
                times = 3 + (try take(3))
            case 18:
                value = 0
                times = 11 + (try take(7))
            default:
                throw ZipError.damaged
            }
            guard times <= total - lengths.count else { throw ZipError.damaged }
            lengths.append(contentsOf: repeatElement(value, count: times))
        }
        // A block with no end-of-block code could never end.
        guard lengths[256] != 0,
              let literals = ZipHuffman(lengths: Array(lengths[..<literalCount])), literals.isUsableForData,
              let distances = ZipHuffman(lengths: Array(lengths[literalCount...])), distances.isUsableForData else {
            throw ZipError.damaged
        }
        return (literals, distances)
    }

    // MARK: Tables (RFC 1951 3.2.5 and 3.2.7)

    private static let lengthBases = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115,
                                      131, 163, 195, 227, 258]
    private static let lengthExtraBits = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distanceBases = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025,
                                        1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distanceExtraBits = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12,
                                            13, 13]
    /// The order a dynamic block lists the code lengths' own code lengths in.
    private static let codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
}

/// A canonical Huffman code (RFC 1951 3.2.2), built from the length of each symbol's code.
struct ZipHuffman: Sendable {
    static let maxBits = 15
    /// Codes this long or shorter are found with a single lookup.
    static let lookupBits = 9
    static let lookupMask = (1 << lookupBits) - 1

    /// How many codes there are of each length, 0 through 15.
    let counts: [Int]
    /// The coded symbols in the order of their codes: shorter codes first, and by symbol within a length.
    let symbols: [Int]
    /// For each `lookupBits`-bit pattern, as the bits arrive (the first one lowest), the symbol of the code it starts
    /// with and that code's length, as `symbol | length << 9`; 0 when that code is longer than the table covers, or unused.
    let lookup: [UInt16]
    /// How much of the code space is left unused (out of 2^15): 0 for a complete code.
    let unused: Int

    /// Nil when a length is out of range, or the lengths ask for more codes than there's room for.
    init?(lengths: [Int]) {
        var counts = [Int](repeating: 0, count: Self.maxBits + 1)
        for length in lengths {
            guard (0...Self.maxBits).contains(length) else { return nil }
            counts[length] += 1
        }
        var left = 1
        for length in 1...Self.maxBits {
            left = (left << 1) - counts[length]
            if left < 0 { return nil }
        }
        // Where each length's symbols start among `symbols`, and each length's first code.
        var offsets = [Int](repeating: 0, count: Self.maxBits + 2)
        var nextCode = [Int](repeating: 0, count: Self.maxBits + 1)
        var code = 0
        for length in 1...Self.maxBits {
            offsets[length + 1] = offsets[length] + counts[length]
            nextCode[length] = code
            code = (code + counts[length]) << 1
        }
        var symbols = [Int](repeating: 0, count: offsets[Self.maxBits + 1])
        var lookup = [UInt16](repeating: 0, count: 1 << Self.lookupBits)
        for (symbol, length) in lengths.enumerated() where length != 0 {
            symbols[offsets[length]] = symbol
            offsets[length] += 1
            let code = nextCode[length]
            nextCode[length] += 1
            guard length <= Self.lookupBits else { continue }
            // The table is indexed by the bits as they arrive, so by the code reversed; every pattern that starts with
            // it (whatever bits follow) leads to this symbol.
            var reversed = 0
            for bit in 0..<length where code & (1 << bit) != 0 { reversed |= 1 << (length - 1 - bit) }
            let entry = UInt16(symbol | length << 9)
            var index = reversed
            while index < lookup.count {
                lookup[index] = entry
                index += 1 << length
            }
        }
        self.counts = counts
        self.symbols = symbols
        self.lookup = lookup
        unused = left
    }

    var isComplete: Bool { unused == 0 }

    /// Whether a block may use this code for its literals or distances: complete, or (as RFC 1951 allows) no code at all
    /// or a single one-bit code.
    var isUsableForData: Bool {
        isComplete || symbols.isEmpty || (symbols.count == 1 && counts[1] == 1)
    }

    /// Literals and lengths in a block coded with the fixed codes (RFC 1951 3.2.6).
    static let fixedLiterals: ZipHuffman = {
        var lengths = [Int](repeating: 8, count: 288)
        for symbol in 144..<256 { lengths[symbol] = 9 }
        for symbol in 256..<280 { lengths[symbol] = 7 }
        guard let code = ZipHuffman(lengths: lengths) else { preconditionFailure("The fixed literal code is valid") }
        return code
    }()

    /// Distances in a block coded with the fixed codes: 30 five-bit codes.
    static let fixedDistances: ZipHuffman = {
        guard let code = ZipHuffman(lengths: [Int](repeating: 5, count: 30)) else { preconditionFailure("The fixed distance code is valid") }
        return code
    }()
}
