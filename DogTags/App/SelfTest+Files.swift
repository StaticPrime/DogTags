#if DEBUG
import AppKit
import DogTagsKit

/// The self-test's steps with files: pictures brought in, saving and opening again, reverting, damaged files, exports,
/// printing to a PDF file and a badge from a template, and last of all, cleaning up.
extension SelfTest {
    static func addFileSteps(_ run: SelfTestRun) {
        let pictureURL = run.file("Picture.png"), badgeURL = run.file("Badge.dogtags")
        var picture = Data()

        // 9. Pictures, brought in as a drop brings them, twice.
        let dropped = CGPoint(x: 42.8, y: 27)
        step(9) {
            check(run.controller.currentSide == .front, "⌘1 shows the front for them", run.controller.currentSide.rawValue)
            guard let png = makePNG(width: 320, height: 200) else { return check(false, "a PNG made with CoreGraphics", "no PNG") }
            picture = png
            do {
                try png.write(to: pictureURL)
            } catch {
                return check(false, "the PNG is saved in the temporary folder", "\(error)")
            }
            check(dropPicture(pictureURL, at: dropped, run), "a PNG file brought in as a drop makes an image layer")
        }
        step(9) {
            let layer = run.side.layers.last, image = layer?.image
            check(image?.pixelWidth == 320 && image?.pixelHeight == 200, "the layer has the picture's pixel size, 320 × 200",
                  "\(image?.pixelWidth ?? 0) × \(image?.pixelHeight ?? 0)")
            check(layer.map { near($0.placement.width / $0.placement.height, 1.6, 1e-9) } == true, "and its proportions on the card",
                  describe(layer?.placement))
            check(image.map { run.controller.assets[$0.asset] == picture && $0.asset == AssetStore.id(for: picture, fileExtension: "png") } == true,
                  "the badge keeps the picture's bytes as they were")
            check(run.undoName == "Add Image", "as one undo step, Add Image", run.undoName)
            dropPicture(pictureURL, at: CGPoint(x: dropped.x + 3, y: dropped.y + 3), run)
        }
        step(9) {
            let images = run.side.layers.compactMap(\.image)
            check(images.count == 2 && images[0].asset == images[1].asset, "the same picture brought in again is a second layer, using the same file",
                  "\(images.count) image layers")
            let stored = run.controller.assets.files.count
            check(stored == 1 && run.document?.assets.files.count == 1, "the picture is stored once", "\(stored) files")
        }

        // 10. Saving, closing, and opening again.
        var saved: (design: BadgeDesign, assets: AssetStore)?
        /// The design as the saved file reads back.
        var reopened: BadgeDesign?
        let saving = SelfTestOutcome()
        var closing: BadgeDocument?
        let reopening = SelfTestOutcome()
        step(10) {
            guard let document = run.document else { return check(false, "a badge to save", "no document") }
            saved = (document.design, document.assets.keeping(document.design.assetIDs))
            document.save(to: badgeURL, ofType: BadgeFile.typeIdentifier, for: .saveAsOperation) { error in
                saving.finish(error: error)
            }
            wait(upTo: 10) { saving.isDone }
        }
        step(10) {
            check(saving.isDone && saving.error == nil && FileManager.default.fileExists(atPath: badgeURL.path),
                  "the badge saves to a file in the temporary folder", saving.isDone ? "\(String(describing: saving.error))" : "not saved yet")
            check(run.document?.fileURL == badgeURL && run.document?.isDocumentEdited == false, "the window then shows the file, with nothing unsaved",
                  "\(run.document?.fileURL?.lastPathComponent ?? "untitled"), edited: \(run.document?.isDocumentEdited ?? false)")
            closing = run.document
            shortcut("w", code: 13, in: run.window)
            wait(upTo: 3) { closing.map { !isOpen($0) } ?? true }
        }
        step(10) {
            let window = run.window
            check(closing.map { !isOpen($0) } == true && !window.isVisible, "⌘W closes it without asking anything",
                  "sheet: \(window.attachedSheet?.title ?? "none"), visible: \(window.isVisible)")
            if let closing, isOpen(closing) { closing.close() }
            NSDocumentController.shared.openDocument(withContentsOf: badgeURL, display: true) { document, _, error in
                reopening.finish(document, error: error)
            }
            wait(upTo: 10) { reopening.isDone }
        }
        step(10) {
            guard let document = reopening.document as? BadgeDocument, let window = document.windowControllers.first as? BadgeWindowController else {
                return check(false, "the saved file opens again", "\(String(describing: reopening.error))")
            }
            run.documents.append(document)
            run.badgeWindow = window
            check(reopening.error == nil && document.fileURL == badgeURL && window.window?.isVisible == true, "the saved file opens again, in a window")
            reopened = document.design
            check(document.design == saved?.design, "its design reads back as it was saved", difference(saved?.design, document.design))
            check(document.assets == saved?.assets, "its pictures read back the same",
                  "\(document.assets.files.count) files, saved \(saved?.assets.files.count ?? 0)")
            check(run.design == document.design && run.controller.currentSide == .front && run.selection.isEmpty,
                  "the window shows it, front first, nothing selected",
                  "\(run.controller.currentSide.rawValue), \(run.selection.count) selected; \(difference(document.design, run.design))")
            check(!document.isDocumentEdited && document.undoManager?.canUndo == false, "with nothing unsaved or to undo")
        }

        // 11. Reverting to the saved file after a change.
        step(11) {
            // A click on an empty spot gives the card the keys; ⌘A selects everything on the front.
            click(at: run.windowPoint(card: CGPoint(x: 3, y: 3)), in: run.window)
            shortcut("a", code: 0, in: run.window)
        }
        step(11) {
            check(run.selection.count == run.design.front.layers.count && run.selection.count == 4, "⌘A selects everything on the front",
                  "\(run.selection.count) of \(run.design.front.layers.count)")
            delete(in: run.window)
        }
        step(11) {
            check(run.design.front.layers.isEmpty && run.document?.isDocumentEdited == true, "Delete takes it all away, and the badge shows as edited",
                  "\(run.design.front.layers.count) layers, edited: \(run.document?.isDocumentEdited ?? false)")
            do {
                try run.document?.revert(toContentsOf: badgeURL, ofType: BadgeFile.typeIdentifier)
            } catch {
                check(false, "reverting reads the saved file", "\(error)")
            }
        }
        step(11) {
            let document = run.document
            check(document?.design == reopened && document?.assets == saved?.assets, "reverting brings back the badge as the file has it, pictures and all",
                  "\(difference(reopened, document?.design)); \(document?.assets.files.count ?? 0) pictures")
            check(run.design == document?.design && run.selection.isEmpty && run.controller.currentSide == .front,
                  "the window shows it, with nothing selected",
                  "\(run.controller.currentSide.rawValue), \(run.selection.count) selected; \(difference(document?.design, run.design))")
            check(document?.isDocumentEdited == false && document?.undoManager?.canUndo == false, "with nothing unsaved or to undo",
                  "edited: \(document?.isDocumentEdited ?? true), undo: \(document?.undoManager?.undoActionName ?? "")")
        }

        // 12. Damaged files: garbage named .dogtags, and a badge whose picture is missing.
        let garbageURL = run.file("Garbage.dogtags"), missingURL = run.file("Missing Picture.dogtags")
        let garbage = SelfTestOutcome(), missing = SelfTestOutcome()
        var missingDesign = BadgeDesign()
        var documentsBefore = 0
        step(12) {
            var bytes = [UInt8](repeating: 0, count: 4096)
            var seed: UInt32 = 20_261_217
            for index in bytes.indices {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                bytes[index] = UInt8(truncatingIfNeeded: seed >> 24)
            }
            do {
                try Data(bytes).write(to: garbageURL)
            } catch {
                return check(false, "garbage is saved in the temporary folder", "\(error)")
            }
            documentsBefore = NSDocumentController.shared.documents.count
            NSDocumentController.shared.openDocument(withContentsOf: garbageURL, display: true) { document, _, error in
                garbage.finish(document, error: error)
            }
            wait(upTo: 5) { garbage.isDone }
        }
        step(12) {
            check(garbage.isDone && garbage.document == nil && garbage.error != nil, "opening garbage named .dogtags gives an error",
                  garbage.isDone ? "document: \(String(describing: garbage.document))" : "no answer")
            if let document = garbage.document { run.documents.append(document) }
            check(NSDocumentController.shared.documents.count == documentsBefore, "and opens no badge")
            // A badge with an image layer, saved without its picture.
            let asset = AssetStore.id(for: picture, fileExtension: "png")
            let layer = Layer(name: "Photo", content: .image(ImageContent(asset: asset, pixelWidth: 320, pixelHeight: 200)),
                              placement: Placement(x: 10, y: 10, width: 32, height: 20))
            missingDesign = BadgeDesign(front: CardSide(layers: [layer]))
            do {
                try BadgeFile.write(missingDesign, assets: AssetStore()).write(to: missingURL)
            } catch {
                return check(false, "a badge without its picture is saved", "\(error)")
            }
            NSDocumentController.shared.openDocument(withContentsOf: missingURL, display: true) { document, _, error in
                missing.finish(document, error: error)
            }
            wait(upTo: 5) { missing.isDone && (missing.document?.windowControllers.first?.window?.attachedSheet != nil || missing.document == nil) }
        }
        step(12) {
            guard let document = missing.document as? BadgeDocument, let window = document.windowControllers.first?.window else {
                return check(false, "a badge whose picture is missing opens", "\(String(describing: missing.error))")
            }
            run.documents.append(document)
            check(missing.error == nil && document.design == missingDesign && document.assets.isEmpty,
                  "a badge whose picture is missing opens, without the picture")
            let sheet = window.attachedSheet
            check(sheet != nil, "and a sheet on its window says so")
            check(strings(in: sheet?.contentView).contains("A picture in this badge couldn’t be read."), "the sheet says a picture couldn’t be read",
                  "\(strings(in: sheet?.contentView))")
            guard let sheet else { return }
            returnKey(in: sheet)
            wait(upTo: 3) { window.attachedSheet == nil }
        }
        step(12) {
            guard let window = missing.document?.windowControllers.first?.window else { return }
            check(window.attachedSheet == nil, "Return dismisses the sheet", "key window: \(NSApp.keyWindow?.title ?? "none")")
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
        }

        // 13. Exports: PDFs and PNGs of both sides of the saved badge, as File ▸ Export makes them.
        step(13) {
            guard let document = run.document else { return check(false, "a badge to export", "no document") }
            let design = document.design, assets = document.assets
            check(design.sides == [.front, .back], "the saved badge has two sides", "\(design.sides)")
            for bleed in [false, true] {
                let url = run.file(bleed ? "Export with Bleed.pdf" : "Export.pdf")
                let data = BadgeExport.pdfData(of: OutputSides.both.sides(of: design), in: design, assets: assets, includesBleed: bleed)
                do {
                    try data.write(to: url)
                } catch {
                    check(false, "the PDF is saved", "\(error)")
                    continue
                }
                let pages = pageSizes(ofPDF: url) ?? []
                let extra = bleed ? design.margins.bleed * 2 : 0
                let expected = CGSize(width: Units.points(fromMillimeters: design.size.width + extra),
                                      height: Units.points(fromMillimeters: design.size.height + extra))
                check(pages.count == 2 && pages.allSatisfy { near($0, expected, 0.01) },
                      bleed ? "a PDF with the bleed has a page a side, the card and its bleed" : "a PDF has a page a side, the size of the card",
                      "\(pages.map(describe)) points, expected \(describe(expected))")
            }
            for side in design.sides {
                let url = run.file("Export – \(side.title).png")
                guard let data = BadgeExport.pngData(of: side, in: design, assets: assets, dpi: 300) else {
                    check(false, "a PNG of the \(side.title.lowercased())", "no PNG")
                    continue
                }
                do {
                    try data.write(to: url)
                } catch {
                    check(false, "the PNG is saved", "\(error)")
                    continue
                }
                let pixels = pixelSize(ofPicture: url)
                let width = Int(Units.pixels(fromMillimeters: design.size.width, dpi: 300).rounded())
                let height = Int(Units.pixels(fromMillimeters: design.size.height, dpi: 300).rounded())
                check(pixels?.width == width && pixels?.height == height && pixels?.dpi == 300,
                      "a PNG of the \(side.title.lowercased()) at 300 dpi is \(width) × \(height) pixels",
                      pixels.map { "\($0.width) × \($0.height) at \($0.dpi) dpi" } ?? "unreadable")
            }
        }

        // 14. Printing, only ever to a PDF file in the temporary folder.
        step(14) {
            guard let document = run.document else { return check(false, "a badge to print", "no document") }
            let url = run.file("Printed.pdf"), card = document.design.size
            let printed = document.debugPrint(to: url, sides: document.design.sides)
            let pages = pageSizes(ofPDF: url) ?? []
            check(printed && FileManager.default.fileExists(atPath: url.path), "printing to a PDF file runs")
            check(pages.count == 2, "it prints a page a side", "\(pages.count) pages")
            check(!pages.isEmpty && pages.allSatisfy { CardPaper.fits($0, card: card) && ($0.width > $0.height) == (card.width > card.height) },
                  "each page is the card's size, landscape", "\(pages.map(describe)) points")
        }

        // 15. File ▸ New from Template.
        var fromTemplate: BadgeDocument?
        step(15) { choose(["File", "New from Template…"]) }
        step(15) {
            guard let chooser = TemplateChooserWindowController.shared else {
                return check(false, "File ▸ New from Template… opens the chooser", "no chooser")
            }
            check(chooser.window?.isVisible == true, "File ▸ New from Template… opens the chooser")
            let choices = chooser.sections.flatMap(\.choices)
            guard let index = choices.firstIndex(where: { $0.id.hasPrefix("template-") }) else {
                return check(false, "the chooser offers templates", "\(choices.count) choices")
            }
            let choice = choices[index]
            guard let document = chooser.debugChoose(at: index) else { return check(false, "choosing a template opens a badge", choice.name) }
            run.documents.append(document)
            fromTemplate = document
            check(document.fileURL == nil && (document.displayName ?? "").hasPrefix("Untitled Badge"), "choosing a template opens an untitled badge",
                  document.displayName ?? "")
            check(document.design == choice.design && document.assets == choice.assets, "made from the template", choice.name)
            check(document.windowControllers.first?.window?.isVisible == true, "in a window of its own")
            check(TemplateChooserWindowController.shared == nil && chooser.window?.isVisible != true, "the chooser closes")
            check(document.undoManager?.canUndo == false && !document.isDocumentEdited, "with nothing to undo or save")
        }
        step(15) {
            let document = fromTemplate
            check(document?.undoManager?.canUndo == false && document?.isDocumentEdited == false, "still nothing, once its window is up",
                  "undo: \(document?.undoManager?.undoActionName ?? "")")
        }
    }

