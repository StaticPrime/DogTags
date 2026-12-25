#if DEBUG
import AppKit
import DogTagsKit
import Security

/// What the checks of signing keys and of Verify Badge share. Everything here is invented: keys in memory, a Keychain that's a list, files in
/// the app's temporary folder.
enum SecurityCheckSupport {
    /// Counts what passed, and says what didn't.
    final class Counter {
        let title: String
        private(set) var passed = 0, failed = 0
        init(_ title: String) { self.title = title }

        func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
            if condition {
                passed += 1
            } else {
                failed += 1
                print("\(title): FAILED \(name) \(detail())")
            }
        }

        func run(_ sections: [(String, () async -> Void)], only: String?) async {
            for (name, section) in sections where only.map({ $0.components(separatedBy: ",").contains(name) }) ?? true {
                let start = Date(), before = failed
                await section()
                print(String(format: "\(title): %@ %@ (%.1f s)", name, failed == before ? "ok" : "FAILED", Date().timeIntervalSince(start)))
                fflush(stdout)
            }
            print("\(title): \(passed) of \(passed + failed) checks, " + (failed == 0 ? "passed" : "FAILED \(failed)"))
        }
    }

    /// Something being dragged over a window.
    final class Drag: NSObject, NSDraggingInfo {
        let draggingPasteboard: NSPasteboard
        let draggingSequenceNumber = Int.random(in: 1_000_000...2_000_000_000)
        let draggingLocation = NSPoint(x: 50, y: 50)
        weak var draggingDestinationWindow: NSWindow?
        var draggingSource: Any? { nil }
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1

        init(_ pasteboard: NSPasteboard, window: NSWindow?) {
            draggingPasteboard = pasteboard
            draggingDestinationWindow = window
        }

        var draggingSourceOperationMask: NSDragOperation { [.copy, .move] }
        var draggedImageLocation: NSPoint { draggingLocation }
        var draggedImage: NSImage? { nil }
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
                                    searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                    using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        func resetSpringLoading() {}
    }

    /// A pasteboard of the check's own, never the person's.
    static func pasteboard(_ things: [any NSPasteboardWriting]) -> NSPasteboard {
        let pasteboard = NSPasteboard(name: .init("DTSecurityCheck \(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.writeObjects(things)
        return pasteboard
    }

    /// Drags things over a view and drops them. Returns whether it took them.
    static func drop(_ things: [any NSPasteboardWriting], on view: DropFrameView) -> Bool {
        let pasteboard = pasteboard(things), drag = Drag(pasteboard, window: view.window)
        defer { view.draggingEnded(drag) }
        guard view.draggingEntered(drag) == .copy, view.draggingUpdated(drag) == .copy else { return false }
        return view.performDragOperation(drag)
    }

    static func dropFrame(in window: NSWindow?) -> DropFrameView? { window?.contentViewController?.view as? DropFrameView }

    /// A folder for a check's files, emptied first.
    static func folder(_ name: String) -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Types into whatever has the keyboard in a window.
    static func type(_ text: String, in window: NSWindow) {
        for character in text { FieldsCheck.press(String(character), 0, in: window) }
    }

    /// Looks for a view of a kind.
    static func views<Kind: NSView>(_ kind: Kind.Type, in view: NSView?) -> [Kind] {
        guard let view else { return [] }
        return ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap { views(kind, in: $0) }
    }

    /// Prints a PNG of a window, with any sheet on it, as the window server draws it. A question that macOS lays out is pictured by itself.
    static func snapshot(_ window: NSWindow?, _ name: String, for title: String) {
        guard let window else { return print("\(title): no window for \(name)") }
        let sheet = window.attachedSheet, isQuestion = sheet.map { $0.contentViewController == nil } ?? false
        for (picture, windows) in isQuestion ? [(name, [window]), ("\(name)-question", [sheet!])] : [(name, [sheet, window].compactMap(\.self))] {
            guard let png = png(of: windows) ?? windows.first?.contentView.flatMap(drawn) else {
                print("\(title): no picture of \(picture)")
                continue
            }
            print("\(title)Data \(picture).png: " + png.base64EncodedString())
        }
    }

    /// (The window list's function is deprecated, but a debug build may still use it; it's looked up at run time.)
    private static func png(of windows: [NSWindow]) -> Data? {
        typealias One = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        typealias Many = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        let here = UnsafeMutableRawPointer(bitPattern: -2)
        var image: CGImage?
        if windows.count == 1, let symbol = dlsym(here, "CGWindowListCreateImage") {
            image = unsafeBitCast(symbol, to: One.self)(.null, 1 << 3, UInt32(windows[0].windowNumber), 1 << 0 | 1 << 4)?.takeRetainedValue()
        } else if let symbol = dlsym(here, "CGWindowListCreateImageFromArray") {
            var numbers = windows.map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
            guard let array = numbers.withUnsafeMutableBufferPointer({ CFArrayCreate(nil, $0.baseAddress, $0.count, nil) }) else { return nil }
            image = unsafeBitCast(symbol, to: Many.self)(.null, array, 1 << 0 | 1 << 4)?.takeRetainedValue()
        }
        return image.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    /// A view as it draws itself, for a window the window server has no picture of.
    private static func drawn(_ view: NSView) -> Data? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: Codes

    /// A badge with a code on it, drawn as DogTags draws and prints it.
    static func card(_ text: String, _ symbology: Symbology = .qr, name: String = "Ana Silva") -> CGImage? {
        var design = BadgeDesign.blank()
        let size = symbology == .pdf417 ? CGSize(width: 76, height: 24) : symbology.isTwoDimensional ? CGSize(width: 34, height: 34) : CGSize(width: 60, height: 16)
        design.front.background = .solid(.white)
        design.front.layers = [
            Layer(name: "Name", content: .text(TextContent(string: name, font: .bold.withSize(12))), placement: Placement(x: 4, y: 4, width: 40, height: 8)),
            Layer(name: "Code", content: .barcode(BarcodeContent(symbology: symbology, value: text)), placement: Placement(x: 82 - size.width, y: 50 - size.height, width: size.width, height: size.height)),
        ]
        return BadgeExport.pngData(of: .front, in: design, assets: AssetStore(), dpi: 600).flatMap { try? RecordPhotoImport.decode($0, longEdge: 2400) }
    }

    /// What a camera sees when cards are held up to it: a dim room, and each card at a slant.
    static func scene(_ cards: [CGImage], slant: Double = 6) -> CGImage? {
        let size = CGSize(width: 1280, height: 720)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(srgbRed: 0.35, green: 0.38, blue: 0.42, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = .high
        let columns = Double(max(cards.count, 1)), width = min(size.width / columns * 0.86, 760)
        for (index, card) in cards.enumerated() {
            let height = width * Double(card.height) / Double(card.width)
            context.saveGState()
            context.translateBy(x: size.width * (Double(index) + 0.5) / columns, y: size.height / 2)
            context.rotate(by: slant * .pi / 180)
            context.draw(card, in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
            context.restoreGState()
        }
        return context.makeImage()
    }

    static func scene(_ texts: [String]) -> CGImage { scene(texts.compactMap { card($0) })! }

    // MARK: Keys

    /// A keyring with a key to sign with, for a check's own codes.
    static func bench(_ name: String = "Front Desk") -> (keyring: SigningKeyring, key: SigningKey) {
        let keyring = SigningKeyring()
        return (keyring, keyring.makeKey(named: name))
    }

    static func kept(_ bench: (keyring: SigningKeyring, key: SigningKey)) -> KeptKey { KeptKey(bench.key, privateKey: bench.keyring.privateKey(bench.key.id)) }

    // MARK: A Keychain that's only a list

    /// Answers as the login Keychain does, says no when it's told to, and writes down what it was asked.
    nonisolated final class InventedKeychain: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [[String: Any]] = []
        private var asked: [[String: Any]] = []
        /// What it answers instead of an item's data, by account.
        private var refusals: [String: OSStatus] = [:]
        /// What it answers to everything.
        private var refusal: OSStatus?

        func refuse(_ status: OSStatus?) { lock.withLock { refusal = status } }
        func refuse(_ account: String, _ status: OSStatus?) { lock.withLock { refusals[account] = status } }
        var queries: [[String: Any]] { lock.withLock { asked } }
        var stored: [[String: Any]] { lock.withLock { items } }
        func put(_ item: [String: Any]) { lock.withLock { items.append(item) } }
        func forgetQueries() { lock.withLock { asked = [] } }

        private static func matches(_ item: [String: Any], _ query: [String: Any]) -> Bool {
            [kSecClass, kSecAttrService, kSecAttrAccount].allSatisfy { name in
                guard let wanted = query[name as String] as? String else { return true }
                return item[name as String] as? String == wanted
            }
        }

        var calls: KeychainCalls {
            KeychainCalls(
                copy: { query, result in
                    self.lock.withLock {
                        let query = query as! [String: Any]
                        self.asked.append(query)
                        if let refusal = self.refusal { return refusal }
                        let found = self.items.filter { Self.matches($0, query) }
                        guard !found.isEmpty else { return errSecItemNotFound }
                        if query[kSecMatchLimit as String] as? String == kSecMatchLimitAll as String {
                            // The login Keychain doesn't give out every secret at once.
                            guard query[kSecReturnData as String] == nil else { return errSecParam }
                            result = found.map { item in item.filter { $0.key != kSecValueData as String } } as CFArray
                            return errSecSuccess
                        }
                        if let refusal = self.refusals[found[0][kSecAttrAccount as String] as? String ?? ""] { return refusal }
                        result = found[0][kSecValueData as String] as CFTypeRef?
                        return errSecSuccess
                    }
                },
                add: { item in
                    self.lock.withLock {
                        let item = item as! [String: Any]
                        self.asked.append(item)
                        if let refusal = self.refusal { return refusal }
                        guard !self.items.contains(where: { Self.matches($0, item) }) else { return errSecDuplicateItem }
                        self.items.append(item)
                        return errSecSuccess
                    }
                },
                update: { query, changes in
                    self.lock.withLock {
                        let query = query as! [String: Any], changes = changes as! [String: Any]
                        self.asked.append(query)
                        self.asked.append(changes)
                        if let refusal = self.refusal { return refusal }
                        guard let index = self.items.firstIndex(where: { Self.matches($0, query) }) else { return errSecItemNotFound }
                        self.items[index].merge(changes) { $1 }
                        return errSecSuccess
                    }
                },
                delete: { query in
                    self.lock.withLock {
                        let query = query as! [String: Any]
                        self.asked.append(query)
                        if let refusal = self.refusal { return refusal }
                        let before = self.items.count
                        self.items.removeAll { Self.matches($0, query) }
                        return self.items.count == before ? errSecItemNotFound : errSecSuccess
                    }
                })
        }
    }
}
#endif
