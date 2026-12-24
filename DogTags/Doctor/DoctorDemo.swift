#if DEBUG
import AppKit
import DogTagsKit

/// `-DTDoctorDemo all` pictures every state of Printer Doctor's window with invented printers, in light and dark at its usual size and
/// in light at its smallest, printing each PNG as base64 after `DTDoctorDemoData <name>: `. `-DTDoctorDemo ready,rosetta` pictures only
/// some. Its buttons do nothing.
enum DoctorDemo {
    private enum Screen: String, CaseIterable {
        case ready, abilities, details, rosetta, profiles, plugged, many, generic, unknown, office, twins, noCards, nothing, looking, again, bothWays, idp, magicard, seaory, zebra
    }

    static func runIfRequested() {
        guard let names = UserDefaults.standard.string(forKey: "DTDoctorDemo") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task {
                let only = names.components(separatedBy: ",")
                for screen in Screen.allCases where names == "all" || only.contains(screen.rawValue) {
                    for (name, isDark, size) in [("light", false, PrinterDoctorWindowController.usualSize), ("dark", true, PrinterDoctorWindowController.usualSize),
                                                 ("small", false, PrinterDoctorWindowController.smallestSize)] {
                        NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
                        await picture(screen, size: size, name: "\(screen.rawValue)-\(name)")
                    }
                }
                fflush(stdout)
                exit(0)
            }
        }
    }

    private static func picture(_ screen: Screen, size: NSSize, name: String) async {
        let cases = Dictionary(uniqueKeysWithValues: DoctorSamples.cases.map { ($0.name, $0) })
        func printer(_ name: String, called title: String? = nil) -> PrinterRegistry.Printer {
            let printer = cases[name]!.printer
            guard let title else { return printer }
            var report = printer.report, profile = printer.profile
            report.name = title
            report.queue = report.queue.map { _ in title.replacingOccurrences(of: " ", with: "_") }
            profile.name = title
            return .init(report: report, profile: profile)
        }
        var host = DoctorSamples.host, printers = [printer("ready"), printer("offline", called: "Reception Badge Printer"), printer("office"), printer("office without paper", called: "Upstairs"), printer("plugged")]
        var chosen = 0
        switch screen {
        case .ready, .abilities, .details, .again: printers[0] = printer("notes")
        case .rosetta:
            printers[0] = printer("Rosetta missing")
            host = cases["Rosetta missing"]!.host
        case .profiles: printers[0] = printer("closed profiles")
        case .plugged: chosen = 4
        case .many: printers[0] = printer("many")
        case .generic: printers[0] = printer("generic", called: "Badge Printer")
        case .unknown: printers[0] = printer("unknown", called: "Badge Printer by the Side Door of the Main Building")
        case .office: chosen = 2
        case .twins: printers = [printer("plugged"), printer("not added"), printer("office")]
        case .noCards: printers = [printer("office"), printer("office without paper", called: "Upstairs"), printer("scanner", called: "Scanner")]
        case .nothing, .looking: printers = []
        case .bothWays: printers[0] = printer("sold both ways")
        case .idp, .magicard, .seaory, .zebra:
            // What the real catalog says of a maker's first printer.
            if let maker = PrinterCatalog.standard.makers.first(where: { $0.id == screen.rawValue }) { printers = [DoctorSamples.known(maker, maker.models[0])] }
        }
        var looks = 0
        let model = DoctorModel(catalog: DoctorSamples.catalog, actions: DoctorSamples.Notes().actions) {
            looks += 1
            // Held in the middle of its first look, or of a later one.
            if screen == .looking || (screen == .again && looks > 1) { try? await Task.sleep(for: .seconds(600)) }
            return .init(host: host, printers: printers)
        }
        let controller = PrinterDoctorWindowController(model: model), window = controller.window!
        window.setFrame(NSRect(origin: NSPoint(x: 80, y: 80), size: size), display: true)
        window.orderFrontRegardless()
        if screen == .looking {
            Task { await model.check() }
        } else {
            await model.check()
            if printers.indices.contains(chosen), screen != .noCards { model.choice = model.printers.first { $0.printer == printers[chosen] }.map { .printer($0.id) } }
        }
        if screen == .again { Task { await model.check() } }
        try? await Task.sleep(for: .milliseconds(700))
        if screen == .details { _ = await PrintBench.press("Details", in: window) }
        if [.details, .abilities, .bothWays, .idp, .magicard, .seaory, .zebra].contains(screen) {
            try? await Task.sleep(for: .milliseconds(500))
            scroll(window, toEnd: screen == .details)
            try? await Task.sleep(for: .milliseconds(300))
        }
        snapshot(window, name)
        window.close()
    }

    /// Scrolls the right side, which is the scroll view that's furthest right.
    private static func scroll(_ window: NSWindow, toEnd: Bool) {
        func views(in view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(views) }
        guard let view = window.contentView.map(views)?.max(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }), let content = view.documentView else { return }
        let end = max(content.frame.height - view.contentView.bounds.height + view.contentInsets.bottom, 0), place = toEnd ? end : min(end, 260)
        view.contentView.scroll(to: NSPoint(x: 0, y: content.isFlipped ? place : end - place))
        view.reflectScrolledClipView(view.contentView)
    }

    /// Prints a PNG of a window as the window server draws it.
    private static func snapshot(_ window: NSWindow, _ name: String) {
        typealias Create = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        var numbers = [UnsafeRawPointer(bitPattern: UInt(window.windowNumber))]
        guard let array = numbers.withUnsafeMutableBufferPointer({ CFArrayCreate(nil, $0.baseAddress, $0.count, nil) }),
              let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray"),
              let image = unsafeBitCast(symbol, to: Create.self)(.null, array, 1 << 0 | 1 << 4)?.takeRetainedValue(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return print("DTDoctorDemo: no picture of \(name)") }
        print("DTDoctorDemo: \(name) window=\(window.frame.size)")
        print("DTDoctorDemoData \(name).png: " + png.base64EncodedString())
    }
}
#endif
