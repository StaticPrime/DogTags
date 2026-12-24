import DogTagsKit
import SwiftUI

/// The sidebar: a switch between the layers on the side shown and the badge's records, and the list chosen.
struct SidebarTabs: View {
    let controller: DesignController

    var body: some View {
        @Bindable var state = controller.state
        VStack(spacing: 0) {
            Picker("Show", selection: $state.sidebarTab) {
                ForEach(SidebarTab.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            switch state.sidebarTab {
            case .layers: SidebarView(controller: controller)
            case .records: RecordsPanel(controller: controller)
            }
        }
    }
}
