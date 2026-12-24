#if DEBUG
import AppKit

/// Works SwiftUI's buttons and menus in a debug check the way VoiceOver does: finds them by what they're called, and presses them.
enum ControlDriver {
    /// Something VoiceOver can find. SwiftUI's own answer accessibility's messages without saying they conform to its protocol.
    struct Element {
        let object: NSObject

        private func ask(_ name: String) -> Any? {
            let selector = NSSelectorFromString(name)
            return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
        }

        var children: [NSObject] { (ask("accessibilityChildren") as? [Any])?.compactMap { $0 as? NSObject } ?? [] }
        var role: String { ask("accessibilityRole") as? String ?? "" }
        /// What it's called: its label, or else its title.
        var name: String {
            if let name = text("accessibilityLabel", "accessibilityTitle") { return name }
            // A form's rows are called what the words beside them say.
            return (ask("accessibilityTitleUIElement") as? NSObject).flatMap { Element(object: $0).text("accessibilityLabel", "accessibilityValue") } ?? ""
        }

        /// What it's called, or for words on their own, what they say.
        var words: String? { text("accessibilityLabel", "accessibilityTitle", "accessibilityValue") }

        /// The first of these with something in it.
        private func text(_ names: String...) -> String? {
            names.lazy.compactMap { name in
                let answer = ask(name)
                return answer as? String ?? (answer as? NSAttributedString)?.string
            }.first { !$0.isEmpty }
        }

        func press() {
            let selector = NSSelectorFromString("accessibilityPerformPress")
            if object.responds(to: selector) { _ = object.perform(selector) }
        }
    }

    /// Everything VoiceOver can find in a view, in its order.
    static func elements(in view: NSView?) -> [Element] {
        // SwiftUI makes its elements once something wants them.
        NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
        var found: [Element] = [], seen = Set<ObjectIdentifier>()
        func look(_ object: NSObject, depth: Int) {
            guard depth < 60, seen.insert(ObjectIdentifier(object)).inserted else { return }
            let element = Element(object: object)
            found.append(element)
            element.children.forEach { look($0, depth: depth + 1) }
        }
        if let view { look(view, depth: 0) }
        return found
    }

    private static let roles: Set<String> = ["AXButton", "AXPopUpButton", "AXMenuButton", "AXCheckBox", "AXRadioButton"]

    static func control(_ name: String, in view: NSView?) -> Element? { elements(in: view).first { roles.contains($0.role) && $0.name == name } }

    /// Everything that's read out in a view, a line each.
    static func words(in view: NSView?) -> String { elements(in: view).compactMap(\.words).joined(separator: "\n") }

    /// What's called what, for a check that couldn't find something.
    static func outline(of view: NSView?) -> String {
        let all = elements(in: view)
        return "\(all.count) elements: " + all.filter { !$0.role.isEmpty && !["AXStaticText", "AXGroup", "AXScrollArea", "AXUnknown"].contains($0.role) }.map { "\($0.role) “\($0.name)”" }.joined(separator: ", ")
    }

    /// Opens a menu by pressing its control and chooses the item with this title (in the submenu named first, when there are two),
    /// then says what the menu offered. Nil when no menu opened.
    static func choose(_ path: [String], from control: Element) async -> [String]? {
        let chooser = Chooser(path: path)
        NotificationCenter.default.addObserver(chooser, selector: #selector(Chooser.menuOpened(_:)), name: NSMenu.didBeginTrackingNotification, object: nil)
        defer { NotificationCenter.default.removeObserver(chooser) }
        control.press()
        for _ in 0..<60 where chooser.offered == nil { try? await Task.sleep(for: .milliseconds(20)) }
        try? await Task.sleep(for: .milliseconds(300))
        return chooser.offered
    }

    /// Chooses from the first menu that opens, once it's up.
    private final class Chooser: NSObject {
        let path: [String]
        private(set) var offered: [String]?
        private var menu: NSMenu?

        init(path: [String]) { self.path = path }

        @objc func menuOpened(_ note: Notification) {
            guard offered == nil, let menu = note.object as? NSMenu else { return }
            offered = menu.items.map(\.title)
            self.menu = menu
            perform(#selector(choose), with: nil, afterDelay: 0.1, inModes: [.common, .eventTracking])
        }

        @objc private func choose() {
            guard let menu else { return }
            var place: NSMenu? = menu
            for title in path.dropLast() { place = place?.items.first { $0.title == title }?.submenu }
            place?.update()
            if let last = path.last, let index = place?.items.firstIndex(where: { $0.title.hasPrefix(last) }) { place?.performActionForItem(at: index) }
            menu.cancelTracking()
        }
    }
}
#endif
