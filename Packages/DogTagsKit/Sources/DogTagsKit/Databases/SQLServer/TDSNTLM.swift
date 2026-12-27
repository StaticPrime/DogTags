import CryptoKit
import Foundation

/// Signing in with a Windows account and its password (NTLM, version 2): the client says hello, the server asks something only somebody with the
/// password can answer, and the client does. Nothing older than version 2 is ever sent.
struct TDSNTLM: Sendable {
    /// Unicode, the server's name, NTLM, session security of version 2, 128 and 56 bits: what's asked for.
    private static let asked: UInt32 = 0xA208_8205
    /// What's answered of what the server offers: the same, and what it says about itself.
    private static let answered: UInt32 = asked | 0x0083_0000
    private static let signature = Array("NTLMSSP".utf8) + [0]
    /// "Windows 10", speaking revision 15. Servers only read it to look for mistakes.
    private static let version: [UInt8] = [10, 0, 0, 0, 0, 0, 0, 15]

    /// The first message.
    static let hello: [UInt8] = {
        var writer = TDSWriter()
        writer.raw(signature)
        writer.number(UInt32(1))
        writer.number(asked)
        // Neither a domain nor a computer yet.
        for _ in 0..<2 {
            writer.number(UInt32(0))
            writer.number(UInt32(40))
        }
        writer.raw(version)
        return writer.bytes
    }()

    var user: String
    var domain: String
    var password: String
    var computer = TDSLogin.computer
    /// Eight bytes nobody can foresee.
    var random = (0..<8).map { _ in UInt8.random(in: .min ... .max) }
    var now = Date()

    /// The answer to the server's message.
    func answer(to challenge: [UInt8]) throws(TDSError) -> [UInt8] {
        guard challenge.count >= 48, challenge.starts(with: Self.signature) else { throw .nonsense }
        var reader = TDSReader(challenge, from: 8)
        guard try reader.number(UInt32.self) == 2 else { throw .nonsense }
        try reader.skip(8)
        let flags: UInt32 = try reader.number()
        guard flags & 1 != 0 else { throw .nonsense }
        let question = Array(try reader.slice(8))
        try reader.skip(8)
        let length = try reader.length16()
        try reader.skip(2)
        let offset = try reader.length32()
        guard length == 0 || offset >= 48 && offset + length <= challenge.count else { throw .nonsense }
        var facts = length == 0 ? [] : try Self.facts(Array(challenge[offset..<(offset + length)]))

        // With the server's own time, the two clocks needn't agree, and the messages are sealed so nobody can change them on the way.
        let time = facts.first { $0.id == 7 && $0.value.count == 8 }?.value
        if time != nil {
            var bits = TDSReader(facts.first { $0.id == 6 && $0.value.count == 4 }?.value ?? [0, 0, 0, 0]), writer = TDSWriter()
            writer.number(try bits.number(UInt32.self) | 2)
            facts.removeAll { $0.id == 6 }
            facts.append((6, writer.bytes))
        }
        let key = Self.key(user: user, domain: domain, password: password)
        let blob = [1, 1, 0, 0, 0, 0, 0, 0] + (time ?? Self.fileTime(now)) + random + [0, 0, 0, 0] + Self.table(facts) + [0, 0, 0, 0]
        let proof = Self.hmac(question + blob, key: key)
        let old = time == nil ? Self.hmac(question + random, key: key) + random : [UInt8](repeating: 0, count: 24)

        var writer = TDSWriter(), data: [UInt8] = []
        writer.raw(Self.signature)
        writer.number(UInt32(3))
        for part in [old, proof + blob, TDSText.utf16(domain), TDSText.utf16(user), TDSText.utf16(computer), []] {
            guard let count = UInt16(exactly: part.count) else { throw .nonsense }
            writer.number(count)
            writer.number(count)
            writer.number(UInt32(88 + data.count))
            data += part
        }
        writer.number(flags & Self.answered)
        writer.raw(Self.version)
        let head = writer.bytes, noSeal = [UInt8](repeating: 0, count: 16)
        guard time != nil else { return head + noSeal + data }
        return head + Self.hmac(Self.hello + challenge + head + noSeal + data, key: Self.hmac(proof, key: key)) + data
    }

    /// What the server says about itself: its names, its time. What only a client says is left out.
    private static func facts(_ bytes: [UInt8]) throws(TDSError) -> [(id: UInt16, value: [UInt8])] {
        var reader = TDSReader(bytes), facts: [(UInt16, [UInt8])] = []
        while true {
            let id: UInt16 = try reader.number(), value = Array(try reader.slice(try reader.length16()))
            guard id != 0 else { return facts }
            if id != 9, id != 10 { facts.append((id, value)) }
        }
    }

    private static func table(_ facts: [(id: UInt16, value: [UInt8])]) -> [UInt8] {
        var writer = TDSWriter()
        for fact in facts + [(0, [])] {
            writer.number(fact.id)
            writer.number(UInt16(truncatingIfNeeded: fact.value.count))
            writer.raw(fact.value)
        }
        return writer.bytes
    }

    static func key(user: String, domain: String, password: String) -> [UInt8] {
        hmac(TDSText.utf16(user.uppercased() + domain), key: md4(TDSText.utf16(password)))
    }

    private static func hmac(_ data: [UInt8], key: [UInt8]) -> [UInt8] {
        Array(HMAC<Insecure.MD5>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }

    /// Windows' time: tenths of a millionth of a second since 1601.
    private static func fileTime(_ date: Date) -> [UInt8] {
        var writer = TDSWriter()
        writer.number(UInt64(max(date.timeIntervalSince1970, 0) * 10_000_000) + 116_444_736_000_000_000)
        return writer.bytes
    }

    /// MD4 (RFC 1320), which Windows still makes a password's key with. CryptoKit has none.
    static func md4(_ message: [UInt8]) -> [UInt8] {
        var writer = TDSWriter()
        writer.raw(message + [0x80])
        writer.raw([UInt8](repeating: 0, count: (120 - writer.bytes.count % 64) % 64))
        writer.number(UInt64(message.count) * 8)
        var state: [UInt32] = [0x6745_2301, 0xEFCD_AB89, 0x98BA_DCFE, 0x1032_5476]
        for block in stride(from: 0, to: writer.bytes.count, by: 64) {
            let words = (0..<16).map { word in (0..<4).reduce(UInt32(0)) { $0 | UInt32(writer.bytes[block + word * 4 + $1]) << UInt32(8 * $1) } }
            var mixed = state
            func round(order: [Int], shifts: [UInt32], constant: UInt32, _ mix: (UInt32, UInt32, UInt32) -> UInt32) {
                for step in 0..<16 {
                    let target = (4 - step % 4) % 4
                    let sum = mixed[target] &+ mix(mixed[(target + 1) % 4], mixed[(target + 2) % 4], mixed[(target + 3) % 4]) &+ words[order[step]] &+ constant
                    mixed[target] = sum << shifts[step % 4] | sum >> (32 - shifts[step % 4])
                }
            }
            round(order: Array(0..<16), shifts: [3, 7, 11, 19], constant: 0) { $0 & $1 | ~$0 & $2 }
            round(order: [0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15], shifts: [3, 5, 9, 13], constant: 0x5A82_7999) { $0 & $1 | $0 & $2 | $1 & $2 }
            round(order: [0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15], shifts: [3, 9, 11, 15], constant: 0x6ED9_EBA1) { $0 ^ $1 ^ $2 }
            state = zip(state, mixed).map { $0 &+ $1 }
        }
        var digest = TDSWriter()
        for word in state { digest.number(word) }
        return digest.bytes
    }
}
