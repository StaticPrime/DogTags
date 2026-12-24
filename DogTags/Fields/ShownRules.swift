import DogTagsKit

extension DesignController {
    /// The side as the person on the card sees it: layers their record hides are marked hidden, like those hidden by hand. For
    /// finding what's on the card. Its text is that person's, so nothing from it goes back into the badge.
    var sideAsShown: CardSide { shownDesign[currentSide] }
}

/// What the layers list says of a layer that isn't on everyone's card.
nonisolated struct RuleMark: Equatable, Sendable {
    /// Whether its rule hides it for the person on the card.
    var hidesLayer: Bool
    /// When it shows, in words: "Shows when Type is “Visitor”".
    var sentence: String

    init?(_ layer: Layer, asShown shown: Layer, fields: [DataField]) {
        guard let rule = layer.rule, !rule.conditions.isEmpty || rule.hasUnknownParts else { return nil }
        hidesLayer = shown.isHidden && !layer.isHidden
        sentence = Self.sentence(for: rule, fields: fields)
    }

    static func sentence(for rule: VisibilityRule, fields: [DataField]) -> String {
        var parts = rule.conditions.map { condition in
            let field = fields.first { $0.id == condition.field }
            let start = "\(field?.name ?? "a missing field") \(InspectorRules.title(of: condition.test, for: field))"
            return condition.test.needsValue ? "\(start) “\(InspectorRules.shownValue(condition.value, for: field, test: condition.test))”" : start
        }
        if rule.hasUnknownParts { parts.append("something only a newer version of DogTags knows is true") }
        return "Shows when " + parts.joined(separator: rule.match == .all ? " and " : " or ")
    }
}
