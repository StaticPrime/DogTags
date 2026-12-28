import DogTagsKit
import SwiftUI

/// The contact card a barcode holds: what each line of it says, with fields for what's each person's own, and how large the code has to print.
struct InspectorContactSection: View {
    let target: InspectorTarget
    /// The badge's fields, which its lines can name.
    let fields: [DataField]
    let units: LengthUnit

    var body: some View {
        let target = target
        Section("Contact Card") {
            ForEach(ContactCard.Part.allCases, id: \.self) { part in
                InspectorTextField(title: part.title, value: target.shared { $0.barcode?.contact?[part] }, isMultiline: part.isMultiline, fields: fields, hasMenuBeside: true) { words in
                    target.edit("Change Contact Card") { $0.barcode?.contact?[part] = words }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                if target.isSingle, let id = target.ids.first { InspectorContactSize(controller: target.controller, id: id, units: units) }
                FieldNote("What somebody doesn’t have is left out of theirs. Anybody who scans the code can read all of it, and it can’t be changed once it’s printed.")
            }
        }
    }
}

/// How large the code has to print to scan, for the person on the card, or the first. It follows the records, which the rest of the inspector doesn't show.
private struct InspectorContactSize: View {
    let controller: DesignController
    let id: LayerID
    let units: LengthUnit

    var body: some View {
        let _ = controller.state.revision, data = controller.data
        if let barcode = controller.side.layer(id: id)?.barcode, barcode.contact != nil,
           let size = InspectorBarcodeNotes.leastSize(of: data.barcode(barcode, for: controller.shownRecord ?? data.records.first ?? data.exampleRecord()), units: units) {
            FieldNote(size)
        }
    }
}
