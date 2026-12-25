import DogTagsKit
import SwiftUI

/// Microtext: its words, the path they repeat along, their type and what's between them; and how they come out for the person on the card.
struct InspectorMicrotextSection: View {
    let target: InspectorTarget
    let microtexts: [MicrotextContent]
    /// The badge's fields, which the words can name.
    let fields: [DataField]
    let units: LengthUnit

    var body: some View {
        let target = target, paths = Set(microtexts.map(\.path))
        Section("Microtext") {
            // In one row, so that there's no empty one with several selected.
            VStack(alignment: .leading, spacing: 0) {
                InspectorTextField(title: "Words", value: target.shared { $0.microtext?.string }, isMultiline: true, fields: fields) { words in
                    target.edit("Change Microtext") { $0.microtext?.string = words }
                }
                if target.isSingle, let id = target.ids.first {
                    InspectorMicrotextStatus(controller: target.controller, id: id)
                }
            }
            InspectorPopUp(title: "Path", value: target.shared { $0.microtext?.path }, choices: MicrotextPath.allCases, label: \.title) { path in
                target.edit("Change Path") { $0.microtext?.path = path }
            }
            if paths.contains(.frame) {
                LengthField(title: "Corner radius", commonMillimeters: number("Change Corner Radius", key: "microtextCorner", \.cornerRadius, on: .frame), unit: units, range: 0...500)
            }
            if paths.contains(.wave) {
                LabeledContent("Waves") {
                    InspectorNumberField(title: "Waves", value: waves, step: 1, range: InspectorMicrotexts.waves, decimals: 0, fieldWidth: 48)
                }
            }
            if paths.contains(.lines) {
                LabeledContent("Line spacing") {
                    InspectorNumberField(title: "Line spacing", value: number("Change Line Spacing", key: "microtextLines", \.lineSpacing, on: .lines), suffix: "×", step: 0.1,
                                         range: 0.5...20, decimals: 2)
                }
            }
            InspectorTextField(title: "Separator", value: target.shared { $0.microtext?.separator }) { separator in
                target.edit("Change Separator") { $0.microtext?.separator = separator }
            }
            .help("What goes between one repeat of the words and the next: spaces count")
            InspectorFontRows(target: target, read: { $0.microtext?.font }, write: { layer, font in layer.microtext?.font = font })
            LabeledContent("Size") {
                InspectorNumberField(title: "Font size",
                                     value: target.number("Change Font Size", key: "microtextSize", read: { $0.microtext?.font.size },
                                                          write: { layer, size in layer.microtext?.font.size = size }),
                                     suffix: " pt", step: 0.5, range: InspectorMicrotexts.sizes, decimals: 1)
            }
            target.colorWell("Color", actionName: "Change Microtext Color", key: "microtextColor", read: { $0.microtext?.color },
                             write: { layer, color in layer.microtext?.color = color })
        }
    }

    /// A number of the microtext on one kind of path; the rest keeps its own.
    private func number(_ actionName: String, key: String, _ setting: WritableKeyPath<MicrotextContent, Double>, on path: MicrotextPath) -> Binding<Double?> {
        target.number(actionName, key: key,
                      read: { layer in layer.microtext.flatMap { $0.path == path ? $0[keyPath: setting] : nil } },
                      write: { layer, value in if layer.microtext?.path == path { layer.microtext?[keyPath: setting] = value } })
    }

    private var waves: Binding<Double?> {
        target.number("Change Waves", key: "microtextWaves", read: { layer in layer.microtext.flatMap { $0.path == .wave ? Double($0.waves) : nil } },
                      write: { layer, value in if layer.microtext?.path == .wave { layer.microtext?.waves = Int(value.rounded()) } })
    }
}

/// How microtext comes out for the person on the card: how often it repeats, or that some of it is left off. It follows the records, which the rest of the
/// inspector doesn't show.
struct InspectorMicrotextStatus: View {
    let controller: DesignController
    let id: LayerID

    var body: some View {
        let _ = controller.state.revision
        if let own = controller.side.layer(id: id)?.microtext, let layer = controller.sideAsShown.layer(id: id), let microtext = layer.microtext {
            let data = controller.data, person = data.usesFields(in: own.string) ? controller.shownRecord.map { data.title(of: $0) } : nil
            let note = InspectorMicrotexts.note(for: microtext, size: layer.placement.frame.size, name: person), stranger = InspectorPatterns.strangerNote(in: own.string, data: data)
            VStack(alignment: .leading, spacing: 6) {
                if let stranger { FieldNote(stranger, isProblem: true) }
                FieldNote(note.text, isProblem: note.isProblem)
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

enum InspectorMicrotexts {
    /// What may be typed.
    static let sizes: ClosedRange<Double> = 1...72
    static let waves = Double(MicrotextContent.waveLimits.lowerBound)...Double(MicrotextContent.waveLimits.upperBound)

    /// What there is to say about microtext as it's drawn, with a person's words in it. `name` is the person's, if anyone is on the card.
    static func note(for microtext: MicrotextContent, size: CGSize, name: String?) -> (text: String, isProblem: Bool) {
        let whose = name.map { " for \($0)" } ?? ""
        guard !microtext.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return ("There are no words\(whose), so nothing is drawn.", true) }
        let fit = CardRenderer.microtextFit(of: microtext, width: size.width, height: size.height)
        var text: String
        if fit.letters == 0 {
            // Either there's no room, or none of its characters can be drawn.
            if fit.leavesOutCharacters, !fit.isCut { return ("None of these characters can be drawn this small.", true) }
            return ("There’s no room for the words\(whose). Make the layer larger, or the type smaller.", true)
        } else if fit.isCut {
            text = "The words don’t fit\(whose), so the end is left off. Make the layer larger, or the type smaller."
        } else {
            text = fit.repeats == 1 ? "The words fit once\(whose)." : "The words repeat \(fit.repeats.formatted()) times\(whose)."
        }
        if fit.leavesOutCharacters { text += " Characters that can’t be drawn this small, such as emoji, are left out." }
        return (text, fit.isCut || fit.leavesOutCharacters)
    }
}
