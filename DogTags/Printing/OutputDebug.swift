#if DEBUG
import AppKit
import DogTagsKit

/// Launch arguments for checking exports, printing, the template chooser and the shortcuts panel without clicking
/// through them. They're handled here, beside the code they check, so the shared debug options stay as they are. Use
/// them one at a time, without `-DTSnapshot` (except where it says); each quits the app when it's done.
///
/// - `-DTPrintToFile name.pdf` prints the badge through the real print operation to a PDF in the app's temporary folder
///   (no panels; the job is only saved to the file, never sent to a printer), then lists the paper it chose and the
///   PDF's pages and their sizes, which it checks (a page a side, each the card's size). `-DTPrintSides front|back|both`
///   and `-DTPrintBleed YES` choose what prints, and `-DTPrintStock badge4x3 -DTPrintOrientation portrait` prints a
///   blank card of that kind instead of the badge; with `-DTSnapshotPrint YES` the PDF follows as base64 after
///   `DTPrintToFileData: `. The paper matcher is checked on made-up paper lists too. It exits 1 if anything's wrong.
/// - `-DTExportCheck YES` makes the PDF and PNG exports (PDFs with and without the bleed; each side at 300 and 600 dpi)
///   in the temporary folder, and lists and checks their sizes, resolutions and transparent corners, exiting 1 if any
///   is wrong. With `-DTSnapshotPrint YES` the front's 300 dpi PNG follows as base64 after `DTSnapshotData: `.
/// - `-DTOutputOptions name.png` pictures the PDF and PNG export options and the print panel's section in a window of
///   their own; `-DTExportPNGSheet YES`, used with `-DTSnapshot`, opens Export as PNG's options sheet on the badge.
/// - `-DTTemplateChooser name.png` opens File ▸ New from Template; `-DTShortcuts name.png` opens Help ▸ Keyboard
///   Shortcuts. Either is pictured to the temporary folder (and, with `-DTSnapshotPrint YES`, printed as base64 after
///   `DTSnapshotData: `). `-DTTemplateKeys right,down,return` presses keys in the chooser (arrows, return, escape)
///   before it's pictured, and `-DTTemplateChoose 3` then opens its third choice; the newest badge is described.
/// - `-DTMenuCheck YES` (with `-DTSample YES`) types every menu shortcut on a copy of the menu bar and checks for clashes,
///   a second Open Recent, missing standard items, actions with no responder and titles out of Title Case (see
///   `MenuCheck`), exiting 1 if anything's wrong.
/// - `-DTPrintCheck YES` checks printing people's badges, sheets, alignment, the print history and exports (see `PrintCheck`), and
///   `-DTPrintSnapshots YES` pictures their screens (see `PrintSnapshots`).
/// - `-DTDocumentCheck YES` checks saving, reading, Revert, damaged files and the missing-picture warning through
///   AppKit's document code (see `DocumentCheck`), exiting 1 if anything's wrong.
enum OutputDebug {
    /// Runs the options once the app has finished launching. Called as the document controller is made, before then.
    static func runOnceLaunched() {
        _ = NotificationCenter.default.addObserver(forName: NSApplication.didFinishLaunchingNotification, object: nil,
                                                   queue: .main) { _ in
            MainActor.assumeIsolated { runIfRequested() }
        }
    }

