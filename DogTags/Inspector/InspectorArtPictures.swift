#if DEBUG
import AppKit
import DogTagsKit
import SwiftUI

/// `-DTArtPictures YES` (with `-DTSample YES`) pictures the inspector with each kind of security layer selected, at its narrowest and widest, light and dark, then the
/// whole window. Each is printed as "DTArtPicture <name>: <PNG in base 64>", and the app quits. The inspectors are in a window of their own, behind the rest.
enum InspectorArtPictures {
    private static var hasRun = false

    static func runIfRequested(_ controller: DesignController) {
        guard UserDefaults.standard.bool(forKey: "DTArtPictures"), !hasRun else { return }
        hasRun = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            Task {
                await run(controller)
                fflush(stdout)
                exit(0)
            }
        }
    }

    private static func run(_ controller: DesignController) async {
        guard let main = NSApp.windows.lazy.compactMap({ $0.windowController as? BadgeWindowController }).first(where: { $0.controller === controller }) else { return }
        main.sidebarItem.isCollapsed = false
        let scenes = scenes(main)
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 340, height: 1500), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: InspectorView(controller: controller).background(Color(nsColor: .windowBackgroundColor)))
        // As in a badge's window, where what doesn't fit is cut off rather than making the inspector wider.
        host.sizingOptions = []
        window.contentView = host
        window.orderBack(nil)
        for isDark in [false, true] {
            window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            for width in [250.0, 340.0] {
                window.setContentSize(NSSize(width: width, height: 1500))
                for (name, ids) in scenes {
                    controller.select(ids)
                    try? await Task.sleep(for: .milliseconds(250))
                    write(window, "\(name)-\(isDark ? "dark" : "light")-\(width < 300 ? "narrow" : "wide")")
                }
            }
        }
        window.close()
        for isDark in [false, true] {
            main.window?.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            controller.select(scenes.first?.ids ?? [])
            try? await Task.sleep(for: .milliseconds(600))
            if let window = main.window { write(window, "window-\(isDark ? "dark" : "light")") }
        }
    }

    /// Puts one of everything on the card with the menu's own commands, then changes some of them.
    private static func scenes(_ main: BadgeWindowController) -> [(name: String, ids: [LayerID])] {
        let controller = main.controller!
        func added(_ command: () -> Void) -> LayerID {
            command()
            return controller.selectedLayerIDs.first ?? UUID()
        }
        func pattern(_ kind: PatternKind) -> LayerID { added { main.dtInsertPattern(kind.rawValue) } }
        func change(_ id: LayerID, _ edit: (inout Layer) -> Void) { controller.editLayers([id], "Change", edit) }
        let rosette = pattern(.rosette), lines = pattern(.fineLines), ribbon = pattern(.ribbon), frame = pattern(.frame), words = pattern(.words), copyMark = pattern(.copyMark)
        change(lines) { $0.pattern?.ink = .linearGradient(DogTagsKit.Gradient(stops: InspectorBlend.all[1].stops, angle: 0)) }
        change(ribbon) {
            $0.pattern?.ink = .iridescent(Iridescence(palette: .rainbow))
            $0.channel = .overlayMask
        }
        let around = added { main.dtInsertMicrotext(nil) }, cut = added { main.dtInsertMicrotext(nil) }
        change(cut) {
            $0.microtext?.path = .wave
            $0.microtext?.font.size = 9
            $0.microtext?.string = "{Full Name} 🙂 {Nothing}"
            $0.placement.width = 12
        }
        controller.select([])
        if controller.side.layers.allSatisfy({ $0.placeholder == nil }) { main.dtInsertPlaceholder(PlaceholderKind.photo.rawValue) }
        let ghost = added { main.dtInsertGhostImage(nil) }, hologram = added { main.dtInsertHologram(nil) }
        var picture = InspectorDebugOptions.picture(width: 320, height: 240).flatMap { ImageImport.makeLayer(from: $0, fileExtension: "png", name: "Picture.png", in: controller) }
        picture?.look = PictureLook(tone: .gray, contrast: 0.4, edgeFade: 0.3)
        if let picture { controller.insert([picture], actionName: "Insert Image") }
        return [("rosette", [rosette]), ("lines", [lines]), ("ribbon", [ribbon]), ("frame", [frame]), ("words", [words]), ("copymark", [copyMark]), ("mixed", [rosette, words, lines]),
                ("microtext", [around]), ("microtextcut", [cut]), ("microtextmixed", [around, cut]), ("ghost", [ghost]), ("looks", [ghost, picture?.id].compactMap(\.self)), ("hologram", [hologram])]
    }

    /// Prints a picture of a window alone, whatever is over it, as the window server has it. (The function is deprecated, but a debug build may still use it.)
    private static func write(_ window: NSWindow, _ name: String) {
        typealias Create = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        var number = UnsafeRawPointer(bitPattern: UInt(window.windowNumber))
        guard let array = CFArrayCreate(nil, &number, 1, nil), let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray"),
              let image = unsafeBitCast(symbol, to: Create.self)(.null, array, 1 << 0 | 1 << 3)?.takeRetainedValue(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return print("DTArtPicture \(name) FAILED") }
        print("DTArtPicture \(name): \(data.base64EncodedString())")
    }
}
#endif
