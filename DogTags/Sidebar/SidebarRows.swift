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
    /// For a layer that isn't on everyone's card, when it is.
    var rule: RuleMark?
    /// For a layer that isn't printed in color, what it's printed with.
    var printing: PrintMark?
    /// What its small picture is made from; nil for a layer that shows its symbol.
    var thumbnail: SidebarThumbnailKey?
    var symbolName: String

    /// `shown` is the same layer as the card shows it, for the person on it. `group` is what the groups around it are printed with.
    init(_ layer: Layer, asShown shown: Layer? = nil, fields: [DataField] = [], in group: PrintChannel = .color) {
        id = layer.id
        name = layer.name
        kind = layer.kind
        symbolName = layer.placeholder?.kind.symbolName ?? layer.pattern?.kind.symbolName ?? layer.kind.symbolName
        rule = RuleMark(layer, asShown: shown ?? layer, fields: fields)
        printing = PrintMark(layer, in: group)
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

    /// The list for layers kept back to front. `shown` is the same layers as the card shows them, for the person on it.
    static func nodes(for layers: [Layer], asShown shown: [Layer], fields: [DataField], in group: PrintChannel = .color) -> [SidebarNode] {
        // Showing a person changes what layers hold, not which there are.
        let shown = shown.count == layers.count ? shown : layers
        return zip(layers, shown).reversed().map { layer, shown in
            SidebarNode(row: SidebarRowInfo(layer, asShown: shown, fields: fields, in: group),
                        children: layer.group.map { nodes(for: $0.layers, asShown: shown.children, fields: fields, in: layer.channel.inGroup(group)) })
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

    private func isHidden(_ row: SidebarRowInfo) -> Bool { row.isHidden || row.rule?.hidesLayer == true }

    var body: some View {
        // Read here, so opening or closing a group redraws the level.
        let expanded = model.expandedGroups
        ForEach(nodes) { node in
            if let children = node.children {
                DisclosureGroup(isExpanded: Binding(get: { expanded.contains(node.id) },
                                                    set: { model.setExpanded(node.id, $0) })) {
                    SidebarLayerRows(nodes: children, parentID: node.id, model: model,
                                     isInHiddenGroup: isInHiddenGroup || isHidden(node.row))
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

/// A layer's row: its picture or symbol, its name (typed over in place to rename it), a mark when it isn't printed in color and
/// one when it isn't on everyone's card, and buttons to hide and lock it, shown while the pointer is over the row or while they're on.
///
/// A layer its rule hides for the person on the card is faded with its name in italics and its mark filled; one hidden by hand
/// has the eye.
struct SidebarLayerRow: View, Equatable {
    let info: SidebarRowInfo
    let model: SidebarModel
    var isInHiddenGroup = false
    @State private var isHovered = false

    nonisolated static func == (lhs: SidebarLayerRow, rhs: SidebarLayerRow) -> Bool {
        lhs.info == rhs.info && lhs.isInHiddenGroup == rhs.isInHiddenGroup
    }

    var body: some View {
        let isHiddenByRule = info.rule?.hidesLayer == true
        let faded = info.isHidden || isInHiddenGroup || isHiddenByRule
        let isRenaming = model.renamingID == info.id
        HStack(spacing: 4) {
            Label {
                if isRenaming {
                    SidebarNameField(id: info.id, name: info.name, model: model)
                } else {
                    Text(info.name)
                        .italic(isHiddenByRule)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } icon: {
                SidebarLayerIcon(info: info, controller: model.controller)
            }
            .opacity(faded ? 0.45 : 1)
            Spacer(minLength: 0)
            if let printing = info.printing {
                Image(systemName: printing.symbolName)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                    .help("\(printing.sentence).")
                    .accessibilityHidden(true)
            }
            if let rule = info.rule {
                Image(systemName: isHiddenByRule ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                    .help(isHiddenByRule ? "Hidden for the person on the card. \(rule.sentence)." : "\(rule.sentence).")
                    .accessibilityHidden(true)
            }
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
        if let printing = info.printing { parts.append(printing.sentence) }
        if let rule = info.rule {
            if rule.hidesLayer { parts.append("hidden for the person on the card") }
            parts.append(rule.sentence)
        }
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
