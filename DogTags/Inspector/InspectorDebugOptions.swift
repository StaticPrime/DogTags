#if DEBUG
import AppKit
import DogTagsKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Launch arguments for checking the inspector, alongside those in `DebugLaunchOptions`:
///
/// - `-DTInspectorImage YES` adds a cropped, masked picture to the card and selects it, for the Image section.
/// - `-DTInspectorSelect 4,5` selects several layers, counted from the back as `-DTSelect` counts.
/// - `-DTInspectorScroll 400` scrolls the inspector down 400 points before the snapshot, to see its lower sections.
/// - `-DTInspectorShowPanes YES` opens the sidebar and inspector, should an earlier run have left them collapsed.
/// - `-DTInspectorCheck YES` runs the inspector's edits on the badge shown, prints a line for each check
///   ("InspectorCheck: PASS …" or "InspectorCheck: FAIL …"), and undoes them. Last, it saves the badge in the app's
///   temporary folder, to revert it with values typed into fields, and quits, with 1 if any check failed. With
///   `-DTSnapshot` too, the snapshot quits instead.
enum InspectorDebugOptions {
    private static var hasRun = false

    static func runIfRequested(_ controller: DesignController) {
        guard !hasRun else { return }
        hasRun = true
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "DTInspectorImage"), var layer = picture(width: 320, height: 240).flatMap({
            ImageImport.makeLayer(from: $0, fileExtension: "png", name: "Sample Picture.png", in: controller)
        }) {
            layer.image?.crop = Rect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
            layer.image?.mask = .roundedRectangle
            controller.insert([layer], actionName: "Insert Image")
        }
        if let list = defaults.string(forKey: "DTInspectorSelect") {
            // After `-DTSelect` would have acted.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                let layers = controller.side.layers
                let indices = list.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                controller.select(indices.filter { layers.indices.contains($0 - 1) }.map { layers[$0 - 1].id })
            }
        }
        if defaults.bool(forKey: "DTInspectorShowPanes") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                badgeWindow?.sidebarItem.isCollapsed = false
                badgeWindow?.inspectorItem.isCollapsed = false
            }
        }
        let scroll = defaults.double(forKey: "DTInspectorScroll")
        if scroll > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                guard let view = badgeWindow?.inspectorItem.viewController.view,
                      let scrollView = scrollViews(in: view).max(by: { $0.frame.height < $1.frame.height }),
                      let document = scrollView.documentView else { return }
                document.scroll(NSPoint(x: 0, y: document.isFlipped ? scroll : document.bounds.height - scrollView.contentView.bounds.height - scroll))
            }
        }
        if defaults.bool(forKey: "DTInspectorCheck") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { InspectorSelfCheck(controller: controller).run() }
        }
    }

    /// How many times the inspector's contents have been drawn, for checking when it's drawn again.
    private(set) static var panelDrawCount = 0

    static func notePanelDrawn() { panelDrawCount += 1 }

    private static var badgeWindow: BadgeWindowController? {
        NSApp.windows.compactMap { $0.windowController as? BadgeWindowController }.first
    }

    static func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews(in:))
    }

    /// A PNG of a teal-to-blue picture with a white disc, `width` by `height` pixels.
    static func picture(width: Int, height: Int) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let gradient = CGGradient(colorsSpace: space, colors: [RGBAColor(hex: "#2BB3A3")!.cgColor, RGBAColor(hex: "#1F5FAD")!.cgColor] as CFArray,
                                        locations: [0, 1]) else { return nil }
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        context.setFillColor(RGBAColor.white.withAlpha(0.85).cgColor)
        let side = CGFloat(min(width, height)) * 0.4
        context.fillEllipse(in: CGRect(x: (CGFloat(width) - side) / 2, y: (CGFloat(height) - side) / 2, width: side, height: side))
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

/// The checks `-DTInspectorCheck` runs: the inspector's arithmetic, and its edits on the badge shown, each undone.
struct InspectorSelfCheck {
    let controller: DesignController

    /// How many checks have failed: the check quits with 1 if any have.
    private static var failures = 0

    func check(_ name: String, _ passed: Bool, _ detail: @autoclosure () -> String = "") {
        print("InspectorCheck: \(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": " + detail())")
        if !passed { Self.failures += 1 }
    }