    private static func runIfRequested() {
        PhotosCheck.runIfRequested()
        PrintCheck.runIfRequested()
        PrintSnapshots.runIfRequested()
        let defaults = UserDefaults.standard
        if let name = defaults.string(forKey: "DTTemplateChooser") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                NSApp.activate()
                TemplateChooserWindowController.show()
            }
            if let keys = defaults.string(forKey: "DTTemplateKeys") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                    guard let window = TemplateChooserWindowController.shared?.window else { return }
                    for key in keys.split(separator: ",") { pressKey(String(key), in: window) }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                let before = NSDocumentController.shared.documents.count
                if let chooser = TemplateChooserWindowController.shared, let window = chooser.window {
                    picture(window, name: name)
                    let index = defaults.integer(forKey: "DTTemplateChoose")
                    if index > 0, chooser.debugChoose(at: index - 1) == nil { quit("DTTemplateChoose: no choice \(index)") }
                }
                // The badge just opened (by Choose, Return or a double-click) is the newest.
                if let document = NSDocumentController.shared.documents.last as? BadgeDocument {
                    let design = document.design
                    print("DTTemplateChooser: newest badge \"\(document.displayName ?? "")\" stock=\(design.stock.id) "
                          + "orientation=\(design.orientation.rawValue) sides=\(design.sides.map(\.rawValue)) layers=\(design.front.layers.count) "
                          + "untitled=\(document.fileURL == nil) canUndo=\(document.undoManager?.canUndo ?? false) "
                          + "windows=\(document.windowControllers.count)")
                }
                print("DTTemplateChooser: documents=\(before)→\(NSDocumentController.shared.documents.count) "
                      + "chooserOpen=\(TemplateChooserWindowController.shared != nil)")
                quit()
            }
        }
        if let name = defaults.string(forKey: "DTShortcuts") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                NSApp.activate()
                KeyboardShortcutsPanel.show()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                guard let panel = KeyboardShortcutsPanel.shared else { quit("DTShortcuts: no panel") }
                let groups = KeyboardShortcutsPanel.menuGroups(in: NSApp.mainMenu)
                print("DTShortcuts: " + groups.map { "\($0.title) \($0.entries.count)" }.joined(separator: ", "))
                picture(panel, name: name)
                quit()
            }
        }
        if let name = defaults.string(forKey: "DTOutputOptions") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { showOptionViews(name: name) }
        }
        if defaults.bool(forKey: "DTExportPNGSheet") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let window = NSApp.orderedWindows.lazy.compactMap { $0.windowController as? BadgeWindowController }.first
                window?.dtExportPNG(nil)
            }
        }
        if let name = defaults.string(forKey: "DTPrintToFile") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                let matched = checkPaperMatching()
                let printed = printToFile(name)
                matched && printed ? quit() : quit("DTPrintToFile: FAILED")
            }
        }
        if defaults.bool(forKey: "DTExportCheck") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                checkExports() ? quit() : quit("DTExportCheck: FAILED")
            }
        }
        if defaults.bool(forKey: "DTMenuCheck") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                MenuCheck.run() ? quit() : quit("DTMenuCheck: FAILED")
            }
        }
        if defaults.bool(forKey: "DTDocumentCheck") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                Task { await DocumentCheck.run() ? quit() : quit("DTDocumentCheck: FAILED") }
            }
        }
    }

    private static func quit(_ message: String? = nil) -> Never {
        if let message { print(message) }
        fflush(stdout)
        exit(message == nil ? 0 : 1)
    }

    /// The badge the options act on: the front badge window's, or the first one open.
    private static var document: BadgeDocument? {
        (NSApp.orderedWindows.lazy.compactMap { $0.windowController?.document as? BadgeDocument }.first)
            ?? NSDocumentController.shared.documents.lazy.compactMap { $0 as? BadgeDocument }.first
    }

    private static var temporaryFolder: URL { FileManager.default.temporaryDirectory }

    // MARK: Printing

    /// Prints the badge to a PDF and checks it has a page for each side printed, each the card's size (within the
    /// matcher's tolerance). Returns whether it does.
    private static func printToFile(_ name: String) -> Bool {
        let defaults = UserDefaults.standard
        // `-DTPrintStock badge4x3 -DTPrintOrientation portrait` prints a blank card of that kind instead.
        let stock = defaults.string(forKey: "DTPrintStock").flatMap(CardStock.standard(id:))
        let orientation = defaults.string(forKey: "DTPrintOrientation").flatMap(Orientation.init(rawValue:))
        let blank = stock != nil || orientation != nil ? BadgeDocument(design: .blank(stock: stock ?? .cr80, orientation: orientation ?? .landscape)) : nil
        guard let document = blank ?? document else { quit("DTPrintToFile: no badge") }
        let sides: [SideKind] = switch defaults.string(forKey: "DTPrintSides") {
        case "front": [.front]
        case "back": [.back]
        default: document.design.sides
        }
        let bleed = defaults.bool(forKey: "DTPrintBleed")
        let card = document.design.size

        // The paper the print operation is given, shown on a print info of its own.
        if let info = NSPrintInfo.shared.copy() as? NSPrintInfo {
            let choice = CardPaper.apply(cardSize: card, to: info)
            print(String(format: "DTPrintToFile: card %.2f × %.2f mm; printer \"%@\"; paper %@ %.2f × %.2f pt, turned %@; "
                         + "print info paper %.2f × %.2f pt, orientation %@, imageable %@, margins %.0f %.0f %.0f %.0f",
                         card.width, card.height, info.printer.name,
                         choice.printerPaperID ?? "custom", choice.paperSize.width, choice.paperSize.height, choice.isTurned ? "yes" : "no",
                         info.paperSize.width, info.paperSize.height, info.orientation == .landscape ? "landscape" : "portrait",
                         NSStringFromRect(info.imageablePageBounds), info.topMargin, info.leftMargin, info.bottomMargin, info.rightMargin))
        }

        // What File ▸ Print Badges runs (NSDocument's printDocument(_:) asks for it), looked at but not run.
        var wired = false
        if let operation = try? document.printOperation(withSettings: [:]) {
            let accessories = operation.printPanel.accessoryControllers.filter { $0 is BadgePrintAccessory }.count
            wired = operation.view is BadgePrintView && accessories == 1 && CardPaper.fits(operation.printInfo.paperSize, card: card)
            print("DTPrintToFile: the document's print operation has \(operation.view.map { "\(type(of: $0))" } ?? "no view"), "
                  + "\(accessories) badge section(s) in its panel, paper \(operation.printInfo.paperSize): \(wired ? "ok" : "FAILED")")
        }

        let url = temporaryFolder.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
        let printed = document.debugPrint(to: url, sides: sides, includesBleed: bleed)
        print("DTPrintToFile: printed=\(printed) sides=\(sides.map(\.rawValue)) bleed=\(bleed) to \(url.path)")
        guard let data = try? Data(contentsOf: url) else {
            print("DTPrintToFile: FAILED no file was written")
            return false
        }
        if defaults.bool(forKey: "DTSnapshotPrint") { print("DTPrintToFileData: " + data.base64EncodedString()) }
        let pages = describePDF(data, label: "DTPrintToFile")
        let right = wired && printed && pages.count == sides.count
            && pages.allSatisfy { CardPaper.fits($0, card: card) && ($0.width > $0.height) == (card.width > card.height) }
        print("DTPrintToFile: " + (right ? "ok" : "FAILED expected \(sides.count) page(s) the card's size and shape"))
        return right
    }

    /// Checks the paper matcher on made-up paper lists. Returns whether every check passed.
    private static func checkPaperMatching() -> Bool {
        typealias Paper = CardPaper.Candidate
        let cr80 = CGSize(width: 85.6, height: 53.98)
        let letter = Paper(width: 612, height: 792, margins: 76)
        func points(_ millimeters: Double) -> Double { Units.points(fromMillimeters: millimeters) }
        let checks: [(String, CGSize, [Paper], Int?)] = [
            ("a card printer's CR80, defined upright", cr80, [letter, Paper(width: 153.07, height: 242.65, margins: 0)], 1),
            ("a 54 × 86 mm card paper is within 1 mm", cr80, [letter, Paper(width: points(54), height: points(86), margins: 0)], 1),
            ("2 mm out is no match", cr80, [letter, Paper(width: points(56), height: points(86), margins: 0)], nil),
            ("the borderless twin wins", CGSize(width: 152.4, height: 101.6),
             [Paper(width: 288, height: 432, margins: 34), Paper(width: 288, height: 432, margins: 0)], 1),
            ("the closer of two borderless sizes wins", cr80,
             [Paper(width: points(54.5), height: points(86), margins: 0), Paper(width: points(54), height: points(85.6), margins: 0)], 1),
            ("only paper of other sizes", cr80, [letter, Paper(width: 595, height: 842, margins: 72)], nil),
        ]
        var failures = 0
        for (title, card, papers, expected) in checks {
            let found = CardPaper.bestMatch(forCard: card, among: papers)
            if found != expected {
                failures += 1
                print("DTPaperCheck: FAILED \(title): expected \(String(describing: expected)), got \(String(describing: found))")
            }
        }
        print("DTPaperCheck: \(checks.count - failures) of \(checks.count) passed")
        return failures == 0
    }

    // MARK: Exports

    /// Makes the exports and checks their pages, pixel sizes, recorded resolutions and transparent corners. Returns
    /// whether they're all right.
    private static func checkExports() -> Bool {
        guard let document else { quit("DTExportCheck: no badge") }
        let design = document.design, assets = document.assets
        print(String(format: "DTExportCheck: card %.2f × %.2f mm, bleed %.2f mm, sides %@", design.size.width, design.size.height,
                     design.margins.bleed, design.sides.map(\.rawValue).joined(separator: ", ")))
        var failures = 0
        for bleed in [false, true] {
            let data = BadgeExport.pdfData(of: design.sides, in: design, assets: assets, includesBleed: bleed)
            let name = bleed ? "export-check-bleed.pdf" : "export-check.pdf"
            try? data.write(to: temporaryFolder.appendingPathComponent(name))
            let extra = bleed ? design.margins.bleed * 2 : 0
            let expected = CGSize(width: Units.points(fromMillimeters: design.size.width + extra),
                                  height: Units.points(fromMillimeters: design.size.height + extra))
            let pages = describePDF(data, label: "DTExportCheck \(name)")
            if pages.count != design.sides.count || !pages.allSatisfy({ abs($0.width - expected.width) < 0.01 && abs($0.height - expected.height) < 0.01 }) {
                failures += 1
                print("DTExportCheck: FAILED \(name) should have \(design.sides.count) page(s) of \(expected)")
            }
        }
        var front300: Data?
        for side in design.sides {
            for dpi in BadgeExport.resolutions {
                guard let data = BadgeExport.pngData(of: side, in: design, assets: assets, dpi: dpi),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    failures += 1
                    print("DTExportCheck: FAILED no PNG of the \(side.rawValue) at \(Int(dpi)) dpi")
                    continue
                }
                if side == .front, dpi == 300 { front300 = data }
                let name = "export-check-\(side.rawValue)-\(Int(dpi)).png"
                try? data.write(to: temporaryFolder.appendingPathComponent(name))
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
                let recorded = (properties[kCGImagePropertyDPIWidth] as? Double) ?? 0
                let corner = alpha(of: image, x: 0, y: 0), center = alpha(of: image, x: image.width / 2, y: image.height / 2)
                let width = Int(Units.pixels(fromMillimeters: design.size.width, dpi: dpi).rounded())
                let height = Int(Units.pixels(fromMillimeters: design.size.height, dpi: dpi).rounded())
                // Square-cornered stock has no transparent corners to check.
                let right = image.width == width && image.height == height && recorded == dpi && center == 255
                    && (corner == 0 || design.stock.cornerRadius == 0)
                if !right { failures += 1 }
                print("DTExportCheck: \(right ? "" : "FAILED ")\(name) \(image.width) × \(image.height) px (expected \(width) × \(height)), "
                      + "\(Int(recorded.rounded())) dpi recorded, corner alpha \(corner), center alpha \(center)")
            }
        }
        if UserDefaults.standard.bool(forKey: "DTSnapshotPrint"), let front300 { print("DTSnapshotData: " + front300.base64EncodedString()) }
        print("DTExportCheck: " + (failures == 0 ? "ok" : "FAILED \(failures) check(s)"))
        return failures == 0
    }

    /// A pixel's alpha, 0 to 255, counting from the top-left.
    private static func alpha(of image: CGImage, x: Int, y: Int) -> Int {
        var pixel: [UInt8] = [0, 0, 0, 0]
        let drawn = pixel.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
            return true
        }
        return drawn ? Int(pixel[3]) : -1
    }

    /// Lists a PDF's pages and their sizes, and returns the sizes, in points.
    @discardableResult
    private static func describePDF(_ data: Data, label: String) -> [CGSize] {
        guard let provider = CGDataProvider(data: data as CFData), let pdf = CGPDFDocument(provider) else {
            print("\(label): FAILED not a PDF (\(data.count) bytes)")
            return []
        }
        print("\(label): \(pdf.numberOfPages) page\(pdf.numberOfPages == 1 ? "" : "s"), \(data.count) bytes")
        var sizes: [CGSize] = []
        for number in stride(from: 1, through: pdf.numberOfPages, by: 1) {
            guard let page = pdf.page(at: number) else { continue }
            let box = page.getBoxRect(.mediaBox)
            // A page turned a quarter is shown the other way round.
            let turned = page.rotationAngle % 180 != 0
            sizes.append(turned ? CGSize(width: box.height, height: box.width) : box.size)
            print(String(format: "%@: page %d is %.2f × %.2f pt (%.2f × %.2f mm), turned %d°", label, number, box.width, box.height,
                         Units.millimeters(fromPoints: box.width), Units.millimeters(fromPoints: box.height), page.rotationAngle))
        }
        return sizes
    }

    /// Presses a key ("left", "right", "up", "down", "return" or "escape") in a window, as the keyboard would.
    private static func pressKey(_ name: String, in window: NSWindow) {
        let keys: [String: (character: Int, code: UInt16, modifiers: NSEvent.ModifierFlags)] = [
            "left": (NSLeftArrowFunctionKey, 123, [.function, .numericPad]), "right": (NSRightArrowFunctionKey, 124, [.function, .numericPad]),
            "down": (NSDownArrowFunctionKey, 125, [.function, .numericPad]), "up": (NSUpArrowFunctionKey, 126, [.function, .numericPad]),
            "return": (0x0D, 36, []), "escape": (0x1B, 53, []),
        ]
        guard let key = keys[name], let scalar = Unicode.Scalar(key.character) else { return }
        let characters = String(Character(scalar))
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: key.modifiers,
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                               characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
                                               keyCode: key.code) else { continue }
            window.sendEvent(event)
        }
    }

    // MARK: Options

    /// The PDF and PNG export options and the print panel's section, one under another in a window of their own, as
    /// they'd show for the badge: a look at their layout without opening a save panel or a print panel.
    private static func showOptionViews(name: String) {
        guard let document else { quit("DTOutputOptions: no badge") }
        let design = document.design
        let run = document.badgeRun()
        let accessory = BadgePrintAccessory(choices: BadgePrintChoices(badges: run.standardChoice, sides: .standard(for: design), includesBleed: false),
                                            run: run, problems: ProblemCheck(run: run))
        let views = BadgeWindowController.debugExportOptionViews(for: design, currentSide: .front) + [accessory.view]
        let titles = ["Export as PDF: the save panel’s options", "Export as PNG: the options sheet’s", "Print: the print panel’s section"]
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        for (title, view) in zip(titles, views) {
            let label = NSTextField(labelWithString: title)
            label.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
            let box = NSBox()
            box.titlePosition = .noTitle
            box.contentView = view
            stack.addArrangedSubview(label)
            stack.addArrangedSubview(box)
            stack.setCustomSpacing(16, after: box)
        }
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Output Options"
        window.isReleasedWhenClosed = false
        window.contentView = stack
        window.setContentSize(stack.fittingSize)
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            // Kept until now, so its note about problems is up to date.
            withExtendedLifetime(accessory) { picture(window, name: name) }
            quit()
        }
    }

    // MARK: Pictures

    /// A PNG of one window as the window server draws it, written to the temporary folder (and printed as base64 with
    /// `-DTSnapshotPrint YES`). The window list function is looked up at run time: it's deprecated, but a debug build may
    /// still use it. Failing that, the window's views draw themselves.
    private static func picture(_ window: NSWindow, name: String) {
        var png: Data?
        typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        // Just this window (including window), unframed and at full resolution.
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
           let image = unsafeBitCast(symbol, to: Create.self)(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 3)?.takeRetainedValue() {
            png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        } else if let view = window.contentView?.superview ?? window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            print("DTSnapshot: drawn by the window's views")
            view.cacheDisplay(in: view.bounds, to: rep)
            png = rep.representation(using: .png, properties: [:])
        }
        guard let png else { quit("DTSnapshot: no picture") }
        let url = temporaryFolder.appendingPathComponent(name)
        try? png.write(to: url)
        print("DTSnapshot: window=\(window.frame.size) \(url.path)")
        if UserDefaults.standard.bool(forKey: "DTSnapshotPrint") { print("DTSnapshotData: " + png.base64EncodedString()) }
    }
}
#endif
