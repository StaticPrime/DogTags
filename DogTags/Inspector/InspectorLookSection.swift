import DogTagsKit
import SwiftUI

/// The look of pictures, and of the places for people's: in color, gray or one ink, their contrast, and how far in from the edges they fade. For ghost images, mostly. The
/// pictures themselves aren't changed.
struct InspectorLookSection: View {
    let target: InspectorTarget
    let looks: [PictureLook]

    var body: some View {
        let target = target
        Section("Look") {
            InspectorPopUp(title: "Tone", value: target.shared { $0.look?.tone }, choices: PictureTone.allCases, label: \.title) { tone in
                target.edit("Change Tone") { $0.look?.tone = tone }
            }
            if looks.contains(where: { $0.tone == .tinted }) {
                target.colorWell("Ink", actionName: "Change Tint", key: "lookTint", read: { layer in layer.look.flatMap { $0.tone == .tinted ? $0.tint : nil } },
                                 write: { layer, color in if layer.look?.tone == .tinted { layer.look?.tint = color } })
            }
            percent("Contrast", \.contrast, range: -1...1)
            percent("Edge fade", \.edgeFade, range: 0...0.5)
                .help("How far in from its edges the picture fades away")
            HStack {
                if looks.contains(where: { !$0.isPlain }) {
                    Button("Reset Look") { InspectorLooks.reset(target) }
                        .help("Show the picture as it is again")
                }
                Spacer(minLength: 0)
                Button("Make Ghost") { InspectorLooks.makeGhost(target) }
                    .disabled(looks.allSatisfy { $0 == .ghost })
                    .help("Makes it a ghost image: faint, in one ink, and faded at the edges. Best for a second, smaller copy of a photo.")
            }
        }
    }

    private func percent(_ title: String, _ setting: WritableKeyPath<PictureLook, Double>, range: ClosedRange<Double>) -> InspectorPercentRow {
        InspectorPercentRow(title: title,
                            value: target.number("Change \(title.localizedCapitalized)", key: "look\(title)", read: { $0.look?[keyPath: setting] },
                                                 write: { layer, value in layer.look?[keyPath: setting] = value }),
                            start: looks[0][keyPath: setting], range: range, beginDrag: target.beginDrag, endEdit: target.endEdit)
    }
}

enum InspectorLooks {
    static func makeGhost(_ target: InspectorTarget) {
        target.edit("Make Ghost Image") { $0.makeGhost() }
    }

    static func reset(_ target: InspectorTarget) {
        target.edit("Reset Look") { $0.removeLook() }
    }
}
