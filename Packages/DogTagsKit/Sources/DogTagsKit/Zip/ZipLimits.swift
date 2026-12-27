import Foundation

/// What reading an archive may cost, so a crafted file (a zip bomb) can't run the Mac out of memory or time.
///
/// `ZipReader` refuses what goes past these limits, and `ZipWriter` never writes it, so whatever DogTags saves it can
/// open again.
struct ZipLimits: Equatable, Sendable {
    /// The most entries an archive may list.
    var entryCount: Int
    /// The most one entry may expand to, in bytes.
    var entrySize: Int
    /// The most all the entries read from one archive may expand to together, in bytes. Every read counts, so many
    /// entries pointing at the same data can't multiply it.
    var totalSize: Int
    /// The most a deflated entry may expand, as a multiple of its compressed size, once it expands past `ratioFloor`.
    var compressionRatio: Int
    /// Entries that expand to no more than this many bytes aren't held to the ratio: small files can't do much harm.
    var ratioFloor: Int
    /// The most the archive's list of its entries, or their names when it has none, may take up, in bytes.
    var directorySize = Int.max

    /// For badges: generous for pictures (a badge rarely holds more than a few megabytes), far short of what would hurt.
    static let standard = ZipLimits(entryCount: 20_000, entrySize: 512 << 20, totalSize: 1 << 30, compressionRatio: 200,
                                    ratioFloor: 1 << 20)

    /// Whether an entry stored with `method` (0 stored, 8 deflated) and these sizes is within the limits on its own.
    func allows(method: UInt16, compressedSize: Int, uncompressedSize: Int) -> Bool {
        guard compressedSize >= 0, uncompressedSize >= 0, uncompressedSize <= entrySize else { return false }
        guard method == 8, uncompressedSize > ratioFloor else { return true }
        return uncompressedSize <= compressedSize * compressionRatio
    }
}
