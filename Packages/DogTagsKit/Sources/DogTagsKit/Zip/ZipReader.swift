import Foundation

/// Why a ZIP archive couldn't be read or written.
enum ZipError: Error, Equatable {
    /// Not a ZIP archive at all.
    case notAZip
    /// A ZIP archive with a broken structure, bad compressed data or a wrong checksum.
    case damaged
    /// ZIP64, encryption, or a compression method other than stored and deflate.
    case unsupported
    /// Past one of the `ZipLimits`, or too large for an archive without ZIP64.
    case tooLarge
}

enum ZipSignature {
    static let localHeader: UInt32 = 0x0403_4B50
    static let centralHeader: UInt32 = 0x0201_4B50
    static let endOfCentralDirectory: UInt32 = 0x0605_4B50
    static let dataDescriptor: UInt32 = 0x0807_4B50
}

/// One file in a ZIP archive, as the central directory (or, in a damaged archive, its local header) describes it.
struct ZipEntry: Hashable, Sendable {
    var path: String
    var method: UInt16
    var flags: UInt16
    var crc32: UInt32
    var compressedSize: Int
    var uncompressedSize: Int
    var localHeaderOffset: Int

    var isDirectory: Bool { path.hasSuffix("/") }
    var isEncrypted: Bool { flags & 1 != 0 }
}

/// Reads an in-memory ZIP archive (stored and deflated entries, no ZIP64).
///
/// Sizes and checksums come from the central directory, so entries written with data descriptors read fine. When the
/// central directory is missing or broken (a file cut short, say), the entries are found instead by walking the local
/// headers from the start, as far as they hold together. Every entry is checked against its CRC-32, and reading is held
/// to `ZipLimits`.
final class ZipReader {
    /// Entries in the order the archive lists them.
    let entries: [ZipEntry]
    /// True when the central directory couldn't be used and the entries were found from their local headers.
    let isRecovered: Bool
    let limits: ZipLimits
    private let data: Data
    private let exactPaths: [String: Int]
    private let foldedPaths: [String: Int]
    private var remainingSize: Int

    init(data: Data, limits: ZipLimits = .standard) throws {
        self.data = data
        self.limits = limits
        remainingSize = limits.totalSize
        var recovered = false
        let entries = try data.withUnsafeBytes { bytes -> [ZipEntry] in
            do {
                return try ZipReader.centralDirectory(in: bytes, limits: limits)
            } catch ZipError.tooLarge {
                throw ZipError.tooLarge
            } catch {
                let found = ZipReader.localHeaders(in: bytes, limits: limits)
                guard !found.isEmpty else { throw error }
                recovered = true
                return found
            }
        }
        self.entries = entries
        isRecovered = recovered
        var exact: [String: Int] = [:]
        var folded: [String: Int] = [:]
        for (index, entry) in entries.enumerated() {
            if exact[entry.path] == nil { exact[entry.path] = index }
            let key = entry.path.lowercased()
            if folded[key] == nil { folded[key] = index }
        }
        exactPaths = exact
        foldedPaths = folded
    }

    /// Looks a path up exactly, then ignoring case. The first of entries with the same path wins.
    func entry(_ path: String) -> ZipEntry? {
        let key = ZipReader.normalized(path)
        guard let index = exactPaths[key] ?? foldedPaths[key.lowercased()] else { return nil }
        return entries[index]
    }

    func contains(_ path: String) -> Bool { entry(path) != nil }

    /// The contents of the file at `path`, or nil when the archive has no such file.
    func read(_ path: String) throws -> Data? {
        guard let entry = entry(path) else { return nil }
        return try read(entry)
    }

    func read(_ entry: ZipEntry) throws -> Data { try contents(of: entry, copies: true) }

    /// The same without a copy of a file that's stored as it is: it stays where it is in the archive. A large picture in an archive that's
    /// mapped from the disk then takes no memory of its own.
    func readInPlace(_ entry: ZipEntry) throws -> Data { try contents(of: entry, copies: false) }

