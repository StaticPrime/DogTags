import Foundation

/// Links as cards have them (the NFC Forum's URI record).
enum ChipLinks {
    /// What the standard has a one-byte code for at the start of an address. A prefix's place is its code; the first is for none.
    static let prefixes = [
        "", "http://www.", "https://www.", "http://", "https://", "tel:", "mailto:", "ftp://anonymous:anonymous@", "ftp://ftp.", "ftps://",
        "sftp://", "smb://", "nfs://", "ftp://", "dav://", "news:", "telnet://", "imap:", "rtsp://", "urn:", "pop:", "sip:", "sips:", "tftp:",
        "btspp://", "btl2cap://", "btgoep://", "tcpobex://", "irdaobex://", "file://", "urn:epc:id:", "urn:epc:tag:", "urn:epc:pat:",
        "urn:epc:raw:", "urn:epc:", "urn:nfc:"
    ]

    /// An address as a card has it: the code of its longest prefix, and the rest.
    static func abridged(_ address: String) -> [UInt8] {
        let bytes = Array(address.utf8)
        let code = prefixes.indices.filter { bytes.starts(with: prefixes[$0].utf8) }.max { prefixes[$0].utf8.count < prefixes[$1].utf8.count } ?? 0
        return [UInt8(code)] + bytes.dropFirst(prefixes[code].utf8.count)
    }

    /// The whole address for what's typed: "www.example.org" is "https://www.example.org", "ana@example.org" is
    /// "mailto:ana@example.org", and "+351 912 345 678" is "tel:+351912345678". Spaces and letters an address can't have are put in
    /// the way it has them. Throws `ChipError.badLink` with why, which never has the link itself in it.
    static func address(for words: String) throws -> String {
        let words = words.trimmed
        guard !words.isEmpty else { throw ChipError.badLink("It’s empty.") }
        guard !words.unicodeScalars.contains(where: isBreak) else { throw ChipError.badLink("It has a line break or a tab in it.") }
        if let scheme = scheme(of: words) {
            let rest = words.dropFirst(scheme.count + 1), scheme = scheme.lowercased()
            return switch scheme {
            case "tel", "sms", "smsto", "fax": try "\(scheme):" + number(rest)
            case "mailto": try "mailto:" + mail(rest)
            case "http", "https": try "\(scheme):" + page(rest)
            default: try "\(scheme):" + anything(rest)
            }
        }
        if isEmail(words) { return "mailto:" + encoded(words) }
        if namesASite(words) { return try "https:" + page("//" + words) }
        if let number = phoneNumber(words) { return "tel:" + number }
        throw ChipError.badLink("It isn’t a web address, a phone number or an email address.")
    }

    // MARK: What comes after the colon

    private static func number(_ rest: Substring) throws -> String {
        guard rest.contains(where: isDigit) else { throw ChipError.badLink("It has no phone number.") }
        // What comes after a text message's number is its words.
        let end = rest.firstIndex { "?&".contains($0) } ?? rest.endIndex
        return encoded((rest[..<end].filter { !$0.isWhitespace } + rest[end...]).replacingOccurrences(of: "#", with: "%23"))
    }

    private static func mail(_ rest: Substring) throws -> String {
        let address = rest.trimmingCharacters(in: .whitespaces)
        guard let at = address.firstIndex(of: "@"), at > address.startIndex, address.index(after: at) < address.endIndex else {
            throw ChipError.badLink("It has no email address.")
        }
        return encoded(address)
    }

    private static func page(_ rest: Substring) throws -> String {
        let site = Site(rest.dropFirst(2))
        guard rest.hasPrefix("//"), !site.name.isEmpty else { throw ChipError.badLink("It doesn’t say which site.") }
        guard site.isPossible, let name = site.plainName else { throw ChipError.badLink("The site’s name isn’t one that a site can have.") }
        return "//" + encoded(site.user) + name + site.port + encoded(rest[site.end...])
    }

    private static func anything(_ rest: Substring) throws -> String {
        guard rest.contains(where: { !$0.isWhitespace && $0 != "/" }) else { throw ChipError.badLink("There’s nothing after its colon.") }
        return encoded(rest)
    }

    /// The part of a web address that says which site: "ana@example.org:8080".
    private struct Site {
        /// With its "@".
        var user: Substring
        var name: Substring
        /// With its colon.
        var port: Substring
        var end: Substring.Index

        /// Takes the start of an address apart, one with no scheme or slashes before it.
        init(_ address: Substring) {
            end = address.firstIndex { "/?#".contains($0) } ?? address.endIndex
            let whole = address[..<end], start = whole.lastIndex(of: "@").map(whole.index(after:)) ?? whole.startIndex
            user = whole[..<start]
            let host = whole[start...]
            // A site named by its number in the newer way has colons in it, and brackets round it.
            let bracket = host.hasPrefix("[") ? host.firstIndex(of: "]") : nil
            let stop = bracket.map(host.index(after:)) ?? host.firstIndex(of: ":") ?? host.endIndex
            name = host[..<stop]
            port = host[stop...]
        }

        var labels: [Substring] { name.split(separator: ".", omittingEmptySubsequences: false) }

