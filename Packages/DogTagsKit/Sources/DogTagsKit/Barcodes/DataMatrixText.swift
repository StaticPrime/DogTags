import Foundation

/// Text as Data Matrix codewords, in whichever mix of its encodations comes out shortest: ASCII (a codeword a character, or
/// for two digits), C40 and Text (two codewords for three capitals, or three small letters) and Base 256 (bytes as they are).
enum DataMatrixText {
    private enum Mode { case ascii, c40, text, base256 }

    private static let pad: UInt8 = 129, latchC40: UInt8 = 230, latchBase256: UInt8 = 231, upperShift: UInt8 = 235
    private static let latchText: UInt8 = 239, latchECI: UInt8 = 241, unlatch: UInt8 = 254

    /// Bytes `range` written in one mode.
    private struct Segment {
        var mode: Mode
        var range: Range<Int>
    }

    /// The codewords for `bytes`, filled out to the smallest size that holds them; nil when none does. UTF-8 is announced to
    /// the reader; anything else is Latin-1.
    static func codewords(for bytes: [UInt8], isUTF8: Bool = false) -> (codewords: [UInt8], size: DataMatrix.Size)? {
        let header: [UInt8] = isUTF8 ? [latchECI, 27] : []
        guard bytes.count <= DataMatrix.sizes[DataMatrix.sizes.count - 1].dataCodewords * 2 else { return nil }
        let plan = Plan(bytes, headerLength: header.count)
        for size in DataMatrix.sizes {
            guard let (segments, isOpen) = plan.segments(filling: size.dataCodewords) else { continue }
            var result = header
            // The last segment in C40 or Text, when only one codeword of ASCII can come after it.
            let open = isOpen ? segments.lastIndex { $0.mode != .ascii } : nil
            for (index, segment) in segments.enumerated() {
                write(bytes[segment.range], in: segment.mode, staysOpen: index == open, to: &result)
            }
            guard result.count <= size.dataCodewords else { continue }
            // The first pad is written plainly; the rest are scrambled by where they are, so they make no pattern.
            if result.count < size.dataCodewords { result.append(pad) }
            while result.count < size.dataCodewords {
                let value = Int(pad) + 149 * (result.count + 1) % 253 + 1
                result.append(UInt8(value > 254 ? value - 254 : value))
            }
            return (result, size)
        }
        return nil
    }

    // MARK: Writing

    /// With `staysOpen`, nothing says a C40 or Text segment ends: it fills the symbol, or all but one codeword of it, which
    /// readers take for ASCII without being told.
    private static func write(_ bytes: ArraySlice<UInt8>, in mode: Mode, staysOpen: Bool, to result: inout [UInt8]) {
        switch mode {
        case .ascii:
            var index = bytes.startIndex
            while index < bytes.endIndex {
                let byte = bytes[index]
                if index + 1 < bytes.endIndex, isDigit(byte), isDigit(bytes[index + 1]) {
                    result.append((byte - 48) * 10 + bytes[index + 1] - 48 + 130)
                    index += 2
                    continue
                }
                if byte >= 128 { result.append(upperShift) }
                result.append(byte % 128 + 1)
                index += 1
            }
        case .c40, .text:
            result.append(mode == .c40 ? latchC40 : latchText)
            var values = bytes.flatMap { Self.values(for: $0, in: mode) }
            while !values.count.isMultiple(of: 3) { values.append(0) }
            for index in stride(from: 0, to: values.count, by: 3) {
                let sum = values[index] * 1600 + values[index + 1] * 40 + values[index + 2] + 1
                result.append(UInt8(sum / 256))
                result.append(UInt8(sum % 256))
            }
            if !staysOpen { result.append(unlatch) }
        case .base256:
            result.append(latchBase256)
            var plain = bytes.count < 250 ? [bytes.count] : [bytes.count / 250 + 249, bytes.count % 250]
            plain += bytes.map(Int.init)
            // Scrambled by where they are, like the pads.
            for value in plain {
                let scrambled = value + 149 * (result.count + 1) % 255 + 1
                result.append(UInt8(scrambled > 255 ? scrambled - 256 : scrambled))
            }
        }
    }

