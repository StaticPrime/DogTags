#if DEBUG
import AppKit
import DogTagsKit

// The steps of `-DTCanvasCheck` for View ▸ Preview in Black Light and Preview Tilting, also run by themselves by `-DTLightCheck YES`:
// which light the canvas asks for, how the card tilts, and everything round it. What each light looks like is the Kit's business, and
// its tests'. Nothing is printed, and no preference is touched.

extension CanvasInteractionCheck {
    private var light: LightPreview { canvas.light }

    /// Everything about the two previews, in windows of its own.
    static func runLightChecks() async -> Int {
        let defaults = UserDefaults.standard, started = ProcessInfo.processInfo.systemUptime
        checkTilt()
        let (document, window) = PrintBench.open(LitSamples.lit(SampleDesign.makeWithRecords(3)))
        let overlays = defaults.object(forKey: CanvasOverlayOptions.defaultsKey)
        window.state.overlays = CanvasOverlayOptions(showsRulers: true, showsGuides: false, snapsToGuides: false, showsSafeArea: false, showsBleed: false, showsZones: false)
        defaults.set(overlays, forKey: CanvasOverlayOptions.defaultsKey)
        let check = CanvasInteractionCheck(canvas: window.canvas)
        window.canvas.preview.source = PreviewSamples([PreviewSamples.badger])
        // As if the window were in sight and motion wanted, however this Mac is.
        check.light.isSeen = { _ in true }
        check.light.reducesMotion = { false }
        await check.pause(0.3)
        await check.checkModes(window)
        await check.checkDarkRoom(window)
        await check.checkSentences(window)
        for mode in [PreviewMode.blackLight, .tilted] { await check.checkEditing(in: mode, window) }
        await check.checkTypingInTheDark(window)
        await check.checkFollowing(window)
        await check.checkReducedMotion(window)
        await check.checkDisplay(window)
        await check.checkTiltingByHand(window)
        await check.checkOtherWindow(window)
        await check.checkOutput(window)
        await check.checkLightRoom(window)
        await check.checkLightReach(window)
        await check.measureTilting(window)
        discard(document)

        for mode in [PreviewMode.blackLight, .tilted] {
            let parts = await check.closeInLight(mode)
            await PrintBench.wait(4) { parts.alive.isEmpty }
            check.expect(parts.alive.isEmpty, "closing a badge while previewing \(mode.title) frees its window and everything in it", "still alive: \(parts.alive)")
        }
        print(String(format: "DTCanvasCheck: note the black light's and tilting's checks took %.1f s", ProcessInfo.processInfo.systemUptime - started))
        return check.failures + tiltFailures
    }

    // MARK: The tilt itself

    private static var tiltFailures = 0

    /// How a tilt gets where it's going, without a window.
    private static func checkTilt() {
        func expect(_ condition: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
            print("DTCanvasCheck: \(condition ? "ok" : "FAIL") \(name) \(condition ? "" : detail())")
            if !condition { tiltFailures += 1 }
        }
        let card = CGSize(width: 85.6, height: 54)
        func gives(_ x: Double, _ y: Double, _ dx: Double, _ dy: Double) -> Bool {
            CardTilt.under(CGPoint(x: x, y: y), of: card).map { abs($0.dx - dx) < 1e-9 && abs($0.dy - dy) < 1e-9 } ?? false
        }
        expect(gives(42.8, 27, 0, 0) && gives(0, 0, -1, -1) && gives(85.6, 54, 1, 1) && gives(64.2, 13.5, 0.5, -0.5), "the pointer pushes away the edge it's near, and the middle is level")
        expect(CardTilt.under(CGPoint(x: -1, y: 20), of: card) == nil && CardTilt.under(CGPoint(x: 20, y: 54.5), of: card) == nil && CardTilt.under(.zero, of: .zero) == nil
               && CardTilt.under(CGPoint(x: CGFloat.nan, y: 0), of: card) == nil, "off the card, or on one of no size, there's no tilt")
        expect(CardTilt.clamped(CGVector(dx: 9, dy: -CGFloat.infinity)) == CGVector(dx: 1, dy: 0) && CardTilt.clamped(CGVector(dx: CGFloat.nan, dy: -3)) == CGVector(dx: 0, dy: -1),
               "a tilt stays within its ends whatever it's given")
        var tilt = CardTilt()
        expect(tilt.isStill && !tilt.aim(.zero) && tilt.aim(CGVector(dx: 1, dy: -0.5)) && !tilt.aim(CGVector(dx: 1, dy: -0.5)), "only another tilt is news")
        var frames = 0, last = tilt.shown.dx, longest = 0.0
        while !tilt.isStill, frames < 1000 {
            tilt.step(1.0 / 60)
            longest = max(longest, tilt.shown.dx - last)
            expectQuietly(tilt.shown.dx >= last && tilt.shown.dx <= 1 && tilt.shown.dy <= 0 && tilt.shown.dy >= -0.5)
            (last, frames) = (tilt.shown.dx, frames + 1)
        }
        expect(tilt.shown == tilt.target && (5...60).contains(frames) && longest < 0.4 && overshoots == 0, "it eases there without going past, and is still in under a second",
               "\(frames) frames, the longest step \(longest), \(overshoots) wrong ways")
        var slow = CardTilt(), quick = CardTilt()
        _ = (slow.aim(CGVector(dx: 1, dy: 0)), quick.aim(CGVector(dx: 1, dy: 0)))
        for _ in 0..<3 { slow.step(1.0 / 30) }
        for _ in 0..<12 { quick.step(1.0 / 120) }
        expect(abs(slow.shown.dx - quick.shown.dx) < 1e-9, "as soon on a slow display as on a quick one", "\(slow.shown.dx) \(quick.shown.dx)")
        for seconds in [Double.nan, .infinity, -5, 1e300] { slow.step(seconds) }
        expect(slow.shown.dx.isFinite && slow.shown.dx <= 1, "and a clock that jumps does no harm", "\(slow.shown)")
    }

