import Foundation

/// A ready-made design to start from.
public struct BadgeTemplate: Identifiable, Sendable {
    /// A name for the template that never changes, such as "employee-id".
    public var id: String
    /// The name shown when choosing a template.
    public var name: String
    /// One of `BadgeTemplates.categories`: "Basics", "Workplace", "Events", "Education" or "Clubs".
    public var category: String
    /// The design a new badge starts with.
    public var design: BadgeDesign
    /// The pictures the design uses. DogTags' own templates have none.
    public var assets: AssetStore

    /// Makes a template.
    public init(id: String, name: String, category: String, design: BadgeDesign, assets: AssetStore = AssetStore()) {
        self.id = id
        self.name = name
        self.category = category
        self.design = design
        self.assets = assets
    }

    /// The design as it looks for someone, for picturing the template: its fields hold their own names, and the like.
    public var preview: BadgeDesign { design.merged(with: design.data.exampleRecord()) }
}

/// DogTags' own templates, all original and drawn from shapes, gradients and text. What differs from person to person (a
/// name, a title, a photo, an ID number) is a field, so a new badge is ready for records; what the organization fills in
/// once ("Organization Name", "Street Address") is wording to replace. ID numbers are pure black on the resin black panel,
/// and text keeps inside the safe margin.
public enum BadgeTemplates {
    /// An empty landscape CR80 card.
    public static let blankLandscape = BadgeTemplate(id: "blank-landscape", name: "Blank", category: "Basics",
                                                     design: .blank(orientation: .landscape))
    /// An empty portrait CR80 card.
    public static let blankPortrait = BadgeTemplate(id: "blank-portrait", name: "Blank Portrait", category: "Basics",
                                                    design: .blank(orientation: .portrait))

    /// The categories templates are grouped in, in the order they're shown.
    public static let categories = ["Basics", "Workplace", "Events", "Education", "Clubs"]

    /// Every template, blanks first, then by category.
    public static let all: [BadgeTemplate] = [
        blankLandscape, blankPortrait,
        employeeID(), secureStaff(), visitorPass(), contractor(),
        eventBadge(), conferenceSpeaker(), volunteer(), backstagePass(),
        studentID(), libraryCard(),
        membershipCard(), seasonPass(),
    ]

    /// The template with this id, if there is one.
    public static func template(id: String) -> BadgeTemplate? { all.first { $0.id == id } }
}
