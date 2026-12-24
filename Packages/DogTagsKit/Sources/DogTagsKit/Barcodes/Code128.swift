import Foundation

/// Code 128 (ISO/IEC 15417): all of ASCII, with pairs of digits taking a single symbol character.
enum Code128 {
    /// Bar and space widths by symbol character value; 103 to 105 start in sets A, B and C.
    static let patterns = BarRow.patterns("""
        212222 222122 222221 121223 121322 131222 122213 122312 132212 221213 221312 231212 112232 122132 122231 113222 123122 123221
        223211 221132 221231 213212 223112 312131 311222 321122 321221 312212 322112 322211 212123 212321 232121 111323 131123 131321
        112313 132113 132311 211313 231113 231311 112133 112331 132131 113123 113321 133121 313121 211331 231131 213113 213311 213131
        311123 311321 331121 312113 312311 332111 314111 221411 431111 111224 111422 121124 121421 141122 141221 112214 112412 122114
        122411 142112 142211 241211 221114 413111 241112 134111 111242 121142 121241 114212 124112 124211 411212 421112 421211 212141
        214121 412121 111143 111341 131141 114113 114311 411113 411311 113141 114131 311141 411131 211412 211214 211232
        """)
    static let stop = [2, 3, 3, 1, 1, 1, 2]

    /// Set A has capitals and control characters, B capitals and lower case, and C pairs of digits.
    private enum CodeSet: Int, CaseIterable {
        case b, a, c

        var start: Int { switch self { case .a: 103; case .b: 104; case .c: 105 } }
        /// The character that changes to this set from either of the others.
        var change: Int { switch self { case .a: 101; case .b: 100; case .c: 99 } }

        /// A character's value in set A or B.
        func value(of character: UInt8) -> Int? {
            switch self {
            case .a where character < 32: Int(character) + 64
            case .a where character < 96: Int(character) - 32
            case .b where (32..<128).contains(character): Int(character) - 32
            default: nil
            }
        }
    }

    /// Borrows one character from the other of sets A and B.
    private static let shift = 98

    static func symbol(for value: String) throws -> BarcodeSymbol {
        let characters = try BarcodeValue.scalars(value, for: .code128) { $0.isASCII }.map { UInt8($0.value) }
        var values = values(for: characters)
        values.append(checkCharacter(values))
        var row = BarRow()
        for value in values { row.append(patterns[value]) }
        row.append(stop)
        return row.symbol(quietZone: .init(left: 10, right: 10), caption: BarcodeValue.caption(value))
    }

    /// The start character's value and each later one's times its place, modulo 103.
    static func checkCharacter(_ values: [Int]) -> Int {
        values.enumerated().reduce(0) { $0 + $1.element * max($1.offset, 1) } % 103
    }

    /// The fewest symbol characters that hold `characters`, from the start character to the last before the check character.
    static func values(for characters: [UInt8]) -> [Int] {
        /// What to do at a character when in a set: which set to go on in, the values written, and how many characters they hold.
        struct Step {
            var length = Int.max
            var set = CodeSet.b
            var values: [Int] = []
            var count = 0
        }
        func isPair(at index: Int) -> Bool {
            index + 1 < characters.count && (48...57).contains(characters[index]) && (48...57).contains(characters[index + 1])
        }
        // Worked out from the end back: the shortest way to write the rest from each character on, in each set.
        var steps = [[Step]](repeating: [Step](repeating: Step(), count: 3), count: characters.count + 1)
        for set in CodeSet.allCases { steps[characters.count][set.rawValue].length = 0 }
        for index in stride(from: characters.count - 1, through: 0, by: -1) {
            let character = characters[index]
            for set in CodeSet.allCases {
                var best = Step()
                func consider(_ next: CodeSet, _ values: [Int], count: Int) {
                    let rest = steps[index + count][next.rawValue].length
                    guard rest != Int.max, rest + values.count < best.length else { return }
                    best = Step(length: rest + values.count, set: next, values: values, count: count)
                }
                // Staying in the set comes first, so it's what's done when changing is no shorter.
                for next in [set] + CodeSet.allCases.filter({ $0 != set }) {
                    let change = next == set ? [] : [next.change]
                    if next == .c {
                        guard isPair(at: index) else { continue }
                        consider(.c, change + [Int(characters[index] - 48) * 10 + Int(characters[index + 1] - 48)], count: 2)
                    } else if let value = next.value(of: character) {
                        consider(next, change + [value], count: 1)
                    }
                }
                if set != .c, let value = (set == .a ? CodeSet.b : .a).value(of: character) { consider(set, [shift, value], count: 1) }
                steps[index][set.rawValue] = best
            }
        }
        // The lowest of equals comes first: B, the usual choice, before A.
        guard var set = CodeSet.allCases.min(by: { steps[0][$0.rawValue].length < steps[0][$1.rawValue].length }) else { return [] }
        // Started in a set that has to be changed at once, it would be longer than started in the other.
        var values = [set.start], index = 0
        while index < characters.count {
            let step = steps[index][set.rawValue]
            guard step.count > 0 else { break }
            values += step.values
            index += step.count
            set = step.set
        }
        return values
    }
}
