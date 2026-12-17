import Foundation
import Testing
@testable import DogTagsKit

/// A repeatable stream of numbers for the ZIP and file-format tests.
struct ZipTestRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 11
    }

    /// A number in 0 ..< `bound`.
    mutating func below(_ bound: Int) -> Int {
        bound > 0 ? Int(next() % UInt64(bound)) : 0
    }

    mutating func bytes(_ count: Int) -> Data {
        Data((0..<count).map { _ in UInt8(truncatingIfNeeded: next()) })
    }
}

extension ZipLimits {
    /// No limits worth the name, for building archives that break the real ones.
    static let testUnlimited = ZipLimits(entryCount: 0xFFFF, entrySize: 1 << 40, totalSize: 1 << 40, compressionRatio: 1 << 20,
                                         ratioFloor: 1 << 40)
}

enum ZipTestArchive {
    /// Where the central directory starts.
    static func centralDirectoryOffset(in archive: Data) -> Int? {
        archive.withUnsafeBytes { bytes -> Int? in
            (0..<(bytes.count - 4)).first { bytes.zipUInt32(at: $0) == ZipSignature.centralHeader }
        }
    }
}

struct ZipTests {
    @Test func crc32MatchesKnownValues() {
        #expect(ZipCRC32.checksum(Data()) == 0)
        #expect(ZipCRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926)
        #expect(ZipCRC32.checksum(Data("The quick brown fox jumps over the lazy dog".utf8)) == 0x414F_A339)
        // Every length around the eight-byte fast path agrees with the byte-at-a-time definition.
        var random = ZipTestRandom(seed: 7)
        let bytes = random.bytes(40)
        for length in 0...bytes.count {
            let slice = bytes.prefix(length)
            var crc: UInt32 = 0xFFFF_FFFF
            for byte in slice {
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = crc & 1 != 0 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1 }
            }
            #expect(ZipCRC32.checksum(Data(slice)) == crc ^ 0xFFFF_FFFF)
        }
    }

    @Test func storedAndDeflatedEntriesRoundTrip() throws {
        let text = Data(String(repeating: "DogTags reads and writes badges. ", count: 500).utf8)
        var writer = ZipWriter()
        try writer.add("badge/deflated.json", text)
        try writer.add("badge/stored.json", text, compress: false)
        try writer.add("empty.txt", Data())
        try writer.add("naïve/ünïcode.txt", Data("é".utf8))
        let archive = try writer.finish()
        #expect(archive.count < text.count + 2000)

        let reader = try ZipReader(data: archive)
        #expect(!reader.isRecovered)
        #expect(reader.entries.map(\.path) == ["badge/deflated.json", "badge/stored.json", "empty.txt", "naïve/ünïcode.txt"])
        #expect(reader.entry("badge/deflated.json")?.method == 8)
        #expect(reader.entry("badge/stored.json")?.method == 0)
        #expect(try reader.read("badge/deflated.json") == text)
        #expect(try reader.read("badge/stored.json") == text)
        #expect(try reader.read("empty.txt") == Data())
        #expect(try reader.read("naïve/ünïcode.txt") == Data("é".utf8))
        #expect(try reader.read("missing.json") == nil)
    }

    @Test func largeEntriesRoundTrip() throws {
        var random = ZipTestRandom(seed: 42)
        var large = Data(capacity: 3_000_000)
        for row in 0..<50_000 {
            large.append(contentsOf: "{\"layer\": \(row + 1), \"x\": \(random.next() % 100_000)}\n".utf8)
        }
        let noise = random.bytes(300_000)
        var writer = ZipWriter()
        try writer.add("large.json", large)
        try writer.add("noise.bin", noise)
        let archive = try writer.finish()
        #expect(archive.count < large.count / 3 + noise.count + 10_000)
        let reader = try ZipReader(data: archive)
        #expect(try reader.read("large.json") == large)
        #expect(try reader.read("noise.bin") == noise)
    }

    @Test func incompressibleDataIsStored() throws {
        var random = ZipTestRandom(seed: 1)
        let noise = random.bytes(4096)
        var writer = ZipWriter()
        try writer.add("noise.bin", noise)
        let reader = try ZipReader(data: try writer.finish())
        #expect(reader.entry("noise.bin")?.method == 0)
        #expect(try reader.read("noise.bin") == noise)
    }

    @Test func dataDescriptorsUseTheCentralDirectory() throws {
        let text = Data(String(repeating: "streamed ", count: 2000).utf8)
        var writer = ZipWriter()
        try writer.add("deflated.txt", text, dataDescriptor: true)
        try writer.add("stored.txt", text, compress: false, dataDescriptor: true)
        let archive = try writer.finish()
        // The local headers hold no sizes or checksum.
        #expect(archive.withUnsafeBytes { $0.zipUInt32(at: 14) } == 0)
        #expect(archive.withUnsafeBytes { $0.zipUInt32(at: 18) } == 0)
        let reader = try ZipReader(data: archive)
        #expect((reader.entry("deflated.txt")?.flags ?? 0) & 0x08 != 0)
        #expect(try reader.read("deflated.txt") == text)
        #expect(try reader.read("stored.txt") == text)
    }

    @Test func archiveCommentsAndPrefixedNamesAreHandled() throws {
        var writer = ZipWriter()
        try writer.add("/assets\\logo.svg", Data("<svg/>".utf8))
        var archive = try writer.finish()
        // An archive comment after the end record.
        let comment = Data("written by a test".utf8)
        archive[archive.count - 2] = UInt8(comment.count)
        archive.append(comment)
        let reader = try ZipReader(data: archive)
        #expect(reader.entries.map(\.path) == ["assets/logo.svg"])
        #expect(reader.contains("ASSETS/Logo.SVG"))
        #expect(reader.contains("/assets/logo.svg"))
        #expect(try reader.read("assets/LOGO.svg") == Data("<svg/>".utf8))
    }

    @Test func rejectsWhatIsNotAZipArchive() {
        #expect(throws: ZipError.notAZip) { try ZipReader(data: Data()) }
        #expect(throws: ZipError.notAZip) { try ZipReader(data: Data("just some text, long enough to look at".utf8)) }
        var random = ZipTestRandom(seed: 3)
        #expect(throws: ZipError.notAZip) { try ZipReader(data: random.bytes(10_000)) }
    }

    @Test func detectsDamage() throws {
        let text = Data(String(repeating: "damage ", count: 1000).utf8)
        var writer = ZipWriter()
        try writer.add("a.txt", text)
        try writer.add("b.txt", text, compress: false)
        let archive = try writer.finish()

        // A flipped byte in the stored entry fails its checksum.
        let reader = try ZipReader(data: archive)
        let stored = try #require(reader.entry("b.txt"))
        var corrupted = archive
        corrupted[stored.localHeaderOffset + 30 + 5 + 10] ^= 0xFF
        #expect(throws: ZipError.damaged) { try ZipReader(data: corrupted).read("b.txt") }

        // Damaged compressed data.
        let deflated = try #require(reader.entry("a.txt"))
        var garbled = archive
        for offset in 0..<deflated.compressedSize / 2 { garbled[deflated.localHeaderOffset + 30 + 5 + offset] = 0xFF }
        #expect(throws: ZipError.damaged) { try ZipReader(data: garbled).read("a.txt") }
    }

    @Test func archivesCutShortAreRecoveredFromTheirLocalHeaders() throws {
        let first = Data(String(repeating: "first ", count: 500).utf8)
        let second = Data(String(repeating: "second ", count: 500).utf8)
        var writer = ZipWriter()
        try writer.add("first.txt", first)
        try writer.add("second.txt", second, compress: false)
        let archive = try writer.finish()
        let intact = try ZipReader(data: archive)
        let secondEntry = try #require(intact.entry("second.txt"))

        // Cut in the middle of the second entry: the central directory is gone, but the first entry reads.
        let cut = Data(archive.prefix(secondEntry.localHeaderOffset + 30 + 10 + 100))
        let reader = try ZipReader(data: cut)
        #expect(reader.isRecovered)
        #expect(reader.entries.map(\.path) == ["first.txt", "second.txt"])
        #expect(try reader.read("first.txt") == first)
        #expect(throws: ZipError.damaged) { try reader.read("second.txt") }

        // A broken central directory is passed over the same way.
        var broken = archive
        let directory = try #require(ZipTestArchive.centralDirectoryOffset(in: archive))
        broken[directory] = 0
        let repaired = try ZipReader(data: broken)
        #expect(repaired.isRecovered)
        #expect(try repaired.read("second.txt") == second)

        // Cut inside the first local header: nothing to recover.
        #expect(throws: ZipError.notAZip) { try ZipReader(data: Data(archive.prefix(20))) }
    }

    @Test func totalSizeLimitStopsZipBombs() throws {
        let zeros = Data(count: 10_000_000)
        var writer = ZipWriter(limits: .testUnlimited)
        try writer.add("zeros.bin", zeros)
        try writer.add("small.txt", Data("ok".utf8))
        let archive = try writer.finish()
        #expect(archive.count < 100_000)

        var limits = ZipLimits.testUnlimited
        limits.totalSize = 1_000_000
        let limited = try ZipReader(data: archive, limits: limits)
        #expect(try limited.read("small.txt") == Data("ok".utf8))
        #expect(throws: ZipError.tooLarge) { try limited.read("zeros.bin") }

        // Each read counts against the same budget.
        limits.totalSize = 15_000_000
        let budget = try ZipReader(data: archive, limits: limits)
        #expect(try budget.read("zeros.bin")?.count == 10_000_000)
        #expect(throws: ZipError.tooLarge) { try budget.read("zeros.bin") }
    }

    @Test func entrySizeAndRatioLimitsRefuseSuspiciousEntries() throws {
        let zeros = Data(count: 3_000_000)
        var writer = ZipWriter(limits: .testUnlimited)
        try writer.add("zeros.bin", zeros)
        try writer.add("text.txt", Data(String(repeating: "abc", count: 1000).utf8))
        let archive = try writer.finish()

        // Three megabytes of zeros deflate far past 200 to 1.
        let reader = try ZipReader(data: archive)
        #expect(reader.entry("zeros.bin")?.method == 8)
        #expect(throws: ZipError.tooLarge) { try reader.read("zeros.bin") }
        // Small entries aren't held to the ratio.
        #expect(try reader.read("text.txt")?.count == 3000)

        var limits = ZipLimits.testUnlimited
        limits.entrySize = 2_000_000
        #expect(throws: ZipError.tooLarge) { try ZipReader(data: archive, limits: limits).read("zeros.bin") }
    }

    @Test func entryCountLimitRefusesHugeDirectories() throws {
        var writer = ZipWriter()
        for index in 0..<30 { try writer.add("entry\(index).txt", Data("\(index)".utf8)) }
        let archive = try writer.finish()
        var limits = ZipLimits.standard
        limits.entryCount = 20
        #expect(throws: ZipError.tooLarge) { try ZipReader(data: archive, limits: limits) }
        #expect(try ZipReader(data: archive).entries.count == 30)
    }

    @Test func writerKeepsWithinTheLimits() throws {
        // What would deflate past the reader's ratio is stored, so it reads back.
        let zeros = Data(count: 3_000_000)
        var writer = ZipWriter()
        try writer.add("zeros.bin", zeros)
        let reader = try ZipReader(data: try writer.finish())
        #expect(reader.entry("zeros.bin")?.method == 0)
        #expect(try reader.read("zeros.bin") == zeros)

        var limits = ZipLimits.standard
        limits.entryCount = 2
        limits.entrySize = 100
        limits.totalSize = 150
        var limited = ZipWriter(limits: limits)
        #expect(throws: ZipError.tooLarge) { try limited.add("big.bin", Data(count: 101)) }
        try limited.add("a.bin", Data(count: 100))
        #expect(throws: ZipError.tooLarge) { try limited.add("b.bin", Data(count: 51)) }
        try limited.add("b.bin", Data(count: 50))
        #expect(throws: ZipError.tooLarge) { try limited.add("c.bin", Data()) }
    }

    @Test func lyingSizesAreRefusedWithoutExpanding() throws {
        let zeros = Data(count: 1_000_000)
        var writer = ZipWriter(limits: .testUnlimited)
        try writer.add("zeros.bin", zeros)
        var archive = try writer.finish()
        // Claim a much smaller uncompressed size in the central directory.
        let directory = try #require(ZipTestArchive.centralDirectoryOffset(in: archive))
        archive.replaceSubrange((directory + 24)..<(directory + 28), with: [0xE8, 0x03, 0x00, 0x00])
        #expect(throws: ZipError.damaged) { try ZipReader(data: archive).read("zeros.bin") }
    }

    @Test func encryptedEntriesAreUnsupported() throws {
        var writer = ZipWriter()
        try writer.add("secret.txt", Data("secret".utf8), compress: false)
        var archive = try writer.finish()
        let directory = try #require(ZipTestArchive.centralDirectoryOffset(in: archive))
        archive[directory + 8] |= 1
        #expect(throws: ZipError.unsupported) { try ZipReader(data: archive).read("secret.txt") }
    }

    /// Damaged archives either read or throw a `ZipError`; they never crash.
    @Test func damagedArchivesNeverCrash() throws {
        var random = ZipTestRandom(seed: 2026)
        var writer = ZipWriter()
        try writer.add("text.txt", Data(String(repeating: "Full Name, Job Title. ", count: 300).utf8))
        try writer.add("noise.bin", random.bytes(2000), compress: false)
        try writer.add("more.txt", Data(String(repeating: "Organization Name ", count: 200).utf8), dataDescriptor: true)
        let original = try writer.finish()
        var reads = 0
        for iteration in 0..<600 {
            var damaged = original
            for _ in 0..<(1 + random.below(8)) {
                damaged[random.below(damaged.count)] = UInt8(truncatingIfNeeded: random.next())
            }
            if iteration % 3 == 0 { damaged = Data(damaged.prefix(random.below(damaged.count))) }
            guard let reader = try? ZipReader(data: damaged) else { continue }
            for entry in reader.entries {
                do {
                    _ = try reader.read(entry)
                    reads += 1
                } catch is ZipError {
                    continue
                }
            }
        }
        // Most damage leaves some entries readable.
        #expect(reads > 300)
    }
}
