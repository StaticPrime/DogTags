#if DEBUG
import AppKit
import DogTagsKit
import ImageIO
import UniformTypeIdentifiers

/// `-DTSelfTest YES` (with `-ApplePersistenceIgnoreState YES`): drives a new badge window end to end, as a person would,
/// and prints a line for each check, `SELFTEST PASS name` or `SELFTEST FAIL name: detail`, then
/// `SELFTEST DONE n passed, m failed`. It exits 0 when everything passed, and 1 otherwise.
///
/// Presses, drags and keys are real events sent through the app (`NSApp.sendEvent`), so they reach the canvas, the
/// rulers, the text being typed and the menu bar's shortcuts the way the mouse and keyboard's do. Menu commands are sent
/// from their menu items up the responder chain, as the menu sends them. Each step runs in its own turn of the run loop
/// and ends with an empty application event, so each is its own undo step. The steps are in `+Canvas` (the card),
/// `+Files` (pictures, saving, opening, output and templates), `+Records` (people), `+Batch` (importing, and printing
/// everyone) and `+Security` (what makes a badge hard to copy).
///
/// Like a person using it, the test needs DogTags to be the active app. macOS doesn't make an app active over the one
/// someone is using, so if another app keeps the keyboard for 10 seconds, the test stops with one failure.
///
/// Everything it writes goes in a folder of its own in the app's temporary folder, deleted at the end. Printing goes
/// only to PDF files, through `BadgeDocument.debugPrint` and `PrintRehearsal`: never to a printer, and never through a print
/// panel.
enum SelfTest {
    /// Starts the test once the app has finished opening. Called with `-DTSelfTest YES`.
    static func start() {
        // A test that hangs (a drag whose release never comes, say) still ends, and says so.
        let limit = timeLimit
        DispatchQueue.global().asyncAfter(deadline: .now() + limit) {
            print("SELFTEST FAIL time limit: the test was still running after \(Int(limit)) seconds")
            print("SELFTEST DONE \(passed) passed, \(failed + 1) failed")
            fflush(stdout)
            exit(1)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { begin() }
    }

    /// How long the whole test may take, in seconds.
    private static let timeLimit: Double = 120
    /// The pause between steps, for the window to lay out and draw.
    private static let pause: Double = 0.05

    // MARK: Steps

    private static var steps: [(section: Int, body: () -> Void)] = []
    /// Read by the time limit's thread too, which only reports them.
    nonisolated(unsafe) private static var passed = 0
    nonisolated(unsafe) private static var failed = 0
    /// The step being run's section (the numbers of the steps in the test's plan), and its checks so far.
    private static var section = 0
    private static var checkNumber = 0
    /// Holds the next step until a condition holds or time runs out, for work that finishes later.
    private static var holding: (condition: () -> Bool, deadline: Date)?

    /// Adds a step to section `section`. Steps run in order, each in a turn of the run loop of its own.
    static func step(_ section: Int, _ body: @escaping () -> Void) {
        steps.append((section, body))
    }

    /// Holds the next step until `condition` holds, or until `timeout` seconds have passed.
    static func wait(upTo timeout: Double = 5, until condition: @escaping () -> Bool) {
        holding = (condition, Date().addingTimeInterval(timeout))
    }

    /// Prints a check's result, numbered within its section.
    static func check(_ condition: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
        checkNumber += 1
        let title = "\(section).\(checkNumber) \(name)"
        if condition {
            passed += 1
            print("SELFTEST PASS \(title)")
        } else {
            failed += 1
            print("SELFTEST FAIL \(title): \(detail())")
        }
        fflush(stdout)
    }

    private static func begin() {
        NSApp.activate()
        let before = Set(NSDocumentController.shared.documents.map(ObjectIdentifier.init))
        let windowsBefore = Set(NSApp.windows.map(ObjectIdentifier.init))
        section = 1
        choose(["File", "New"])
        let opened = NSDocumentController.shared.documents.first { !before.contains(ObjectIdentifier($0)) }
        guard let document = opened as? BadgeDocument, let window = document.windowControllers.first as? BadgeWindowController else {
            check(false, "File ▸ New opens a badge window", "no new badge window")
            return finish()
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DogTags Self-Test \(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            check(false, "a folder for the test's files", "\(error)")
            return finish()
        }
        let run = SelfTestRun(window: window, folder: folder, windowsBefore: windowsBefore)
        run.documents.append(document)
        undoGroupIsOpen = { (run.document?.undoManager?.groupingLevel ?? 0) > 0 }
        deleteFiles = { try? FileManager.default.removeItem(at: folder) }
        window.window?.makeKeyAndOrderFront(nil)
        addCanvasSteps(run)
        addFileSteps(run)
        addRecordSteps(run)
        addBatchSteps(run)
        addSecuritySteps(run)
        addCleanupSteps(run)
        DispatchQueue.main.asyncAfter(deadline: .now() + pause) { continueSteps(from: 0) }
    }

    private static func runSteps(from index: Int) {
        guard index < steps.count else { return finish() }
        if steps[index].section != section {
            section = steps[index].section
            checkNumber = 0
        }
        steps[index].body()
        endStep()
        DispatchQueue.main.asyncAfter(deadline: .now() + pause) { continueSteps(from: index + 1) }
    }

    /// Ends a step as a click or a key press would. Steps run from timers, not events, and AppKit closes the undo group
    /// an edit opened only once an event has been handled: an empty application event does it.
    private static func endStep() {
        guard let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                             context: nil, subtype: 0, data1: 0, data2: 0) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    private static func continueSteps(from index: Int) {
        if let hold = holding, !hold.condition(), Date() < hold.deadline {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { continueSteps(from: index) }
            return
        }
        holding = nil
        // The steps press keys and choose from the menu bar, which needs DogTags to be the active app. macOS doesn't make
        // an app active over one in use, and the test doesn't take the keyboard from anyone: it waits a while, then stops.
        if !NSApp.isActive {
            let since = inactiveSince ?? Date()
            if inactiveSince == nil {
                inactiveSince = since
                NSApp.activate()
            }
            if Date().timeIntervalSince(since) < activationWait {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { continueSteps(from: index) }
                return
            }
            check(false, "DogTags is the active app, as the steps need",
                  "another app kept the keyboard for \(Int(activationWait)) seconds, so the test stopped")
            deleteFiles()
            return finish()
        }
        inactiveSince = nil
        // A step that ran late (the window busy drawing, say) can find the last step's undo group still open. The next
        // waits for it to close, so each step is an undo step of its own.
        if undoGroupIsOpen(), groupWaits < 20 {
            groupWaits += 1
            endStep()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { continueSteps(from: index) }
            return
        }
        if groupWaits >= 20 { check(false, "the step's undo group closes once an event has been handled", "still open after a second") }
        groupWaits = 0
        runSteps(from: index)
    }

    /// How long the test waits for DogTags to be the active app again, in seconds.
    private static let activationWait: Double = 10
    /// When DogTags was found not to be the active app, while the test waits.
    private static var inactiveSince: Date?
    /// Deletes the test's folder, when it stops early.
    private static var deleteFiles: () -> Void = {}
    /// Whether the badge being edited has an undo group open.
    private static var undoGroupIsOpen: () -> Bool = { false }
    /// How many times the next step has waited for the last one's undo group to close.
    private static var groupWaits = 0

    /// Prints the total and quits at once, without asking about anything left open.
    private static func finish() {
        print("SELFTEST DONE \(passed) passed, \(failed) failed")
        fflush(stdout)
        exit(failed == 0 ? 0 : 1)
    }

    // MARK: The mouse

    /// Counts presses, so each has an event number of its own, as the mouse's do.
    private static var pressNumber = 0

    private static func mouseEvent(_ type: NSEvent.EventType, at location: NSPoint, in window: NSWindow,
                                   modifiers: NSEvent.ModifierFlags) -> NSEvent? {
        if type == .leftMouseDown { pressNumber += 1 }
        return NSEvent.mouseEvent(with: type, location: location, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                  windowNumber: window.windowNumber, context: nil, eventNumber: pressNumber, clickCount: 1,
                                  pressure: type == .leftMouseUp ? 0 : 1)
    }

    /// Sends a mouse event through the app, which passes it to the window and the view under it, as the mouse's are.
    static func mouse(_ type: NSEvent.EventType, at location: NSPoint, in window: NSWindow, modifiers: NSEvent.ModifierFlags = []) {
        guard let event = mouseEvent(type, at: location, in: window, modifiers: modifiers) else { return }
        NSApp.sendEvent(event)
    }

    /// A click: a press and a release at one place in the window.
    static func click(at location: NSPoint, in window: NSWindow, modifiers: NSEvent.ModifierFlags = []) {
        mouse(.leftMouseDown, at: location, in: window, modifiers: modifiers)
        mouse(.leftMouseUp, at: location, in: window, modifiers: modifiers)
    }

    /// A press at the first point, moves with the button down through the others, and a release at the last.
    static func drag(along points: [NSPoint], in window: NSWindow, modifiers: NSEvent.ModifierFlags = []) {
        guard let first = points.first, let last = points.last else { return }
        mouse(.leftMouseDown, at: first, in: window, modifiers: modifiers)
        for point in points.dropFirst() { mouse(.leftMouseDragged, at: point, in: window, modifiers: modifiers) }
        mouse(.leftMouseUp, at: last, in: window, modifiers: modifiers)
    }

    /// A drag in a straight line, in a few moves.
    static func drag(from start: NSPoint, to end: NSPoint, in window: NSWindow, modifiers: NSEvent.ModifierFlags = []) {
        drag(along: path(from: start, to: end), in: window, modifiers: modifiers)
    }

    /// A drag for a view that follows the mouse in a loop of its own once it's pressed (a ruler, a guide): the moves and
    /// the release are queued first, where the loop finds them, then the press is sent.
    static func trackedDrag(from start: NSPoint, to end: NSPoint, in window: NSWindow) {
        for point in path(from: start, to: end).dropFirst() {
            if let event = mouseEvent(.leftMouseDragged, at: point, in: window, modifiers: []) { NSApp.postEvent(event, atStart: false) }
        }
        if let event = mouseEvent(.leftMouseUp, at: end, in: window, modifiers: []) { NSApp.postEvent(event, atStart: false) }
        mouse(.leftMouseDown, at: start, in: window)
    }

    /// Points from `start` to `end`, in six even moves.
    private static func path(from start: NSPoint, to end: NSPoint) -> [NSPoint] {
        (0...6).map { index in
            let t = CGFloat(index) / 6
            return NSPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
        }
    }

    // MARK: The keyboard

    /// The keys typed text uses, by their codes on an ANSI keyboard.
    private static let keyCodes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14,
        "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
        "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46, " ": 49,
    ]

    /// Presses and releases a key, sent through the app as the keyboard's are: shortcuts reach the menu bar, and other
    /// keys the key window's first responder.
    static func key(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = [], ignoringModifiers: String? = nil,
                    in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                               context: nil, characters: characters, charactersIgnoringModifiers: ignoringModifiers ?? characters,
                                               isARepeat: false, keyCode: code) else { continue }
            NSApp.sendEvent(event)
        }
    }

    /// Types text a key at a time, with Shift for capitals.
    static func type(_ text: String, in window: NSWindow) {
        for character in text {
            let lower = Character(character.lowercased())
            key(String(character), code: keyCodes[lower] ?? 0, modifiers: character == lower ? [] : .shift, in: window)
        }
    }

    /// A menu shortcut: `key` with Command and any other `modifiers`. `typing` is what the keys type, when Option
    /// changes it (⌥G types ©).
    static func shortcut(_ key: String, code: UInt16, _ modifiers: NSEvent.ModifierFlags = .command, typing: String? = nil,
                         in window: NSWindow) {
        self.key(typing ?? key, code: code, modifiers: modifiers, ignoringModifiers: key, in: window)
    }

    /// ⌘Z.
    static func undo(in window: NSWindow) { shortcut("z", code: 6, in: window) }

    /// ⇧⌘Z.
    static func redo(in window: NSWindow) { press("z", [.command, .shift], in: window) }

    /// A shortcut pressed as the keyboard presses it: an event made from the code of the key that types `key`, sent
    /// through the app. For Shift with a letter (⇧⌘Z), which the menu bar matches by the key pressed: an event made from
    /// characters matches no item, or with a lowercase letter the item without Shift (⌘Z).
    static func press(_ key: Character, _ modifiers: NSEvent.ModifierFlags, in window: NSWindow) {
        guard window.isKeyWindow else { return check(false, "the window takes the keys", "key window: \(NSApp.keyWindow?.title ?? "none")") }
        guard let code = keyCode(typing: key) else { return check(false, "the keyboard has a key that types \(key)", "none found") }
        for down in [true, false] {
            guard let made = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { continue }
            made.flags = CGEventFlags(rawValue: UInt64(modifiers.rawValue))
            if let event = NSEvent(cgEvent: made) { NSApp.sendEvent(event) }
        }
    }

    /// The code of the key that types `character`, with no modifiers, on the keyboard in use.
    private static func keyCode(typing character: Character) -> CGKeyCode? {
        (0..<128).map(CGKeyCode.init).first { code in
            CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true).flatMap(NSEvent.init(cgEvent:))?.charactersIgnoringModifiers
                == String(character)
        }
    }

    static func escape(in window: NSWindow) { key("\u{1B}", code: 53, in: window) }

    static func returnKey(in window: NSWindow) { key("\r", code: 36, in: window) }

    /// The Delete key (backspace).
    static func delete(in window: NSWindow) { key("\u{7F}", code: 51, in: window) }

    enum Arrow {
        case left, right, up, down
    }

    static func arrow(_ arrow: Arrow, shift: Bool = false, in window: NSWindow) {
        let (scalar, code): (Int, UInt16) = switch arrow {
        case .left: (NSLeftArrowFunctionKey, 123)
        case .right: (NSRightArrowFunctionKey, 124)
        case .down: (NSDownArrowFunctionKey, 125)
        case .up: (NSUpArrowFunctionKey, 126)
        }
        guard let unicode = UnicodeScalar(UInt32(scalar)) else { return }
        let modifiers: NSEvent.ModifierFlags = shift ? [.shift, .function, .numericPad] : [.function, .numericPad]
        key(String(Character(unicode)), code: code, modifiers: modifiers, in: window)
    }

    // MARK: The menu bar

    /// The menu bar's item at a path of titles, such as ["Insert", "Shape", "Rectangle"], its menus brought up to date
    /// on the way, as they are when they open (so titles that change, such as Add Back Side, read as they'd show).
    static func menuItem(_ path: [String]) -> NSMenuItem? {
        var menu = NSApp.mainMenu
        var found: NSMenuItem?
        for title in path {
            guard let current = menu else { return nil }
            current.update()
            found = current.items.first { $0.title == title }
            menu = found?.submenu
        }
        return found
    }

    /// Chooses an item in the menu bar as the menu does: if it's enabled, its action goes up the responder chain from
    /// the key window, from the item. A missing or disabled item fails a check. Returns whether something took it.
    @discardableResult
    static func choose(_ path: [String]) -> Bool {
        let title = path.joined(separator: " ▸ ")
        guard let item = menuItem(path), let action = item.action else {
            check(false, "the menu bar has \(title)", "no such item")
            return false
        }
        guard item.isEnabled else {
            check(false, "\(title) is enabled", "the item is disabled")
            return false
        }
        let taken = NSApp.sendAction(action, to: nil, from: item)
        if !taken { check(false, "\(title) reaches a responder", "nothing took \(action)") }
        return taken
    }

    // MARK: Comparing

    static func near(_ a: Double, _ b: Double, _ tolerance: Double = 0.001) -> Bool { abs(a - b) <= tolerance }

    static func near(_ a: CGSize, _ b: CGSize, _ tolerance: Double = 0.001) -> Bool {
        near(a.width, b.width, tolerance) && near(a.height, b.height, tolerance)
    }

    static func describe(_ placement: Placement?) -> String {
        guard let placement else { return "no layer" }
        return String(format: "x %.3f y %.3f, %.3f × %.3f mm, %.2f°", placement.x, placement.y, placement.width, placement.height,
                      placement.rotation)
    }

    static func describe(_ size: CGSize) -> String { String(format: "%.3f × %.3f", size.width, size.height) }

    /// Where two designs first differ, for a check's detail: the card, its guides or margins, or a side's layer.
    static func difference(_ a: BadgeDesign?, _ b: BadgeDesign?) -> String {
        guard let a, let b else { return "nothing to compare" }
        if a.stock != b.stock || a.orientation != b.orientation {
            return "\(a.stock.id) \(a.orientation.rawValue), against \(b.stock.id) \(b.orientation.rawValue)"
        }
        if a.guides != b.guides { return "guides: \(difference(of: a.guides, b.guides))" }
        if a.margins != b.margins { return "margins: \(difference(of: a.margins, b.margins))" }
        if (a.back == nil) != (b.back == nil) { return a.back == nil ? "no back, against a back" : "a back, against none" }
        for kind in SideKind.allCases where a[kind] != b[kind] {
            let x = a[kind], y = b[kind]
            guard x.layers.count == y.layers.count else { return "\(kind.rawValue): \(x.layers.count) layers, against \(y.layers.count)" }
            if let (p, q) = zip(x.layers, y.layers).first(where: { $0 != $1 }) {
                return "\(kind.rawValue), layer “\(p.name)”: \(difference(of: p, q))"
            }
            return "\(kind.rawValue): \(difference(of: x, y))"
        }
        return a == b ? "no difference" : difference(of: a, b)
    }

    /// Where two values' descriptions part, with a little of each from there.
    static func difference<T>(of a: T, _ b: T) -> String {
        func text(_ value: T) -> [Character] { Array(String(describing: value).replacingOccurrences(of: "DogTagsKit.", with: "")) }
        let x = text(a), y = text(b)
        var index = 0
        while index < min(x.count, y.count), x[index] == y[index] { index += 1 }
        let start = max(0, index - 32)
        func excerpt(_ characters: [Character]) -> String { String(characters[min(start, characters.count)..<min(index + 48, characters.count)]) }
        return "“…\(excerpt(x))…”, against “…\(excerpt(y))…”"
    }

    // MARK: Files

    /// A picture drawn with CoreGraphics, as a PNG.
    static func makePNG(width: Int, height: Int) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(srgbRed: 0.12, green: 0.37, blue: 0.68, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(srgbRed: 0.98, green: 0.75, blue: 0.2, alpha: 1))
        context.fillEllipse(in: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// A PDF file's page sizes, in points, as the pages show (a page turned a quarter the other way round). Nil if it
    /// isn't a PDF.
    static func pageSizes(ofPDF url: URL) -> [CGSize]? {
        guard let pdf = CGPDFDocument(url as CFURL) else { return nil }
        return stride(from: 1, through: pdf.numberOfPages, by: 1).compactMap { number in
            guard let page = pdf.page(at: number) else { return nil }
            let box = page.getBoxRect(.mediaBox)
            return page.rotationAngle % 180 != 0 ? CGSize(width: box.height, height: box.width) : box.size
        }
    }

    /// A picture file's size in pixels, and the resolution it records. Nil if it isn't a picture.
    static func pixelSize(ofPicture url: URL) -> (width: Int, height: Int, dpi: Double)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return (image.width, image.height, properties?[kCGImagePropertyDPIWidth] as? Double ?? 0)
    }
}

