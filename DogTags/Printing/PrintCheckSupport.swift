#if DEBUG
import AppKit
import DogTagsKit
import PDFKit

/// What the print check and its snapshots work with: a badge of their own with invented people, pages read back from PDFs, and
/// ways to press what a person would.
enum PrintBench {
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DTPrintCheck", isDirectory: true)

    /// Starts afresh: an empty folder, preferences of its own, and every print sent to a file in the folder.
    static func begin() {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        UserDefaults.standard.removePersistentDomain(forName: suite)
        if let store = UserDefaults(suiteName: suite) { SheetPreferences.store = store }
        PrintRehearsal.file = file
        // Whatever printer this Mac has, the pages are the ones an ordinary printer gets.
        CardPrinters.standIn = { _ in nil }
        watchForAlerts()
    }

    /// The words of alerts macOS put up by itself, such as when a print can't be made. Nobody's there to answer them.
    private(set) static var alerts: [String] = []
    private static var watch: Timer?

    private static func texts(_ view: NSView?) -> [String] {
        guard let view else { return [] }
        return ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(texts)
    }

    /// Whether a window is macOS's progress panel for a print, which goes by itself.
    static func isProgress(_ window: NSWindow) -> Bool { window.isVisible && window.className.contains("ProgressPanel") }

    private static func watchForAlerts() {
        let watch = Timer(timeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let window = NSApp.modalWindow, !isProgress(window) else { return }
                alerts.append(texts(window.contentView).filter { !$0.isEmpty }.joined(separator: " / "))
                print("DTPrintCheck: an alert was put up and closed: \(alerts.last ?? "")")
                NSApp.abortModal()
            }
        }
        RunLoop.main.add(watch, forMode: .common)
        self.watch = watch
    }

    static func end() {
        watch?.invalidate()
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private static let suite = "DTPrintCheck"
    static let file = folder.appendingPathComponent("Printed.pdf")
    static let front = RGBAColor(hex: "#E0401F")!, back = RGBAColor(hex: "#1F60E0")!

    static func name(_ index: Int) -> String {
        let firsts = ["Ana", "Bo", "Chidi", "Dana", "Emre", "Fatima", "Goran", "Hana", "Ivo", "Jun", "Katarzyna", "Lars"]
        let lasts = ["Silva", "Chen", "Okafor", "Whitfield", "Yılmaz", "Haddad", "Novak", "Sato", "Marek", "Park", "Lind"]
        return "\(firsts[index % firsts.count]) \(lasts[index % lasts.count])" + (index >= 132 ? " \(index)" : "")
    }

    /// A two-sided badge, red on the front and blue on the back so a printed page says which it is, with a name and a barcode.
    /// `spoiled` leaves the third person without a job title and the fourth with a number its barcode can't hold.
    static func design(people: Int, spoiled: Bool = false) -> BadgeDesign {
        let name = DataField(name: "Full Name"), title = DataField(name: "Job Title"), number = DataField(name: "Number")
        var data = BadgeData(fields: [name, title, number])
        data.records = (0..<people).map { index in
            let isSpoiled = spoiled && index == 3
            return BadgeRecord(values: [name.id: self.name(index), title.id: spoiled && index == 2 ? "" : ["Engineer", "Nurse", "Technician"][index % 3],
                                        number.id: isSpoiled ? "ABC" : String(format: "%04d", index + 1)])
        }
        func text(_ string: String, _ y: Double) -> Layer {
            Layer(name: string, content: .text(TextContent(string: string, font: .bold.withSize(14), color: .white, alignment: .left, fit: .shrinkToFit)),
                  placement: Placement(x: 12, y: y, width: 60, height: 9))
        }
        let code = Layer(name: "Barcode", content: .barcode(BarcodeContent(symbology: .interleaved2of5, value: "{Number}")), placement: Placement(x: 12, y: 30, width: 50, height: 14))
        return BadgeDesign(front: CardSide(background: .solid(front), layers: [text("{Full Name}", 8), text("{Job Title}", 18)]),
                           back: CardSide(background: .solid(back), layers: [text("Back of {Full Name}", 8), code]), data: data)
    }

    /// A badge's window on screen.
    static func open(_ design: BadgeDesign) -> (document: BadgeDocument, window: BadgeWindowController) {
        let document = BadgeDocument(design: design)
        document.makeWindowControllers()
        let window = document.windowControllers[0] as! BadgeWindowController
        window.window?.makeKeyAndOrderFront(nil)
        return (document, window)
    }

    /// Closes a window without asking about its changes.
    static func close(_ document: BadgeDocument) {
        document.updateChangeCount(.changeCleared)
        document.windowControllers.first?.window?.close()
        document.close()
    }

    /// Lets the window, its sheets and any work catch up, until a condition holds.
    @discardableResult
    static func wait(_ seconds: Double = 30, until condition: () -> Bool) async -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while !condition() {
            guard Date() < end else { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    // MARK: Pressing things

    /// Something in a window, as VoiceOver finds it.
    struct Control {
        fileprivate let element: Element
        let role: String
        /// What it's called, or for words on their own, what they say.
        let label: String
        /// What VoiceOver calls it: its own name, or the words beside it that are said to be its title. Nil for a part of something else, like
        /// a scroll bar's or a stepper's arrow.
        var spokenName: String? {
            if let part = PrintBench.value(of: element, "AXSubrole") as? String, part.hasSuffix("Arrow") || part.hasSuffix("Page") { return nil }
            guard label.isEmpty, let title = element.title else { return label }
            return ["AXValue", "AXTitle", "AXDescription"].lazy.compactMap { PrintBench.value(of: title, $0) as? String }.first { !$0.isEmpty } ?? ""
        }

        var isEnabled: Bool { PrintBench.value(of: element, "AXEnabled") as? Bool ?? true }
        /// In the screen's coordinates, from the bottom-left corner.
        var frame: CGRect { PrintBench.frame(of: element) }
        func press() -> Bool {
            switch element {
            case let .told(element): return AXUIElementPerformAction(element, "AXPress" as CFString) == .success
            case let .own(object):
                // AppKit's buttons press, and say they didn't.
                return object.accessibilityPerformPress() || object is NSView || object is NSCell
            }
        }
        /// Whether a press that did nothing says so.
        fileprivate var canTryAgain: Bool { if case .own = element { true } else { false } }
    }

    /// Part of a window: as macOS tells it to VoiceOver, or as the app would tell macOS. While the screen is locked macOS tells nobody about
    /// any window, so checks look at the app's own side of it then.
    fileprivate enum Element {
        case told(AXUIElement), own(any NSAccessibilityProtocol)

        init?(_ part: Any?) {
            // SwiftUI's parts answer for it without saying so.
            guard let object = part as? NSObject, object.responds(to: #selector(NSAccessibilityProtocol.accessibilityRole)),
                  object.responds(to: #selector(NSAccessibilityProtocol.accessibilityChildren)) else { return nil }
            self = .own(unsafeBitCast(object, to: (any NSAccessibilityProtocol).self))
        }

        var children: [Element] {
            switch self {
            case .told: return (PrintBench.value(of: self, "AXChildren") as? [AXUIElement] ?? []).map(Element.told)
            case let .own(object):
                // A list gives its rows by themselves.
                if let list = object as? NSTableView { return (0..<list.numberOfRows).compactMap { list.rowView(atRow: $0, makeIfNecessary: false) }.flatMap(\.subviews).compactMap(Element.init) }
                return (object.accessibilityChildren() ?? []).compactMap(Element.init)
            }
        }

        /// What names it, if something else does.
        var title: Element? {
            switch self {
            case .told:
                guard let title = PrintBench.value(of: self, "AXTitleUIElement"), CFGetTypeID(title as CFTypeRef) == AXUIElementGetTypeID() else { return nil }
                return .told(title as! AXUIElement)
            case let .own(object): return Element(object.accessibilityTitleUIElement())
            }
        }
    }

    /// Everything in a window. SwiftUI only lists its controls for the accessibility interface, which an app may use on itself.
    static func controls(in window: NSWindow?) -> [Control] {
        guard let window, let top = element(of: window) else { return [] }
        var found: [Control] = []
        func look(_ element: Element, _ depth: Int) {
            guard depth < 40, found.count < 5_000 else { return }
            let role = value(of: element, "AXRole") as? String ?? ""
            let names = ["AXDescription", "AXTitle"] + (role == "AXStaticText" ? ["AXValue"] : [])
            found.append(Control(element: element, role: role, label: names.lazy.compactMap { value(of: element, $0) as? String }.first { !$0.isEmpty } ?? ""))
            for child in element.children { look(child, depth + 1) }
        }
        look(top, 0)
        return found
    }

    /// Everything said in a window, a line each.
    static func words(in window: NSWindow?) -> String { controls(in: window).map(\.label).filter { !$0.isEmpty }.joined(separator: "\n") }

    fileprivate static func value(of element: Element, _ name: String) -> Any? {
        switch element {
        case let .told(element):
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        case let .own(object):
            // SwiftUI can answer with styled words where plain ones are promised, which would throw on their way into Swift.
            func said(by part: Any, _ selector: Selector) -> Any? {
                guard let part = part as? NSObject, part.responds(to: selector), let said = part.perform(selector)?.takeUnretainedValue() else { return nil }
                return (said as? NSAttributedString)?.string ?? said
            }
            return switch name {
            case "AXRole": object.accessibilityRole()?.rawValue
            case "AXSubrole": object.accessibilitySubrole()?.rawValue
            // A button is there as its cell, and its name can be the button's own.
            case "AXDescription": ((object as? NSCell)?.controlView as? NSButton)?.accessibilityLabel() ?? said(by: object, #selector(NSAccessibilityProtocol.accessibilityLabel))
            case "AXTitle": said(by: object, #selector(NSAccessibilityProtocol.accessibilityTitle))
            case "AXValue": said(by: object, #selector(NSAccessibilityProtocol.accessibilityValue as (any NSAccessibilityProtocol) -> () -> Any?))
            case "AXEnabled": object.isAccessibilityEnabled()
            default: nil
            }
        }
    }

    fileprivate static func frame(of element: Element) -> CGRect {
        if case let .own(object) = element { return object.accessibilityFrame() }
        var origin = CGPoint.zero, size = CGSize.zero
        guard let position = value(of: element, "AXPosition"), let extent = value(of: element, "AXSize"), CFGetTypeID(position as CFTypeRef) == AXValueGetTypeID(),
              CFGetTypeID(extent as CFTypeRef) == AXValueGetTypeID() else { return .zero }
        AXValueGetValue(position as! AXValue, .cgPoint, &origin)
        AXValueGetValue(extent as! AXValue, .cgSize, &size)
        // Accessibility counts down from the top of the first screen.
        return CGRect(x: origin.x, y: (NSScreen.screens.first?.frame.height ?? 0) - origin.y - size.height, width: size.width, height: size.height)
    }

    /// A window or a sheet on one, found by where it is.
    private static func element(of window: NSWindow) -> Element? {
        let app = Element.told(AXUIElementCreateApplication(getpid())), windows = (value(of: app, "AXWindows") as? [AXUIElement] ?? []).map(Element.told)
        // Behind a locked screen, what's listed as the app's windows aren't any.
        if !windows.contains(where: { value(of: $0, "AXRole") as? String == "AXWindow" }) { return Element(window) }
        let sheets = windows.flatMap { $0.children.filter { value(of: $0, "AXRole") as? String == "AXSheet" } }
        func matches(_ element: Element) -> Bool {
            let frame = frame(of: element)
            return abs(frame.midX - window.frame.midX) < 2 && abs(frame.midY - window.frame.midY) < 2 && abs(frame.width - window.frame.width) < 2
        }
        return (window.isSheet ? sheets + windows : windows).first(where: matches)
    }

    static func button(_ title: String, in window: NSWindow?) -> Control? {
        controls(in: window).first { $0.label == title && ["AXButton", "AXMenuButton", "AXPopUpButton"].contains($0.role) }
    }

    /// Presses a button, once it's there and enabled. False when it isn't.
    static func press(_ title: String, in window: NSWindow?) async -> Bool {
        var isPressed = false
        // A button that's just being replaced does nothing, and the new one is pressed instead.
        await wait(5) {
            guard let button = button(title, in: window), button.isEnabled else { return false }
            isPressed = button.press()
            return isPressed || !button.canTryAgain
        }
        return isPressed
    }

    static func press(_ key: String, code: UInt16, in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                                               isARepeat: false, keyCode: code) else { continue }
            window.sendEvent(event)
        }
    }

    static func click(at point: CGPoint, in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { mouse(type, at: point, in: window) }
    }

    /// One part of a click, or of a drag.
    static func mouse(_ type: NSEvent.EventType, at point: CGPoint, in window: NSWindow) {
        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                             pressure: type == .leftMouseUp ? 0 : 1) else { return }
        window.sendEvent(event)
    }
}

/// A picture a page of a PDF is made of: its pixels, and where it's drawn.
struct PlacedPicture {
    let width: Int, height: Int
    /// Red, green and blue, a byte each, from the top-left corner.
    let pixels: Data
    /// From the unit square to the page, in points up from the bottom-left corner.
    let transform: CGAffineTransform
    let isSmoothed: Bool

    /// Every picture on a page, read from what the page is written with.
    static func all(on page: CGPDFPage) -> [PlacedPicture] {
        final class Reader {
            var found: [PlacedPicture] = [], current = CGAffineTransform.identity, kept: [CGAffineTransform] = []
        }
        let reader = Reader(), content = CGPDFContentStreamCreateWithPage(page)
        guard let table = CGPDFOperatorTableCreate() else { return [] }
        CGPDFOperatorTableSetCallback(table, "q") { _, info in
            let reader = Unmanaged<Reader>.fromOpaque(info!).takeUnretainedValue()
            reader.kept.append(reader.current)
        }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in
            let reader = Unmanaged<Reader>.fromOpaque(info!).takeUnretainedValue()
            if let last = reader.kept.popLast() { reader.current = last }
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            let reader = Unmanaged<Reader>.fromOpaque(info!).takeUnretainedValue()
            var numbers = [CGPDFReal](repeating: 0, count: 6)
            for index in numbers.indices.reversed() { CGPDFScannerPopNumber(scanner, &numbers[index]) }
            reader.current = CGAffineTransform(a: numbers[0], b: numbers[1], c: numbers[2], d: numbers[3], tx: numbers[4], ty: numbers[5]).concatenating(reader.current)
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            let reader = Unmanaged<Reader>.fromOpaque(info!).takeUnretainedValue()
            var name: UnsafePointer<CChar>?, stream: CGPDFStreamRef?
            guard CGPDFScannerPopName(scanner, &name), let name, let object = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), "XObject", name),
                  CGPDFObjectGetValue(object, .stream, &stream), let stream, let facts = CGPDFStreamGetDictionary(stream) else { return }
            var kind: UnsafePointer<CChar>?, width: CGPDFInteger = 0, height: CGPDFInteger = 0, smooth: CGPDFBoolean = 0, format = CGPDFDataFormat.raw
            guard CGPDFDictionaryGetName(facts, "Subtype", &kind), let kind, String(cString: kind) == "Image", CGPDFDictionaryGetInteger(facts, "Width", &width),
                  CGPDFDictionaryGetInteger(facts, "Height", &height), let data = CGPDFStreamCopyData(stream, &format) as Data? else { return }
            CGPDFDictionaryGetBoolean(facts, "Interpolate", &smooth)
            reader.found.append(PlacedPicture(width: width, height: height, pixels: data, transform: reader.current, isSmoothed: smooth != 0))
        }
        let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(reader).toOpaque())
        CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
        CGPDFContentStreamRelease(content)
        CGPDFOperatorTableRelease(table)
        return reader.found
    }
}

