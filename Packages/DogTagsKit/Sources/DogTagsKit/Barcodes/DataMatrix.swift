import Foundation

/// Data Matrix with Reed–Solomon error correction (ECC 200, ISO/IEC 16022), in its square sizes.
enum DataMatrix {
    /// A square size: `regions` × `regions` data regions, each `regionSize` modules a side inside its own border.
    struct Size {
        var regions: Int
        var regionSize: Int
        var dataCodewords: Int
        var correctionCodewords: Int
        /// The codewords are dealt out in turn to this many blocks, each corrected on its own.
        var blocks = 1

        /// Modules a side, borders included.
        var modules: Int { regions * (regionSize + 2) }
        /// Modules a side, borders left out.
        var dataModules: Int { regions * regionSize }
    }

    static let sizes = [
        Size(regions: 1, regionSize: 8, dataCodewords: 3, correctionCodewords: 5),
        Size(regions: 1, regionSize: 10, dataCodewords: 5, correctionCodewords: 7),
        Size(regions: 1, regionSize: 12, dataCodewords: 8, correctionCodewords: 10),
        Size(regions: 1, regionSize: 14, dataCodewords: 12, correctionCodewords: 12),
        Size(regions: 1, regionSize: 16, dataCodewords: 18, correctionCodewords: 14),
        Size(regions: 1, regionSize: 18, dataCodewords: 22, correctionCodewords: 18),
        Size(regions: 1, regionSize: 20, dataCodewords: 30, correctionCodewords: 20),
        Size(regions: 1, regionSize: 22, dataCodewords: 36, correctionCodewords: 24),
        Size(regions: 1, regionSize: 24, dataCodewords: 44, correctionCodewords: 28),
        Size(regions: 2, regionSize: 14, dataCodewords: 62, correctionCodewords: 36),
        Size(regions: 2, regionSize: 16, dataCodewords: 86, correctionCodewords: 42),
        Size(regions: 2, regionSize: 18, dataCodewords: 114, correctionCodewords: 48),
        Size(regions: 2, regionSize: 20, dataCodewords: 144, correctionCodewords: 56),
        Size(regions: 2, regionSize: 22, dataCodewords: 174, correctionCodewords: 68),
        Size(regions: 2, regionSize: 24, dataCodewords: 204, correctionCodewords: 84, blocks: 2),
        Size(regions: 4, regionSize: 14, dataCodewords: 280, correctionCodewords: 112, blocks: 2),
        Size(regions: 4, regionSize: 16, dataCodewords: 368, correctionCodewords: 144, blocks: 4),
        Size(regions: 4, regionSize: 18, dataCodewords: 456, correctionCodewords: 192, blocks: 4),
        Size(regions: 4, regionSize: 20, dataCodewords: 576, correctionCodewords: 224, blocks: 4),
        Size(regions: 4, regionSize: 22, dataCodewords: 696, correctionCodewords: 272, blocks: 4),
        Size(regions: 4, regionSize: 24, dataCodewords: 816, correctionCodewords: 336, blocks: 6),
        Size(regions: 6, regionSize: 18, dataCodewords: 1050, correctionCodewords: 408, blocks: 6),
        Size(regions: 6, regionSize: 20, dataCodewords: 1304, correctionCodewords: 496, blocks: 8),
        Size(regions: 6, regionSize: 22, dataCodewords: 1558, correctionCodewords: 620, blocks: 10),
    ]

    static func symbol(for value: String) throws -> BarcodeSymbol {
        // Two digits to a codeword is the most it holds.
        let mostCharacters = sizes[sizes.count - 1].dataCodewords * 2
        guard value.utf8.count <= mostCharacters * 4 else { throw BarcodeError.tooLong(.dataMatrix) }
        // Latin-1 is what readers take the bytes for unless they're told otherwise.
        let latin = BarcodeText.latin1(value)
        guard let encoded = DataMatrixText.codewords(for: latin ?? Array(value.utf8), isUTF8: latin == nil) else {
            throw BarcodeError.tooLong(.dataMatrix)
        }
        return symbol(for: encoded.codewords, size: encoded.size)
    }

    /// The symbol holding `data`, which fills `size` exactly.
    static func symbol(for data: [UInt8], size: Size) -> BarcodeSymbol {
        let placed = placement(of: withCorrection(data, size: size), side: size.dataModules)
        let side = size.modules, region = size.regionSize + 2
        var modules = [Bool](repeating: false, count: side * side)
        for row in 0..<side {
            for column in 0..<side {
                let rowInRegion = row % region, columnInRegion = column % region
                // Each region has solid bars on its left and bottom, and dashes along its top and right.
                let isDark = if columnInRegion == 0 || rowInRegion == region - 1 {
                    true
                } else if rowInRegion == 0 {
                    columnInRegion.isMultiple(of: 2)
                } else if columnInRegion == region - 1 {
                    !rowInRegion.isMultiple(of: 2)
                } else {
                    placed[(row / region * size.regionSize + rowInRegion - 1) * size.dataModules
                        + column / region * size.regionSize + columnInRegion - 1]
                }
                modules[row * side + column] = isDark
            }
        }
        return BarcodeSymbol(columns: side, rows: side, modules: modules, quietZone: .init(all: 1))
    }

    // MARK: Error correction