    private func close(_ a: Double, _ b: Double, _ tolerance: Double = 1e-6) -> Bool { abs(a - b) <= tolerance }

    func run() {
        checkNumbers()
        checkGeometry()
        checkGradients()
        checkResolution()
        checkFonts()
        checkEdits()
        checkGroupEdits()
        checkDial()
        checkDamagedValues {
            Task {
                await checkDataSections()
                await checkPrinting()
                await checkSecurity()
                await checkRevertWhileTyping()
                print("InspectorCheck: done")
                fflush(stdout)
                // A snapshot asked for too quits once it's taken.
                if UserDefaults.standard.string(forKey: "DTSnapshot") == nil { exit(Self.failures == 0 ? 0 : 1) }
            }
        }
    }

    private func checkNumbers() {
        check("inches typed in millimeters", InspectorNumbers.length(from: "1 in", in: .millimeters).map { close($0, 25.4) } == true)
        check("millimeters typed in inches", InspectorNumbers.length(from: "25.4mm", in: .inches).map { close($0, 1) } == true)
        check("points typed as a length", InspectorNumbers.length(from: "72 pt", in: .millimeters).map { close($0, 25.4) } == true)
        check("a length as the field shows it", InspectorNumbers.length(from: "12.5 mm", in: .millimeters) == 12.5
              && InspectorNumbers.length(from: "1.250 in", in: .inches) == 1.25)
        check("a length with something else after it is turned down", InspectorNumbers.length(from: "10+5", in: .millimeters) == nil
              && InspectorNumbers.length(from: "10 px", in: .millimeters) == nil && InspectorNumbers.length(from: "10 mm 5", in: .millimeters) == nil)
        check("comma as a decimal point", InspectorNumbers.number(from: "12,5") == 12.5)
        check("digits of other scripts", InspectorNumbers.number(from: "١٢٫٥") == 12.5 && InspectorNumbers.number(from: "४२ mm") == 42)
        check("numerals that aren't digits", InspectorNumbers.number(from: "Ⅻ") == nil && InspectorNumbers.number(from: "十二") == nil)
        check("unit after a number", InspectorNumbers.number(from: " -3 pt") == -3)
        check("no number", InspectorNumbers.number(from: "pt") == nil)
        check("trailing zeros", InspectorNumbers.format(12.5, decimals: 2) == "12.5" && InspectorNumbers.format(3, decimals: 3) == "3")
        check("negative zero", InspectorNumbers.format(-0.0001, decimals: 2) == "0")
    }

    private func checkGeometry() {
        let a = Layer(name: "A", content: .shape(ShapeContent(kind: .rectangle)), placement: Placement(x: 10, y: 10, width: 20, height: 10))
        let b = Layer(name: "B", content: .shape(ShapeContent(kind: .ellipse)), placement: Placement(x: 40, y: 20, width: 10, height: 10))
        let box = InspectorArrange.box(of: [a, b])
        check("box around two layers", box == CGRect(x: 10, y: 10, width: 40, height: 20), "\(box)")
        let wider = InspectorArrange.box(box, setting: \.size.width, to: 80, constrained: true)
        check("constrained width", wider == CGRect(x: 10, y: 10, width: 80, height: 40), "\(wider)")
        let moved = [a, b].map { InspectorArrange.layer($0, movedFrom: box, to: wider, alone: false) }
        check("layers scale with their box", InspectorArrange.box(of: moved) == wider, "\(InspectorArrange.box(of: moved))")
        let alone = InspectorArrange.layer(a, movedFrom: a.placement.frame, to: CGRect(x: 1, y: 2, width: 3, height: 4), alone: true)
        check("one layer takes the frame", alone.placement.frame == CGRect(x: 1, y: 2, width: 3, height: 4))

        var group = Layer(name: "Group", content: .group(GroupContent(layers: [a, b])), placement: Placement(x: 0, y: 0, width: 1, height: 1))
        group.refreshGroupBounds()
        check("group angle", InspectorArrange.rotation(of: group) == 0)
        let turned = InspectorArrange.layer(group, turnedTo: 30)
        check("group turns its layers", InspectorArrange.rotation(of: turned).map { close($0, 30) } == true
              && turned.children.allSatisfy { close($0.placement.rotation, 30) })
        let center = group.placement.center
        let turnedCenter = turned.children.map(\.placement.center)
        let expected = group.children.map(\.placement.center).map { point -> CGPoint in
            let radians = 30 * Double.pi / 180, dx = point.x - center.x, dy = point.y - center.y
            return CGPoint(x: center.x + dx * cos(radians) - dy * sin(radians), y: center.y + dx * sin(radians) + dy * cos(radians))
        }
        check("group turns about its center", zip(turnedCenter, expected).allSatisfy { close($0.x, $1.x) && close($0.y, $1.y) })
        let back = InspectorArrange.layer(turned, turnedTo: 0)
        check("group turns back", zip(back.children, group.children).allSatisfy {
            close($0.placement.x, $1.placement.x) && close($0.placement.y, $1.placement.y) && close($0.placement.rotation, 0)
        })

        var tilted = a
        tilted.placement.rotation = 20
        let mirrored = tilted.inspectorMirrored(horizontally: true)
        check("flip keeps a layer in place", mirrored.placement.frame == tilted.placement.frame)
        check("flip mirrors the angle", mirrored.placement.flipsHorizontally && close(mirrored.placement.rotation, -20))
        let twice = mirrored.inspectorMirrored(horizontally: true)
        check("flipping twice undoes it", twice.placement == tilted.placement, "\(twice.placement)")
        let flippedGroup = group.inspectorMirrored(horizontally: false)
        check("a group flips as a whole", flippedGroup.placement.frame == group.placement.frame
              && flippedGroup.children.allSatisfy(\.placement.flipsVertically)
              && close(flippedGroup.children[0].placement.center.y, 2 * center.y - a.placement.center.y))
    }

