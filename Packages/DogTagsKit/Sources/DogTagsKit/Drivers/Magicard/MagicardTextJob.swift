// The words of a job and the order they come in, where each dot goes in a row for the print head, the dye that's left out under black, and
// the printer's answer about itself are ported to Swift from two programs that are free software:
//
//   rastertoultra, Magicard's own CUPS filter          Copyright (C) 2019 Magicard Ltd
//   backend_magicard, of the selphy_print backends     Copyright (C) 2017-2025 Solomon Peachy <pizza@shaftnet.org>
//
// Both may be used under the GNU General Public License as published by the Free Software Foundation, either version 2 of the License, or (at
// your option) any later version (`LICENSES/GPL-2.0.txt`). DogTags uses them under version 3 (`LICENSE`). They come with no warranty,
// without even the implied one of merchantability or fitness for a particular purpose. Changed for DogTags in 2026: written again in Swift,
// for one card at a time. `LICENSING.md` lists them.

import Foundation

/// A job for the Enduro and Rio Pro printers: words with commas after them, then each panel's dots.
///
///     05 × 64, 01, ","                 guard bytes, and the start of a page
///     NOC1,VER1.4.0-,…,DDD50,          words
///     SZB585216,SZG585216,…  1C        how long each panel is; no comma after the last
///     dots 1C "B:" dots 1C "G:" …      the panels: B is yellow, G magenta, R cyan and K black
///     03                               the end of the page
///
/// A card printed on both sides has two pages, one after the other.
struct MagicardTextJob {
    var isRioPro = false
    var copies = 1
    /// Whether the card is a CR79.
    var isSmall = false
    var speed = Speed.normal
    /// The tracks to write, with their marks.
    var tracks: [(track: StripeTrack, text: String)] = []
    var coercivity = MagneticStripe.Coercivity.high
    var setup = MagicardSetup()
    var pages: [MagicardPage] = []

    enum Speed { case best, normal, fast }

    /// The version of the maker's filter all this is from, which it tells the printer.
    static let version = "1.4.0"
    /// A page is always this big: the card lies down in it, and dots past its edges aren't printed.
    static let width = 1016, height = 642
    /// The numbers of the maker's own watermarks, by the catalog's words for them. The Enduros have waves where the Rio Pros have cubes.
    static let patterns = ["key": 1, "rings": 2, "globe": 3, "waves": 4, "cubes": 4, "flex": 5]
    private static let guardBytes = Data(repeating: 5, count: 64) + [1, UInt8(ascii: ",")]
    private static let endOfWords: UInt8 = 0x1C, endOfPage: UInt8 = 3

    func data() -> Data {
        guard !pages.isEmpty else { return stripeAlone }
        let panels = pages.map(panels)
        let time = MagicardPage.madeUpTime(for: panels.joined().map(\.dots))
        var data = Data()
        data.reserveCapacity(panels.joined().reduce(4096) { $0 + $1.dots.count })
        for (index, page) in pages.enumerated() {
            data += Self.guardBytes
            data += Data((index == 0 ? opening(page, time: time) : "NOC\(max(copies, 1)),").utf8)
            data += Data(words(for: page, index: index).utf8)
            data += Data(panels[index].map { "SZ\($0.letter)\($0.dots.count)" }.joined(separator: ",").utf8)
            data.append(Self.endOfWords)
            for panel in panels[index] {
                data += panel.dots
                data.append(Self.endOfWords)
                data += Data("\(panel.letter):".utf8)
            }
            data.append(Self.endOfPage)
        }
        return data
    }

    /// A job that only writes the stripe ends right after the head's name.
    private var stripeAlone: Data {
        let time = MagicardPage.madeUpTime(for: tracks.map { Data($0.text.utf8) })
        return Self.guardBytes + Data((opening(nil, time: time) + setup.head).utf8) + [Self.endOfWords, Self.endOfPage]
    }

    // MARK: Words

