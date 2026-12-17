import DogTagsKit
import SwiftUI

/// What a row in the layers list shows. Rows are redrawn only when this changes, so moving a layer on the card
/// doesn't redraw the list.
nonisolated struct SidebarRowInfo: Equatable, Sendable {
    var id: LayerID
    var name: String
    var kind: LayerKind
    var isHidden: Bool
    var isLocked: Bool
    /// What its small picture is made from, for images and shapes.
    var thumbnail: SidebarThumbnailKey?

    init(_ layer: Layer) {
        id = layer.id
        name = layer.name
        kind = layer.kind
        isHidden = layer.isHidden
        isLocked = layer.isLocked
        thumbnail = SidebarThumbnailKey(layer)
    }
}

/// A layer in the list, with a group's layers under it, topmost first.
nonisolated struct SidebarNode: Identifiable, Equatable, Sendable {
    var row: SidebarRowInfo
    /// Nil unless it's a group.
    var children: [SidebarNode]?

    var id: LayerID { row.id }

    /// The list for layers kept back to front.
    static func nodes(for layers: [Layer]) -> [SidebarNode] {
        layers.reversed().map { layer in
            SidebarNode(row: SidebarRowInfo(layer), children: layer.group.map { nodes(for: $0.layers) })
        }
    }
}

/// One level of the layers list, topmost first: a row for each layer, and a group's layers indented under it. Rows
/// dragged up or down restack the layers within the level.
struct SidebarLayerRows: View {
    let nodes: [SidebarNode]
    /// The group these rows are in; nil for the side's own layers.
    let parentID: LayerID?
    let model: SidebarModel
    /// Inside a hidden group, so drawn faded.
    var isInHiddenGroup = false

    var body: some View {
        // Read here, so opening or closing a group redraws the level.
        let expanded = model.expandedGroups
        ForEach(nodes) { node in
            if let children = node.children {
                DisclosureGroup(isExpanded: Binding(get: { expanded.contains(node.id) },
                                                    set: { model.setExpanded(node.id, $0) })) {
                    SidebarLayerRows(nodes: children, parentID: node.id, model: model,
                                     isInHiddenGroup: isInHiddenGroup || node.row.isHidden)
                } label: {
                    SidebarLayerRow(info: node.row, model: model, isInHiddenGroup: isInHiddenGroup).equatable()
                        .tag(node.id)
                }
            } else {
                SidebarLayerRow(info: node.row, model: model, isInHiddenGroup: isInHiddenGroup).equatable()
                    .tag(node.id)
            }
        }
        .onMove { source, destination in model.move(in: parentID, from: source, to: destination) }
    }
}

/// A layer's row: its picture or symbol, its name (typed over in place to rename it), and buttons to hide and lock
/// it, shown while the pointer is over the row or while they're on.
struct SidebarLayerRow: View, Equatable {
    let info: SidebarRowInfo
    let model: SidebarModel
    var isInHiddenGroup = false
    @State private var isHovered = false

    nonisolated static func == (lhs: SidebarLayerRow, rhs: SidebarLayerRow) -> Bool {
        lhs.info == rhs.info && lhs.isInHiddenGroup == rhs.isInHiddenGroup
    }

    var body: some View {
        let faded = info.isHidden || isInHiddenGroup
        let isRenaming = model.renamingID == info.id
        HStack(spacing: 4) {
            Label {
                if isRenaming {
                    SidebarNameField(id: info.id, name: info.name, model: model)
                } else {
                    Text(info.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } icon: {
                SidebarLayerIcon(info: info, controller: model.controller)
            }
            .opacity(faded ? 0.45 : 1)
            Spacer(minLength: 0)
            // Left out rather than made clear while they're off, so they take no room from the name.
            if info.isLocked || isHovered {
                toggle(isOn: info.isLocked, on: "lock.fill", off: "lock.open",
                       help: info.isLocked ? "Unlock Layer" : "Lock Layer") {
                    model.setLocked(!info.isLocked, [info.id])
                }
            }
            if info.isHidden || isHovered {
                toggle(isOn: info.isHidden, on: "eye.slash", off: "eye",
                       help: info.isHidden ? "Show Layer" : "Hide Layer") {
                    model.setHidden(!info.isHidden, [info.id])
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        // One element for VoiceOver, except while the name field is out.
        .accessibilityElement(children: isRenaming ? .contain : .combine)
        .accessibilityLabel(accessibilityName)
        // The buttons show only under the pointer, so they're offered as actions too.
        .accessibilityAction(named: info.isHidden ? "Show Layer" : "Hide Layer") { model.setHidden(!info.isHidden, [info.id]) }
        .accessibilityAction(named: info.isLocked ? "Unlock Layer" : "Lock Layer") { model.setLocked(!info.isLocked, [info.id]) }
        .accessibilityAction(named: "Rename") { model.beginRename(info.id) }
    }

    /// The eye or the lock, put in the row while the pointer is over it or while it's on.
    private func toggle(isOn: Bool, on: String, off: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: isOn ? on : off)
                .frame(width: 16)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityHidden(true)
    }

    private var accessibilityName: String {
        var parts = [info.name, info.kind.title]
        if info.isHidden { parts.append("hidden") }
        if info.isLocked { parts.append("locked") }
        return parts.joined(separator: ", ")
    }
}

/// The field a layer's name is typed into. Return keeps the new name, Escape puts back the old one, and clicking away
/// keeps what was typed.
private struct SidebarNameField: View {
    let id: LayerID
    let model: SidebarModel
    @State private var draft: String
    @FocusState private var isFocused: Bool

    init(id: LayerID, name: String, model: SidebarModel) {
        self.id = id
        self.model = model
        _draft = State(initialValue: name)
    }

    var body: some View {
        TextField("Name", text: $draft)
            .textFieldStyle(.plain)
            .labelsHidden()
            // Text colors of its own: the selected row it sits in would otherwise make the text white.
            .foregroundStyle(Color(nsColor: .textColor))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
            .focused($isFocused)
            .onSubmit { model.endRename(id, name: draft) }
            .onExitCommand { model.endRename(id, name: nil) }
            .onChange(of: isFocused) { _, focused in
                if !focused { model.endRename(id, name: draft, fromKeyboard: false) }
            }
            .onAppear {
                // After the row (and any context menu) settles, or the focus doesn't take.
                DispatchQueue.main.async { isFocused = true }
            }
            .accessibilityLabel("Layer name")
    }
}
