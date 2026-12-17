import CryptoKit
import Foundation

/// The files a design keeps inside itself (pictures, so far), each stored once under the SHA-256 of its bytes.
public struct AssetStore: Equatable, Sendable {
    public private(set) var files: [AssetID: Data]

    public init(files: [AssetID: Data] = [:]) {
        self.files = files
    }

    public subscript(id: AssetID) -> Data? { files[id] }

    /// Keeps a file, returning its id. The same bytes added twice are kept once.
    @discardableResult
    public mutating func add(_ data: Data, fileExtension: String) -> AssetID {
        let id = Self.id(for: data, fileExtension: fileExtension)
        if files[id] == nil { files[id] = data }
        return id
    }

    /// Just the files in `used`: what's saved, so files no layer uses any more are dropped.
    public func keeping(_ used: Set<AssetID>) -> AssetStore {
        AssetStore(files: files.filter { used.contains($0.key) })
    }

    /// The id a file's bytes are kept under: their SHA-256 in lowercase hex, then the extension.
    public static func id(for data: Data, fileExtension: String) -> AssetID {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let ext = fileExtension.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return AssetID(rawValue: ext.isEmpty ? digest : "\(digest).\(ext)")
    }

    public var isEmpty: Bool { files.isEmpty }
}
