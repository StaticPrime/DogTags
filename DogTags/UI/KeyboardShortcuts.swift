import AppKit
import SwiftUI

/// Help ▸ Keyboard Shortcuts: the keys and gestures that work on the card, then every shortcut in the menu bar, menu by
/// menu. The menu shortcuts are read from the menus each time the panel opens, so the list is never out of date.
final class KeyboardShortcutsPanel: NSPanel {
    /// What a shortcut does, and its keys.
    struct Entry: Hashable {
        let title: String
        let keys: String
    }

    /// Shortcuts under a heading: a menu's, or the card's.
    struct Group: Identifiable {
        let title: String
        let entries: [Entry]
        var id: String { title }
    }

    /// The panel, once it's been opened.
    private(set) static var shared: KeyboardShortcutsPanel?

    /// Opens the panel (or brings it forward), with the menus' shortcuts as they are now.
    static func show() {
        let panel = shared ?? KeyboardShortcutsPanel()
        shared = panel
        panel.showGroups([onTheCard] + menuGroups(in: NSApp.mainMenu))
        if !panel.isVisible { panel.center() }
        panel.makeKeyAndOrderFront(nil)
    }

    private init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled, .closable],
                   backing: .buffered, defer: true)
        title = "Keyboard Shortcuts"
        isReleasedWhenClosed = false
    }

    private func showGroups(_ groups: [Group]) {
        contentViewController = NSHostingController(rootView: KeyboardShortcutsView(groups: groups) { [weak self] in self?.close() })
    }

    /// Escape closes the panel.
    override func cancelOperation(_ sender: Any?) {
        close()
    }

    // MARK: The card's keys and gestures

    /// What works on the card, which no menu shows.
    static let onTheCard = Group(title: "On the Card", entries: [
        Entry(title: "Nudge the selection 0.5 mm", keys: "Arrow Keys"),
        Entry(title: "Nudge it 5 mm", keys: "⇧ Arrow Keys"),
        Entry(title: "Duplicate while dragging", keys: "⌥ Drag"),
        Entry(title: "Constrain a drag", keys: "⇧ Drag"),
        Entry(title: "Drag without snapping", keys: "⌘ Drag"),
        Entry(title: "Edit text, or enter a group", keys: "Double-Click"),
        Entry(title: "Select the next layer", keys: "Tab"),
        Entry(title: "Edit the selected text", keys: "Return"),
        Entry(title: "Deselect", keys: "Esc"),
        Entry(title: "Go to the controls under the card", keys: "⌥Tab"),
        Entry(title: "Tilt the card, from its preview’s control", keys: "Arrow Keys"),
    ])

    // MARK: The menus' shortcuts

    /// A group for each menu in the menu bar that has shortcuts, in the menu bar's order. Items in submenus count as
    /// their menu's; the Services menu (other apps' commands) is left out.
    static func menuGroups(in menu: NSMenu?) -> [Group] {
        guard let menu else { return [] }
        return menu.items.compactMap { item in
            guard let submenu = item.submenu, !item.isHidden else { return nil }
            let entries = entries(in: submenu)
            return entries.isEmpty ? nil : Group(title: submenu.title.isEmpty ? item.title : submenu.title, entries: entries)
        }
    }

    /// Items macOS adds to the Edit menu for its own features. Their raw shortcuts aren't the ones the menu shows.
    private static let systemActions: Set<Selector> = [#selector(NSApplication.orderFrontCharacterPalette(_:)),
                                                        Selector(("startDictation:"))]

    private static func entries(in menu: NSMenu) -> [Entry] {
        menu.items.flatMap { item -> [Entry] in
            guard !item.isSeparatorItem, !item.isHidden else { return [] }
            if let action = item.action, systemActions.contains(action) { return [] }
            if let submenu = item.submenu { return submenu === NSApp.servicesMenu ? [] : entries(in: submenu) }
            guard let keys = keys(for: item) else { return [] }
            var title = item.title
            if title.hasSuffix("…") { title.removeLast() }
            return [Entry(title: title, keys: keys)]
        }
    }

    /// How a menu item's shortcut is written, modifiers first in the menus' order: "⇧⌘N". Nil when it has none.
    static func keys(for item: NSMenuItem) -> String? {
        let key = item.keyEquivalent
        guard !key.isEmpty else { return nil }
        var modifiers = item.keyEquivalentModifierMask
        let name: String
        if let special = specialKeys[key] {
            name = special
        } else {
            // An upper case letter means Shift, as it does in a menu.
            if key != key.lowercased() { modifiers.insert(.shift) }
            name = key.uppercased()
        }
        var keys = modifiers.contains(.function) ? "fn " : ""
        if modifiers.contains(.control) { keys += "⌃" }
        if modifiers.contains(.option) { keys += "⌥" }
        if modifiers.contains(.shift) { keys += "⇧" }
        if modifiers.contains(.command) { keys += "⌘" }
        return keys + name
    }

    /// Keys that aren't written as themselves.
    private static let specialKeys: [String: String] = {
        var names = ["\r": "↩", "\u{3}": "⌤", "\t": "⇥", "\u{19}": "⇤", "\u{1b}": "⎋", "\u{8}": "⌫", "\u{7f}": "⌫", " ": "Space"]
        let functionKeys: [(Int, String)] = [(NSUpArrowFunctionKey, "↑"), (NSDownArrowFunctionKey, "↓"), (NSLeftArrowFunctionKey, "←"),
                                             (NSRightArrowFunctionKey, "→"), (NSDeleteFunctionKey, "⌦"), (NSHomeFunctionKey, "↖"),
                                             (NSEndFunctionKey, "↘"), (NSPageUpFunctionKey, "⇞"), (NSPageDownFunctionKey, "⇟")]
        for (code, name) in functionKeys {
            if let scalar = Unicode.Scalar(code) { names[String(Character(scalar))] = name }
        }
        for number in 1...20 {
            if let scalar = Unicode.Scalar(NSF1FunctionKey + number - 1) { names[String(Character(scalar))] = "F\(number)" }
        }
        return names
    }()
}

