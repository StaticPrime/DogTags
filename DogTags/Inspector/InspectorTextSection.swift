import AppKit
import DogTagsKit
import SwiftUI

/// The text of text layers: the words, the font, color and alignment, fitting the box, spacing, case, underline and
/// an outline.
struct InspectorTextSection: View {
    let target: InspectorTarget
    let texts: [TextContent]

    var body: some View {
        let target = target
        let family = target.shared { $0.text?.font.family }
        Section("Text") {
            InspectorTextField(title: "Text", value: target.shared { $0.text?.string }, isMultiline: true) { string in
                target.edit("Change Text") { $0.text?.string = string }
            }
            .labelsHidden()
            InspectorFontFamilyPicker(family: family, ids: target.ids) { family in
                target.edit("Change Font") { layer in
                    guard var text = layer.text else { return }
                    text.font = FontSpec(name: InspectorFonts.member(of: family, like: text.font.name) ?? text.font.name,
                                         family: family, size: text.font.size)
                    layer.text = text
                }
            }
            .equatable()
            if let family {
                typefacePicker(family)
            }
            LabeledContent("Size") {
                InspectorNumberField(title: "Font size",
                                     value: target.number("Change Font Size", key: "fontSize", read: { $0.text?.font.size },
                                                          write: { layer, size in layer.text?.font.size = size }),
                                     suffix: " pt", step: 1, range: 1...999, decimals: 1)
            }
            ColorPicker("Color", selection: target.color("Change Text Color", key: "textColor", read: { $0.text?.color },
                                                         write: { layer, color in layer.text?.color = color }),
                        supportsOpacity: true)
            alignmentPickers
            fitRows
            spacingRows
            InspectorPopUp(title: "Case", value: target.shared { $0.text?.textCase }, choices: TextCase.allCases,
                           label: \.title) { textCase in
                target.edit("Change Case") { $0.text?.textCase = textCase }
            }
            InspectorToggle(title: "Underline", values: texts.map(\.isUnderlined)) { on in
                target.edit(on ? "Underline" : "Remove Underline") { $0.text?.isUnderlined = on }
            }
            outlineRows
        }
    }

    private func typefacePicker(_ family: String) -> some View {
        let target = target
        let members = InspectorFonts.members(of: family)
        let name = target.shared { $0.text?.font.name }
        var names = members.map(\.name)
        if let name, !names.contains(name) { names.insert(name, at: 0) }
        return InspectorPopUp(title: "Typeface", value: name, choices: names,
                              label: { name in members.first { $0.name == name }?.face ?? name }) { name in
            target.edit("Change Font") { $0.text?.font.name = name }
        }
    }

