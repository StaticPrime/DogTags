import DogTagsKit
import SwiftUI

/// PLACEHOLDER (records worker): the badge's records in the sidebar.
struct RecordsPanel: View {
    let controller: DesignController

    var body: some View {
        let _ = controller.state.revision
        List(controller.data.records) { Text(controller.data.title(of: $0)) }
            .listStyle(.sidebar)
    }
}
