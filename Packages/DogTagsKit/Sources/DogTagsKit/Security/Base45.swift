/// Bytes as text in the 45 characters a QR code holds in the least room (RFC 9285): two bytes make three characters, and a last one
/// by itself makes two.
///
/// Reading is strict, so that no two texts stand for the same bytes.
enum Base45 {
    private static let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:".utf8)
    /// What each byte of a text stands for; 255 for a character that isn't in the alphabet.
    private static let values: [UInt8] = {
        var values = [UInt8](repeating: 255, count: 256)
        for (value, character) in alphabet.enumerated() { values[Int(character)] = UInt8(value) }
        return values
    }()

    static func encode(_ bytes: [UInt8]) -> [UInt8] {
        var text: [UInt8] = []
        text.reserveCapacity(bytes.count / 2 * 3 + 2)
        for start in stride(from: 0, to: bytes.count, by: 2) {
            let isPair = start + 1 < bytes.count
            var rest = isPair ? Int(bytes[start]) << 8 | Int(bytes[start + 1]) : Int(bytes[start])
            // The smallest place comes first.
            for _ in 0..<(isPair ? 3 : 2) {
                text.append(alphabet[rest % 45])
                rest /= 45
            }
        }
        return text
    }

    /// The bytes a text stands for; nil when it has other characters in it, a length no bytes make, or three characters that come to
    /// more than two bytes hold.
    static func decode(_ text: some Collection<UInt8>) -> [UInt8]? {
        let digits = text.map { Int(values[Int($0)]) }
        guard digits.count % 3 != 1, !digits.contains(255) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(digits.count / 3 * 2 + 1)
        for start in stride(from: 0, to: digits.count, by: 3) {
            if start + 2 < digits.count {
                let value = digits[start] + digits[start + 1] * 45 + digits[start + 2] * 2025
                guard value <= 0xFFFF else { return nil }
                bytes += [UInt8(value >> 8), UInt8(value & 0xFF)]
            } else {
                guard let byte = UInt8(exactly: digits[start] + digits[start + 1] * 45) else { return nil }
                bytes.append(byte)
            }
        }
        return bytes
    }
}
