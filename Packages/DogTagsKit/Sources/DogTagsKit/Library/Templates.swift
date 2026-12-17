import Foundation

/// A ready-made design to start from.
public struct BadgeTemplate: Identifiable, Sendable {
    public var id: String
    public var name: String
    /// "Basics", "Workplace", "Events", "Schools", "Clubs"…
    public var category: String
    public var design: BadgeDesign
    public var assets: AssetStore

    public init(id: String, name: String, category: String, design: BadgeDesign, assets: AssetStore = AssetStore()) {
        self.id = id
        self.name = name
        self.category = category
        self.design = design
        self.assets = assets
    }
}

/// DogTags' own templates.
///
/// PLACEHOLDER (library worker): the real set of original templates lands with the library.
public enum BadgeTemplates {
    public static let blankLandscape = BadgeTemplate(id: "blank-landscape", name: "Blank", category: "Basics",
                                                     design: .blank(orientation: .landscape))
    public static let blankPortrait = BadgeTemplate(id: "blank-portrait", name: "Blank Portrait", category: "Basics",
                                                    design: .blank(orientation: .portrait))

    /// Every template, blanks first.
    public static var all: [BadgeTemplate] { [blankLandscape, blankPortrait] }

    public static func template(id: String) -> BadgeTemplate? { all.first { $0.id == id } }
}