    private func contents(of entry: ZipEntry, copies: Bool) throws -> Data {
        guard !entry.isEncrypted, entry.method == 0 || entry.method == 8 else { throw ZipError.unsupported }
        guard limits.allows(method: entry.method, compressedSize: entry.compressedSize, uncompressedSize: entry.uncompressedSize),
              entry.uncompressedSize <= remainingSize else { throw ZipError.tooLarge }
        remainingSize -= entry.uncompressedSize
        let contents = try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Data in
            let header = entry.localHeaderOffset
            guard header >= 0, header <= bytes.count - 30, bytes.zipUInt32(at: header) == ZipSignature.localHeader else {
                throw ZipError.damaged
            }
            // The local header's name and extra field may differ in length from the central directory's.
            let start = header + 30 + Int(bytes.zipUInt16(at: header + 26)) + Int(bytes.zipUInt16(at: header + 28))
            guard start <= bytes.count, entry.compressedSize <= bytes.count - start else { throw ZipError.damaged }
            let payload = UnsafeRawBufferPointer(rebasing: bytes[start..<(start + entry.compressedSize)])
            if entry.method == 0 {
                guard entry.compressedSize == entry.uncompressedSize else { throw ZipError.damaged }
                return copies ? Data(payload) : data[(data.startIndex + start)..<(data.startIndex + start + entry.compressedSize)]
            }
            return try ZipDeflate.decompress(payload, expectedSize: entry.uncompressedSize)
        }
        guard ZipCRC32.checksum(contents) == entry.crc32 else { throw ZipError.damaged }
        return contents
    }

    /// Forward slashes and no leading slash.
    static func normalized(_ path: String) -> String {
        // All at once: a crafted name can start with 65,000 of them, and taking them off one by one moves the rest each time.
        String(path.replacingOccurrences(of: "\\", with: "/").drop { $0 == "/" })
    }

    private static func name(in bytes: UnsafeRawBufferPointer, at start: Int, length: Int) -> String {
        normalized(String(decoding: UnsafeRawBufferPointer(rebasing: bytes[start..<(start + length)]), as: UTF8.self))
    }

    private static func centralDirectory(in bytes: UnsafeRawBufferPointer, limits: ZipLimits) throws -> [ZipEntry] {
        let count = bytes.count
        guard count >= 22 else { throw ZipError.notAZip }
        // The end-of-central-directory record closes the archive, before a comment of up to 64 KB.
        var end = -1
        var position = count - 22
        let lowest = max(0, count - 22 - 0xFFFF)
        while position >= lowest {
            if bytes.zipUInt32(at: position) == ZipSignature.endOfCentralDirectory {
                end = position
                break
            }
            position -= 1
        }
        guard end >= 0 else { throw ZipError.notAZip }
        let entryCount = Int(bytes.zipUInt16(at: end + 10))
        let directorySize = Int(bytes.zipUInt32(at: end + 12))
        let directoryOffset = Int(bytes.zipUInt32(at: end + 16))
        if entryCount == 0xFFFF || directorySize == 0xFFFF_FFFF || directoryOffset == 0xFFFF_FFFF {
            throw ZipError.unsupported
        }
        guard entryCount <= limits.entryCount else { throw ZipError.tooLarge }
        guard directoryOffset <= end, directorySize <= end - directoryOffset else { throw ZipError.damaged }
        guard end - directoryOffset <= limits.directorySize else { throw ZipError.tooLarge }

        var entries: [ZipEntry] = []
        entries.reserveCapacity(entryCount)
        var cursor = directoryOffset
        for _ in 0..<entryCount {
            guard cursor <= end - 46, bytes.zipUInt32(at: cursor) == ZipSignature.centralHeader else { throw ZipError.damaged }
            let compressedSize = bytes.zipUInt32(at: cursor + 20)
            let uncompressedSize = bytes.zipUInt32(at: cursor + 24)
            let localHeaderOffset = bytes.zipUInt32(at: cursor + 42)
            if compressedSize == 0xFFFF_FFFF || uncompressedSize == 0xFFFF_FFFF || localHeaderOffset == 0xFFFF_FFFF {
                throw ZipError.unsupported
            }
            let nameLength = Int(bytes.zipUInt16(at: cursor + 28))
            let extraLength = Int(bytes.zipUInt16(at: cursor + 30))
            let commentLength = Int(bytes.zipUInt16(at: cursor + 32))
            let nameStart = cursor + 46
            guard nameLength <= end - nameStart else { throw ZipError.damaged }
            entries.append(ZipEntry(path: name(in: bytes, at: nameStart, length: nameLength), method: bytes.zipUInt16(at: cursor + 10),
                                    flags: bytes.zipUInt16(at: cursor + 8), crc32: bytes.zipUInt32(at: cursor + 16),
                                    compressedSize: Int(compressedSize), uncompressedSize: Int(uncompressedSize),
                                    localHeaderOffset: Int(localHeaderOffset)))
            cursor = nameStart + nameLength + extraLength + commentLength
        }
        return entries
    }

    /// The entries found by walking the local headers from the start of the archive, for when its central directory is
    /// missing or broken. The walk stops at the first header that doesn't hold together, and at an entry whose sizes
    /// follow its data (there's no telling where that data ends). An entry cut short is still listed, so reading it
    /// reports the damage.
    private static func localHeaders(in bytes: UnsafeRawBufferPointer, limits: ZipLimits) -> [ZipEntry] {
        var entries: [ZipEntry] = []
        var offset = 0, names = 0
        while entries.count < limits.entryCount, names <= limits.directorySize, offset <= bytes.count - 30, bytes.zipUInt32(at: offset) == ZipSignature.localHeader {
            let flags = bytes.zipUInt16(at: offset + 6)
            let compressedSize = bytes.zipUInt32(at: offset + 18)
            let uncompressedSize = bytes.zipUInt32(at: offset + 22)
            let nameLength = Int(bytes.zipUInt16(at: offset + 26))
            let extraLength = Int(bytes.zipUInt16(at: offset + 28))
            let nameStart = offset + 30
            guard flags & 0x0008 == 0, compressedSize != 0xFFFF_FFFF, uncompressedSize != 0xFFFF_FFFF,
                  nameLength <= bytes.count - nameStart else { break }
            entries.append(ZipEntry(path: name(in: bytes, at: nameStart, length: nameLength), method: bytes.zipUInt16(at: offset + 8),
                                    flags: flags, crc32: bytes.zipUInt32(at: offset + 14), compressedSize: Int(compressedSize),
                                    uncompressedSize: Int(uncompressedSize), localHeaderOffset: offset))
            names += nameLength
            offset = nameStart + nameLength + extraLength + Int(compressedSize)
        }
        return entries
    }
}

extension UnsafeRawBufferPointer {
    func zipUInt16(at offset: Int) -> UInt16 {
        UInt16(littleEndian: loadUnaligned(fromByteOffset: offset, as: UInt16.self))
    }

    func zipUInt32(at offset: Int) -> UInt32 {
        UInt32(littleEndian: loadUnaligned(fromByteOffset: offset, as: UInt32.self))
    }
}