/// What the self-test's steps share: the badge window they drive, and what they've opened and made.
final class SelfTestRun {
    /// The badge window the steps drive: the new badge's, then, once it's saved and opened again, the saved badge's.
    var badgeWindow: BadgeWindowController
    /// The documents the test opened, closed at the end.
    var documents: [NSDocument] = []
    /// The test's own folder in the app's temporary folder, deleted at the end.
    let folder: URL
    /// The windows open before the test began, which it leaves alone.
    let windowsBefore: Set<ObjectIdentifier>

    init(window: BadgeWindowController, folder: URL, windowsBefore: Set<ObjectIdentifier>) {
        badgeWindow = window
        self.folder = folder
        self.windowsBefore = windowsBefore
    }

    var document: BadgeDocument? { badgeWindow.badgeDocument }
    var controller: DesignController { badgeWindow.controller }
    var canvas: CardCanvasView { badgeWindow.canvas }
    var window: NSWindow { badgeWindow.window ?? NSWindow() }
    var design: BadgeDesign { controller.design }
    /// The side shown.
    var side: CardSide { controller.side }
    var selection: [LayerID] { controller.selectedLayerIDs }
    var undoName: String { controller.undoManager?.undoActionName ?? "" }

    func layer(_ id: LayerID?) -> Layer? { id.flatMap { design.find($0)?.layer } }
    func placement(_ id: LayerID?) -> Placement? { layer(id)?.placement }
    func text(_ id: LayerID?) -> String { layer(id)?.text?.string ?? "<no text layer>" }

    /// A point on the card, in millimeters, in the canvas view.
    func viewPoint(card point: CGPoint) -> CGPoint { canvas.viewPoint(fromCard: point) }
    /// A point in the canvas view, in the window.
    func windowPoint(view point: CGPoint) -> NSPoint { canvas.convert(point, to: nil) }
    /// A point on the card, in millimeters, in the window.
    func windowPoint(card point: CGPoint) -> NSPoint { windowPoint(view: viewPoint(card: point)) }

    func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
}
#endif