    private func checkGradients() {
        let stops = [GradientStop(color: .white, location: 0), GradientStop(color: .black, location: 1)]
        let middle = InspectorGradients.color(at: 0.5, in: stops)
        check("color between stops", middle.hex == "#808080", middle.hex)
        let (added, index) = InspectorGradients.addingStop(to: stops)
        check("stop added in the widest gap", added.count == 3 && index == 1 && added[1].location == 0.5)
        let moved = InspectorGradients.sorted([stops[0], stops[1], GradientStop(color: .white, location: 0.2)], following: 1)
        check("stops kept in order", moved.stops.map(\.location) == [0, 0.2, 1] && moved.index == 2)
        let linear = InspectorGradients.fill(.solid(.black), as: .linear)
        check("color to gradient", linear.gradient?.stops.first?.color == .black && linear.gradient?.stops.count == 2)
        let radial = InspectorGradients.fill(linear, as: .radial)
        check("linear to radial keeps stops", radial.gradient == linear.gradient && InspectorFillKind(radial) == .radial)
        check("gradient to color", InspectorGradients.fill(radial, as: .color) == .solid(.black))
    }

    private func checkResolution() {
        let asset = AssetID(rawValue: "0.png")
        let image = ImageContent(asset: asset, pixelWidth: 300, pixelHeight: 600)
        check("resolution filling", InspectorImageInfo.resolution(of: image, in: CGSize(width: 25.4, height: 25.4)).map { close($0, 300) } == true)
        var fitted = image
        fitted.scaling = .fit
        check("resolution fitting", InspectorImageInfo.resolution(of: fitted, in: CGSize(width: 25.4, height: 25.4)).map { close($0, 600) } == true)
        var cropped = image
        cropped.crop = Rect(x: 0, y: 0, width: 0.5, height: 0.5)
        check("resolution cropped", InspectorImageInfo.resolution(of: cropped, in: CGSize(width: 25.4, height: 25.4)).map { close($0, 150) } == true)
        check("no resolution for a PDF", InspectorImageInfo.resolution(of: ImageContent(asset: AssetID(rawValue: "0.pdf"), pixelWidth: 10, pixelHeight: 10),
                                                                       in: CGSize(width: 10, height: 10)) == nil)
    }

    private func checkFonts() {
        check("families listed", InspectorFonts.families.contains("Helvetica"))
        let bold = InspectorFonts.member(of: "Helvetica", like: "HelveticaNeue-Bold")
        check("family change keeps the face", bold == "Helvetica-Bold", bold ?? "nil")
        let regular = InspectorFonts.member(of: "Helvetica", like: "HelveticaNeue")
        check("family change keeps regular", regular == "Helvetica", regular ?? "nil")
        check("missing family", InspectorFonts.member(of: "No Such Family", like: "Helvetica") == nil)
    }

