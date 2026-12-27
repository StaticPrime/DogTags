import Foundation

/// Reading certificates' own encoding (DER, of ASN.1): a tag, a length and what's in it. Certificates come from files, so anything can be in one.
struct DERItem {
    let tag: UInt8
    /// All of it, the tag and length too.
    let whole: Data
    let content: Data

    /// What's in it, when that's items one after another; nil when it isn't.
    var items: [DERItem]? { Self.items(in: content) }

    /// Far more than any part of a certificate has.
    private static let mostItems = 1000

    static func items(in data: Data) -> [DERItem]? {
        var items: [DERItem] = [], rest = data[...]
        while !rest.isEmpty {
            guard items.count < mostItems, let item = first(in: rest) else { return nil }
            items.append(item)
            rest = rest.dropFirst(item.whole.count)
        }
        return items
    }

    /// The item some data starts with.
    static func first(in data: Data) -> DERItem? {
        let head = [UInt8](data.prefix(6))
        // A tag past 30 goes on in the next byte. Nothing here has one.
        guard head.count >= 2, head[0] & 0x1F != 0x1F else { return nil }
        var length = Int(head[1]), start = 2
        if head[1] >= 0x80 {
            let count = Int(head[1] & 0x7F)
            guard (1...4).contains(count), head.count >= 2 + count else { return nil }
            length = head[2..<2 + count].reduce(0) { $0 << 8 | Int($1) }
            start += count
        }
        guard length <= data.count - start else { return nil }
        let whole = data.prefix(start + length)
        return DERItem(tag: head[0], whole: Data(whole), content: Data(whole.dropFirst(start)))
    }

    /// The text of a string.
    var text: String? {
        switch tag {
        // UTF-8, and the kinds that are ASCII.
        case 0x0C, 0x12, 0x13, 0x16, 0x1A: String(data: content, encoding: .utf8)
        case 0x14: String(data: content, encoding: .isoLatin1)
        case 0x1E: String(data: content, encoding: .utf16BigEndian)
        default: nil
        }
    }

    /// The moment a date is, always in Greenwich: "261224120000Z", or with all four digits of the year.
    var date: Date? {
        let digits = content.dropLast().map { Int($0) - 48 }
        guard content.last == UInt8(ascii: "Z"), digits.allSatisfy((0...9).contains), digits.count == (tag == 0x17 ? 12 : 14), tag == 0x17 || tag == 0x18
        else { return nil }
        let pairs = stride(from: 0, to: digits.count, by: 2).map { digits[$0] * 10 + digits[$0 + 1] }
        let year = tag == 0x17 ? (pairs[0] < 50 ? 2000 : 1900) + pairs[0] : pairs[0] * 100 + pairs[1]
        let rest = pairs.suffix(5).map(\.self)
        guard let day = CivilDate(year: year, month: rest[0], day: rest[1]), rest[2] < 24, rest[3] < 60, rest[4] < 61 else { return nil }
        return Date(timeIntervalSince1970: Double(day.daysSince1970 * 86_400 + rest[2] * 3600 + rest[3] * 60 + rest[4]))
    }
}

/// Writing it.
enum DER {
    static func item(_ tag: UInt8, _ content: Data) -> Data {
        var data = Data([tag])
        if content.count < 0x80 {
            data.append(UInt8(content.count))
        } else {
            // Its bytes from the largest, without the empty ones before them.
            let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: content.count >> $0) }.drop { $0 == 0 }
            data.append(0x80 | UInt8(bytes.count))
            data.append(contentsOf: bytes)
        }
        return data + content
    }

    static func sequence(_ parts: Data...) -> Data { item(0x30, parts.reduce(Data(), +)) }

    /// A set, whose parts go in the order of their bytes.
    static func set(_ parts: [Data], tag: UInt8 = 0x31) -> Data { item(tag, parts.sorted { $0.lexicographicallyPrecedes($1) }.reduce(Data(), +)) }

    static func bytes(_ data: Data) -> Data { item(0x04, data) }
    static let one = Data([0x02, 0x01, 0x01])
    static let null = Data([0x05, 0x00])

    /// The moment, to the second.
    static func date(_ date: Date) -> Data {
        // The years dates are written with.
        let seconds = date.timeIntervalSince1970.isFinite ? min(max(date.timeIntervalSince1970, 0), 200_000_000_000).rounded(.down) : 0
        let days = Int(seconds) / 86_400, time = Int(seconds) % 86_400
        let day = CivilDate(daysSince1970: days)?.stored.filter { $0 != "-" } ?? "19700101"
        func two(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
        let text = day + two(time / 3600) + two(time / 60 % 60) + two(time % 60) + "Z"
        // Years are two digits until 2050.
        return day < "20500101" ? item(0x17, Data(text.dropFirst(2).utf8)) : item(0x18, Data(text.utf8))
    }

    /// The names things have in certificates and signatures.
    enum Name {
        static let data = Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x01])
        static let signedData = Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x02])
        static let contentType = Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x03])
        static let messageDigest = Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x04])
        static let signingTime = Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x05])
        static let sha256 = Data([0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01])
        static let rsa = Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01])
        static let ecdsaSHA256 = Data([0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02])

        // Whom a certificate is for.
        static let commonName = Data([0x06, 0x03, 0x55, 0x04, 0x03])
        static let organization = Data([0x06, 0x03, 0x55, 0x04, 0x0A])
        static let unit = Data([0x06, 0x03, 0x55, 0x04, 0x0B])
        static let userID = Data([0x06, 0x0A, 0x09, 0x92, 0x26, 0x89, 0x93, 0xF2, 0x2C, 0x64, 0x01, 0x01])
    }
}
