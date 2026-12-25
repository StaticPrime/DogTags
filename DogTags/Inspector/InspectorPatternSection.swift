import DogTagsKit
import SwiftUI

/// Patterns: which kind, what they're drawn in, and how fine, deep and close their lines are. It shows only the settings that change
/// the kinds selected.
struct InspectorPatternSection: View {
    let target: InspectorTarget
    let patterns: [PatternContent]
    /// The badge's fields, which small words can name.
    let fields: [DataField]
    let units: LengthUnit

    var body: some View {
        let target = target, kinds = patterns.map(\.kind)
        Section("Pattern") {
            InspectorPopUp(title: "Pattern", value: target.shared { $0.pattern?.kind }, choices: PatternKind.allCases, label: \.title) { kind in
                InspectorPatterns.setKind(kind, of: target)
            }
            if kinds.contains(where: \.hasWords) {
                InspectorTextField(title: "Words", value: target.shared { layer in layer.pattern.flatMap { $0.kind.hasWords ? $0.string : nil } }, allowsEmpty: false,
                                   fields: fields) { words in
                    target.edit("Change Words") { if $0.pattern?.kind.hasWords == true { $0.pattern?.string = words } }
                }
                if let stranger = patterns.lazy.filter(\.kind.hasWords).compactMap({ InspectorPatterns.strangerNote(in: $0.string, data: BadgeData(fields: fields)) }).first {
                    FieldNote(stranger, isProblem: true)
                }
            }
            FillEditor(title: "Ink", commonFill: target.fill("Change Ink", key: "ink", read: { $0.pattern?.ink }, write: { layer, ink in layer.pattern?.ink = ink }),
                       allowsNone: false, endEdit: target.endEdit, beginDrag: target.beginDrag)
            if kinds.contains(where: \.usesLineWidth) {
                let title = kinds.allSatisfy { $0 == .copyMark } ? "Dot size" : "Line width"
                LabeledContent(title) {
                    InspectorNumberField(title: title, value: number("Change Line Width", key: "patternLineWidth", \.lineWidth, if: \.usesLineWidth), suffix: " pt", step: 0.05,
                                         range: InspectorPatterns.lineWidths, decimals: 2)
                }
            }
            LengthField(title: "Spacing", commonMillimeters: number("Change Spacing", key: "patternSpacing", \.spacing, if: \.usesSpacing), unit: units,
                        range: InspectorPatterns.spacings, isFine: true)
                .help("How far apart the lines are, or the rows of words or dots")
            if kinds.contains(where: \.usesDepth) {
                InspectorPercentRow(title: "Depth", value: number("Change Depth", key: "patternDepth", \.depth, if: \.usesDepth), start: patterns[0].depth,
                                    beginDrag: target.beginDrag, endEdit: target.endEdit)
                    .help("How far the lines swing")
            }
            if kinds.contains(where: \.usesRepeats) {
                let title = InspectorPatterns.repeatsTitle(kinds.filter(\.usesRepeats))
                LabeledContent(title) { InspectorNumberField(title: title, value: repeats(title), step: 1, range: InspectorPatterns.repeats, decimals: 0, fieldWidth: 48) }
            }
            if kinds.contains(where: \.usesAngle) {
                InspectorAngleRow(title: "Angle", dialTitle: "Pattern angle", degrees: number("Change Angle", key: "patternAngle", \.angle, if: \.usesAngle),
                                  beginDrag: target.beginDrag, endEdit: target.endEdit)
            }
            if kinds.contains(where: \.usesSeed) {
                InspectorVariationRow(number: variation) { InspectorPatterns.chooseAnotherVariation(of: target) }
            }
            if kinds.contains(.copyMark) { FieldNote(InspectorPatterns.copyMarkNote) }
        }
    }

