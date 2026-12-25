#if DEBUG
import AppKit
import DogTagsKit

/// The self-test's steps with what makes a badge harder to copy: a pattern, microtext and a hologram's look from the Insert menu, a code
/// signed with a key made there and then, the previews under other light, and a badge checked from its picture in Verify Badge.
///
/// The key is only ever in memory: a launch with a `-DT` flag never touches the Keychain. Verify Badge gets a camera that's only a
/// drawing. Its own menu command would turn on the Mac's camera, on a Mac that has allowed it.
extension SelfTest {
    static func addSecuritySteps(_ run: SelfTestRun) {
        var window: BadgeWindowController?, verify: VerifyWindowController?, before: [LayerID] = [], code: LayerID?
        let picture = run.file("Signed Badge.png"), copy = run.file("Changed Badge.png")
        var controller: DesignController? { window?.controller }
        var sheet: NSWindow? { window?.window?.attachedSheet }
        /// The layer that came last, when only one did and it's selected.
        func added() -> Layer? {
            guard let controller, controller.selectedLayerIDs.count == 1, let id = controller.selectedLayerIDs.first, !before.contains(id) else { return nil }
            return controller.side.layer(id: id)
        }
        func press(_ button: String) -> Bool { PrintBench.button(button, in: sheet)?.press() ?? false }
        func insert(_ path: String...) {
            before = controller?.side.allLayers.map(\.id) ?? []
            choose(["Insert"] + path)
        }
        /// A picture of a person's badge, as File ▸ Export makes it.
        func export(_ design: BadgeDesign, to url: URL) -> Bool {
            guard let badge = window?.badgeDocument, let record = badge.design.data.records.first,
                  let data = BadgeExport.pngData(of: .front, in: design.merged(with: record), assets: badge.assets, dpi: 300) else { return false }
            return (try? data.write(to: url)) != nil
        }
        /// Drops a picture on Verify Badge.
        func drop(_ url: URL) {
            let pasteboard = NSPasteboard(name: .init("DogTags Self-Test \(UUID().uuidString)"))
            pasteboard.clearContents()
            pasteboard.writeObjects([url as NSURL])
            verify?.take(pasteboard)
            pasteboard.releaseGlobally()
            Self.wait(upTo: 15) { verify?.model.isReadingPicture == false && (verify?.model.shown != nil || verify?.model.pictureProblem != nil) }
        }

        // 22. Layers that are hard to copy.
        step(22) {
            let document = BadgeDocument(design: SampleDesign.makeWithRecords(2))
            NSDocumentController.shared.addDocument(document)
            document.makeWindowControllers()
            document.showWindows()
            run.documents.append(document)
            window = document.windowControllers.first as? BadgeWindowController
            window?.window?.makeKeyAndOrderFront(nil)
        }
        step(22) { insert("Pattern", "Rosette") }
        step(22) {
            check(added()?.pattern?.kind == .rosette, "Insert ▸ Pattern ▸ Rosette adds one, selected", added()?.name ?? "nothing")
            if let window = window?.window { undo(in: window) }
        }
        step(22) {
            check(controller?.side.allLayers.map(\.id) == before, "⌘Z takes it away", "\(controller?.side.allLayers.count ?? 0) layers, not \(before.count)")
            if let window = window?.window { redo(in: window) }
        }
        step(22) { insert("Microtext") }
        step(22) {
            check(added()?.microtext != nil, "Insert ▸ Microtext adds a line of it", added()?.name ?? "nothing")
            insert("Hologram Look")
        }
        step(22) {
            let fill = added()?.shape?.fill
            check(fill.map { if case .iridescent = $0 { true } else { false } } == true, "Insert ▸ Hologram Look adds a shape that shines", "\(String(describing: fill))")
            if let window = window?.window { Self.press("b", [.command, .control], in: window) }
        }
        step(22) {
            check(controller?.state.previewMode == .blackLight, "⌃⌘B shows the badge under a black light", "\(String(describing: controller?.state.previewMode))")
            if let window = window?.window { Self.press("t", [.command, .control], in: window) }
        }
        step(22) {
            check(controller?.state.previewMode == .tilted, "⌃⌘T tilts it", "\(String(describing: controller?.state.previewMode))")
            if let window = window?.window { Self.press("t", [.command, .control], in: window) }
        }
        step(22) { check(controller?.state.previewMode == .design, "and ⌃⌘T again goes back", "\(String(describing: controller?.state.previewMode))") }

        // 23. A signed code, and Verify Badge.
        step(23) {
            guard SigningKeys.shared.isTemporary else { return check(false, "the test's keys are only in memory", "they're not, so nothing was signed") }
            insert("Signed Code…")
            Self.wait(upTo: 5) { PrintBench.button("Make Key", in: sheet) != nil }
        }
        step(23) {
            guard SigningKeys.shared.isTemporary else { return }
            check(PrintBench.words(in: sheet).contains("this Mac needs a key"), "Insert ▸ Signed Code… makes a key first, when there's none", PrintBench.words(in: sheet))
            if let sheet { type("Self-Test", in: sheet) }
            Self.wait(upTo: 5) { PrintBench.button("Make Key", in: sheet)?.isEnabled == true }
        }
        step(23) {
            guard SigningKeys.shared.isTemporary else { return }
            check(press("Make Key"), "with a name, the key can be made", "no button")
            Self.wait(upTo: 10) { added()?.barcode != nil && PrintBench.button("Later", in: sheet) != nil }
        }
        step(23) {
            guard SigningKeys.shared.isTemporary else { return }
            code = added()?.id
            check(added()?.barcode?.signing?.keyName == "Self-Test", "and the code goes in, signed with it", "\(String(describing: added()?.barcode?.signing))")
            check(press("Later"), "a backup of the key is offered", PrintBench.words(in: sheet))
            Self.wait(upTo: 5) { sheet == nil }
        }
        step(23) {
            guard let code, let design = controller?.design else { return }
            check(export(design, to: picture), "the badge is exported as a picture")
            // The same badge with a code that says something else under the old signature, as someone without the key could make.
            var changed = design
            let person = design.data.records[0], text = design.data.barcode(design.find(code)?.layer.barcode ?? BarcodeContent(), for: person)
            let signed = (try? text.encodedValue()) ?? "", last = signed.last == "0" ? "1" : "0"
            changed.front.updateLayer(id: code) { layer in
                layer.content = .barcode(BarcodeContent(symbology: .qr, value: String(signed.dropLast()) + last))
            }
            check(signed.hasPrefix(SignedCode.prefix) && export(changed, to: copy), "and so is one with a changed code", signed)
            let model = VerifyModel(keys: .shared, defaults: nil) { StillCamera(access: .notAsked) }
            verify = VerifyWindowController(model: model, choosePicture: { _ in nil })
            verify?.showWindow(nil)
        }
        step(23) { if verify != nil { drop(picture) } }
        step(23) {
            guard let model = verify?.model else { return }
            let first = model.shown?.codes.first { $0.answer.verdict != .notSigned }?.answer
            check(first?.verdict == .genuine && first?.value == "E-00101" && first?.keyName == "Self-Test", "Verify Badge finds the code in it genuine, and says whose it is",
                  model.pictureProblem ?? "\(String(describing: first))")
            drop(copy)
        }
        step(23) {
            guard let model = verify?.model else { return }
            let first = model.shown?.codes.first { $0.answer.verdict != .notSigned }?.answer
            check(first?.verdict == .forged || first?.verdict == .unreadable, "and not the changed one", model.pictureProblem ?? "\(String(describing: first))")
            check(model.cameraState == .off, "with the camera off all along", "\(model.cameraState)")
            verify?.close()
        }
        step(23) {
            verify = nil
            window = nil
        }
    }
}
#endif