/// The panel's contents: the groups in columns, and Done.
struct KeyboardShortcutsView: View {
    let groups: [KeyboardShortcutsPanel.Group]
    let close: () -> Void

    private static let columnCount = 3
    private static let columnWidth: CGFloat = 264
    private static let columnSpacing: CGFloat = 32

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                HStack(alignment: .top, spacing: Self.columnSpacing) {
                    ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                        VStack(alignment: .leading, spacing: 20) {
                            ForEach(column) { group in groupView(group) }
                        }
                        .frame(width: Self.columnWidth, alignment: .leading)
                    }
                }
                .padding(24)
            }
            Divider()
            HStack {
                Spacer()
                Button("Done", action: close)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: CGFloat(Self.columnCount) * Self.columnWidth + CGFloat(Self.columnCount - 1) * Self.columnSpacing + 48, height: 720)
    }

    private func groupView(_ group: KeyboardShortcutsPanel.Group) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(group.title)
                .font(.headline)
                .padding(.bottom, 2)
            ForEach(Array(group.entries.enumerated()), id: \.offset) { _, entry in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(entry.title)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(entry.keys)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                .font(.system(size: 13))
            }
        }
    }

    /// The groups split into columns in order, as evenly as their lengths allow.
    private var columns: [[KeyboardShortcutsPanel.Group]] {
        let heights = groups.map { $0.entries.count + 3 }
        let count = min(Self.columnCount, groups.count)
        guard count > 1 else { return [groups] }
        // Every way to cut the list into `count` runs is few enough to try: keep the one whose tallest run is shortest.
        var best: (cuts: [Int], tallest: Int)?
        func search(_ cuts: [Int], from start: Int) {
            if cuts.count == count - 1 {
                let bounds = [0] + cuts + [groups.count]
                let tallest = zip(bounds, bounds.dropFirst()).map { heights[$0..<$1].reduce(0, +) }.max() ?? 0
                if best == nil || tallest < best!.tallest { best = (cuts, tallest) }
                return
            }
            guard start < groups.count else { return }
            for cut in start..<groups.count { search(cuts + [cut], from: cut + 1) }
        }
        search([], from: 1)
        let bounds = [0] + (best?.cuts ?? []) + [groups.count]
        return zip(bounds, bounds.dropFirst()).map { Array(groups[$0..<$1]) }
    }
}