    /// The last steps.
    static func addCleanupSteps(_ run: SelfTestRun) {
        // 22. Every window the test opened is closed without asking, and its files deleted.
        step(22) {
            for document in run.documents where isOpen(document) { document.close() }
            TemplateChooserWindowController.shared?.close()
        }
        step(22) {
            PrintBench.end()
            let open = run.documents.filter(isOpen)
            check(open.isEmpty, "every badge the test opened is closed", open.map(\.displayName).compactMap { $0 }.joined(separator: ", "))
            let windows = NSApp.windows.filter { $0.isVisible && !run.windowsBefore.contains(ObjectIdentifier($0)) }
            check(windows.isEmpty && NSApp.modalWindow == nil, "and every window it opened, with nothing asked",
                  windows.map { "\(Swift.type(of: $0)) “\($0.title)”" }.joined(separator: ", "))
            do {
                try FileManager.default.removeItem(at: run.folder)
            } catch {
                check(false, "the test's files are deleted", "\(error)")
            }
            check(!FileManager.default.fileExists(atPath: run.folder.path), "the test's files are deleted from the temporary folder")
        }
    }

    /// Brings a picture file in as dropping it on the card does (`CardCanvasView+Drop`): read, made into an image layer
    /// centered where it's dropped, and added as one undo step, Add Image. Returns whether it made a layer.
    @discardableResult
    static func dropPicture(_ url: URL, at point: CGPoint, _ run: SelfTestRun) -> Bool {
        guard let file = ImageImport.read(url),
              let layer = ImageImport.makeLayer(from: file.data, fileExtension: file.fileExtension,
                                                name: url.deletingPathExtension().lastPathComponent, in: run.controller, center: point) else {
            return false
        }
        run.controller.insert([layer], actionName: "Add Image")
        run.window.makeFirstResponder(run.canvas)
        return true
    }

    /// Whether a document is still open.
    static func isOpen(_ document: NSDocument) -> Bool {
        NSDocumentController.shared.documents.contains { $0 === document }
    }

    /// The text shown in a view and the views inside it.
    static func strings(in view: NSView?) -> [String] {
        guard let view else { return [] }
        let own = (view as? NSTextField).map { [$0.stringValue] } ?? []
        return own + view.subviews.flatMap { strings(in: $0) }
    }
}

/// What a call that answers later gave back: a document, an error, or neither.
final class SelfTestOutcome {
    private(set) var isDone = false
    private(set) var document: NSDocument?
    private(set) var error: Error?

    func finish(_ document: NSDocument? = nil, error: Error?) {
        isDone = true
        self.document = document
        self.error = error
    }
}
#endif