    /// What's said once, at the start of a card.
    private func opening(_ page: MagicardPage?, time: UInt32) -> String {
        var words = "NOC\(max(copies, 1)),"
        if page?.side == .back { words += "BSO," }
        words += "VER\(Self.version)-\(setup.firmware),LANENG,TDT\(String(time, radix: 16, uppercase: true)),"
        if isSmall { words += "CR79," }
        if !isRioPro {
            switch speed {
            case .best: words += "RSPHQ,"
            case .normal: words += "RSPDEF,"
            case .fast: words += "RSPFAST,"
            }
        }
        // The Rio Pros are only told when there's something to write.
        if !isRioPro || !tracks.isEmpty { words += coercivity == .high ? "COEH," : "COEL," }
        // Bits a character and an inch are only said when they aren't the standard's: 7 and 210, 5 and 75, 5 and 210. The printer adds the
        // check character.
        for (track, text) in tracks { words += "MAG\(track.rawValue),\(text)," }
        return words
    }

    private func words(for page: MagicardPage, index: Int) -> String {
        let isDuplex = pages.count > 1
        var words = "\(setup.head),"
        if isRioPro { words += speed == .fast ? "SLWOFF," : "SLWON," }
        words += isDuplex ? "DPXON," : "DPXOFF,"
        // The front says what's coming on the back.
        if isDuplex, index == 0, let back = pages.last {
            let colors = !back.isBlank ? back.format.replacingOccurrences(of: "BGR", with: "C") : ""
            let panels = colors + (back.coat == nil ? "" : "O")
            if !panels.isEmpty { words += "BAC\(panels)," }
        }
        words += "PAG\(index + 1),"
        words += "IMF\(index == 0 && page.side == .front && page.isBlank ? "K" : page.format),"
        words += "XCO0,YCO0,WID\(Self.width),HGT\(Self.height),"
        if let coat = page.coat {
            words += "OVRON,NNNOFF,"
            if let pattern = coat.watermark {
                words += "USFON,HKT\(pattern),CKION,HKMFFFFFF,TRO0,"
            } else {
                words += "USFOFF,"
            }
            words += "PCT0,0,\(Self.width - 1),\(Self.height - 1),"
            if let bare = coat.bare { words += Self.hole(bare, isTurned: coat.isTurned) }
        } else {
            words += "OVROFF,"
        }
        // The colors are as they are: nothing has been done to them that the printer should know of. The heat is the printer's own; the
        // maker's driver turns it up on some models, to go with its color tables.
        return words + "ICC0,DDD50,"
    }

    /// A place the coat leaves out: left, bottom, right and top, from the card's bottom left corner.
    private static func place(of bare: MagicardCoat.Bare, isTurned: Bool) -> (left: Int, bottom: Int, right: Int, top: Int) {
        let place: (left: Int, bottom: Int, right: Int, top: Int) = switch bare {
        case .stripe: (0, 420, 1025, 590)
        case .wideStripe: (0, 400, 1025, 610)
        case .chip: (90, 295, 260, 450)
        case .largeChip: (75, 275, 280, 470)
        }
        return isTurned ? (max(width - place.right, 0), height - place.top, width - place.left, height - place.bottom) : place
    }

    private static func hole(_ bare: MagicardCoat.Bare, isTurned: Bool) -> String {
        let place = place(of: bare, isTurned: isTurned)
        return "NCT\(place.left),\(place.bottom),\(place.right),\(place.top),"
    }

    /// The same as a frame of the page's dots, from its top left corner. The dots it ends at are in it.
    static func frame(of bare: MagicardCoat.Bare, isTurned: Bool) -> CGRect {
        let place = place(of: bare, isTurned: isTurned)
        return CGRect(x: place.left, y: height - 1 - place.top, width: place.right - place.left + 1, height: place.top - place.bottom + 1)
    }

    // MARK: Dots

    /// The panels a page sends: only those with something on them. A page with nothing on it has an empty black one, which has the card come
    /// through the printer. It has one with a stripe to write too: the words would end with a comma without it, and the printer can fail at
    /// one right before 1C.
    private func panels(of page: MagicardPage) -> [(letter: String, dots: Data)] {
        if page.isBlank { return [("K", Data(count: Self.width * Self.rowBytes))] }
        let place = places
        var panels = zip(["B", "G", "R"], page.dyes).filter { !$1.isEmpty }.map { ($0, Self.colorRows($1, place)) }
        if !page.black.isEmpty { panels.append(("K", Self.blackRows(page.black, place))) }
        return panels
    }

    /// Where a line of dots starts along the head, which is wider than a card. It follows the printer's own setting.
    private var margin: Int { 65 - min(max(setup.headPosition, 35), 65) }

    /// The bytes one bit of every dot along the head takes.
    static let rowBytes = 96