    /// The angle dial marks its angle with a knob at its rim, and has nothing in its middle.
    private func checkDial() {
        let scale = 2.0
        /// The color `distance` points from the dial's middle, `degrees` round from pointing right (y down).
        func color(in image: CGImage, at degrees: Double, distance: Double) -> [Int] {
            let middle = Double(image.width) / 2, radians = degrees * .pi / 180
            let x = Int(middle + cos(radians) * distance * scale), y = Int(middle + sin(radians) * distance * scale)
            var pixel = [UInt8](repeating: 0, count: 4)
            pixel.withUnsafeMutableBytes { bytes in
                guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
            }
            return pixel.map(Int.init)
        }
        func difference(_ a: [Int], _ b: [Int]) -> Int { zip(a.prefix(3), b.prefix(3)).map { abs($0 - $1) }.reduce(0, +) }
        for degrees in [0.0, 90.0, 225.0] {
            let renderer = ImageRenderer(content: InspectorAngleDial(title: "Angle", degrees: degrees, onChange: { _ in }))
            renderer.scale = scale
            guard let image = renderer.cgImage else { return check("angle dial", false, "couldn't draw it") }
            let reach = InspectorAngleDial.knobReach
            let knob = color(in: image, at: degrees, distance: reach), across = color(in: image, at: degrees + 180, distance: reach)
            let middle = color(in: image, at: 0, distance: 0)
            check("the angle dial's knob at \(Int(degrees))°", difference(knob, across) > 60 && difference(middle, across) < 12,
                  "knob \(knob), middle \(middle), across \(across)")
        }
    }