/// Pages read back from a PDF.
struct PrintedPDF {
    let document: PDFDocument
    var count: Int { document.pageCount }

    init?(_ url: URL = PrintBench.file) {
        guard let data = try? Data(contentsOf: url), let document = PDFDocument(data: data) else { return nil }
        self.document = document
    }

    /// The words on a page, counting from 1.
    func text(_ page: Int) -> String { document.page(at: page - 1)?.string ?? "" }

    /// A page's size in millimeters, the way up it's read.
    func size(_ page: Int) -> CGSize {
        guard let page = document.page(at: page - 1) else { return .zero }
        let box = page.bounds(for: .mediaBox).size, isTurned = page.rotation % 180 != 0
        let width = Units.millimeters(fromPoints: box.width), height = Units.millimeters(fromPoints: box.height)
        return isTurned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// The pictures a page is made of.
    func pictures(_ number: Int) -> [PlacedPicture] { document.page(at: number - 1)?.pageRef.map(PlacedPicture.all) ?? [] }

    /// A page as a picture, `scale` pixels to a millimeter.
    func picture(_ number: Int, scale: Double = 10) -> PagePicture? {
        guard let page = document.page(at: number - 1)?.pageRef else { return nil }
        let size = size(number)
        return PagePicture(page: page, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()), scale: scale)
    }
}

