// The order of the fields in the printer's answer is ported to Swift from rastertoultra, Magicard's own CUPS filter, and the way commands are
// wrapped from backend_magicard, of the selphy_print backends:
//
//   Copyright (C) 2019 Magicard Ltd
//   Copyright (C) 2017-2025 Solomon Peachy <pizza@shaftnet.org>
//
// Both may be used under the GNU General Public License as published by the Free Software Foundation, either version 2 of the License, or (at
// your option) any later version (`LICENSES/GPL-2.0.txt`). DogTags uses them under version 3 (`LICENSE`). They come with no warranty,
// without even the implied one of merchantability or fitness for a particular purpose. Changed for DogTags in 2026: written again in Swift.
// `LICENSING.md` lists them.

import Foundation

/// What an Enduro or Rio Pro says of itself when it's asked: a byte, "STA$$", then fields with a colon or a comma after each, and 03.
///
/// It also gives its serial numbers, which are left where they are.
struct MagicardAnswer {
    /// Asks a printer about itself, as the maker's filter does before each print. It moves nothing.
    static let question = Data("\u{1},REQ,INF,\u{1C}\u{3}".utf8)
    /// Puts out the card that's in the printer.
    static let eject = Data(repeating: 5, count: 9) + Data("\u{1}EJT,\u{1C}\u{3}".utf8)

    private static let end: UInt8 = 3
    /// Longer than any real one, which is a few hundred bytes.
    private static let longest = 4096

    var setup = MagicardSetup()
    /// The two numbers of what's wrong, both 0 when nothing is.
    var error: (major: Int, minor: Int)
    var ribbon: String?
    var cardsLeft: Int?

    static func isWhole(_ answer: Data) -> Bool { answer.dropFirst().contains(end) }

    /// Nil for anything that isn't an answer to the question, or stops before it says whether something's wrong.
    init?(_ answer: Data) {
        let answer = Data(answer.prefix(Self.longest))
        guard let end = answer.dropFirst().firstIndex(of: Self.end), answer.dropFirst().starts(with: Data("STA$$".utf8)), end >= 6 else { return nil }
        let fields = answer[6..<end].split(omittingEmptySubsequences: false) { $0 == UInt8(ascii: ":") || $0 == UInt8(ascii: ",") }
        func text(_ index: Int) -> String { index < fields.count ? String(decoding: fields[index], as: UTF8.self) : "" }
        func number(_ index: Int) -> Int? {
            let digits = text(index)
            return !digits.isEmpty && digits.count <= 9 && digits.utf8.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) } ? Int(digits) : nil
        }
        guard number(0) != nil, let major = number(19), let minor = number(20) else { return nil }
        error = (major, minor)
        if let head = number(2), MagicardSetup.heads.indices.contains(head) { setup.head = MagicardSetup.heads[head] }
        if let position = number(16), MagicardSetup.headPositions.contains(position) { setup.headPosition = position }
        setup.firmware = MagicardSetup.plain(text(6))
        if let all = number(22), let used = number(23), all > 0, used <= all { cardsLeft = all - used }
        ribbon = Self.ribbons.first { text(24).hasPrefix($0.name) }?.title
    }

    private static let ribbons: [(name: String, title: String)] = [
        ("LC1", "Color, black and clear coat (YMCKO)"), ("LC3", "Black (K)"), ("LC6", "Black and clear coat (KO)"),
        ("LC8", "Color, black, clear coat and black (YMCKOK)"),
    ]
}
