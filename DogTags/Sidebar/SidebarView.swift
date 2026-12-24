import AppKit
import DogTagsKit
import SwiftUI

/// The sidebar: the layers on the side shown, topmost first, with a group's layers indented under it.
///
/// Rows are picked as in any list (⌘ and ⇧ add to the selection), hidden and locked layers included, and the
/// selection is the card's. Dragging rows up and down restacks them within their group, double-clicking a row or
/// pressing Return renames it, and Delete removes the selected layers.
struct SidebarView: View {
    let controller: DesignController
    @State private var model: SidebarModel

    init(controller: DesignController) {
        self.controller = controller
        _model = State(initialValue: SidebarModel(controller: controller))
    }

    var body: some View {
        let _ = controller.state.revision
        // Only what the list shows goes in, so a change it doesn't show (a layer dragged on the card) stops here.
        SidebarList(side: controller.currentSide, nodes: SidebarNode.nodes(for: controller.side.layers, asShown: controller.sideAsShown.layers, fields: controller.data.fields),
                    selectedIDs: controller.selectedLayerIDs, model: model)
            .equatable()
        #if DEBUG
            .onAppear { SidebarDemo.runIfRequested(model) }
        #endif
    }
}

/// The list itself, drawn from the layers' rows and the selection.
private struct SidebarList: View, Equatable {
    let side: SideKind
    let nodes: [SidebarNode]
    let selectedIDs: [LayerID]
    let model: SidebarModel
    @FocusState private var listIsFocused: Bool

    nonisolated static func == (lhs: SidebarList, rhs: SidebarList) -> Bool {
        lhs.side == rhs.side && lhs.nodes == rhs.nodes && lhs.selectedIDs == rhs.selectedIDs
    }

    private var controller: DesignController { model.controller }

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: selection) {
                Section(side.title) {
                    SidebarLayerRows(nodes: nodes, parentID: nil, model: model)
                }
            }
            .listStyle(.sidebar)
            .focused($listIsFocused)
            .contextMenu(forSelectionType: LayerID.self) { ids in
                menu(for: ids)
            } primaryAction: { ids in
                if ids.count == 1, let id = ids.first { model.beginRename(id) }
            }
            .onKeyPress(.return) {
                guard model.renamingID == nil, controller.selectedLayerIDs.count == 1 else { return .ignored }
                model.beginRename(controller.selectedLayerIDs[0])
                return .handled
            }
            .onDeleteCommand { controller.deleteSelection() }
            .onChange(of: selectedIDs) { _, ids in
                guard let target = model.reveal(ids) else { return }
                // Once any group around it has opened.
                DispatchQueue.main.async { proxy.scrollTo(target) }
            }
            .onChange(of: side) { model.renamingID = nil }
            // A name typed before Revert isn't given to the layer read back from the file, and the list takes the
            // keyboard back, as it does when Escape ends the rename.
            .onChange(of: controller.state.reloads) {
                guard model.renamingID != nil else { return }
                model.renamingID = nil
                model.listFocusRequest += 1
            }
            .onChange(of: model.listFocusRequest) { listIsFocused = true }
            .overlay {
                if nodes.isEmpty { emptyState }
            }
        }
    }

    /// The list's selection is the window's.
    private var selection: Binding<Set<LayerID>> {
        Binding(get: { Set(model.controller.selectedLayerIDs) }, set: { model.select($0) })
    }

    /// The menu for the rows clicked: the one row, or the selection when the row is part of it.
    @ViewBuilder
    private func menu(for ids: Set<LayerID>) -> some View {
        if !ids.isEmpty {
            let allHidden = model.all(ids, are: \.isHidden), allLocked = model.all(ids, are: \.isLocked)
            let ordered = SidebarModel.listOrder(of: controller.side.layers).filter(ids.contains)
            Button("Rename") { if let id = ids.first { model.beginRename(id) } }
                .disabled(ids.count != 1)
            Button("Duplicate") { model.duplicate(ids) }
            Divider()
            Button(allHidden ? "Show" : "Hide") { model.setHidden(!allHidden, ordered) }
            Button(allLocked ? "Unlock" : "Lock") { model.setLocked(!allLocked, ordered) }
            Divider()
            Button("Delete") { model.delete(ids) }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.3.layers.3d")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text("No layers yet. Drag a picture onto the card or use the Insert menu.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}