    /// Edits through `InspectorTarget` on the badge shown, each undone afterwards.
    private func checkEdits() {
        guard let undo = controller.undoManager, let layer = controller.side.layers.first(where: { $0.text != nil }) else {
            check("edits", false, "no text layer or undo manager")
            return
        }
        let before = controller.design
        controller.select([layer.id])
        let target = InspectorTarget(controller: controller)
        target.edit("Change Font") { $0.text?.font.size = 30 }
        check("discrete edit", controller.side.layer(id: layer.id)?.text?.font.size == 30 && undo.undoActionName == "Change Font")
        undo.undo()
        check("discrete edit undone", controller.design == before)

        let size = target.number("Change Font Size", key: "fontSize", read: { $0.text?.font.size },
                                 write: { layer, size in layer.text?.font.size = size })
        size.wrappedValue = 20
        size.wrappedValue = 21
        size.wrappedValue = 22
        check("continuous edit", size.wrappedValue == 22)
        undo.undo()
        check("continuous edit is one undo step", controller.design == before)

        let others = controller.side.layers.filter { $0.text != nil }.map(\.id)
        controller.select(others)
        let several = InspectorTarget(controller: controller)
        check("mixed sizes", several.sharedNumber { $0.text?.font.size } == nil)
        InspectorToggleCheck.toggle(several.layers.map { _ in false }) { on in
            several.edit("Underline") { $0.text?.isUnderlined = on }
        }
        check("toggle reaches every layer", controller.selectedLayers.allSatisfy { $0.text?.isUnderlined == true })
        undo.undo()
        check("toggle is one undo step", controller.design == before)

        // Colors the layers don't share show as mixed, and a color chosen in the well goes to all of them.
        if others.count >= 2 {
            let pair = Array(others.prefix(2)), blue = RGBAColor(red: 0, green: 0, blue: 1)
            controller.editLayers([pair[0]], "Color") { $0.text?.color = .black }
            controller.editLayers([pair[1]], "Color") { $0.text?.color = RGBAColor(red: 1, green: 0, blue: 0) }
            let target = InspectorTarget(controller: controller, side: controller.currentSide,
                                         layers: pair.compactMap { controller.side.layer(id: $0) })
            check("mixed colors", target.colorsDiffer { $0.text?.color })
            target.color("Change Text Color", key: "textColor", read: { $0.text?.color },
                         write: { layer, color in layer.text?.color = color }).wrappedValue = blue.swiftUIColor
            check("a color chosen for mixed colors reaches every layer",
                  pair.allSatisfy { controller.side.layer(id: $0)?.text?.color == blue } && !target.colorsDiffer { $0.text?.color })
            undo.undo()
            check("mixed colors undone", controller.design == before)
        }

        if let data = InspectorDebugOptions.picture(width: 64, height: 48) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("InspectorCheck.png")
            try? data.write(to: url)
            if let old = InspectorDebugOptions.picture(width: 32, height: 32),
               var picture = ImageImport.makeLayer(from: old, fileExtension: "png", name: "Old.png", in: controller) {
                picture.name = "Old"
                controller.insert([picture], actionName: "Insert Image")
                let frame = picture.placement.frame
                check("replace image", InspectorImageReplacement.replace(InspectorTarget(controller: controller), with: url))
                let replaced = controller.side.layer(id: picture.id)
                check("replaced picture", replaced?.image?.pixelWidth == 64 && replaced?.image?.pixelHeight == 48
                      && replaced?.image?.asset != picture.image?.asset && replaced?.image?.originalName == "InspectorCheck.png")
                check("replaced keeps the frame", replaced?.placement.frame == frame)
                check("replaced renames", replaced?.name == "InspectorCheck", replaced?.name ?? "nil")
                undo.undo()
                undo.undo()
                check("replace undone", controller.design == before)
            }
            try? FileManager.default.removeItem(at: url)
        }
        controller.select([])
    }

    /// Moving, flipping and turning a group selected along with a layer in it, as the layers list can select them:
    /// the layer goes along with its group, once. Each change is taken back, and all of it undone at the end.
    private func checkGroupEdits() {
        let side = controller.side
        guard let undo = controller.undoManager, let name = side.layers.first(where: { $0.name == "Name" }),
              let title = side.layers.first(where: { $0.name == "Title" }) else {
            check("group edits", false, "no Name and Title layers or undo manager")
            return
        }
        let before = controller.design
        var grouped = side
        guard let groupID = grouped.groupLayers([name.id, title.id]) else {
            check("group edits", false, "couldn't group Name and Title")
            return
        }
        controller.editCurrentSide("Group", selecting: [groupID, name.id]) { $0 = grouped }
        let start = controller.design
        guard let group = controller.side.layer(id: groupID) else { return check("group edits", false, "no group") }
        let target = InspectorTarget(controller: controller)
        func nameNow() -> Placement? { controller.side.layer(id: name.id)?.placement }

        let box = InspectorArrange.box(of: target.layers)
        target.setBox(\.origin.x, to: box.minX + 10, constrained: false, actionName: "Move", key: "x")
        check("a layer selected with its group moves once", nameNow().map { close($0.x, name.placement.x + 10) } == true,
              "x \(nameNow()?.x ?? -1), not \(name.placement.x + 10)")
        target.setBox(\.origin.x, to: box.minX, constrained: false, actionName: "Move", key: "x")
        check("and moves back", controller.design == start)

        target.flip(horizontally: true)
        check("a layer selected with its group flips with it", nameNow().map {
            $0.flipsHorizontally && close($0.center.x, 2 * group.placement.center.x - name.placement.center.x)
        } == true, "\(String(describing: nameNow()))")
        target.flip(horizontally: true)
        check("and flips back", controller.design == start)

        let turnStart = Dictionary(target.current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        target.turn(to: 30, from: turnStart)
        let turnedAlone = InspectorArrange.layer(group, turnedTo: 30).children.first { $0.id == name.id }?.placement
        check("a layer selected with its group turns with it", nameNow() == turnedAlone,
              "\(String(describing: nameNow())), not \(String(describing: turnedAlone))")
        target.turn(to: 0, from: turnStart)
        check("and turns back", controller.design == start)

        controller.editLayers([groupID], "Lock") { $0.isLocked = true }
        controller.select([name.id])
        check("a layer in a locked group can't be moved", InspectorTarget(controller: controller).isLocked)
        controller.editLayers([groupID], "Unlock") { $0.isLocked = false }
        check("and can once the group is unlocked", !InspectorTarget(controller: controller).isLocked)

        undo.undo()
        check("group edits undone", controller.design == before)
        controller.select([])
    }
}