    /// For each dot down the card, the byte it's in and its bit. The head's 672 dots aren't in order: the first 288 have the even places from
    /// 192 on, and the rest the odd ones from the start. The card's bottom edge comes first.
    private var places: [(byte: Int, bit: UInt8)] {
        (0..<Self.height).map { y in
            let dot = margin + Self.height - 1 - y
            let place = dot < 288 ? 192 + 2 * dot : 2 * (dot - 288) + 1
            return (place / 8, 0x80 >> UInt8(place % 8))
        }
    }

    /// A dye's rows, one for each line of dots across the card from its left edge: 6 bits a dot, all the lowest ones first.
    private static func colorRows(_ dots: [UInt8], _ places: [(byte: Int, bit: UInt8)]) -> Data {
        var rows = [UInt8](repeating: 0, count: width * rowBytes * 6)
        dots.withUnsafeBufferPointer { dots in
            places.withUnsafeBufferPointer { places in
                rows.withUnsafeMutableBufferPointer { rows in
                    for x in 0..<width {
                        let row = x * rowBytes * 6
                        for y in 0..<height {
                            let value = dots[y * width + x] >> 2
                            guard value != 0 else { continue }
                            let (byte, bit) = places[y]
                            if value & 1 != 0 { rows[row + byte] |= bit }
                            if value & 2 != 0 { rows[row + rowBytes + byte] |= bit }
                            if value & 4 != 0 { rows[row + rowBytes * 2 + byte] |= bit }
                            if value & 8 != 0 { rows[row + rowBytes * 3 + byte] |= bit }
                            if value & 16 != 0 { rows[row + rowBytes * 4 + byte] |= bit }
                            if value & 32 != 0 { rows[row + rowBytes * 5 + byte] |= bit }
                        }
                    }
                }
            }
        }
        return Data(rows)
    }

    /// The black's rows: one bit a dot.
    private static func blackRows(_ dots: [UInt8], _ places: [(byte: Int, bit: UInt8)]) -> Data {
        var rows = [UInt8](repeating: 0, count: width * rowBytes)
        dots.withUnsafeBufferPointer { dots in
            places.withUnsafeBufferPointer { places in
                rows.withUnsafeMutableBufferPointer { rows in
                    for x in 0..<width {
                        for y in 0..<height where dots[y * width + x] != 0 { rows[x * rowBytes + places[y].byte] |= places[y].bit }
                    }
                }
            }
        }
        return Data(rows)
    }

    // MARK: Color under black

    /// Takes the dyes out from under resin black, except near its edges, where they stay so no white shows if the panels don't meet exactly.
    /// A dot stays when any within `reach` of it, across and down, isn't black.
    static func clearDyes(_ dyes: inout [[UInt8]], under black: [UInt8], width: Int, reach: Int = 25) {
        guard width > 0, !black.isEmpty, black.count.isMultiple(of: width) else { return }
        let height = black.count / width
        // How far each dot is inside the black along its row, and then down its column, as whether that's more than the reach.
        var isDeep = [Bool](repeating: false, count: black.count)
        black.withUnsafeBufferPointer { black in
            isDeep.withUnsafeMutableBufferPointer { isDeep in
                for y in 0..<height { mark(isDeep, from: y * width, step: 1, count: width, reach: reach) { black[$0] != 0 } }
                for x in 0..<width { mark(isDeep, from: x, step: width, count: height, reach: reach) { isDeep[$0] } }
            }
        }
        for dye in dyes.indices where dyes[dye].count == black.count {
            dyes[dye].withUnsafeMutableBufferPointer { dots in
                isDeep.withUnsafeBufferPointer { isDeep in
                    for dot in 0..<dots.count where isDeep[dot] { dots[dot] = 0 }
                }
            }
        }
    }

    /// Marks the dots of a line that are more than `reach` inside a run of dots that are `inside`. The card's edge doesn't end a run.
    private static func mark(_ marks: UnsafeMutableBufferPointer<Bool>, from start: Int, step: Int, count: Int, reach: Int, inside: (Int) -> Bool) {
        var run = 0
        while run < count {
            guard inside(start + run * step) else {
                marks[start + run * step] = false
                run += 1
                continue
            }
            var end = run
            while end < count, inside(start + end * step) { end += 1 }
            let first = run == 0 ? 0 : run + reach, last = end == count ? count : end - reach
            for place in run..<end { marks[start + place * step] = place >= first && place < last }
            run = end
        }
    }
}
