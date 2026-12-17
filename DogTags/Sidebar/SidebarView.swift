import DogTagsKit
import SwiftUI

/// The sidebar: the layers on the side shown.
///
/// PLACEHOLDER (panels worker).
struct SidebarView: View {
    let controller: DesignController

    var body: some View {
        let _ = controller.state.revision
        List(controller.side.layers.reversed()) { layer in
            Label(layer.name, systemImage: layer.kind.symbolName)
        }
    }
}