extension InspectorSelfCheck {
    /// Layers with numbers only a damaged file holds, each shown in the inspector in turn: a picture said to be 1e20
    /// pixels across, a picture in a frame far too small to measure its resolution by, and a gradient stop far off its
    /// bar. The inspector shows a dash for a number it can't show as a whole one, rather than stopping. Then `next`.
    fileprivate func checkDamagedValues(then next: @escaping @MainActor () -> Void) {
        check("whole numbers", InspectorNumbers.whole(299.6) == "300" && InspectorNumbers.whole(-0.2) == "0")
        check("numbers too large to show", InspectorNumbers.whole(1e20) == "—" && InspectorNumbers.whole(.infinity) == "—"
              && InspectorNumbers.whole(-.infinity) == "—" && InspectorNumbers.whole(.nan) == "—")
        guard let data = InspectorDebugOptions.picture(width: 32, height: 32),
              var huge = ImageImport.makeLayer(from: data, fileExtension: "png", name: "Huge.png", in: controller),
              var narrow = ImageImport.makeLayer(from: data, fileExtension: "png", name: "Narrow.png", in: controller) else {
            check("damaged values", false, "couldn't make the pictures")
            return next()
        }
        huge.image?.pixelWidth = 1e20
        narrow.placement.width = 1e-20
        narrow.placement.height = 1e-20
        var far = Layer(name: "Far Stop", content: .shape(ShapeContent(kind: .rectangle)), placement: Placement(x: 5, y: 5, width: 20, height: 10))
        far.shape?.fill = .linearGradient(DogTagsKit.Gradient(stops: [GradientStop(color: .white, location: 0),
                                                                      GradientStop(color: .black, location: 1e300)]))
        let before = controller.design
        controller.insert([huge, narrow, far], actionName: "Insert")
        show([huge.id, narrow.id, far.id]) {
            check("the inspector shows damaged numbers", controller.selectedLayerIDs == [far.id])
            controller.undoManager?.undo()
            check("damaged layers undone", controller.design == before)
            controller.select([])
            next()
        }
    }

    /// Selects each layer in turn, giving the inspector a moment to show it, then `next`.
    private func show(_ ids: [LayerID], then next: @escaping @MainActor () -> Void) {
        guard let id = ids.first else { return next() }
        controller.select([id])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { show(Array(ids.dropFirst()), then: next) }
    }
}