        var isPossible: Bool {
            let number = port.dropFirst()
            guard port.isEmpty || (port.first == ":" && number.allSatisfy(ChipLinks.isDigit) && UInt16(number) != nil) else { return false }
            if name.hasPrefix("[") { return name.hasSuffix("]") && name.count > 2 && name.dropFirst().dropLast().allSatisfy { $0.isASCII && ($0.isHexDigit || $0 == ":" || $0 == ".") } }
            return labels.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }
        }

        /// The name in the letters addresses have: "münchen.example" is "xn--mnchen-3ya.example".
        var plainName: String? {
            let lowercase = name.lowercased()
            if lowercase.utf8.allSatisfy({ $0 < 0x80 }) { return lowercase }
            guard let address = URL(string: "https://\(lowercase)/")?.absoluteString, address.utf8.allSatisfy({ $0 < 0x80 }), !address.contains("%") else { return nil }
            return String(address.dropFirst(8).dropLast())
        }
    }

    // MARK: What it is, without a scheme

    /// What an address starts with, up to its colon; nil when it has none. "example.org:8080" is a site and its port.
    private static func scheme(of words: String) -> String? {
        guard let colon = words.firstIndex(of: ":"), let first = words.first, first.isASCII, first.isLetter else { return nil }
        let scheme = words[..<colon], rest = words[colon...].dropFirst()
        guard scheme.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }) else { return nil }
        if rest.hasPrefix("//") || ["tel", "sms", "smsto", "fax", "mailto"].contains(scheme.lowercased()) { return String(scheme) }
        let next = rest.prefix { !"/?#".contains($0) }
        return scheme.contains(".") || (!next.isEmpty && next.allSatisfy(isDigit)) ? nil : String(scheme)
    }

    /// Whether it starts with a site's name, which has a dot in it: "example.org/staff", or its four numbers.
    private static func namesASite(_ words: String) -> Bool {
        let site = Site(words[...])
        guard site.isPossible, site.user.isEmpty, let last = site.labels.last, site.labels.count > 1 else { return false }
        return !last.allSatisfy(isDigit) || (site.labels.count == 4 && site.labels.allSatisfy { $0.count <= 3 && UInt8($0) != nil })
    }

    private static func isEmail(_ words: String) -> Bool {
        let parts = words.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !words.contains(where: { $0.isWhitespace || "/:?#".contains($0) }) else { return false }
        let names = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        return names.count > 1 && names.allSatisfy { !$0.isEmpty }
    }

    /// The digits of a phone number as people write them, with its plus sign. A short one without a plus sign is more likely
    /// somebody's ID number, so it takes "tel:" in front.
    private static func phoneNumber(_ words: String) -> String? {
        let plus = words.hasPrefix("+") ? "+" : "", body = words.dropFirst(plus.count)
        guard body.allSatisfy({ isDigit($0) || " ().-/\u{A0}".contains($0) }) else { return nil }
        let digits = body.filter(isDigit)
        return ((plus.isEmpty ? 7 : 5)...20).contains(digits.count) ? plus + digits : nil
    }

    private static func isDigit(_ character: Character) -> Bool { ("0"..."9").contains(character) && character.isASCII }

    private static func isBreak(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.generalCategory == .control || scalar.value == 0x2028 || scalar.value == 0x2029 }

    // MARK: Details in a link

    /// How far into a link its words have got, to know what somebody's details do there.
    struct Place {
        private enum Part { case address, name, value, end }
        private var part = Part.address

        /// Whether what comes next is what something in the link is said to be: the "7" of "?id=7".
        var isInValue: Bool { part == .value }

        mutating func pass(_ words: some StringProtocol) {
            for byte in words.utf8 {
                switch (byte, part) {
                case (_, .end): return
                case (UInt8(ascii: "#"), _): part = .end
                case (UInt8(ascii: "?"), .address), (UInt8(ascii: "&"), .name), (UInt8(ascii: "&"), .value): part = .name
                case (UInt8(ascii: "="), .name): part = .value
                default: break
                }
            }
        }
    }

    /// Somebody's details as one value in a link: what would end it there has its percent sign, and so has a plus sign, which would be read as a space.
    static func value(_ words: String) -> String {
        words.replacingOccurrences(of: "&", with: "%26").replacingOccurrences(of: "#", with: "%23").replacingOccurrences(of: "+", with: "%2B")
    }

    // MARK: Percent signs

    /// `text` with what an address can't have in it as percent signs and digits. Ones there already stay.
    private static func encoded(_ text: some StringProtocol) -> String {
        let bytes = Array(text.utf8)
        func isHex(at index: Int) -> Bool { index < bytes.count && Character(Unicode.Scalar(bytes[index])).isHexDigit }
        var result: [UInt8] = []
        for (index, byte) in bytes.enumerated() {
            if allowed.contains(byte) || (byte == UInt8(ascii: "%") && isHex(at: index + 1) && isHex(at: index + 2)) {
                result.append(byte)
            } else {
                result += Array("%\(ChipNumberFormat.hex.text(for: Data([byte])))".utf8)
            }
        }
        return String(decoding: result, as: UTF8.self)
    }

    private static let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~:/?#[]@!$&'()*+,;=".utf8)
}
