#if DEBUG
import AppKit
import DogTagsKit
import SwiftUI

/// Launch arguments used during development to check the app without clicking through it:
///
/// - `-DTSample YES` fills new badges with a sample design (front and back); `-DTSampleRecords 120` fills them with one that
///   has fields and 120 invented people.
/// - `-DTOpenFile name.dogtags` opens a file from the app's temporary folder.
/// - `-DTSnapshot name.png` writes a PNG of the front window to the app's temporary folder and quits; with
///   `-DTSnapshotPrint YES` it's also printed as base64 after `DTSnapshotData: `, since the sandbox container can't be
///   read from outside. `-DTBehind colors` (or dark) puts a window of the app's own under the pictured one, for glass.
/// - `-DTWindowWidth 1200 -DTWindowHeight 800`, `-DTZoom 4` (400%), `-DTSide back`, `-DTSelect 2` (the second
///   layer from the back), `-DTAppearance dark`, `-DTHideSidebar YES`, `-DTHideInspector YES`, `-DTSidebarTab records`, `-DTShowRecord 3` (the third
///   record on the card, and selected in the list).
enum DebugLaunchOptions {
    /// The sample design asked for, if one was.
    static var sample: BadgeDesign? {
        let records = UserDefaults.standard.integer(forKey: "DTSampleRecords")
        if records > 0 { return SampleDesign.makeWithRecords(records) }
        return UserDefaults.standard.bool(forKey: "DTSample") ? SampleDesign.make() : nil
    }
    /// The window `-DTOpenFile` opened, which the other options then act on.
    static var openedWindow: BadgeWindowController?

    static func runIfRequested() {
        let defaults = UserDefaults.standard
        if let appearance = defaults.string(forKey: "DTAppearance") {
            NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        if let file = defaults.string(forKey: "DTOpenFile") {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(file)
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, error in
                if let error { print("DTOpenFile: \(error.localizedDescription)") }
                openedWindow = document?.windowControllers.first as? BadgeWindowController
            }
        }
        if defaults.bool(forKey: "DTSelfTest") { SelfTest.start() }
        guard let name = defaults.string(forKey: "DTSnapshot") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            guard let controller = window else { return }
            NSApp.activate()
            controller.window?.makeKeyAndOrderFront(nil)
            let width = defaults.double(forKey: "DTWindowWidth"), height = defaults.double(forKey: "DTWindowHeight")
            if width > 0 || height > 0, let window = controller.window {
                window.setContentSize(NSSize(width: width > 0 ? width : window.contentLayoutRect.width,
                                             height: height > 0 ? height : window.contentLayoutRect.height))
            }
            if defaults.bool(forKey: "DTHideSidebar") { controller.sidebarItem.isCollapsed = true }
            if defaults.bool(forKey: "DTHideInspector") { controller.inspectorItem.isCollapsed = true }
            if defaults.string(forKey: "DTSide") == "back" { controller.controller.showSide(.back) }
            if let tab = defaults.string(forKey: "DTSidebarTab").flatMap(SidebarTab.init(rawValue:)) { controller.state.sidebarTab = tab }
            let record = defaults.integer(forKey: "DTShowRecord"), records = controller.controller.data.records
            if record > 0, records.indices.contains(record - 1) {
                controller.controller.showRecord(records[record - 1].id)
                controller.controller.selectRecords([records[record - 1].id])
            }
            let zoom = defaults.double(forKey: "DTZoom")
            if zoom > 0 { controller.canvasController.setZoom(zoom) }
            let index = defaults.integer(forKey: "DTSelect")
            let layers = controller.controller.side.layers
            if index > 0, layers.indices.contains(index - 1) { controller.controller.select([layers[index - 1].id]) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            let about = NSApp.windows.first { $0.isVisible && $0.title.hasPrefix("About") }
            guard let shown = about ?? window?.window else {
                print("DTSnapshot: no badge window")
                exit(1)
            }
            let behind = defaults.string(forKey: "DTBehind").map { backdrop($0, below: shown) }
            DispatchQueue.main.asyncAfter(deadline: .now() + (behind == nil ? 0 : 0.5)) {
                print("DTSnapshot: window=\(shown.frame.size)")
                if let png = picture(of: shown, behind: behind) {
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                    try? png.write(to: url)
                    print("DTSnapshot: \(url.path)")
                    if defaults.bool(forKey: "DTSnapshotPrint") { print("DTSnapshotData: " + png.base64EncodedString()) }
                }
                // Exit directly: quitting normally would wait on any open sheet or unsaved-changes prompt.
                fflush(stdout)
                exit(0)
            }
        }
    }

