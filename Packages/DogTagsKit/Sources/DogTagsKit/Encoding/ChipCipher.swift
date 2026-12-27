import CommonCrypto
import Foundation

/// The arithmetic MIFARE DESFire cards use: AES in chains of blocks, and the two checks they put on what's said.
enum ChipCipher {
    static let blockSize = 16
    static let zeros = [UInt8](repeating: 0, count: blockSize)

    // MARK: AES

    /// Encrypts whole blocks in a chain (CBC). `start` is what the chain starts from.
    static func encrypt(_ bytes: [UInt8], key: [UInt8], start: [UInt8] = zeros) throws -> [UInt8] { try aes(CCOperation(kCCEncrypt), bytes, key, start) }
    static func decrypt(_ bytes: [UInt8], key: [UInt8], start: [UInt8] = zeros) throws -> [UInt8] { try aes(CCOperation(kCCDecrypt), bytes, key, start) }

    private static func aes(_ operation: CCOperation, _ bytes: [UInt8], _ key: [UInt8], _ start: [UInt8]) throws -> [UInt8] {
        guard key.count == kCCKeySizeAES128, start.count == blockSize, bytes.count.isMultiple(of: blockSize) else { throw ChipError.refused(0) }
        guard !bytes.isEmpty else { return [] }
        var result = [UInt8](repeating: 0, count: bytes.count), count = 0
        let status = CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), 0, key, key.count, start, bytes, bytes.count, &result, result.count, &count)
        guard status == kCCSuccess, count == bytes.count else { throw ChipError.refused(0) }
        return result
    }

    // MARK: CMAC

    /// A check only somebody with the key can make (NIST SP 800-38B). Cards start each from the one before it.
    static func check(_ message: [UInt8], key: [UInt8], start: [UInt8] = zeros) throws -> [UInt8] {
        let isWhole = !message.isEmpty && message.count.isMultiple(of: blockSize)
        return try check(filled: isWhole ? message : filled(message, to: message.count / blockSize * blockSize + blockSize), isWhole: isWhole, key: key, start: start)
    }

    /// The check of a message that's been filled up to whole blocks already.
    private static func check(filled message: [UInt8], isWhole: Bool, key: [UInt8], start: [UInt8]) throws -> [UInt8] {
        let first = doubled(try encrypt(zeros, key: key)), mask = isWhole ? first : doubled(first)
        var message = message
        for (index, place) in message.indices.suffix(blockSize).enumerated() { message[place] ^= mask[index] }
        return Array(try encrypt(message, key: key, start: start).suffix(blockSize))
    }

    /// A one, and zeros to the end.
    private static func filled(_ message: [UInt8], to count: Int) -> [UInt8] { message + [0x80] + [UInt8](repeating: 0, count: count - message.count - 1) }

    /// Twice a block, as a number, in the field AES works in.
    private static func doubled(_ block: [UInt8]) -> [UInt8] {
        var result = block, carry: UInt8 = 0
        for index in block.indices.reversed() {
            result[index] = block[index] << 1 | carry
            carry = block[index] >> 7
        }
        result[blockSize - 1] ^= carry * 0x87
        return result
    }

    // MARK: CRC

    /// The check on what's in an encrypted message, its last byte first. It isn't turned round at the end, as the usual CRC-32 is.
    static func sum(_ bytes: [UInt8]) -> [UInt8] {
        var sum = UInt32.max
        for byte in bytes {
            sum ^= UInt32(byte)
            for _ in 0..<8 { sum = sum & 1 == 0 ? sum >> 1 : sum >> 1 ^ 0xEDB8_8320 }
        }
        return [UInt8(sum & 0xFF), UInt8(sum >> 8 & 0xFF), UInt8(sum >> 16 & 0xFF), UInt8(sum >> 24)]
    }

    // MARK: A key for each card

    /// The most bytes a card's own key can be worked out from.
    static let mostForOwnKey = 31

    /// A card's own key, worked out from the organization's and bytes that only that card has (NXP's AN10922 for AES): the check of a one, the
    /// bytes, and enough to fill two blocks.
    static func ownKey(from key: [UInt8], for bytes: [UInt8]) throws -> [UInt8] {
        guard (1...mostForOwnKey).contains(bytes.count) else { throw ChipError.refused(0) }
        let message = [1] + bytes, isWhole = message.count == 2 * blockSize
        return try check(filled: isWhole ? message : filled(message, to: 2 * blockSize), isWhole: isWhole, key: key, start: zeros)
    }

    /// What goes into a key of a card's own: the card's number, its first byte first, and the application's in the three bytes the card's
    /// told it in, its last first. The doors have to do the same.
    static func ownBytes(number: [UInt8], application: Int) -> [UInt8] {
        number + [UInt8(application & 0xFF), UInt8(application >> 8 & 0xFF), UInt8(application >> 16 & 0xFF)]
    }
}