    private static var overshoots = 0
    private static func expectQuietly(_ condition: Bool) { if !condition { overshoots += 1 } }

    // MARK: The commands

    private var asked: RenderLight { canvas.cardOptions.light }

    private func checkModes(_ window: BadgeWindowController) async {
        let controls = window.canvasController!, lightControl = controls.lightControl!, printedControl = controls.previewControl!
        let black = menuItem(#selector(BadgeCommands.dtToggleBlackLight(_:))), tilting = menuItem(#selector(BadgeCommands.dtToggleTilt(_:)))
        let printed = menuItem(#selector(BadgeCommands.dtTogglePrintedPreview(_:)))
        func marks() -> [Bool] { [printed, black, tilting].map { state(of: $0, in: window).isOn } }
        expect(black?.keyEquivalent == "b" && tilting?.keyEquivalent == "t" && [black, tilting].allSatisfy { $0?.keyEquivalentModifierMask == [.control, .command] },
               "Preview in Black Light is ⌃⌘B and Preview Tilting ⌃⌘T")
        let shortcuts = KeyboardShortcutsPanel.menuGroups(in: NSApp.mainMenu).flatMap(\.entries) + KeyboardShortcutsPanel.onTheCard.entries
        expect(shortcuts.contains { $0.title == "Preview in Black Light" && $0.keys == "⌃⌘B" } && shortcuts.contains { $0.title == "Preview Tilting" && $0.keys == "⌃⌘T" }
               && shortcuts.contains { $0.title.hasPrefix("Tilt the card") }, "the keyboard shortcuts list them, and the keys that tilt")
        expect(marks() == [false, false, false] && asked == .room && lightControl.isHidden && [black, tilting].allSatisfy { state(of: $0, in: window).isEnabled },
               "both start off, in the room's light, with no control")

        window.dtToggleBlackLight(black)
        expect(marks() == [false, true, false] && asked == .blackLight && !lightControl.isHidden && lightControl.contents?.mode == .blackLight && lightControl.pad.isHidden,
               "Preview in Black Light has the canvas ask for a black light, and its control shows", "\(marks()) \(asked)")
        expect(canvas.accessibilityLabel()?.hasSuffix("under a black light") == true, "and the card says so", canvas.accessibilityLabel() ?? "-")
        window.dtToggleTilt(tilting)
        expect(marks() == [false, false, true] && asked == .tilted(across: 0, down: 0) && lightControl.contents?.mode == .tilted && !lightControl.pad.isHidden,
               "Preview Tilting takes its place, with the card level", "\(marks()) \(asked)")
        expect(canvas.accessibilityLabel()?.hasSuffix("tilting") == true, "and the card says so", canvas.accessibilityLabel() ?? "-")
        light.tilt(to: CGVector(dx: 0.5, dy: 0.5))
        window.dtTogglePrintedPreview(printed)
        await settle()
        expect(marks() == [true, false, false] && asked == .room && lightControl.isHidden && !printedControl.isHidden && preview.hasPicture && !light.isMoving,
               "Preview as Printed takes over from it, in the room's light", "\(marks()) \(asked) \(light.isMoving)")
        window.dtToggleBlackLight(black)
        await pause()
        expect(marks() == [false, true, false] && asked == .blackLight && printedControl.isHidden && !lightControl.isHidden && !preview.hasPicture,
               "and lets its pictures go when the black light takes over", "\(marks()) \(preview.hasPicture)")
        // A panel's own command is the printed preview's.
        window.dtShowPanel(menuItem(#selector(BadgeCommands.dtShowPanel(_:))))
        await settle()
        expect(marks() == [true, false, false] && lightControl.isHidden, "showing a panel shows the card as printed", "\(marks())")
        window.dtToggleTilt(tilting)
        await pause()
        expect(asked == .tilted(across: 0, down: 0), "tilting starts level each time", "\(asked)")
        window.dtToggleTilt(tilting)
        await pause()
        expect(marks() == [false, false, false] && asked == .room && lightControl.isHidden && window.state.previewMode == .design, "chosen again, it goes back to the design")
        window.dtToggleBlackLight(black)
        lightControl.doneButton.performClick(nil)
        await pause()
        expect(window.state.previewMode == .design && lightControl.isHidden, "and so does Done")
        controls.setPreview(.blackLight)
        controls.setPreviewOn(false)
        expect(window.state.previewMode == .blackLight, "turning the printed preview off leaves another one on")
        controls.setPreview(.design)
    }

    // MARK: The dark

    /// The canvas's color beside the card, as drawn.
    private func wall() -> NSColor? {
        let card = canvas.cardRect
        return capture(CGRect(x: card.midX - 4, y: card.maxY + 40, width: 8, height: 8))?.colorAt(x: 4, y: 4)?.usingColorSpace(.sRGB)
    }

    private static func luminance(_ color: NSColor?) -> Double {
        guard let color = color?.usingColorSpace(.sRGB) else { return .nan }
        func linear(_ value: CGFloat) -> Double { value <= 0.04045 ? Double(value) / 12.92 : pow((Double(value) + 0.055) / 1.055, 2.4) }
        return linear(color.redComponent) * 0.2126 + linear(color.greenComponent) * 0.7152 + linear(color.blueComponent) * 0.0722
    }

    private static func contrast(_ a: NSColor?, _ b: NSColor?) -> Double {
        let light = [luminance(a), luminance(b)].sorted()
        return (light[1] + 0.05) / (light[0] + 0.05)
    }

    private func checkDarkRoom(_ window: BadgeWindowController) async {
        let controls = window.canvasController!, scrollView = controls.scrollView!
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            window.window?.appearance = NSAppearance(named: name)
            await pause()
            let before = wall(), look = scrollView.effectiveAppearance.name
            controls.setPreview(.blackLight)
            await pause()
            let dark = wall(), parts = [scrollView, controls.lightControl, controls.zoomControl, controls.recordNavigator, scrollView.horizontalRulerView!] as [NSView]
            expect(Self.luminance(dark) < 0.01 && parts.allSatisfy { $0.effectiveAppearance.name == .darkAqua } && Self.luminance(scrollView.backgroundColor) < 0.01,
                   "the canvas and all that floats over it go dark under a black light (\(name == .aqua ? "light" : "dark") window)", "\(String(describing: dark)) \(parts.map(\.effectiveAppearance.name.rawValue))")
            expect(window.window?.effectiveAppearance.name == name && window.inspectorItem.viewController.view.effectiveAppearance.name != (name == .aqua ? .darkAqua : .aqua),
                   "the toolbar and the panels stay as they were")
            // The selection: white handles on a line of the accent color.
            if let header = layer(named: "Header") {
                controller.select([header.id])
                let corner = canvas.viewPoint(fromCard: header.placement.frame.origin)
                let handle = capture(CGRect(x: corner.x.rounded(.down) - 8, y: corner.y.rounded(.down) - 8, width: 16, height: 16))
                let middle = (handle?.pixelsWide ?? 0) / 2
                var accent: NSColor?
                scrollView.effectiveAppearance.performAsCurrentDrawingAppearance { accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) }
                let handleContrast = Self.contrast(handle?.colorAt(x: middle, y: middle), dark), lineContrast = Self.contrast(accent, dark)
                expect(handleContrast > 7 && lineContrast > 3, "handles and outlines are easy to see in the dark", String(format: "handles %.1f, lines %.1f", handleContrast, lineContrast))
                controller.select([])
            }
            controls.setPreview(.tilted)
            await pause()
            expect(Self.contrast(wall(), before) < 1.02 && scrollView.effectiveAppearance.name == look, "tilting is in the room's own light")
            controls.setPreview(.design)
            await pause()
            expect(Self.contrast(wall(), before) < 1.02 && scrollView.appearance == nil && controls.zoomControl.effectiveAppearance.name == look, "and the light comes back on with the design")
        }
        window.window?.appearance = nil
        await pause()
    }

    // MARK: What it says

    private func checkSentences(_ window: BadgeWindowController) async {
        let controls = window.canvasController!, control = controls.lightControl!
        guard let words = layer(named: "UV WORDS"), let coat = layer(named: "CLEAR COAT"), let hologram = layer(named: "Hologram"), let undoManager = controller.undoManager else {
            return expect(false, "the badge has layers that answer to the light")
        }
        func said() -> String { control.contents?.sentence ?? "-" }
        controls.setPreview(.blackLight)
        expect(said().contains("No printer maker’s Mac driver can print UV layers yet") && control.sentence.stringValue == said(), "with something on the UV panel it says that nothing prints it yet", said())
        controller.showSide(.back)
        expect(said().hasPrefix("Nothing on this side is on the UV panel") && said().contains("“Printed with”"), "a side with nothing on the UV panel says so, and how to put something there", said())
        controller.showSide(.front)
        expect(said().contains("glows"), "and the front speaks for itself again", said())
        for (name, change) in [("hidden", { $0.isHidden = true }), ("faded away", { $0.opacity = 0 }), ("printed in color", { $0.channel = .color })] as [(String, (inout Layer) -> Void)] {
            controller.editLayers([words.id], "Change", change)
            let changed = said()
            await endEvent()
            undoManager.undo()
            expect(changed.hasPrefix("Nothing on this side") && said().contains("glows"), "words that are \(name) don't glow, until that's undone", changed)
        }
        // For one person and not another.
        guard let title = controller.data.fields.first(where: { $0.name == "Job Title" })?.id else { return expect(false, "the badge has job titles") }
        controller.editLayers([words.id], "Rule") { $0.rule = VisibilityRule(conditions: [RuleCondition(field: title, test: .equals, value: "Manager")]) }
        var people: [Bool] = []
        for record in controller.data.records {
            controller.showRecord(record.id)
            people.append(said().contains("glows"))
        }
        controller.showRecord(nil)
        await endEvent()
        undoManager.undo()
        expect(people == controller.data.records.map { $0[title] == "Manager" } && people.contains(true) && people.contains(false), "stepping through people follows who has it", "\(people)")
        // In a group, by the group's own panel.
        var inner = words
        inner.channel = .color
        var group = Layer(name: "Group", content: .group(GroupContent(layers: [inner])), placement: words.placement, channel: .uv)
        expect(LitLayers(CardSide(layers: [group])).glows, "a layer in a group for the UV panel glows")
        group.isHidden = true
        expect(!LitLayers(CardSide(layers: [group])).glows, "unless the group's hidden")
        (group.isHidden, group.channel, inner.channel) = (false, .previewOnly, .uv)
        group.group = GroupContent(layers: [inner])
        expect(!LitLayers(CardSide(layers: [group])).glows, "or isn't printed at all")

        controls.setPreview(.tilted)
        expect(said().hasPrefix("Looks like a hologram on screen. A printed one is ink and stays still") && said().contains("can print clear coat or metallic layers yet"),
               "tilting says what's true of a printed hologram, and that the clear coat isn't printed", said())
        controller.editLayers([coat.id], "Hide") { $0.isHidden = true }
        expect(said() == "Looks like a hologram on screen. A printed one is ink and stays still.", "a hologram by itself is ink", said())
        controller.editLayers([hologram.id], "Hide") { $0.isHidden = true }
        expect(said().hasPrefix("Nothing on this side changes with the light") && said().contains("Insert ▸ Hologram Look"), "with nothing that moves it says how to have something", said())
        controller.editLayers([coat.id], "Show") { $0.isHidden = false }
        expect(said().contains("Clear coat and metallic layers catch the light") && said().contains("No printer maker’s Mac driver"), "and a clear coat alone is spoken of alone", said())
        await endEvent()
        while undoManager.canUndo { undoManager.undo() }
        let hologramFill = Fill.iridescent(Iridescence())
        expect(LitLayers(CardSide(background: hologramFill)).hasHologram && LitLayers(CardSide(layers: [Layer(name: "Pattern", content: .pattern(PatternContent(kind: .rosette, ink: hologramFill)),
                                                                                                        placement: Placement(x: 0, y: 0, width: 9, height: 9))])).hasHologram,
               "backgrounds and patterns can look like a hologram too")
        controls.setPreview(.design)
    }

    // MARK: Editing underneath

    private func checkEditing(in mode: PreviewMode, _ window: BadgeWindowController) async {
        guard let undoManager = controller.undoManager, let photo = layer(named: "Photo Frame") else { return expect(false, "the badge has its layers") }
        let name = mode.title, center = CGPoint(x: photo.placement.frame.midX, y: photo.placement.frame.midY)
        window.canvasController.setPreview(mode)
        await pause()
        click(center)
        expect(controller.selectedLayerIDs == [photo.id] && canvas.displayedHandleFrame != nil, "\(name): a click selects, with handles")
        canvas.mouseMoved(with: mouse(.mouseMoved, at: CGPoint(x: 57, y: 24)))
        expect((canvas.interaction.hoveredLayerID == nil) == (mode == .tilted), "\(name): \(mode == .tilted ? "no outlines flicker under the pointer that tilts the card" : "the layer under the pointer is outlined")")
        let asked = light.target
        canvas.mouseDown(with: mouse(.leftMouseDown, at: center))
        for step in 1...5 { canvas.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: center.x + Double(step) * 2, y: center.y + Double(step)), modifiers: .command)) }
        expect(light.target == asked, "\(name): the card keeps its tilt while something's dragged on it", "\(light.target)")
        canvas.mouseUp(with: mouse(.leftMouseUp, at: CGPoint(x: center.x + 10, y: center.y + 5), modifiers: .command))
        await endEvent()
        let moved = layer(named: "Photo Frame")?.placement.frame ?? .zero
        expect(Self.near(moved, photo.placement.frame.offsetBy(dx: 10, dy: 5)), "\(name): a drag moves a layer just as far as the pointer", "\(moved)")
        press(NSRightArrowFunctionKey, keyCode: 124)
        await endEvent()
        expect(Self.near(layer(named: "Photo Frame")?.placement.x ?? 0, moved.minX + 0.5) && light.target == asked, "\(name): on the card the arrow keys nudge, and don't tilt")
        undoManager.undo()
        undoManager.undo()
        expect(layer(named: "Photo Frame")?.placement == photo.placement && window.state.previewMode == mode, "\(name): undo puts it back, and the preview stays on")
        press(27, keyCode: 53)
        expect(!controller.hasSelection && window.state.previewMode == mode, "\(name): Escape deselects, as ever")
        controller.showSide(.back)
        let back = self.asked
        controller.showSide(.front)
        controller.showRecord(controller.data.records.first?.id)
        controller.stepRecord(by: 1)
        expect((back == .blackLight) == (mode == .blackLight) && window.state.previewMode == mode && self.asked != .room, "\(name): it stays on from side to side and person to person", "\(back) \(self.asked)")
        controller.showRecord(nil)
        window.canvasController.setPreview(.design)
        await pause()
    }

    private func checkTypingInTheDark(_ window: BadgeWindowController) async {
        guard let name = layer(named: "Name") else { return expect(false, "the badge has a name") }
        window.canvasController.setPreview(.blackLight)
        await pause()
        canvas.beginTextEditing(name.id)
        let light = asked
        await pause()
        let control = window.canvasController.lightControl!
        expect(light == .room && Self.luminance(wall()) > 0.01 && window.canvasController.scrollView.appearance == nil, "typing is done with the light on", "\(light) \(String(describing: wall()))")
        expect(control.contents?.sentence == "The light is on while you type." && !control.isHidden && window.state.previewMode == .blackLight, "and the control says so", control.contents?.sentence ?? "-")
        canvas.endTextEditing(commit: true)
        await pause()
        expect(asked == .blackLight && Self.luminance(wall()) < 0.01 && control.contents?.sentence.contains("glows") == true, "it's off again afterwards")
        controller.select([])
        window.canvasController.setPreview(.design)
        await pause()
    }

    // MARK: Tilting

    /// Moves the pointer to a place on the card, given from 0 to 1 across and down it.
    private func point(across: Double, down: Double) {
        canvas.mouseMoved(with: mouse(.mouseMoved, at: CGPoint(x: across * controller.design.size.width, y: down * controller.design.size.height)))
    }

    private func leave() {
        if let left = NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: canvas.window?.windowNumber ?? 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) { canvas.mouseExited(with: left) }
    }

    /// Carries the tilt on, frame by frame, as the display would, and says how many it took.
    @discardableResult
    private func carryOn(_ most: Int = 300) -> Int {
        var frames = 0
        while light.isMoving, frames < most {
            light.step(1.0 / 60)
            frames += 1
        }
        return frames
    }

    private func isNear(_ a: CGVector, _ dx: Double, _ dy: Double) -> Bool { abs(a.dx - dx) < 0.01 && abs(a.dy - dy) < 0.01 }

    private func checkFollowing(_ window: BadgeWindowController) async {
        point(across: 0.9, down: 0.9)
        expect(!light.isMoving && window.state.tilt == .zero, "with the preview off the pointer tilts nothing")
        window.canvasController.setPreview(.tilted)
        await pause()
        point(across: 0.75, down: 0.25)
        let start = window.state.tilt, isMoving = light.isMoving
        light.step(1.0 / 60)
        let first = window.state.tilt, frames = carryOn()
        expect(start == .zero && isMoving && first.dx > 0 && first.dx < 0.5 && isNear(window.state.tilt, 0.5, -0.5) && !light.isMoving, "the card eases after the pointer, and then nothing runs",
               "\(start) \(first) \(window.state.tilt) in \(frames) frames")
        if case let .tilted(across, down) = asked { expect(isNear(CGVector(dx: across, dy: down), 0.5, -0.5), "and is drawn so", "\(asked)") } else { expect(false, "and is drawn so", "\(asked)") }
        expect(isNear(window.canvasController.lightControl.pad.shown, 0.5, -0.5), "with the control's dot at the same place")
        let shadow = light.shadowOffset
        expect(shadow.width < 0 && shadow.height < 0, "the shadow comes out from under the raised edge", "\(shadow)")
        point(across: 0, down: 1)
        carryOn()
        expect(isNear(window.state.tilt, -1, 1), "at a corner it's tilted all the way", "\(window.state.tilt)")
        // Beside the card, and off the canvas.
        point(across: 1.1, down: 0.5)
        let leveling = light.isMoving
        carryOn()
        expect(leveling && window.state.tilt == .zero && !light.isMoving, "off the card it goes back to level", "\(window.state.tilt)")
        point(across: 0.2, down: 0.2)
        carryOn()
        leave()
        carryOn()
        expect(window.state.tilt == .zero, "and so it does as the pointer leaves the canvas", "\(window.state.tilt)")
        // Another side, or person, in the middle of it.
        point(across: 1, down: 0.5)
        light.step(1.0 / 60)
        controller.showSide(.back)
        controller.showSide(.front)
        carryOn()
        expect(isNear(window.state.tilt, 1, 0), "switching sides on the way doesn't stop it", "\(window.state.tilt)")
        // The preview goes in the middle of it.
        point(across: 0, down: 0.5)
        window.canvasController.setPreview(.design)
        expect(!light.isMoving && window.state.tilt == .zero && light.target == .zero && asked == .room, "turned off on the way, it stops at once, level", "\(window.state.tilt)")
        // The window goes out of sight in the middle of it, and stays there.
        window.canvasController.setPreview(.tilted)
        point(across: 0.75, down: 0.5)
        light.step(1.0 / 60)
        light.isSeen = { _ in false }
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window.window)
        expect(!light.isMoving && isNear(window.state.tilt, 0.5, 0), "in a window nobody can see nothing runs", "\(window.state.tilt)")
        light.tilt(to: CGVector(dx: -0.5, dy: 0))
        expect(!light.isMoving && isNear(window.state.tilt, -0.5, 0), "nor starts to")
        light.isSeen = { _ in true }
        // The keys go to another window: the pointer isn't followed there.
        point(across: 1, down: 1)
        carryOn()
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window.window)
        carryOn()
        expect(window.state.tilt == .zero, "it goes level as the window loses the keys", "\(window.state.tilt)")
        light.tilt(to: CGVector(dx: 0.3, dy: 0))
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window.window)
        leave()
        carryOn()
        expect(isNear(window.state.tilt, 0.3, 0), "but a tilt from the control stays", "\(window.state.tilt)")
        // Zoomed in, the card goes under the controls.
        window.canvasController.setZoom(8)
        window.window?.layoutIfNeeded()
        let pad = window.canvasController.lightControl.pad, place = pad.convert(CGPoint(x: pad.bounds.midX, y: pad.bounds.midY), to: nil)
        let onCard = canvas.cardPoint(fromView: canvas.convert(place, from: nil))
        canvas.mouseMoved(with: mouse(.mouseMoved, at: onCard))
        carryOn()
        expect(controller.design.bounds.contains(onCard) && isNear(window.state.tilt, 0.3, 0), "the pointer on a control over the card leaves its tilt alone", "\(onCard) \(window.state.tilt)")
        window.canvasController.zoomToFit()
        light.tilt(to: .zero)
        carryOn()
    }

    private func checkReducedMotion(_ window: BadgeWindowController) async {
        // Turned on in the middle of a tilt.
        point(across: 0.75, down: 0.5)
        light.step(1.0 / 60)
        light.reducesMotion = { true }
        light.step(1.0 / 60)
        expect(!light.isMoving && isNear(window.state.tilt, 0.5, 0), "turning Reduce Motion on stops the easing where it was going", "\(window.state.tilt)")
        point(across: 0.25, down: 0.75)
        expect(!light.isMoving && isNear(window.state.tilt, -0.5, 0.5), "with Reduce Motion the card is at once where the pointer has it", "\(window.state.tilt)")
        expect(light.shadowOffset == CGSize(width: 0, height: -2), "its shadow stays put", "\(light.shadowOffset)")
        leave()
        expect(!light.isMoving && window.state.tilt == .zero, "and it's level at once when the pointer leaves", "\(window.state.tilt)")
        light.reducesMotion = { false }
    }

    /// The real display's frames, and how often the canvas is drawn.
    private func checkDisplay(_ window: BadgeWindowController) async {
        // Many moves in one pass of the run loop.
        light.reducesMotion = { true }
        await pause(0.1)
        var drawn = canvas.drawCount
        for step in 0..<60 { point(across: Double(step) / 60, down: 0.5) }
        await pause(0.1)
        expect(canvas.drawCount - drawn <= 2, "sixty moves of the pointer between two frames are drawn once", "\(canvas.drawCount - drawn) times")
        light.reducesMotion = { false }
        leave()
        carryOn()
        light.isSeen = { $0.occlusionState.contains(.visible) }
        defer { light.isSeen = { _ in true } }
        guard let shown = canvas.window, light.isSeen(shown) else { return print("DTCanvasCheck: note the window is out of sight, so the display's own frames weren't tried") }
        light.tilt(to: CGVector(dx: 1, dy: 0.5))
        let isMoving = light.isMoving, arrived = await PrintBench.wait(3) { !self.light.isMoving }
        expect(isMoving && arrived && isNear(window.state.tilt, 1, 0.5), "the display's own frames carry the card there", "\(window.state.tilt)")
        await pause(0.1)
        drawn = canvas.drawCount
        await pause(0.4)
        expect(canvas.drawCount == drawn && !light.isMoving, "and with the pointer still nothing is drawn", "\(canvas.drawCount - drawn) times")
        light.tilt(to: .zero)
        await PrintBench.wait(3) { !self.light.isMoving }
    }

    /// The control's own ways to tilt: dragging the dot, the arrow keys, and VoiceOver's two sliders.
    private func checkTiltingByHand(_ window: BadgeWindowController) async {
        let pad = window.canvasController.lightControl.pad
        guard let target = window.window, let photo = layer(named: "Photo Frame") else { return }
        controller.select([photo.id])
        light.reducesMotion = { true }
        target.layoutIfNeeded()
        func send(_ type: NSEvent.EventType, _ x: Double, _ y: Double, clicks: Int = 1) {
            let place = pad.convert(CGPoint(x: x * pad.bounds.width, y: y * pad.bounds.height), to: nil)
            guard let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
                                                 context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) else { return }
            if type == .leftMouseDown { pad.mouseDown(with: event) } else { pad.mouseDragged(with: event) }
        }
        send(.leftMouseDown, 0.5, 0.5)
        let middle = light.target
        send(.leftMouseDragged, 3, -2)
        expect(target.firstResponder === pad, "a click on the control's dot brings the keys with it")
        expect(isNear(middle, 0, 0) && light.target == CGVector(dx: 1, dy: -1) && window.state.tilt == light.target, "dragging the control's dot tilts the card, and stops at the end", "\(light.target)")
        send(.leftMouseDown, 0.9, 0.9, clicks: 2)
        expect(light.target == .zero, "and a double-click levels it")

        target.makeFirstResponder(pad)
        func press(_ character: Int, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) { target.sendEvent(key(character, keyCode: code, modifiers: modifiers)) }
        press(NSRightArrowFunctionKey, 124)
        press(NSRightArrowFunctionKey, 124)
        press(NSUpArrowFunctionKey, 126, .shift)
        expect(isNear(light.target, 0.2, -0.5), "the arrow keys tilt the card, further with Shift", "\(light.target)")
        for _ in 0..<3 { press(NSLeftArrowFunctionKey, 123, .shift) }
        press(NSDownArrowFunctionKey, 125)
        expect(isNear(light.target, -1, -0.4), "as far as it goes", "\(light.target)")
        for _ in 0..<10 { press(NSRightArrowFunctionKey, 124) }
        for _ in 0..<4 { press(NSDownArrowFunctionKey, 125) }
        expect(light.target == .zero, "and the same number of steps back is level", "\(light.target)")
        press(NSRightArrowFunctionKey, 124)
        press(32, 49)
        expect(light.target == .zero && target.firstResponder === pad, "Space levels it")
        expect(layer(named: "Photo Frame")?.placement == photo.placement, "none of which nudges the layer that's selected")

        guard let axes = pad.accessibilityChildren() as? [TiltAxis], axes.count == 2 else { return expect(false, "VoiceOver has two values to adjust") }
        for _ in 0..<3 { _ = axes[0].accessibilityPerformIncrement() }
        for _ in 0..<2 { _ = axes[1].accessibilityPerformDecrement() }
        expect(isNear(light.target, 0.3, -0.2) && axes.map { $0.accessibilityValueDescription() } == ["30 percent right", "20 percent up"]
               && axes.map { ($0.accessibilityValue() as? NSNumber)?.intValue } == [30, -20], "VoiceOver adjusts each way by itself, and reads it out",
               "\(axes.map { $0.accessibilityValueDescription() ?? "-" })")
        for _ in 0..<30 { _ = axes[0].accessibilityPerformIncrement() }
        expect(light.target.dx == 1 && axes[0].accessibilityRole() == .slider && axes.allSatisfy { !$0.accessibilityFrame().isEmpty }, "and stops at the end")
        light.tilt(to: .zero)
        expect(axes.allSatisfy { $0.accessibilityValueDescription() == "level" }, "level is said to be level")
        light.reducesMotion = { false }
        controller.select([])
        target.makeFirstResponder(canvas)
        window.canvasController.setPreview(.design)
        await pause()
    }

    // MARK: Round about

    private func checkOtherWindow(_ window: BadgeWindowController) async {
        let (document, other) = PrintBench.open(LitSamples.lit(SampleDesign.make()))
        await pause(0.2)
        window.canvasController.setPreview(.blackLight)
        await pause()
        expect(other.state.previewMode == .design && other.canvas.cardOptions.light == .room && other.canvasController.scrollView.appearance == nil && other.canvasController.lightControl.isHidden,
               "a black light in one window leaves another as it was")
        other.canvasController.setPreview(.tilted)
        other.canvas.light.reducesMotion = { true }
        other.canvas.light.tilt(to: CGVector(dx: 0.4, dy: 0))
        await pause()
        expect(asked == .blackLight && other.canvas.cardOptions.light == .tilted(across: 0.4, down: 0) && window.state.tilt == .zero, "and each has its own", "\(asked) \(other.canvas.cardOptions.light)")
        let black = menuItem(#selector(BadgeCommands.dtToggleBlackLight(_:))), tilting = menuItem(#selector(BadgeCommands.dtToggleTilt(_:)))
        expect(state(of: black, in: window).isOn && !state(of: tilting, in: window).isOn && !state(of: black, in: other).isOn && state(of: tilting, in: other).isOn, "with the menu's marks to match")
        Self.discard(document)
        await pause(0.2)
        expect(asked == .blackLight && window.state.previewMode == .blackLight, "and closing one leaves the other on")
        window.canvasController.setPreview(.design)
        await pause()
    }

    /// The pixels of a picture.
    private static func pixels(_ image: CGImage?) -> Data? { image?.dataProvider?.data as Data? }

    /// Everything that leaves the canvas, or shows the card anywhere else, made while a preview's on.
    private func outputs() async -> [(String, Data?)] {
        let design = controller.design, assets = controller.assets, plan = CardPlan()
        var made: [(String, Data?)] = [("a PNG", BadgeExport.pngData(of: .front, in: design, assets: assets, dpi: 300)),
                                       ("a thumbnail", Self.pixels(CardRenderer.thumbnail(of: .front, in: design, assets: assets, maxPixelSize: 400))),
                                       ("a card printer's page", Self.pixels(CardComposer.page(.front, of: design, assets: assets, plan: plan, raster: CardRaster(card: design.size, dotsPerInch: 300)))),
                                       ("the card as printed", Self.pixels(PrintSimulator.image(of: .front, in: design, assets: assets, plan: plan)))]
        // A PDF has the time in it: what's on its page.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("DTLightCheck-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        let exporter = BadgeExporter(run: BadgeRun(design: design, assets: assets), choice: .design, sides: [.front], format: .pdf(includesBleed: true), baseName: "Badge")
        try? await exporter.writePDF(to: file, progress: WorkProgress(total: 1))
        var page: Data?
        if let shown = CGPDFDocument(file as CFURL)?.page(at: 1), let space = CGColorSpace(name: CGColorSpace.sRGB),
           let context = CGContext(data: nil, width: 720, height: 460, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            let box = shown.getBoxRect(.mediaBox)
            context.scaleBy(x: 720 / box.width, y: 460 / box.height)
            context.drawPDFPage(shown)
            page = Self.pixels(context.makeImage())
        }
        made.append(("a PDF", page))
        return made
    }

    private func checkOutput(_ window: BadgeWindowController) async {
        expect([RenderOptions.print, .screen, RenderOptions()].allSatisfy { $0.light == .room }, "printing, exporting and thumbnails ask for the room's light")
        let usual = await outputs(), plain = look()
        expect(usual.allSatisfy { $0.1?.isEmpty == false }, "everything can be made", "\(usual.filter { $0.1?.isEmpty != false }.map(\.0))")
        light.reducesMotion = { true }
        for mode in [PreviewMode.blackLight, .tilted] {
            window.canvasController.setPreview(mode)
            light.tilt(to: CGVector(dx: 0.8, dy: -0.6))
            await pause()
            let lit = look(), now = await outputs()
            let changed = zip(usual, now).filter { $0.1 != $1.1 }.map(\.0.0)
            expect(changed.isEmpty, "\(mode.title): what's printed, exported and shown elsewhere is just as it was", "changed: \(changed)")
            let difference = plain.flatMap { lit?.difference(from: $0) } ?? 0
            print(String(format: "DTCanvasCheck: note \(mode.title): the card on the canvas is %.2f from the design", difference) + (difference < 3 ? ", so nothing draws in that light yet" : ""))
        }
        // As printed, whatever light was on before.
        window.canvasController.setPreview(.printed)
        let printed = await settledLook()
        window.canvasController.setPreview(.blackLight)
        await pause()
        window.canvasController.setPreview(.printed)
        let again = await settledLook()
        expect(asked == .room && (printed.flatMap { again?.difference(from: $0) } ?? 255) < 0.01, "the card as printed is in the room's light, whatever was on before")
        light.reducesMotion = { false }
        window.canvasController.setPreview(.design)
        await pause()
    }

    /// The control has room at every size, says all of its sentence, and the card is clear of it.
    private func checkLightRoom(_ window: BadgeWindowController) async {
        guard let frame = window.window?.frame else { return }
        let controls = window.canvasController!, control = controls.lightControl!
        for size in [NSSize(width: 820, height: 480), NSSize(width: 1180, height: 740), NSSize(width: 1700, height: 900)] {
            window.window?.setContentSize(size)
            await pause(0.3)
            for (mode, side) in [(PreviewMode.blackLight, SideKind.front), (.blackLight, .back), (.tilted, .front), (.tilted, .back)] {
                controller.showSide(side)
                controls.setPreview(mode)
                controls.zoomToFit()
                await pause(0.1)
                window.window?.layoutIfNeeded()
                let name = "\(mode.title), \(side.title.lowercased()), \(Int(size.width)) × \(Int(size.height))"
                let area = controls.scrollView.frame
                let frames = [control, controls.recordNavigator!, controls.zoomControl!].map { $0.convert($0.bounds, to: controls.view) }
                let overlapping = frames.indices.flatMap { a in frames.indices.filter { $0 > a && frames[a].intersects(frames[$0]) } }
                let card = canvas.convert(canvas.cardRect, to: controls.view)
                expect(overlapping.isEmpty && frames.allSatisfy { area.insetBy(dx: 4, dy: 4).contains($0) } && !frames.contains { $0.intersects(card.insetBy(dx: 2, dy: 2)) },
                       "every control has room, off the card (\(name))", "\(frames) in \(area), the card \(card)")
                // Its own things, side by side, and the whole sentence.
                let parts = [control.pad.isHidden ? nil : control.pad, control.doneButton, control.sentence].compactMap { $0 }.map { $0.convert($0.bounds, to: control) }
                let needed = control.sentence.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: control.sentence.frame.width, height: 10_000)) ?? .zero
                let clash = parts.indices.contains { a in parts.indices.contains { $0 > a && parts[a].insetBy(dx: 1, dy: 2.5).intersects(parts[$0]) } }
                expect(!clash && parts.allSatisfy { control.bounds.insetBy(dx: -0.5, dy: -0.5).contains($0) } && control.sentence.frame.height >= needed.height - 0.5
                       && control.sentence.frame.width >= needed.width - 0.5, "and the sentence is all there (\(name))", "\(parts) in \(control.bounds), needs \(needed)")
                let scrollers = [controls.scrollView.horizontalScroller, controls.scrollView.verticalScroller].compactMap { $0 }
                expect(controls.scrollView.scrollerStyle == .overlay || scrollers.allSatisfy(\.isHidden), "with nothing to scroll (\(name))", "\(canvas.frame.size)")
            }
        }
        controller.showSide(.front)
        controls.setPreview(.design)
        window.window?.setFrame(frame, display: true)
        await pause(0.2)
        controls.zoomToFit()
    }

    /// VoiceOver and the keyboard get to everything in the control.
    private func checkLightReach(_ window: BadgeWindowController) async {
        let controls = window.canvasController!, control = controls.lightControl!, shown = window.window!
        controls.setPreview(.tilted)
        await pause(0.2)
        let place = shown.convertToScreen(control.convert(control.bounds, to: nil))
        let found = PrintBench.controls(in: shown).filter { place.insetBy(dx: -1, dy: -1).contains($0.frame) && !$0.label.isEmpty }.map { "\($0.label) (\($0.role))" }
        expect(["Preview Tilting (AXGroup)", "Tilting (AXStaticText)", "Tilt Side to Side (AXSlider)", "Tilt Up and Down (AXSlider)", "Done (AXButton)", "\(light.sentence) (AXStaticText)"].allSatisfy(found.contains),
               "VoiceOver finds everything in the control", "\(found)")
        shown.makeKeyAndOrderFront(nil)
        shown.makeFirstResponder(canvas)
        func press(_ character: Int, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) -> NSResponder? {
            shown.sendEvent(key(character, keyCode: code, modifiers: modifiers))
            return shown.firstResponder
        }
        expect(press(9, 48, .option) === control.pad && press(9, 48) === control.doneButton && press(25, 48, .shift) === control.pad && press(27, 53) === canvas,
               "⌥Tab goes to the tilt, Tab on to Done, and Escape back to the card", "\(String(describing: shown.firstResponder))")
        shown.makeFirstResponder(control.doneButton)
        _ = press(32, 49)
        await pause(0.2)
        if window.state.previewMode != .design, let up = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: shown.windowNumber,
                                                                          context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49) { shown.sendEvent(up) }
        await pause(0.2)
        expect(window.state.previewMode == .design && shown.firstResponder === canvas, "Space presses Done, and the keyboard goes back to the card", "\(window.state.previewMode) \(String(describing: shown.firstResponder))")
        controls.setPreview(.tilted)
        shown.makeFirstResponder(control.pad)
        controls.setPreview(.blackLight)
        expect(shown.firstResponder === canvas && !controls.floatingButtons.contains { $0 === control.pad }, "and when another preview takes its place")
        controls.setPreview(.design)
        await pause()
    }

    /// How long the canvas takes to draw each step of a tilt.
    private func measureTilting(_ window: BadgeWindowController) async {
        window.canvasController.setPreview(.tilted)
        light.reducesMotion = { true }
        await pause(0.1)
        var times: [Double] = []
        for step in 0..<60 {
            light.tilt(to: CGVector(dx: sin(Double(step) / 9), dy: cos(Double(step) / 7)))
            let start = ProcessInfo.processInfo.systemUptime
            // Into a bitmap: what's drawn on the screen may only be drawn later, on another thread.
            _ = capture(canvas.cardRect.insetBy(dx: -32, dy: -32).integral)
            times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
        }
        times.sort()
        print(String(format: "DTCanvasCheck: note a step of a tilt draws in %.1f ms, the slowest %.1f ms, at %.0f × %.0f points", times[30], times[59], canvas.cardRect.width, canvas.cardRect.height))
        light.reducesMotion = { false }
        window.canvasController.setPreview(.design)
        await pause()
    }

    /// Closes a badge while a preview's on, and the card on its way somewhere.
    private func closeInLight(_ mode: PreviewMode) async -> WindowParts {
        let (document, window) = PrintBench.open(LitSamples.lit(SampleDesign.make()))
        let parts = WindowParts(document: document, windowController: window, window: window.window, canvasController: window.canvasController, canvas: window.canvas,
                                controller: window.controller)
        window.canvas.light.isSeen = { _ in true }
        window.canvas.light.reducesMotion = { false }
        window.canvasController.setPreview(mode)
        await pause(0.3)
        window.canvas.light.tilt(to: CGVector(dx: 1, dy: 1))
        Self.discard(document)
        return parts
    }
}
#endif
