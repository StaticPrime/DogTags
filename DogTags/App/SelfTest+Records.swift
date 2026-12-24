#if DEBUG
import AppKit
import DogTagsKit

/// The self-test's steps with people: records shown on the card one after another, edits made while one is shown, a
/// picture for a person, and saving and opening a badge with its records and what's been printed.
extension SelfTest {
    static func addRecordSteps(_ run: SelfTestRun) {
        let badgeURL = run.file("People.dogtags")
        var people: BadgeDocument?, window: BadgeWindowController?
        var made = BadgeDesign()
        var ids: [RecordID] = []
        func layer(_ name: String, in design: BadgeDesign?) -> Layer? { design?.front.layers.first { $0.name == name } }
        func text(_ name: String) -> String { layer(name, in: window?.controller.shownDesign)?.text?.string ?? "<no text layer>" }
        func seal() -> Bool { layer("Seal", in: window?.controller.shownDesign).map { !$0.isHidden } ?? false }
        func show(_ arrow: Arrow) {
            guard let window = window?.window else { return }
            let (scalar, code): (Int, UInt16) = arrow == .left ? (NSLeftArrowFunctionKey, 123) : (NSRightArrowFunctionKey, 124)
            key(String(Character(UnicodeScalar(UInt32(scalar))!)), code: code, modifiers: [.command, .option, .function, .numericPad], in: window)
        }

        // 16. A badge with people: the fields' names on the design, then each person's own values.
        step(16) {
            made = SampleDesign.makeWithRecords(3)
            ids = made.data.records.map(\.id)
            let document = BadgeDocument(design: made)
            NSDocumentController.shared.addDocument(document)
            document.makeWindowControllers()
            document.showWindows()
            run.documents.append(document)
            people = document
            window = document.windowControllers.first as? BadgeWindowController
            check(window?.window?.isVisible == true, "a badge with three people opens in a window")
            window?.window?.makeKeyAndOrderFront(nil)
        }
        step(16) {
            check(window?.controller.shownRecord == nil && text("Name") == "{Full Name}", "it opens on the design, with fields' names in braces", text("Name"))
            show(.right)
        }
        step(16) {
            check(window?.controller.shownRecord?.id == ids[0] && text("Name") == "Ana Silva" && text("Title") == "Engineer",
                  "⌥⌘→ shows the first person on the card", "\(text("Name")), \(text("Title"))")
            check(text("ID Number") == "ID E-00101", "with their serial number in its text", text("ID Number"))
            check(!seal(), "without the star, which only managers get")
            check(people?.design == made, "and the design keeps its fields", difference(made, people?.design))
            show(.right)
        }
        step(16) {
            check(text("Name") == "Bo Chen" && seal(), "⌥⌘→ again shows the next, a manager, with the star", "\(text("Name")), star: \(seal())")
            show(.left)
        }
        step(16) {
            check(text("Name") == "Ana Silva", "⌥⌘← goes back", text("Name"))
            check(people?.undoManager?.canUndo == false && people?.isDocumentEdited == false, "looking at people changes nothing in the badge",
                  "undo: \(people?.undoManager?.undoActionName ?? "")")
            choose(["Data", "Show Design"])
        }
        step(16) {
            check(text("Name") == "{Full Name}", "Data ▸ Show Design goes back to the design", text("Name"))
            choose(["Data", "Show Record"])
        }

        // 17. Editing with a person on the card changes the design, for everyone.
        step(17) {
            check(text("Name") == "Ana Silva", "Data ▸ Show Record shows the last person again", text("Name"))
            guard let window, let name = layer("Name", in: window.controller.design) else { return check(false, "a layer to move", "none") }
            window.controller.select([name.id])
            window.window?.makeFirstResponder(window.canvas)
            if let window = window.window { arrow(.right, in: window) }
        }
        step(17) {
            let name = layer("Name", in: window?.controller.design), before = layer("Name", in: made)
            check(name.map { near($0.placement.x, (before?.placement.x ?? 0) + 0.5) } == true, "an arrow key nudges a layer while a person is shown",
                  describe(name?.placement))
            check(name?.text?.string == "{Full Name}" && text("Name") == "Ana Silva", "the design keeps the field, and the card the person",
                  "\(name?.text?.string ?? ""), \(text("Name"))")
            if let window = window?.window { undo(in: window) }
        }
        step(17) {
            check(window?.controller.design == made && window?.controller.shownRecord?.id == ids[0], "⌘Z undoes it, with the person still shown",
                  difference(made, window?.controller.design))
            guard let controller = window?.controller, let png = makePNG(width: 300, height: 400),
                  let photo = made.data.fields.first(where: { $0.kind == .picture }) else { return check(false, "a photo to add", "none") }
            let asset = controller.addAsset(png, fileExtension: "png")
            controller.setPicture(RecordPicture(asset: asset, pixelWidth: 300, pixelHeight: 400), for: photo.id, in: ids[0], actionName: "Add Photo")
        }
        step(17) {
            let shown = layer("Photo Frame", in: window?.controller.shownDesign), design = layer("Photo Frame", in: window?.controller.design)
            check(shown?.image != nil && design?.image == nil, "a person's photo shows in the photo's place, and the design keeps the place",
                  "shown: \(shown?.image != nil), design: \(design?.image != nil)")
            if let first = made.data.records.first {
                // Files keep dates to the second.
                let job = PrintJob(date: Date(timeIntervalSince1970: 1_798_100_000), printer: "Self-Test", sides: [.front, .back],
                                   records: [PrintedRecord(id: first.id, name: "Ana Silva")])
                people?.editHistory { $0.jobs.append(job) }
            }
        }

        // 18. Saving, closing and opening it again.
        var saved: (design: BadgeDesign, assets: AssetStore, history: PrintHistory)?
        let saving = SelfTestOutcome(), reopening = SelfTestOutcome()
        step(18) {
            guard let people else { return check(false, "a badge to save", "none") }
            saved = (people.design, people.assets.keeping(people.design.assetIDs), people.history)
            people.save(to: badgeURL, ofType: BadgeFile.typeIdentifier, for: .saveAsOperation) { saving.finish(error: $0) }
            wait(upTo: 10) { saving.isDone }
        }
        step(18) {
            check(saving.isDone && saving.error == nil && people?.isDocumentEdited == false, "the badge saves with its people", "\(String(describing: saving.error))")
            people?.close()
            window = nil
            NSDocumentController.shared.openDocument(withContentsOf: badgeURL, display: true) { document, _, error in
                reopening.finish(document, error: error)
            }
            wait(upTo: 10) { reopening.isDone }
        }
        step(18) {
            guard let document = reopening.document as? BadgeDocument, let saved else {
                return check(false, "it opens again", "\(String(describing: reopening.error))")
            }
            run.documents.append(document)
            people = document
            window = document.windowControllers.first as? BadgeWindowController
            check(document.design.data == saved.design.data && document.design == saved.design, "it opens again with the same people and fields",
                  difference(saved.design, document.design))
            check(document.assets == saved.assets && document.assets.files.count == 1, "their photos",
                  "\(document.assets.files.count) files, saved \(saved.assets.files.count)")
            check(document.history == saved.history && document.history.lastPrinted(ids[0]) != nil && document.history.lastPrinted(ids[1]) == nil,
                  "and who's been printed", "\(document.history.jobs.count) prints")
            check(!document.isDocumentEdited && document.undoManager?.canUndo == false, "with nothing unsaved or to undo")
        }
    }
}
#endif
