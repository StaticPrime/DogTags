import Foundation

/// The first thing said on every connection: DogTags says how it would like to encrypt, and the server answers what it can do.
enum TDSPrelogin {
    enum Encryption: UInt8, Sendable {
        /// The server can, but would only encrypt the signing in.
        case off = 0
        case on = 1
        case notSupported = 2
        case required = 3
    }

    struct Answer: Hashable, Sendable {
        /// Nil for something DogTags doesn't know.
        var encryption: Encryption?
        /// False when another instance than the one asked for listens on this port.
        var isRightInstance = true
    }

    /// Asks for `encryption`, and whether it's `instance` that answers unless that's empty.
    static func question(_ encryption: Encryption, instance: String) -> [UInt8] {
        let options: [[UInt8]] = [
            [1, 0, 0, 0, 0, 0], // DogTags' version, which no server minds.
            [encryption.rawValue],
            Array(instance.utf8.filter { $0 != 0 }.prefix(255)) + [0],
            [0, 0, 0, 0], // The thread.
            [0], // One question at a time.
        ]
        return table(Array(options.enumerated()).map { (UInt8($0.offset), $0.element) })
    }

    /// Options as both sides write them: what and where each is, then all of them.
    static func table(_ options: [(UInt8, [UInt8])]) -> [UInt8] {
        var writer = TDSWriter()
        var offset = options.count * 5 + 1
        for (option, data) in options {
            writer.byte(option)
            writer.bigEndian(UInt16(offset))
            writer.bigEndian(UInt16(data.count))
            offset += data.count
        }
        writer.byte(0xFF)
        for (_, data) in options { writer.raw(data) }
        return writer.bytes
    }

    static func answer(_ payload: [UInt8]) throws(TDSError) -> Answer {
        var reader = TDSReader(payload)
        var answer = Answer(encryption: .notSupported)
        var hasVersion = false
        while true {
            let option = try reader.byte()
            guard option != 0xFF else { break }
            let offset = Int(try reader.bigEndian(UInt16.self)), length = Int(try reader.bigEndian(UInt16.self))
            guard offset + length <= payload.count else { throw .nonsense }
            guard length > 0 else { continue }
            switch option {
            case 0: hasVersion = true
            // The high bits are about certificates of the client's.
            case 1: answer.encryption = Encryption(rawValue: payload[offset] & 0x0F)
            case 2: answer.isRightInstance = payload[offset] == 0
            default: continue
            }
        }
        guard hasVersion else { throw .nonsense }
        return answer
    }
}