    @ViewBuilder private var alignmentPickers: some View {
        let target = target
        Picker("Alignment", selection: Binding(get: { target.shared { $0.text?.alignment } },
                                               set: { alignment in
                                                   guard let alignment else { return }
                                                   target.edit("Change Alignment") { $0.text?.alignment = alignment }
                                               })) {
            ForEach(DogTagsKit.TextAlignment.allCases, id: \.self) { alignment in
                Image(systemName: Self.symbol(for: alignment))
                    .accessibilityLabel(Self.title(for: alignment))
                    .help(Self.title(for: alignment))
                    .tag(DogTagsKit.TextAlignment?.some(alignment))
            }
        }
        .pickerStyle(.segmented)
        Picker("Vertical", selection: Binding(get: { target.shared { $0.text?.verticalAlignment } },
                                              set: { alignment in
                                                  guard let alignment else { return }
                                                  target.edit("Change Vertical Alignment") { $0.text?.verticalAlignment = alignment }
                                              })) {
            ForEach(DogTagsKit.VerticalAlignment.allCases, id: \.self) { alignment in
                Image(systemName: Self.symbol(for: alignment))
                    .accessibilityLabel(Self.title(for: alignment))
                    .help(Self.title(for: alignment))
                    .tag(DogTagsKit.VerticalAlignment?.some(alignment))
            }
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder private var fitRows: some View {
        let target = target
        InspectorToggle(title: "Shrink to fit", values: texts.map { $0.fit == .shrinkToFit }) { on in
            target.edit("Change Text Fit") { $0.text?.fit = on ? .shrinkToFit : .none }
        }
        if texts.contains(where: { $0.fit == .shrinkToFit }) {
            LabeledContent("Minimum size") {
                InspectorNumberField(title: "Minimum size",
                                     value: target.number("Change Minimum Size", key: "minimumFontSize",
                                                          read: { $0.text?.fit == .shrinkToFit ? $0.text?.minimumFontSize : nil },
                                                          write: { layer, size in
                                                              if layer.text?.fit == .shrinkToFit { layer.text?.minimumFontSize = size }
                                                          }),
                                     suffix: " pt", step: 1, range: 1...999, decimals: 1)
            }
        }
    }

    @ViewBuilder private var spacingRows: some View {
        let target = target
        LabeledContent("Line spacing") {
            InspectorNumberField(title: "Line spacing",
                                 value: target.number("Change Line Spacing", key: "lineSpacing", read: { $0.text?.lineSpacing },
                                                      write: { layer, spacing in layer.text?.lineSpacing = spacing }),
                                 suffix: "×", step: 0.1, range: 0.5...5, decimals: 2)
        }
        LabeledContent("Letter spacing") {
            InspectorNumberField(title: "Letter spacing",
                                 value: target.number("Change Letter Spacing", key: "letterSpacing", read: { $0.text?.letterSpacing },
                                                      write: { layer, spacing in layer.text?.letterSpacing = spacing }),
                                 suffix: " pt", step: 0.1, range: -20...100, decimals: 2)
        }
    }

    @ViewBuilder private var outlineRows: some View {
        let target = target
        InspectorToggle(title: "Outline", values: texts.map { $0.outline != nil }) { on in
            target.edit(on ? "Add Outline" : "Remove Outline") { layer in
                guard var text = layer.text else { return }
                text.outline = on ? text.outline ?? Stroke(color: Self.outlineColor(for: text.color), width: 1) : nil
                layer.text = text
            }
        }
        if texts.contains(where: { $0.outline != nil }) {
            ColorPicker("Outline color",
                        selection: target.color("Change Outline", key: "outlineColor", read: { $0.text?.outline?.color },
                                                write: { layer, color in layer.text?.outline?.color = color }),
                        supportsOpacity: true)
            LabeledContent("Outline width") {
                InspectorNumberField(title: "Outline width",
                                     value: target.number("Change Outline", key: "outlineWidth", read: { $0.text?.outline?.width },
                                                          write: { layer, width in layer.text?.outline?.width = width }),
                                     suffix: " pt", step: 0.25, range: 0...50, decimals: 2)
            }
        }
    }

    /// A new outline's color: white around dark letters, black around light ones.
    private static func outlineColor(for color: RGBAColor) -> RGBAColor {
        0.299 * color.red + 0.587 * color.green + 0.114 * color.blue < 0.5 ? .white : .black
    }

    // MARK: Alignment symbols

    private static func symbol(for alignment: DogTagsKit.TextAlignment) -> String {
        switch alignment {
        case .left: "text.alignleft"
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        case .justified: "text.justify"
        }
    }

    private static func title(for alignment: DogTagsKit.TextAlignment) -> String {
        switch alignment {
        case .left: "Align Left"
        case .center: "Center"
        case .right: "Align Right"
        case .justified: "Justify"
        }
    }

    private static func symbol(for alignment: DogTagsKit.VerticalAlignment) -> String {
        switch alignment {
        case .top: "align.vertical.top"
        case .middle: "align.vertical.center"
        case .bottom: "align.vertical.bottom"
        }
    }

    private static func title(for alignment: DogTagsKit.VerticalAlignment) -> String {
        switch alignment {
        case .top: "Top"
        case .middle: "Middle"
        case .bottom: "Bottom"
        }
    }
}

/// The font family pop-up. It lists every family on this Mac, so it's only drawn again when the family or the
/// selection changes.
struct InspectorFontFamilyPicker: View, Equatable {
    /// Nil when the selected layers use different families.
    let family: String?
    /// The layers it changes, so a new selection draws it again with a new `set`.
    let ids: [LayerID]
    let set: @MainActor (String) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.family == rhs.family && lhs.ids == rhs.ids
    }

    var body: some View {
        let family = family, set = set
        let families = InspectorFonts.families
        Picker("Font", selection: Binding(get: { family }, set: { if let new = $0, new != family { set(new) } })) {
            if family == nil { Text("Mixed").tag(String?.none) }
            if let family, !families.contains(family) {
                Text("\(family) (Missing)").tag(String?.some(family))
            }
            ForEach(families, id: \.self) { name in
                Text(name).tag(String?.some(name))
            }
        }
    }
}

/// The fonts on this Mac, as the font pop-ups list them.
enum InspectorFonts {
    /// A typeface in a family: its PostScript name ("HelveticaNeue-Bold"), the name of its face ("Bold"), its weight
    /// as the font manager gives it (5 is regular, 9 bold) and whether it slants.
    struct Member: Hashable {
        let name: String
        let face: String
        let weight: Int
        let isItalic: Bool
    }

    /// Every font family on this Mac, in alphabetical order, less the system's hidden ones.
    static let families: [String] = NSFontManager.shared.availableFontFamilies
        .filter { !$0.hasPrefix(".") }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    private static var membersByFamily: [String: [Member]] = [:]

    /// The typefaces of a family, as the family lists them (regular first, usually). Empty if it isn't on this Mac.
    static func members(of family: String) -> [Member] {
        if let members = membersByFamily[family] { return members }
        let members = (NSFontManager.shared.availableMembers(ofFontFamily: family) ?? []).compactMap { member -> Member? in
            guard member.count >= 4, let name = member[0] as? String, let face = member[1] as? String,
                  let weight = member[2] as? Int, let traits = member[3] as? UInt else { return nil }
            return Member(name: name, face: face, weight: weight,
                          isItalic: NSFontTraitMask(rawValue: traits).contains(.italicFontMask))
        }
        membersByFamily[family] = members
        return members
    }

    /// The typeface in `family` closest to the font named `name`: the same face if the family has one by that name
    /// ("Bold"), otherwise the same slant and the nearest weight. Nil if the family isn't on this Mac.
    static func member(of family: String, like name: String) -> String? {
        let candidates = members(of: family)
        guard !candidates.isEmpty else { return nil }
        let manager = NSFontManager.shared
        let font = NSFont(name: name, size: 12)
        let currentFace = font.flatMap { font in members(of: font.familyName ?? "").first { $0.name == font.fontName }?.face }
        if let currentFace, let same = candidates.first(where: { $0.face == currentFace }) { return same.name }
        let isItalic = font.map { manager.traits(of: $0).contains(.italicFontMask) } ?? false
        let weight = font.map { manager.weight(of: $0) } ?? 5
        func distance(_ member: Member) -> Int { (member.isItalic == isItalic ? 0 : 100) + abs(member.weight - weight) }
        return candidates.min { distance($0) < distance($1) }?.name
    }
}