    private static func isDigit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }

    /// A byte as C40 or Text values, of which three go in two codewords. Digits, the space and the mode's own letters are one
    /// value; the rest are two, a shift first; and past ASCII there are two more in front.
    private static func values(for byte: UInt8, in mode: Mode) -> [Int] {
        let code = Int(byte)
        let isCapital = (65...90).contains(code), isSmall = (97...122).contains(code)
        switch code {
        case 128...: return [1, 30] + values(for: byte - 128, in: mode)
        case 32: return [3]
        case 48...57: return [code - 44]
        case _ where mode == .c40 && isCapital: return [code - 51]
        case _ where mode == .text && isSmall: return [code - 83]
        case 0..<32: return [0, code]
        case 33...47: return [1, code - 33]
        case 58...64: return [1, code - 43]
        case 91...95: return [1, code - 69]
        // The other mode's letters, and the marks round the small ones.
        case _ where isCapital: return [2, code - 64]
        default: return [2, code - 96]
        }
    }

    // MARK: Planning

    /// The shortest ways to write the start of some bytes, up to each byte, worked out byte by byte.
    private struct Plan {
        /// Where the writing can stand between two bytes. C40 and Text values wait until there are three, so there can be one
        /// or two left over.
        private enum State: Int, CaseIterable {
            case ascii, c40, c40One, c40Two, text, textOne, textTwo, base256

            var mode: Mode {
                switch self {
                case .ascii: .ascii
                case .c40, .c40One, .c40Two: .c40
                case .text, .textOne, .textTwo: .text
                case .base256: .base256
                }
            }

            /// Values left over.
            var waiting: Int {
                switch self {
                case .c40One, .textOne: 1
                case .c40Two, .textTwo: 2
                default: 0
                }
            }
        }

        private struct Best {
            /// Codewords so far, less any values left over.
            var length = Int.max
            var from = State.ascii
            /// Bytes since the state before; none for a change of mode.
            var count = 0
            /// How many bytes a Base 256 segment has so far, since long ones need another codeword to say so.
            var run = 0
        }

        private let count: Int
        private let lastIsASCII: Bool
        private var best: [[Best]]

        init(_ bytes: [UInt8], headerLength: Int) {
            count = bytes.count
            lastIsASCII = bytes.last.map { $0 < 128 } ?? false
            best = [[Best]](repeating: [Best](repeating: Best(), count: State.allCases.count), count: bytes.count + 1)
            best[0][State.ascii.rawValue].length = headerLength
            for index in 0...bytes.count {
                changeModes(at: index)
                guard index < bytes.count else { break }
                let byte = bytes[index]
                let isPair = index + 1 < bytes.count && isDigit(byte) && isDigit(bytes[index + 1])
                for state in State.allCases {
                    let now = best[index][state.rawValue]
                    guard now.length != Int.max else { continue }
                    switch state.mode {
                    case .ascii:
                        reach(.ascii, at: index + 1, Best(length: now.length + (byte < 128 ? 1 : 2), from: state, count: 1))
                        if isPair { reach(.ascii, at: index + 2, Best(length: now.length + 1, from: state, count: 2)) }
                    case .c40, .text:
                        let values = state.waiting + DataMatrixText.values(for: byte, in: state.mode).count
                        let states: [State] = state.mode == .c40 ? [.c40, .c40One, .c40Two] : [.text, .textOne, .textTwo]
                        reach(states[values % 3], at: index + 1, Best(length: now.length + values / 3 * 2, from: state, count: 1))
                    case .base256:
                        reach(.base256, at: index + 1, Best(length: now.length + (now.run == 249 ? 2 : 1), from: state, count: 1, run: now.run + 1))
                    }
                }
            }
        }

        private mutating func reach(_ state: State, at index: Int, _ candidate: Best) {
            if candidate.length < best[index][state.rawValue].length { best[index][state.rawValue] = candidate }
        }

        /// Every change goes through ASCII: out of a mode, then into another.
        private mutating func changeModes(at index: Int) {
            for state in [State.c40, .text, .base256] {
                let now = best[index][state.rawValue]
                guard now.length != Int.max else { continue }
                reach(.ascii, at: index, Best(length: now.length + (state == .base256 ? 0 : 1), from: state))
            }
            let ascii = best[index][State.ascii.rawValue]
            guard ascii.length != Int.max else { return }
            reach(.c40, at: index, Best(length: ascii.length + 1, from: .ascii))
            reach(.text, at: index, Best(length: ascii.length + 1, from: .ascii))
            reach(.base256, at: index, Best(length: ascii.length + 2, from: .ascii))
        }

        /// The segments that fit in `capacity` codewords, if any do, and whether they fill it with C40 or Text left open (see
        /// `write`). That can save the codeword that would take the next size up.
        func segments(filling capacity: Int) -> (segments: [Segment], isOpen: Bool)? {
            guard count > 0 else { return nil }
            if best[count][State.ascii.rawValue].length <= capacity { return (segments(endingIn: .ascii, at: count), false) }
            for state in [State.c40, .text] where best[count][state.rawValue].length == capacity {
                return (segments(endingIn: state, at: count), true)
            }
            // Two values left over, and one to fill up.
            for state in [State.c40Two, .textTwo] {
                let length = best[count][state.rawValue].length
                if length != Int.max, length + 2 == capacity { return (segments(endingIn: state, at: count), true) }
            }
            for state in [State.c40, .text] where lastIsASCII {
                let length = best[count - 1][state.rawValue].length
                if length != Int.max, length + 1 == capacity {
                    return (segments(endingIn: state, at: count - 1) + [Segment(mode: .ascii, range: count - 1..<count)], true)
                }
            }
            return nil
        }

        private func segments(endingIn state: State, at end: Int) -> [Segment] {
            var result: [Segment] = [], state = state, index = end, segmentEnd = end
            while index > 0 || state != .ascii {
                let step = best[index][state.rawValue]
                if step.from.mode != state.mode {
                    if segmentEnd > index { result.append(Segment(mode: state.mode, range: index..<segmentEnd)) }
                    segmentEnd = index
                }
                index -= step.count
                state = step.from
            }
            if segmentEnd > 0 { result.append(Segment(mode: .ascii, range: 0..<segmentEnd)) }
            return result.reversed()
        }
    }
}
