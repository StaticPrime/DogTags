import CryptoKit
import Foundation
import Security

/// The ways of signing in DogTags knows, by the names servers have for them.
enum MySQLPlugin: String, Sendable {
    case native = "mysql_native_password"
    /// MySQL's usual one since 8.0. A server that has seen the password lately takes a proof of it, and asks for the password itself otherwise.
    case cachingSHA2 = "caching_sha2_password"
    case sha256 = "sha256_password"
    case ed25519 = "client_ed25519"
    case plain = "mysql_clear_password"

    /// What's said first, given the server's random bytes. Nothing is said for an empty password, but for the ways that take it as it is.
    func proof(of password: String, scramble: [UInt8], isSecure: Bool) throws -> [UInt8] {
        switch self {
        case .native:
            guard !password.isEmpty else { return [] }
            let once = Array(Insecure.SHA1.hash(data: Array(password.utf8)))
            let mixed = Insecure.SHA1.hash(data: scramble.prefix(20) + Array(Insecure.SHA1.hash(data: once)))
            return zip(once, mixed).map { $0 ^ $1 }
        case .cachingSHA2:
            guard !password.isEmpty else { return [] }
            let once = Array(SHA256.hash(data: Array(password.utf8)))
            let mixed = SHA256.hash(data: Array(SHA256.hash(data: once)) + scramble.prefix(20))
            return zip(once, mixed).map { $0 ^ $1 }
        case .sha256:
            // Without TLS, 1 asks for the server's key, to encrypt the password with.
            return isSecure ? Self.plainly(password) : password.isEmpty ? [0] : [1]
        case .ed25519:
            guard scramble.count == 32 else { throw MySQLProtocolError("\(scramble.count) bytes came to sign, not 32") }
            return MySQLEd25519.sign(scramble, password: password).signature
        case .plain:
            guard isSecure else {
                throw DatabaseError.unsupported("The server wants the password as it is, and DogTags only sends one that way over an encrypted connection.")
            }
            return Self.plainly(password)
        }
    }

    /// The password itself, as it goes over a connection that's encrypted.
    static func plainly(_ password: String) -> [UInt8] { Array(password.utf8) + [0] }

    /// The password as it goes over a connection that isn't: encrypted with the key the server sent.
    static func encrypted(_ password: String, scramble: [UInt8], pem: [UInt8]) throws -> [UInt8] {
        let mask = Array(scramble.prefix(20))
        guard !mask.isEmpty else { throw MySQLProtocolError("nothing came to mix with the password") }
        let mixed = plainly(password).enumerated().map { $1 ^ mask[$0 % mask.count] }
        guard let encrypted = SecKeyCreateEncryptedData(try key(pem: pem), .rsaEncryptionOAEPSHA1, Data(mixed) as CFData, nil) else {
            throw MySQLProtocolError("the server's key can't encrypt the password")
        }
        return [UInt8](encrypted as Data)
    }

    /// The RSA key in a "PUBLIC KEY" block, or in an "RSA PUBLIC KEY" one.
    static func key(pem: [UInt8]) throws -> SecKey {
        let lines = String(decoding: pem, as: UTF8.self).split(whereSeparator: \.isNewline)
        guard var der = Data(base64Encoded: lines.filter { !$0.hasPrefix("-----") }.joined()).map([UInt8].init) else {
            throw MySQLProtocolError("the server's key isn't one")
        }
        if lines.contains(where: { $0.contains("BEGIN PUBLIC KEY") }) {
            // The kind of key comes first, then the key itself, in a string of bits with none left over.
            var whole = MySQLReader(der)
            var info = MySQLReader(try readElement(&whole).contents)
            _ = try readElement(&info)
            let bits = try readElement(&info)
            guard bits.tag == 0x03, bits.contents.first == 0 else { throw MySQLProtocolError("the server's key isn't one") }
            der = Array(bits.contents.dropFirst())
        }
        let about = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        guard let key = SecKeyCreateWithData(Data(der) as CFData, about, nil) else { throw MySQLProtocolError("the server's key isn't one") }
        return key
    }

    /// One piece of a key's DER: what it is, and what's in it.
    private static func readElement(_ reader: inout MySQLReader) throws -> (tag: UInt8, contents: [UInt8]) {
        let tag = try reader.byte()
        var count = Int(try reader.byte())
        if count & 0x80 != 0 {
            guard (1...3).contains(count & 0x7F) else { throw MySQLProtocolError("the server's key isn't one") }
            count = try (0..<count & 0x7F).reduce(0) { value, _ in value << 8 | Int(try reader.byte()) }
        }
        return (tag, try reader.take(count))
    }
}

/// Signs in: answers the greeting, then whatever the server asks, until it says yes or no.
enum MySQLSignIn {
    /// More questions than any way of signing in has.
    private static let mostQuestions = 8

    /// Throws `MySQLRefusal` when the server says no.
    static func run(on line: MySQLLine, user: String, password: String, database: String) async throws {
        let greeting = line.stream.greeting, isSecure = line.stream.isSecure
        var scramble = greeting.scramble
        // The greeting's way is only what the server would like. One that isn't known here, or can't be used yet, waits until the server asks.
        var plugin = MySQLPlugin(rawValue: greeting.plugin) ?? .native
        if plugin == .ed25519 || plugin == .plain || (plugin == .sha256 && !isSecure) { plugin = .native }
        let proof = try plugin.proof(of: password, scramble: scramble, isSecure: isSecure)
        try await line.answer(MySQLGreeting.answer(line.stream.capabilities, user: user, proof: proof, database: database, plugin: plugin.rawValue))
        var isAwaitingKey = false
        for _ in 0..<mostQuestions {
            let packet = try await line.next()
            switch packet.first {
            case 0x00: return
            case 0xFF: throw try MySQLRefusal(packet.payload)
            case 0xFE:
                // Another way, with random bytes of its own.
                var reader = MySQLReader(packet.payload, offset: 1)
                let name = String(decoding: reader.terminated().prefix(100), as: UTF8.self)
                guard let asked = MySQLPlugin(rawValue: name) else {
                    let what = name.isEmpty ? "" : " (“\(name.shortened(to: 60))”)"
                    throw DatabaseError.unsupported("The server wants this user to sign in in a way DogTags doesn’t have\(what). Ask whoever looks after it for a "
                        + "user that signs in with a password.")
                }
                plugin = asked
                scramble = reader.rest()
                // All but Ed25519's have a zero after them, which isn't one of them.
                if plugin != .ed25519, scramble.last == 0 { scramble.removeLast() }
                if plugin == .ed25519 { scramble = Array(scramble.prefix(32)) }
                isAwaitingKey = plugin == .sha256 && !isSecure && !password.isEmpty
                try await line.answer(try plugin.proof(of: password, scramble: scramble, isSecure: isSecure))
            case 0x01:
                let said = Array(packet.payload.dropFirst())
                if isAwaitingKey {
                    isAwaitingKey = false
                    try await line.answer(try MySQLPlugin.encrypted(password, scramble: scramble, pem: said))
                } else if plugin == .cachingSHA2, said == [3] {
                    // The proof was enough, and the server says yes next.
                    continue
                } else if plugin == .cachingSHA2, said == [4] {
                    // The server wants the password itself. Without TLS, 2 asks for its key first.
                    isAwaitingKey = !isSecure
                    try await line.answer(isSecure ? MySQLPlugin.plainly(password) : [2])
                } else {
                    throw MySQLProtocolError("the server asked for something it can't have")
                }
            default: throw MySQLProtocolError("an answer to signing in makes no sense")
            }
        }
        throw MySQLProtocolError("the server never stopped asking")
    }
}