    /// The data's codewords and then the correction's, dealt out to the blocks in one unbroken turn. (In the largest size the
    /// data runs out partway round, so the correction starts with the ninth block.)
    static func withCorrection(_ data: [UInt8], size: Size) -> [UInt8] {
        let perBlock = size.correctionCodewords / size.blocks
        var result = data + [UInt8](repeating: 0, count: size.correctionCodewords)
        for block in 0..<size.blocks {
            let own = stride(from: block, to: data.count, by: size.blocks).map { data[$0] }
            let first = (block - data.count % size.blocks + size.blocks) % size.blocks
            for (index, codeword) in ReedSolomon256.correction(for: own, count: perBlock).enumerated() {
                result[data.count + first + index * size.blocks] = codeword
            }
        }
        return result
    }

    // MARK: Placement

    /// The codewords' bits laid out over the data regions as if they were one square, `side` modules a side: each codeword an
    /// L of eight modules, along diagonals up and down, with those that cross an edge carried over to the opposite one.
    static func placement(of codewords: [UInt8], side: Int) -> [Bool] {
        var modules = [Bool?](repeating: nil, count: side * side)
        var next = 0
        /// The bit of the codeword being placed, 0 the highest.
        func place(_ row: Int, _ column: Int, _ bit: Int) {
            var row = row, column = column
            if row < 0 {
                row += side
                column += 4 - (side + 4) % 8
            }
            if column < 0 {
                column += side
                row += 4 - (side + 4) % 8
            }
            guard modules.indices.contains(row * side + column), next < codewords.count else { return }
            modules[row * side + column] = codewords[next] >> (7 - UInt8(bit)) & 1 == 1
        }
        func placeAll(_ places: [(Int, Int)]) {
            for (bit, spot) in places.enumerated() { place(spot.0, spot.1, bit) }
            next += 1
        }
        func placeL(_ r: Int, _ c: Int) {
            placeAll([(r - 2, c - 2), (r - 2, c - 1), (r - 1, c - 2), (r - 1, c - 1), (r - 1, c), (r, c - 2), (r, c - 1), (r, c)])
        }
        let end = side - 1
        var row = 4, column = 0
        repeat {
            // The four corners' own shapes.
            if row == side, column == 0 {
                placeAll([(end, 0), (end, 1), (end, 2), (0, end - 1), (0, end), (1, end), (2, end), (3, end)])
            }
            if row == side - 2, column == 0, side % 4 != 0 {
                placeAll([(end - 2, 0), (end - 1, 0), (end, 0), (0, end - 3), (0, end - 2), (0, end - 1), (0, end), (1, end)])
            }
            if row == side - 2, column == 0, side % 8 == 4 {
                placeAll([(end - 2, 0), (end - 1, 0), (end, 0), (0, end - 1), (0, end), (1, end), (2, end), (3, end)])
            }
            if row == side + 4, column == 2, side % 8 == 0 {
                placeAll([(end, 0), (end, end), (0, end - 2), (0, end - 1), (0, end), (1, end - 2), (1, end - 1), (1, end)])
            }
            repeat {
                if row < side, column >= 0, modules[row * side + column] == nil { placeL(row, column) }
                row -= 2
                column += 2
            } while row >= 0 && column < side
            row += 1
            column += 3
            repeat {
                if row >= 0, column < side, modules[row * side + column] == nil { placeL(row, column) }
                row += 2
                column -= 2
            } while row < side && column >= 0
            row += 3
            column += 1
        } while row < side || column < side
        // Sizes that don't come out even leave four modules in the last corner, two of them dark.
        if modules[side * side - 1] == nil {
            modules[end * side + end] = true
            modules[(end - 1) * side + end - 1] = true
        }
        return modules.map { $0 ?? false }
    }
}

/// Reed–Solomon error correction over 256 values, as Data Matrix uses it.
enum ReedSolomon256 {
    /// Powers of 2, with x⁸ + x⁵ + x³ + x² + 1 for the carry, twice over so sums of logarithms need no wrapping; and
    /// logarithms.
    private static let tables: (powers: [UInt8], logs: [Int]) = {
        var powers = [UInt8](repeating: 0, count: 510), logs = [Int](repeating: 0, count: 256)
        var value = 1
        for exponent in 0..<255 {
            powers[exponent] = UInt8(value)
            powers[exponent + 255] = UInt8(value)
            logs[value] = exponent
            value <<= 1
            if value > 255 { value ^= 0x12D }
        }
        return (powers, logs)
    }()

    static func multiply(_ a: UInt8, _ b: UInt8) -> UInt8 {
        a == 0 || b == 0 ? 0 : tables.powers[tables.logs[Int(a)] + tables.logs[Int(b)]]
    }

    /// The `count` correction codewords for `data`: the remainder of dividing it by the polynomial whose roots are the first
    /// `count` powers of 2, from 2¹.
    static func correction(for data: [UInt8], count: Int) -> [UInt8] {
        // The divisor's coefficients after the leading 1, highest first.
        var divisor: [UInt8] = [1]
        for exponent in 1...count {
            var product = divisor + [0]
            for (index, coefficient) in divisor.enumerated() {
                product[index + 1] ^= multiply(coefficient, tables.powers[exponent])
            }
            divisor = product
        }
        divisor.removeFirst()
        var remainder = [UInt8](repeating: 0, count: count)
        for codeword in data {
            let factor = codeword ^ remainder[0]
            for index in 0..<count {
                remainder[index] = (index + 1 < count ? remainder[index + 1] : 0) ^ multiply(divisor[index], factor)
            }
        }
        return remainder
    }
}
