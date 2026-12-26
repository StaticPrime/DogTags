import Foundation

/// A job for the 100, 300, 360 and 600 families: what to do, as XML, then the stripe's bits and each panel's dots.
///
///     <?xml …?><prn><card>…</card><binary-size>…</binary-size><time>…</time></prn>  0A 00
///     the stripe's tracks, each filled up to a whole byte
///     yellow, magenta, cyan and black for the front, then for the back: only those with something on them, a byte a dot
///     a check over all of it, 4 bytes
///
/// The maker's filter showed the format; nothing here is copied from it.
struct Magicard360Job {
    enum Quality { case best, normal, fast }

    var copies = 1
    var quality = Quality.normal
    /// The tracks to write, with their marks.
    var tracks: [(track: StripeTrack, text: String)] = []
    var coercivity = MagneticStripe.Coercivity.high
    var pages: [MagicardPage] = []

    static let width = 1013, height = 642

    func data() throws(StripeError) -> Data {
        var stripe: [(track: StripeTrack, bits: Int, bytes: Data)] = []
        for (track, text) in tracks {
            let bits: [Bool]
            do { bits = try track.bits(text) } catch let error as StripeError { throw error } catch { throw .notMarked(track) }
            stripe.append((track, bits.count, Self.packed(bits)))
        }
        // A side with nothing on it still sends its black, so the card comes through.
        let panels = pages.map { page in
            page.isBlank ? [("k", Data(count: Self.width * Self.height))]
                : zip(["y", "m", "c", "k"], page.dyes + [page.black]).filter { !$1.isEmpty }.map { ($0, Self.rows($1)) }
        }
        let body = stripe.map(\.bytes) + panels.joined().map(\.1)
        let size = body.reduce(0) { $0 + $1.count }

        var xml = Lines()
        xml.add(#"<?xml version="1.0" encoding="UTF-8"?>"#)
        xml.open("prn")
        xml.open("card")
        if pages.isEmpty {
            xml.add("<card-options />")
        } else {
            xml.open("card-options")
            xml.add("num-copies", max(copies, 1))
            xml.add("width", Self.width)
            xml.add("height", Self.height)
            xml.close("card-options")
        }
        for (page, panels) in zip(pages, panels) {
            xml.open("side-options", #"side="\#(page.side == .front ? 0 : 1)""#)
            for (panel, _) in panels {
                xml.open("panel-options", #"panel="\#(panel)""#)
                xml.add("power-adjust", 0)
                if quality == .best || quality == .normal && panel != "k" { xml.add("print-quality", "enhanced") }
                xml.close("panel-options")
            }
            if let coat = page.coat { add(coat, to: &xml) }
            xml.close("side-options")
        }
        if !stripe.isEmpty {
            xml.open("mag-options")
            xml.add("direction", "forwards")
            xml.add("verify-attempts", 0)
            xml.add("coercivity", coercivity == .high ? "high" : "low")
            for (track, bits, _) in stripe {
                xml.open("track-options", #"track="\#(track.rawValue)""#)
                xml.add("bpi", track == .two ? 75 : 210)
                xml.add("num-bits", bits)
                xml.close("track-options")
            }
            xml.close("mag-options")
        }
        xml.close("card")
        xml.add("binary-size", size)
        xml.add("time", MagicardPage.madeUpTime(for: body))
        xml.close("prn")

        var data = Data()
        data.reserveCapacity(size + 8192)
        data += Data(xml.text.utf8)
        data.append(0)
        for part in body { data += part }
        let check = Self.check(data)
        for shift in [0, 8, 16, 24] { data.append(UInt8(truncatingIfNeeded: check >> UInt32(shift))) }
        return data
    }

    /// A place the coat leaves out, from the card's top left corner.
    private static func place(of bare: MagicardCoat.Bare, isTurned: Bool) -> (x: Int, y: Int, width: Int, height: Int) {
        var place: (x: Int, y: Int, width: Int, height: Int) = switch bare {
        case .stripe: (0, 52, 1012, 170)
        case .wideStripe: (0, 42, 1012, 200)
        case .chip: (106, 220, 136, 112)
        case .largeChip: (96, 210, 162, 144)
        }
        if isTurned { (place.x, place.y) = (width - place.x - place.width, height - place.y - place.height) }
        return place
    }

    /// The same as a frame of the page's dots.
    static func frame(of bare: MagicardCoat.Bare, isTurned: Bool) -> CGRect {
        let place = place(of: bare, isTurned: isTurned)
        return CGRect(x: place.x, y: place.y, width: place.width, height: place.height)
    }

    private func add(_ coat: MagicardCoat, to xml: inout Lines) {
        xml.open("panel-options", #"panel="o""#)
        xml.add("x-adjust", 0)
        xml.add("y-adjust", 0)
        xml.add("power-adjust", 0)
        if let slot = coat.watermark { xml.add("watermark-index", slot) }
        if let bare = coat.bare {
            let place = Self.place(of: bare, isTurned: coat.isTurned)
            xml.open("hole")
            xml.add("x", place.x)
            xml.add("y", place.y)
            xml.add("width", place.width)
            xml.add("height", place.height)
            xml.close("hole")
        }
        xml.close("panel-options")
    }

    /// One line for each part of the XML, moved in by a tab for each part it's inside.
    private struct Lines {
        var text = ""
        private var depth = 0

        mutating func add(_ line: String) { text += String(repeating: "\t", count: depth) + line + "\n" }
        mutating func add(_ name: String, _ value: some CustomStringConvertible) { add("<\(name)>\(value)</\(name)>") }
        mutating func open(_ name: String, _ attribute: String? = nil) {
            add("<\(name)\(attribute.map { " " + $0 } ?? "")>")
            depth += 1
        }
        mutating func close(_ name: String) {
            depth -= 1
            add("</\(name)>")
        }
    }

    /// A panel's rows: one for each line of dots across the card from its left edge, its top dot first.
    private static func rows(_ dots: [UInt8]) -> Data {
        var rows = [UInt8](repeating: 0, count: width * height)
        dots.withUnsafeBufferPointer { dots in
            rows.withUnsafeMutableBufferPointer { rows in
                for x in 0..<width {
                    for y in 0..<height { rows[x * height + y] = dots[y * width + x] }
                }
            }
        }
        return Data(rows)
    }

    /// Bits in whole bytes, the first in the highest place, with zeros after the last.
    private static func packed(_ bits: [Bool]) -> Data {
        var bytes = Data(count: (bits.count + 7) / 8)
        for (index, bit) in bits.enumerated() where bit { bytes[index / 8] |= 0x80 >> UInt8(index % 8) }
        return bytes
    }

    // MARK: Check

    /// The CRC-32 with bits taken highest first: the usual polynomial, all ones to start with, and turned over at the end.
    static func check(_ data: Data) -> UInt32 {
        // Eight bytes at a time: `tables[n]` is what a byte with n more after it does to the check.
        ~data.withUnsafeBytes { bytes in
            tables.withUnsafeBufferPointer { table in
                var check = UInt32.max, place = 0
                while place + 8 <= bytes.count {
                    let first = check ^ bytes.loadUnaligned(fromByteOffset: place, as: UInt32.self).bigEndian
                    let next = bytes.loadUnaligned(fromByteOffset: place + 4, as: UInt32.self).bigEndian
                    check = table[7 << 8 | Int(first >> 24)] ^ table[6 << 8 | Int(first >> 16 & 0xFF)] ^ table[5 << 8 | Int(first >> 8 & 0xFF)] ^ table[4 << 8 | Int(first & 0xFF)]
                    check ^= table[3 << 8 | Int(next >> 24)] ^ table[2 << 8 | Int(next >> 16 & 0xFF)] ^ table[1 << 8 | Int(next >> 8 & 0xFF)] ^ table[Int(next & 0xFF)]
                    place += 8
                }
                while place < bytes.count {
                    check = check << 8 ^ table[Int(check >> 24 ^ UInt32(bytes[place]))]
                    place += 1
                }
                return check
            }
        }
    }

    /// Eight tables of 256.
    private static let tables: [UInt32] = {
        var tables = (0..<256).map { byte in
            (0..<8).reduce(UInt32(byte) << 24) { check, _ in check << 1 ^ (check >> 31 == 1 ? 0x04C1_1DB7 : 0) }
        }
        for index in 256..<2048 { tables.append(tables[index - 256] << 8 ^ tables[Int(tables[index - 256] >> 24)]) }
        return tables
    }()
}
