import DogTagsKit
import SwiftUI

/// The inspector: the selected layers' settings, or the card's when nothing is selected.
///
/// PLACEHOLDER (layer inspector worker).
struct InspectorView: View {
    let controller: DesignController

    var body: some View {
        let _ = controller.state.revision
        if controller.hasSelection {
            Form { Text("\(controller.selectedLayers.count) selected") }.formStyle(.grouped)
        } else {
            CardInspector(controller: controller)
        }
    }
}
