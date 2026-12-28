import AppKit
import DogTagsKit
import SwiftUI

/// A field an Insert Field menu offers, and for a date, the ways it can be written.
struct InsertFieldChoice: Identifiable, Equatable {
    /// One way to write a date: what it looks like, and the words that put it in the text.
    struct Style: Identifiable, Equatable {
        let title: String
        let token: String
        var id: String { token }
    }

    let id: FieldID
    let name: String
    let symbolName: String
    /// "{Full Name}".
    let token: String
    /// Empty for fields that are only written one way.
    let styles: [Style]

    /// The fields text can show, in order. Pictures have no text.
    static func choices(for fields: [DataField], leavingOut left: FieldID? = nil, context: ValueContext = ValueContext()) -> [InsertFieldChoice] {
        fields.filter { $0.kind != .picture && $0.id != left && FieldTokens.isValidName($0.name) }.map { field in
            InsertFieldChoice(id: field.id, name: field.name, symbolName: field.kind.symbolName, token: FieldTokens.token(for: field),
                              styles: field.isDate ? styles(for: field, context: context) : [])
        }
    }

    /// The field's own way first, which its token needs no format for, then the usual others.
    private static func styles(for field: DataField, context: ValueContext) -> [Style] {
        var styles = [Style(title: field.example(in: field.format, context: context), token: FieldTokens.token(for: field))]
        for choice in field.formatChoices(context: context) where !styles.contains(where: { $0.title == choice.example }) {
            styles.append(Style(title: choice.example, token: FieldTokens.token(for: field, format: choice.format ?? "medium")))
        }
        return styles
    }
}

/// A pull-down that puts a field in the text it's beside.
struct InsertFieldMenu: View {
    let choices: [InsertFieldChoice]
    /// Whether it ends with Edit Fields…, which it can't in the Edit Fields sheet itself.
    var offersEditing = true
    /// What the text is, where there are several beside one another: the menu is then only a small sign.
    var beside: String?
    let insert: (String) -> Void

    var body: some View {
        Menu {
            ForEach(choices) { choice in
                if choice.styles.isEmpty {
                    Button { insert(choice.token) } label: { Label(choice.name, systemImage: choice.symbolName) }
                } else {
                    Menu {
                        ForEach(choice.styles) { style in
                            Button(style.title) { insert(style.token) }
                        }
                    } label: { Label(choice.name, systemImage: choice.symbolName) }
                }
            }
            if choices.isEmpty { Text("No Fields") }
            if offersEditing {
                Divider()
                Button("Edit Fields…") { NSApp.sendAction(#selector(BadgeCommands.dtEditFields(_:)), to: nil, from: nil) }
            }
        } label: {
            if let beside {
                Image(systemName: "text.badge.plus").accessibilityLabel("Insert Field in \(beside)")
            } else {
                Text("Insert Field")
            }
        }
        .menuStyle(.button)
        .menuIndicator(beside == nil ? .automatic : .hidden)
        .controlSize(.small)
        .fixedSize()
        .help("Put a field in the text. Each badge shows its own person’s.")
    }

    /// The same menu for AppKit. Its items carry the words to put in the text and call `action` on `target`.
    static func menu(for choices: [InsertFieldChoice], target: AnyObject, action: Selector) -> NSMenu {
        let menu = NSMenu(title: "Insert Field")
        func item(_ title: String, _ token: String) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = target
            item.representedObject = token
            return item
        }
        for choice in choices {
            let entry: NSMenuItem
            if choice.styles.isEmpty {
                entry = item(choice.name, choice.token)
            } else {
                entry = NSMenuItem(title: choice.name, action: nil, keyEquivalent: "")
                let styles = NSMenu(title: choice.name)
                choice.styles.forEach { styles.addItem(item($0.title, $0.token)) }
                entry.submenu = styles
            }
            entry.image = NSImage(systemSymbolName: choice.symbolName, accessibilityDescription: nil)
            menu.addItem(entry)
        }
        if choices.isEmpty { menu.addItem(MenuBuilder.item("No Fields", nil)) }
        menu.addItem(.separator())
        menu.addItem(MenuBuilder.item("Edit Fields…", #selector(BadgeCommands.dtEditFields(_:))))
        return menu
    }
}

/// A text field in a panel that fields can be put into while it's typed in: where Insert ▸ Field goes then.
final class FieldTyping {
    /// The window it's in. Held weakly: a view that kept its own window would keep it from ever going away.
    weak var window: NSWindow?

    /// The text field typed in now, if fields can go into it.
    private static weak var current: FieldTyping?

    /// Call as the field takes or loses the keyboard.
    func setActive(_ active: Bool) {
        if active {
            Self.current = self
        } else if Self.current === self {
            Self.current = nil
        }
    }

    /// Puts words at the insertion point of the text field typed in, in place of what's selected. False when it isn't one that
    /// takes fields.
    static func insert(_ token: String, in window: NSWindow?) -> Bool {
        guard let window, let current, current.window === window else { return false }
        return current.insert(token)
    }

    func insert(_ token: String) -> Bool {
        guard let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor else { return false }
        editor.insertText(token, replacementRange: editor.selectedRange())
        return true
    }

    static func isActive(in window: NSWindow?) -> Bool {
        guard let window, let current, current.window === window else { return false }
        return (window.firstResponder as? NSTextView)?.isFieldEditor == true
    }

    /// `text` with words added at its end, after a space unless there's one already.
    static func appending(_ token: String, to text: String) -> String {
        text.isEmpty || text.last?.isWhitespace == true ? text + token : text + " " + token
    }
}

/// Tells a SwiftUI view which window it's in.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void

    final class Reader: NSView {
        var found: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            found?(window)
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.found = found
        return view
    }

    func updateNSView(_ view: Reader, context: Context) { view.found = found }
}
