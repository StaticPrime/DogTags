#if DEBUG
import AppKit
import Carbon.HIToolbox

/// `-DTMenuCheck YES` (with `-DTSample YES`, so a badge window is open) checks the menu bar as AppKit leaves it once a
/// badge is open:
///
/// - File ▸ Open Recent is there once;
/// - no two items share a key, counting a shifted character as Shift and its key (⌘: is ⇧⌘;);
/// - every shortcut, typed as a US keyboard types it, chooses its own item in a copy of the menu bar whose items only
///   note that they were chosen (nothing in the real menu bar is chosen);
/// - the standard menus and items are there: Services, Window, Help and Enter Full Screen among them;
/// - with the badge window in front, every item's action has a responder, unless its area is still being built;
/// - titles are in Title Case, and use "…" rather than three periods.
///
/// It prints the File menu, a `DTMenuCheck:` line for each problem, and exits 1 if there was one.
enum MenuCheck {
    static func run() -> Bool {
        guard let main = NSApp.mainMenu else {
            print("DTMenuCheck: FAILED no menu bar")
            return false
        }
        var problems: [String] = []
        let items = allItems(in: main)
        print("DTMenuCheck: keyboard \(keyboardName()); \(items.count) items")
        let file = main.items.first { $0.submenu?.title == "File" }?.submenu
        if let file { print("DTMenuCheck: File menu: " + file.items.map(describe).joined(separator: " | ")) }

        // AppKit fills in one Open Recent menu; a second stays empty.
        let recent = file?.items.filter { item in
            !item.isHidden && item.submenu?.items.contains { $0.action == #selector(NSDocumentController.clearRecentDocuments(_:)) } == true
        } ?? []
        if recent.count != 1 { problems.append("File ▸ Open Recent is there \(recent.count) times") }

        // The same key twice, counting a shifted character as Shift and its key. macOS's own items that are typed with
        // the Globe key (Emoji & Symbols, the window tiling items) are left out: a keystroke can't stand for it.
        var byKey: [String: [String]] = [:]
        let typed = items.filter { !$0.item.keyEquivalent.isEmpty && !$0.item.keyEquivalentModifierMask.contains(.function) }
        for (item, path) in typed {
            byKey[usKeystroke(for: item).name, default: []].append(path)
        }
        for (key, paths) in byKey.sorted(by: { $0.key < $1.key }) where paths.count > 1 {
            problems.append("\(key) is the shortcut of \(paths.joined(separator: " and "))")
        }

        // Each shortcut, typed, chooses its own item.
        if keyboardID() == "com.apple.keylayout.US" {
            let copy = Copy(of: main)
            for (item, path) in typed where !item.isHidden || item.allowsKeyEquivalentWhenHidden {
                let keystroke = usKeystroke(for: item)
                guard let keyCode = keystroke.keyCode else {
                    problems.append("\(path): no US key types \(keystroke.name)")
                    continue
                }
                let chosen = copy.choose(keyCode: keyCode, flags: keystroke.flags)
                if chosen != path { problems.append("typing \(keystroke.name) for \(path) chooses \(chosen ?? "nothing")") }
            }
        } else {
            print("DTMenuCheck: shortcuts weren't typed: the keyboard isn't U.S.")
        }

        // The standard menus and items.
        let standard: [(String, Bool)] = [
            ("the Services menu", NSApp.servicesMenu != nil && items.contains { $0.item.submenu === NSApp.servicesMenu }),
            ("the Window menu", NSApp.windowsMenu != nil && main.items.contains { $0.submenu === NSApp.windowsMenu }),
            ("the Help menu", NSApp.helpMenu != nil && main.items.contains { $0.submenu === NSApp.helpMenu }),
            ("Enter Full Screen", items.contains { $0.item.action == #selector(NSWindow.toggleFullScreen(_:)) }),
            ("Minimize ⌘M", items.contains { $0.item.action == #selector(NSWindow.performMiniaturize(_:)) && $0.item.keyEquivalent == "m" }),
            ("Bring All to Front", items.contains { $0.item.action == #selector(NSApplication.arrangeInFront(_:)) }),
            ("Close ⌘W", items.contains { $0.item.action == #selector(NSWindow.performClose(_:)) && $0.item.keyEquivalent == "w" }),
            ("Emoji & Symbols", items.contains { $0.item.action == #selector(NSApplication.orderFrontCharacterPalette(_:)) }),
        ]
        for (what, present) in standard where !present { problems.append("\(what) is missing") }

        // Every action has someone to do it, with the badge window in front: along its responder chain as AppKit walks
        // it, then the app, its delegate and the document controller. Text commands count when the text view typing on
        // the card does them. Commands whose areas are still being built are listed, not counted.
        let building: Set<String> = ["dtZoomIn:", "dtZoomOut:", "dtActualSize:", "dtZoomToFit:", "dtToggleRulers:", "dtToggleGuides:",
                                     "dtToggleSnapping:", "dtClearGuides:", "dtToggleSafeArea:", "dtToggleBleed:", "dtToggleZones:",
                                     "dtSetUnits:"]
        if let window = NSApp.orderedWindows.first(where: { $0.windowController is BadgeWindowController }) {
            let chain = responders(for: window)
            var unwired: [String] = []
            for (item, path) in items {
                guard let action = item.action, item.submenu == nil, item.target == nil else { continue }
                if chain.contains(where: { $0.responds(to: action) }) || NSTextView.instancesRespond(to: action) { continue }
                if building.contains(NSStringFromSelector(action)) {
                    unwired.append(path)
                } else {
                    problems.append("\(path) (\(NSStringFromSelector(action))) has no responder")
                }
            }
            if !unwired.isEmpty { print("DTMenuCheck: still being built: " + unwired.joined(separator: ", ")) }
        } else {
            problems.append("no badge window to check the actions with")
        }

        // Title Case, and the ellipsis character.
        for (item, path) in items where !item.isSeparatorItem && item.title.contains("...") {
            problems.append("\(path) has three periods for an ellipsis")
        }
        for (item, path) in items where !item.isSeparatorItem {
            if let word = wordNotInTitleCase(item.title) { problems.append("\(path): “\(word)” isn't in Title Case") }
        }

        for problem in problems { print("DTMenuCheck: FAILED \(problem)") }
        print("DTMenuCheck: " + (problems.isEmpty ? "passed" : "FAILED \(problems.count) problem(s)"))
        return problems.isEmpty
    }

    // MARK: Items

    /// Every item in the menu bar with its path ("File ▸ Save…"), leaving out the Services menu (other apps' commands).
    private static func allItems(in menu: NSMenu, path: String = "") -> [(item: NSMenuItem, path: String)] {
        menu.items.flatMap { item -> [(item: NSMenuItem, path: String)] in
            guard !item.isSeparatorItem else { return [] }
            let here = path.isEmpty ? item.title : path + " ▸ " + item.title
            if let submenu = item.submenu {
                return [(item, here)] + (submenu === NSApp.servicesMenu ? [] : allItems(in: submenu, path: path.isEmpty ? submenu.title : here))
            }
            return [(item, here)]
        }
    }

    private static func describe(_ item: NSMenuItem) -> String {
        if item.isSeparatorItem { return "—" }
        let keys = KeyboardShortcutsPanel.keys(for: item).map { " " + $0 } ?? ""
        let flags = (item.isAlternate ? " (alternate)" : "") + (item.isHidden ? " (hidden)" : "")
        let submenu = item.submenu.map { " ▸ [" + $0.items.map(describe).joined(separator: ", ") + "]" } ?? ""
        return item.title + keys + flags + submenu
    }

    /// Who an action goes to with `window` in front, in the order AppKit asks: the responder chain from the first
    /// responder, the window's delegate, its controller and document, then the app, its delegate and the document
    /// controller.
    private static func responders(for window: NSWindow) -> [NSObject] {
        var chain: [NSObject] = []
        var responder: NSResponder? = window.firstResponder ?? window
        while let next = responder {
            chain.append(next)
            responder = next.nextResponder
        }
        let others: [NSObject?] = [window, window.delegate as? NSObject, window.windowController, window.windowController?.document as? NSObject,
                                   NSApp, NSApp.delegate as? NSObject, NSDocumentController.shared]
        for case let other? in others where !chain.contains(where: { $0 === other }) { chain.append(other) }
        return chain
    }

    /// The small words Title Case leaves in lower case, unless they come first or last.
    private static let smallWords: Set<String> = ["a", "an", "the", "and", "but", "or", "nor", "for", "as", "at", "by", "from", "in",
                                                  "into", "of", "on", "onto", "to", "with", "via", "per"]

    /// A word that should start with a capital letter and doesn't. Units ("in", "mm") inside brackets are left alone.
    private static func wordNotInTitleCase(_ title: String) -> String? {
        let words = title.replacingOccurrences(of: "…", with: "").split(separator: " ").map(String.init)
        var inBrackets = false
        for (index, word) in words.enumerated() {
            if word.hasPrefix("(") { inBrackets = true }
            defer { if word.hasSuffix(")") { inBrackets = false } }
            guard !inBrackets, let first = word.first, first.isLetter, first.isLowercase else { continue }
            if index > 0, index < words.count - 1, smallWords.contains(word) { continue }
            return word
        }
        return nil
    }

    // MARK: Typing

    struct Keystroke {
        let name: String
        let keyCode: CGKeyCode?
        let flags: CGEventFlags
    }

    /// The characters a US keyboard types with Shift, and the key each is on.
    private static let shifted: [Character: Character] = [
        "+": "=", "_": "-", ":": ";", "\"": "'", "{": "[", "}": "]", "|": "\\", "<": ",", ">": ".", "?": "/", "~": "`",
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
    ]

    private static let keyCodes: [Character: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G,
        "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N,
        "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U,
        "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6,
        "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "=": kVK_ANSI_Equal, "-": kVK_ANSI_Minus, ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, "[": kVK_ANSI_LeftBracket,
        "]": kVK_ANSI_RightBracket, "\\": kVK_ANSI_Backslash, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash,
        "`": kVK_ANSI_Grave, " ": kVK_Space, "\r": kVK_Return, "\u{1b}": kVK_Escape,
    ]

    /// How a US keyboard types an item's shortcut: its key, with Shift added for a shifted character or a capital.
    private static func usKeystroke(for item: NSMenuItem) -> Keystroke {
        let mask = item.keyEquivalentModifierMask
        let character = Character(item.keyEquivalent)
        var key = Character(item.keyEquivalent.lowercased())
        var shift = mask.contains(.shift) || character.isUppercase
        if let base = shifted[character] {
            key = base
            shift = true
        }
        var flags: CGEventFlags = []
        var name = ""
        if mask.contains(.control) { name += "⌃"; flags.insert(.maskControl) }
        if mask.contains(.option) { name += "⌥"; flags.insert(.maskAlternate) }
        if shift { name += "⇧"; flags.insert(.maskShift) }
        if mask.contains(.command) { name += "⌘"; flags.insert(.maskCommand) }
        name += key == " " ? "Space" : String(key).uppercased()
        return Keystroke(name: name, keyCode: keyCodes[key].map { CGKeyCode($0) }, flags: flags)
    }

    private static func keyboardName() -> String {
        inputSourceProperty(kTISPropertyLocalizedName) ?? "unknown"
    }

    private static func keyboardID() -> String? {
        inputSourceProperty(kTISPropertyInputSourceID)
    }

    private static func inputSourceProperty(_ key: CFString) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let value = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
    }

    /// A copy of the menu bar whose items only note that they were chosen, so a keystroke can be tried on it.
    private final class Copy: NSObject {
        private let menu: NSMenu
        private var paths: [Int: String] = [:]
        private var chosen: String?

        init(of main: NSMenu) {
            menu = NSMenu(title: main.title)
            super.init()
            menu.autoenablesItems = false
            for (item, path) in MenuCheck.allItems(in: main) where item.submenu == nil && !item.keyEquivalent.isEmpty {
                let copy = NSMenuItem(title: item.title, action: #selector(noteChoice(_:)), keyEquivalent: item.keyEquivalent)
                copy.keyEquivalentModifierMask = item.keyEquivalentModifierMask
                copy.isAlternate = item.isAlternate
                copy.isHidden = item.isHidden
                copy.allowsKeyEquivalentWhenHidden = item.allowsKeyEquivalentWhenHidden
                copy.target = self
                copy.tag = paths.count + 1
                paths[copy.tag] = path
                menu.addItem(copy)
            }
        }

        @objc private func noteChoice(_ sender: NSMenuItem) {
            chosen = paths[sender.tag]
        }

        /// The path of the item a keystroke chooses, if any. The keystroke is made the way the window server makes one
        /// (from the key and the modifier keys held, through the keyboard layout) and is never posted.
        func choose(keyCode: CGKeyCode, flags: CGEventFlags) -> String? {
            chosen = nil
            guard let keystroke = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true) else { return nil }
            keystroke.flags = flags
            guard let event = NSEvent(cgEvent: keystroke) else { return nil }
            _ = menu.performKeyEquivalent(with: event)
            return chosen
        }
    }
}
#endif