extension InspectorSelfCheck {
    /// Values typed into the inspector's fields and left there, without Return, as the badge is reverted to its file:
    /// what was typed is dropped, so the badge is as it was saved and unedited, and a field still showing shows what
    /// the badge has. A value typed and left by clicking elsewhere is applied, as usual. The badge is saved, to a file
    /// in the app's temporary folder, to have something to revert to.
    fileprivate func checkRevertWhileTyping() async {
        guard let document = controller.document, let undo = controller.undoManager,
              let window = NSApp.windows.first(where: { ($0.windowController as? BadgeWindowController)?.controller === controller }),
              let inspector = (window.windowController as? BadgeWindowController)?.inspectorItem.viewController.view,
              let layer = controller.side.layers.first(where: { $0.group == nil && !$0.isLocked && $0.placement.rotation == 0 }) else {
            return check("revert while typing", false, "no badge window, or no layer to turn")
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("InspectorCheck-\(UUID().uuidString).dogtags")
        defer { try? FileManager.default.removeItem(at: url) }
        let saved: Bool = await withCheckedContinuation { continuation in
            document.save(to: url, ofType: BadgeFile.typeIdentifier, for: .saveAsOperation) { continuation.resume(returning: $0 == nil) }
        }
        guard saved else { return check("revert while typing", false, "couldn't save the badge") }
        let design = controller.design
        func pause(_ seconds: Double = 0.3) async { try? await Task.sleep(for: .seconds(seconds)) }
        /// Lets AppKit close the undo group opened since, as it does once an event is handled (these steps come from no
        /// event), so the badge shows whether it's edited.
        func endEvent() async {
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                              context: nil, subtype: 0, data1: 0, data2: 0) {
                NSApp.postEvent(event, atStart: false)
            }
            await pause()
        }
        /// The inspector's fields whose text ends with `suffix`, from the top down.
        func fields(endingWith suffix: String) -> [NSTextField] {
            InspectorCheckFields.fields(in: inspector).filter { $0.stringValue.hasSuffix(suffix) }
                .sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
        }
        /// Clicks into `field`, as it were, and types `text` in place of what's there, leaving it there.
        func type(_ text: String, into field: NSTextField) async {
            window.makeFirstResponder(field)
            await pause()
            guard let editor = field.currentEditor() as? NSTextView else { return }
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
        }
        func revert() {
            do {
                try document.revert(toContentsOf: url, ofType: BadgeFile.typeIdentifier)
            } catch {
                check("Revert", false, error.localizedDescription)
            }
        }
        func angle() -> String { controller.side.layer(id: layer.id).map { "\($0.placement.rotation)" } ?? "none" }

        controller.select([layer.id])
        await pause()
        // Rotation is the first angle, in the first section.
        guard let angleField = fields(endingWith: "°").first else { return check("revert while typing", false, "no Rotation field") }
        await type("45", into: angleField)
        await pause()
        window.makeFirstResponder(nil)
        await endEvent()
        check("an angle typed and left by clicking elsewhere is applied", controller.side.layer(id: layer.id)?.placement.rotation == 45,
              "angle \(angle())")
        if controller.design != design { undo.undo() }
        await pause()

        if let angleField = fields(endingWith: "°").first {
            await type("30", into: angleField)
            await pause()
            revert()
            await pause()
            window.makeFirstResponder(nil)
            await endEvent()
            check("Revert drops an angle typed and not entered", controller.design == design && !document.isDocumentEdited,
                  "angle \(angle()), edited \(document.isDocumentEdited)")
        }

        controller.select([layer.id])
        await pause()
        if let nameField = InspectorCheckFields.fields(in: inspector).first(where: { $0.stringValue == layer.name }) {
            await type("Typed Name", into: nameField)
            await pause()
            revert()
            await pause()
            window.makeFirstResponder(nil)
            await endEvent()
            check("Revert drops a name typed and not entered", controller.design == design && !document.isDocumentEdited,
                  "name \(controller.side.layer(id: layer.id)?.name ?? "none"), edited \(document.isDocumentEdited)")
        } else {
            check("Revert drops a name typed and not entered", false, "no Name field")
        }

        // With nothing selected the card's fields stay as the badge is reverted. The margins are the last section: the
        // safe area, then the bleed.
        controller.select([])
        await pause()
        if let safeArea = fields(endingWith: " " + controller.state.units.symbol).dropLast().last {
            let shown = safeArea.stringValue
            await type("7", into: safeArea)
            await pause()
            revert()
            await pause()
            let after = safeArea.stringValue
            window.makeFirstResponder(nil)
            await endEvent()
            check("Revert drops a margin typed and not entered, and its field shows the badge's", controller.design == design
                  && !document.isDocumentEdited && after == shown, "safe area \(controller.design.margins.safe) shown as “\(after)”, not “\(shown)”, "
                  + "edited \(document.isDocumentEdited)")
        } else {
            check("Revert drops a margin typed and not entered", false, "no Safe area field")
        }
        // A barcode's value, on the back.
        controller.showSide(.back)
        if let barcode = controller.side.layers.first(where: { $0.barcode != nil }) {
            controller.select([barcode.id])
            await pause()
            if let value = InspectorCheckFields.fields(in: inspector).first(where: { $0.stringValue == barcode.barcode?.value }) {
                await type("999", into: value)
                await pause()
                revert()
                await pause()
                window.makeFirstResponder(nil)
                await endEvent()
                check("Revert drops a barcode's value typed and not entered", controller.design == design && !document.isDocumentEdited,
                      "edited \(document.isDocumentEdited)")
            } else {
                check("Revert drops a barcode's value typed and not entered", false, "no Value field")
            }
        }
        if controller.design != design { revert() }
    }
}

/// Finding the inspector's text fields, for the checks.
enum InspectorCheckFields {
    /// The text fields in `view`, in the order of its tree.
    static func fields(in view: NSView) -> [NSTextField] {
        view.subviews.flatMap { subview in (subview as? NSTextField).map { [$0] } ?? fields(in: subview) }
    }
}

/// What a mixed switch does when clicked: it sets each of its sources in turn.
private enum InspectorToggleCheck {
    static func toggle(_ values: [Bool], set: @MainActor (Bool) -> Void) {
        let on = !values.allSatisfy { $0 }
        for _ in values { set(on) }
    }
}
#endif
