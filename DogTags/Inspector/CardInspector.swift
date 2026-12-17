import DogTagsKit
import SwiftUI

/// The inspector when nothing is selected: the card's size, sides, background and zones.
///
/// PLACEHOLDER (panels worker).
struct CardInspector: View {
    let controller: DesignController

    var body: some View {
        let _ = controller.state.revision
        Form { LabeledContent("Card", value: controller.design.stock.name) }.formStyle(.grouped)
    }
}
