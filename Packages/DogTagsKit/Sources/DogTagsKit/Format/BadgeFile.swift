import Foundation

/// What a `.dogtags` file holds.
public struct BadgeFileContents: Sendable {
    public var design: BadgeDesign
    public var assets: AssetStore

    public init(design: BadgeDesign, assets: AssetStore) {
        self.design = design
        self.assets = assets
    }
}

public enum BadgeFileError: Error, LocalizedError, Equatable {
    /// Not a DogTags badge at all.
    case notABadge
    /// A badge, but damaged past reading.
    case damaged(String)

    public var errorDescription: String? {
        switch self {
        case .notABadge: "The file isn’t a DogTags badge."
        case let .damaged(detail): "The badge is damaged and can’t be opened. \(detail)"
        }
    }
}

/// The `.dogtags` file format.
///
/// PLACEHOLDER (format worker): the real format is a ZIP container holding `badge.json`, `assets/<id>` and
/// `preview.png`. Until it lands this reads and writes bare JSON, so the app can save and open.
public enum BadgeFile {
    public static let fileExtension = "dogtags"
    public static let typeIdentifier = "com.pugglesoft.dogtags.badge"

    public static func read(_ data: Data) throws -> BadgeFileContents {
        guard let design = try? JSONDecoder().decode(BadgeDesign.self, from: data) else { throw BadgeFileError.notABadge }
        return BadgeFileContents(design: design, assets: AssetStore())
    }

    public static func write(_ design: BadgeDesign, assets: AssetStore, includesPreview: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(design)
    }
}