/// A page's pixels, found by millimeters from its top-left corner.
struct PagePicture {
    let width: Int, height: Int, scale: Double
    private var pixels: [UInt8]

    init?(page: CGPDFPage, width: Int, height: Int, scale: Double) {
        guard width > 0, height > 0, width < 20_000, height < 20_000 else { return nil }
        self.width = width
        self.height = height
        self.scale = scale
        pixels = [UInt8](repeating: 255, count: width * height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            // The drawing transform only makes pages smaller, so the page is drawn at its own size and the context scaled.
            let points = scale / Units.pointsPerMillimeter
            context.scaleBy(x: points, y: points)
            context.concatenate(page.getDrawingTransform(.mediaBox, rect: CGRect(x: 0, y: 0, width: Double(width) / points, height: Double(height) / points),
                                                         rotate: 0, preserveAspectRatio: false))
            context.drawPDFPage(page)
        }
    }

    private func pixel(_ x: Int, _ y: Int) -> (red: Int, green: Int, blue: Int) {
        guard (0..<width).contains(x), (0..<height).contains(y) else { return (-1, -1, -1) }
        let start = (y * width + x) * 4
        return (Int(pixels[start]), Int(pixels[start + 1]), Int(pixels[start + 2]))
    }

    /// What's at a point: a front, a back, blank paper, or something else.
    enum Kind { case front, back, blank, other }

