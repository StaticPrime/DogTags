import Foundation

// What phones read from a card: a message of one or more records (NDEF), in a wrapping that says how long it is.

extension ChipMessage {
    /// The language text is marked as being in. Phones show the text whatever it says.
    static let language = "en"

    /// Whether there's something to write. A message with nothing in it for somebody is left out of their card.
    var isBlank: Bool { words.trimmed.isEmpty }

    /// The address a phone opens for a link, as it's written to the card: "https://www.example.org" for "www.example.org". Nil for text,
    /// and for a link no phone could open.
    public var address: String? { kind == .link ? try? ChipLinks.address(for: words) : nil }

    /// Its record's type, and what's in it.
    fileprivate func record() throws -> (type: UInt8, payload: [UInt8]) {
        switch kind {
        case .link: (UInt8(ascii: "U"), ChipLinks.abridged(try ChipLinks.address(for: words)))
        // The first byte is how long the language's name is. Without its top bit set, the text is UTF-8.
        case .text: (UInt8(ascii: "T"), [UInt8(Self.language.utf8.count)] + Array(Self.language.utf8) + Array(words.utf8))
        }
    }
}

/// Messages as bytes (the NFC Forum's NDEF).
enum ChipMessageFormat {
    private static let first: UInt8 = 0x80, last: UInt8 = 0x40, isPart: UInt8 = 0x20, isShort: UInt8 = 0x10, hasID: UInt8 = 0x08
    /// The kind of record whose types the standards name.
    private static let wellKnown: UInt8 = 1

    /// The bytes of the messages that aren't blank; none when they all are. Throws `ChipError.badLink`.
    static func bytes(_ messages: [ChipMessage]) throws -> [UInt8] {
        let records = try messages.filter { !$0.isBlank }.map { try $0.record() }
        var bytes: [UInt8] = []
        for (index, record) in records.enumerated() {
            let count = record.payload.count, takesOneByte = count <= 0xFF
            var flags = wellKnown
            if index == 0 { flags |= first }
            if index == records.count - 1 { flags |= last }
            if takesOneByte { flags |= isShort }
            bytes += [flags, 1]
            bytes += takesOneByte ? [UInt8(count)] : [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: count >> $0) }
            bytes.append(record.type)
            bytes += record.payload
        }
        return bytes
    }

    /// The links and texts in a message, as a phone reads them; nil unless all of it is there. Records of other kinds are passed over.
    static func messages(in bytes: [UInt8]) -> [ChipMessage]? {
        var place = 0, messages: [ChipMessage] = [], isDone = false
        func take(_ count: Int) -> ArraySlice<UInt8>? {
            guard count >= 0, count <= bytes.count - place else { return nil }
            place += count
            return bytes[place - count..<place]
        }
        func number(_ count: Int) -> Int? { take(count)?.reduce(0) { $0 << 8 | Int($1) } }
        while place < bytes.count {
            let isFirst = place == 0
            guard !isDone, let flags = number(1).map(UInt8.init), (flags & first != 0) == isFirst, flags & isPart == 0,
                  let typeLength = number(1), let length = number(flags & isShort != 0 ? 1 : 4), let idLength = flags & hasID != 0 ? number(1) : 0,
                  let type = take(typeLength), take(idLength) != nil, let payload = take(length) else { return nil }
            isDone = flags & last != 0
            guard flags & 7 == wellKnown, let content = payload.first else { continue }
            let rest = payload.dropFirst()
            if type.elementsEqual("U".utf8) {
                let prefix = ChipLinks.prefixes.indices.contains(Int(content)) ? ChipLinks.prefixes[Int(content)] : ""
                messages.append(ChipMessage(kind: .link, words: prefix + String(decoding: rest, as: UTF8.self)))
            } else if type.elementsEqual("T".utf8) {
                let text = rest.dropFirst(Int(content & 0x3F))
                messages.append(ChipMessage(kind: .text, words: content & 0x80 == 0 ? String(decoding: text, as: UTF8.self) : String(data: Data(text), encoding: .utf16BigEndian) ?? ""))
            }
        }
        return isDone ? messages : nil
    }
}

/// The part of a chip that has its messages (an NFC Forum type 2 tag's, from page 4 on): pieces one after another, each with what it is,
/// how long it is, and what's in it.
enum ChipMessageArea {
    private static let nothing: UInt8 = 0, locks: UInt8 = 1, reserved: UInt8 = 2, message: UInt8 = 3, end: UInt8 = 0xFE

    /// How many bytes of messages fit in `count` bytes, with what goes before them. The end mark isn't needed when they fill it.
    static func room(in count: Int) -> Int { count - 4 >= 0xFF ? count - 4 : min(max(count - 2, 0), 0xFE) }

    /// Where messages go, given an area's first bytes: after what says how its chip is locked and what's set aside in it, if it starts
    /// with that, as an NTAG 213 does. Anything else in it is written over.
    static func start(in area: [UInt8]) -> Int {
        var place = 0
        for kind in [locks, reserved] where area.count >= place + 5 && area[place] == kind && area[place + 1] == 3 { place += 5 }
        return place
    }

    /// The message with what it is and its length before it, and the end mark after it if there's room for one.
    static func wrapped(_ bytes: [UInt8], room: Int) -> [UInt8] {
        let count = bytes.count
        let length = count < 0xFF ? [UInt8(count)] : [0xFF, UInt8(truncatingIfNeeded: count >> 8), UInt8(truncatingIfNeeded: count)]
        let whole = [message] + length + bytes
        return whole.count < room ? whole + [end] : whole
    }

    /// The first message in an area, as a phone finds it; nil when there's none, or it's longer than the area.
    static func message(in area: [UInt8]) -> [UInt8]? {
        var place = 0
        while place < area.count {
            let kind = area[place]
            place += 1
            if kind == nothing { continue }
            guard kind != end, place < area.count else { return nil }
            var count = Int(area[place])
            place += 1
            if count == 0xFF {
                guard place + 2 <= area.count else { return nil }
                count = Int(area[place]) << 8 | Int(area[place + 1])
                place += 2
            }
            guard count <= area.count - place else { return nil }
            if kind == message { return Array(area[place..<place + count]) }
            place += count
        }
        return nil
    }
}