    /// A number of the patterns whose kinds use it; the others keep theirs.
    private func number(_ actionName: String, key: String, _ setting: WritableKeyPath<PatternContent, Double>, if uses: KeyPath<PatternKind, Bool>) -> Binding<Double?> {
        target.number(actionName, key: key,
                      read: { layer in layer.pattern.flatMap { $0.kind[keyPath: uses] ? $0[keyPath: setting] : nil } },
                      write: { layer, value in if layer.pattern?.kind[keyPath: uses] == true { layer.pattern?[keyPath: setting] = value } })
    }

    private func repeats(_ title: String) -> Binding<Double?> {
        target.number("Change \(title)", key: "patternRepeats", read: { layer in layer.pattern.flatMap { $0.kind.usesRepeats ? Double($0.repeats) : nil } },
                      write: { layer, value in if layer.pattern?.kind.usesRepeats == true { layer.pattern?.repeats = Int(value.rounded()) } })
    }

    private var variation: Binding<Double?> {
        target.number("Change Variation", key: "patternSeed", read: { layer in layer.pattern.flatMap { $0.kind.usesSeed ? Double($0.seed) : nil } },
                      write: { layer, value in
                          guard layer.pattern?.kind.usesSeed == true, let seed = InspectorVariations.seed(value) else { return }
                          layer.pattern?.seed = seed
                      })
    }
}

enum InspectorPatterns {
    /// What may be typed: a line's width in points, and the spacing in millimeters.
    static let lineWidths: ClosedRange<Double> = 0.05...20, spacings: ClosedRange<Double> = 0.1...100
    static let repeats = Double(PatternContent.repeatLimits.lowerBound)...Double(PatternContent.repeatLimits.upperBound)

    static let copyMarkNote = "On screen this looks like an even tint until you zoom in. Some copiers bring out the words, and others don’t."

    /// Words in braces that name no field are drawn as they stand, which is hardly what's wanted. Nil when they all name one.
    static func strangerNote(in words: String, data: BadgeData) -> String? {
        FieldTokens.tokens(in: words).map(\.name).first { data.field(named: $0) == nil }.map { "There’s no field called “\($0)”, so its name is drawn as it’s typed." }
    }

    /// What goes round and round in these kinds.
    static func repeatsTitle(_ kinds: [PatternKind]) -> String {
        guard let first = kinds.first, kinds.allSatisfy({ $0 == first }) else { return "Repeats" }
        return switch first {
        case .rosette: "Petals"
        case .ribbon, .frame: "Loops"
        case .fineLines, .rays, .words, .copyMark: "Waves"
        }
    }

    /// Makes patterns another kind. One that still has the name it started with gets the new kind's, and so do the settings that are still the
    /// old kind's usual ones. How many petals or waves there are always starts afresh, and so does all of the size of lines, words and
    /// dots between kinds that have such different ones.
    static func setKind(_ kind: PatternKind, of target: InspectorTarget) {
        target.edit("Change Pattern") { layer in
            guard var pattern = layer.pattern, pattern.kind != kind else { return }
            let old = PatternContent(kind: pattern.kind), new = PatternContent(kind: kind), isLike = !old.kind.hasWords && !kind.hasWords
            if !isLike || pattern.lineWidth == old.lineWidth { pattern.lineWidth = new.lineWidth }
            if !isLike || pattern.spacing == old.spacing { pattern.spacing = new.spacing }
            if !isLike || pattern.angle == old.angle { pattern.angle = new.angle }
            if pattern.string == old.string || pattern.string.isEmpty { pattern.string = new.string }
            pattern.repeats = new.repeats
            if layer.name == old.kind.title { layer.name = kind.title }
            pattern.kind = kind
            layer.pattern = pattern
        }
    }

    /// The next variation of each, which leaves ones that match matching.
    static func chooseAnotherVariation(of target: InspectorTarget) {
        target.edit("Another Variation") { layer in
            guard let pattern = layer.pattern, pattern.kind.usesSeed else { return }
            layer.pattern?.seed = InspectorVariations.next(after: pattern.seed)
        }
    }
}
