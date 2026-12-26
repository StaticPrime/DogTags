import Foundation

/// Where a printer is on a network, as somebody types it: "192.168.1.40", "printer.local:9100", "[fe80::1%en0]:9100".
public struct PrinterAddress: Hashable, Codable, Sendable {
    /// Where printers take jobs as they are.
    public static let usualPort: UInt16 = 9100

    public var host: String
    public var port: UInt16

    public init(host: String, port: UInt16 = usualPort) {
        self.host = host
        self.port = port
    }

    /// Nil when it isn't an address. An address copied out of a browser or a printer's settings page is fine too.
    public init?(typed: String) {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 500 else { return nil }
        var isForPrinting = true
        if let scheme = text.range(of: "://") {
            // A web page's port isn't where it prints.
            isForPrinting = text[..<scheme.lowerBound].lowercased() == "socket"
            text = String(text[scheme.upperBound...])
        }
        text = String(text.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
        var port: Substring?
        if text.hasPrefix("[") {
            guard let end = text.firstIndex(of: "]") else { return nil }
            let rest = text[text.index(after: end)...]
            guard rest.isEmpty || rest.hasPrefix(":") else { return nil }
            port = rest.isEmpty ? nil : rest.dropFirst()
            text = String(text[text.index(after: text.startIndex)..<end])
            guard Self.isVersion6(text) else { return nil }
        } else if text.filter({ $0 == ":" }).count == 1, let colon = text.firstIndex(of: ":") {
            port = text[text.index(after: colon)...]
            text = String(text[..<colon])
        }
        guard Self.isVersion6(text) || Self.isNameOrVersion4(text) else { return nil }
        host = text.lowercased()
        self.port = Self.usualPort
        if let port {
            guard port.allSatisfy({ $0.isASCII && $0.isNumber }), let number = UInt16(port), number > 0 else { return nil }
            if isForPrinting { self.port = number }
        }
    }

    /// As it's shown, and typed again: the port only when it isn't the usual one.
    public var text: String {
        let host = host.contains(":") ? "[\(host)]" : host
        return port == Self.usualPort ? (self.host.contains(":") ? self.host : host) : "\(host):\(port)"
    }

    /// Whether it's this Mac itself.
    public var isThisMac: Bool { host == "localhost" || host == "::1" || (host.hasPrefix("127.") && Self.isVersion4(host.split(separator: ".", omittingEmptySubsequences: false))) }

    private static func isVersion6(_ text: String) -> Bool {
        let parts = text.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false)
        guard let number = parts.first, number.contains(":") else { return false }
        if parts.count == 2 {
            guard (1...16).contains(parts[1].count), parts[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return false }
        }
        var address = in6_addr()
        return inet_pton(AF_INET6, String(number), &address) == 1
    }

    /// Four numbers from 0 to 255.
    private static func isVersion4(_ parts: [Substring]) -> Bool {
        parts.count == 4 && parts.allSatisfy { part in
            (1...3).contains(part.count) && part.allSatisfy { $0.isASCII && $0.isNumber } && Int(part).map { $0 <= 255 } == true
        }
    }

    private static func isNameOrVersion4(_ text: String) -> Bool {
        // A name's last dot is the root of all names, and may be there.
        let labels = (text.hasSuffix(".") ? text.dropLast() : text[...]).split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty, text.count <= 253 else { return false }
        if labels.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }) { return isVersion4(labels) && !text.hasSuffix(".") }
        return labels.allSatisfy { label in
            (1...63).contains(label.count) && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }
    }
}