    func kind(_ x: Double, _ y: Double) -> Kind { kind(pixel(Int(x * scale), Int(y * scale))) }

    private func kind(_ color: (red: Int, green: Int, blue: Int)) -> Kind {
        if color.red > 250, color.green > 250, color.blue > 250 { return .blank }
        if color.red > 180, color.green < 110, color.blue < 90 { return .front }
        if color.blue > 180, color.green < 140, color.red < 90 { return .back }
        return .other
    }

    /// Where the first ink is, in millimeters, going right along a row, and going down a column.
    func firstInk(alongRow y: Double) -> Double? {
        (0..<width).first { kind(pixel($0, Int(y * scale))) != .blank }.map { Double($0) / scale }
    }

    func firstInk(downColumn x: Double) -> Double? {
        (0..<height).first { kind(pixel(Int(x * scale), $0)) != .blank }.map { Double($0) / scale }
    }

    /// The widths, in pixels, of the runs of dark along a row between two points: a barcode's bars.
    func darkRuns(alongRow y: Double, from start: Double, to end: Double) -> [Int] {
        var runs: [Int] = [], current = 0
        for x in Int(start * scale)..<Int(end * scale) {
            let color = pixel(x, Int(y * scale))
            if color.red + color.green + color.blue < 200 { current += 1 } else if current > 0 { runs.append(current); current = 0 }
        }
        return current > 0 ? runs + [current] : runs
    }
}
#endif