    /// The badge window the options act on.
    private static var window: BadgeWindowController? {
        openedWindow ?? NSApp.windows.compactMap { $0.windowController as? BadgeWindowController }.first
    }

    // MARK: Snapshots

    /// A window of colors (or near black), a little larger than `window` and just under it.
    private static func backdrop(_ kind: String, below window: NSWindow) -> NSWindow {
        let frame = window.frame.insetBy(dx: -200, dy: -200)
        let behind = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        behind.isReleasedWhenClosed = false
        behind.level = window.level
        let colors: [Color] = kind == "dark" ? [Color(white: 0.05), Color(white: 0.2)] : [.orange, .pink, .purple, .blue, .teal, .green]
        behind.contentView = NSHostingView(rootView: LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        behind.setFrame(frame, display: true)
        behind.order(.below, relativeTo: window.windowNumber)
        return behind
    }

    /// A PNG of `window` as it shows, with the app's sheets, panels and popovers over it, drawn by the window server
    /// (through the window list functions, looked up at run time: they're deprecated, but a debug build may still use
    /// them). With a backdrop, what's on screen down to the backdrop is pictured, the only way the window server draws
    /// what shows through the glass. Failing both, the window's views draw themselves.
    private static func picture(of window: NSWindow, behind: NSWindow?) -> Data? {
        let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let mine = all.compactMap { info -> (number: Int, frame: CGRect)? in
            guard info[kCGWindowOwnerPID as String] as? pid_t == getpid(), let number = info[kCGWindowNumber as String] as? Int,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else {
                return nil
            }
            return (number, frame)
        }
        let handle = UnsafeMutableRawPointer(bitPattern: -2)
        if let index = mine.firstIndex(where: { $0.number == window.windowNumber }) {
            let base = mine[index]
            let shown = mine[..<index].filter { $0.number != behind?.windowNumber && $0.frame.intersects(base.frame) } + [base]
            var area = shown.reduce(base.frame) { $0.union($1.frame) }
            if let behind, let backdrop = mine.first(where: { $0.number == behind.windowNumber }) { area = area.intersection(backdrop.frame) }
            // Unframed (no shadows), at full resolution.
            let options: UInt32 = 1 << 0 | 1 << 3
            var image: CGImage?
            if behind != nil {
                typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                if let symbol = dlsym(handle, "CGWindowListCreateImage") {
                    image = unsafeBitCast(symbol, to: Create.self)(area, 1 << 2 | 1 << 3, UInt32(shown[0].number), options)?.takeRetainedValue()
                }
            } else {
                typealias Create = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
                var identifiers = shown.map { UnsafeRawPointer(bitPattern: UInt($0.number)) }
                let array = identifiers.withUnsafeMutableBufferPointer { CFArrayCreate(nil, $0.baseAddress, $0.count, nil) }
                if let array, let symbol = dlsym(handle, "CGWindowListCreateImageFromArray") {
                    image = unsafeBitCast(symbol, to: Create.self)(area, array, options)?.takeRetainedValue()
                }
            }
            if let image { return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) }
        }
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        print("DTSnapshot: drawn by the window's views")
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}
#endif
