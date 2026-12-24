#if DEBUG
import AppKit
import DogTagsKit
import SwiftUI
import UniformTypeIdentifiers

/// `-DTPhotosCheck YES` checks the ways a picture gets into a record, on a badge of its own: importing, face crops, the camera
/// sheet, editing, signatures and undo. It prints a line for anything wrong, then `DTPhotosCheck: n of m checks, passed`, and
/// exits 1 if any failed. `-DTPhotosSnapshots YES` pictures each sheet, light and dark, instead, printing each as base64 after
/// `DTPhotosSnapshot name: `.
///
/// `-DTPhotosDeviceMenu YES` Control-clicks the signature pad, and says how many items AppKit added to its menu for an iPhone or
/// iPad nearby (not the devices' names).
///
/// None of them ever turns a camera on or opens the Photos library: the camera is `StillCamera`, and the person is a drawing.
enum PhotosCheck {
    static func runIfRequested() {
        let defaults = UserDefaults.standard
        let checks = defaults.bool(forKey: "DTPhotosCheck"), pictures = defaults.bool(forKey: "DTPhotosSnapshots")
        let devices = defaults.bool(forKey: "DTPhotosDeviceMenu")
        guard checks || pictures || devices else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task {
                if checks { await run() }
                if pictures { await takeSnapshots() }
                if devices { await showDeviceMenu() }
                fflush(stdout)
                exit(failed == 0 ? 0 : 1)
            }
        }
    }

    private static var passed = 0
    private static var failed = 0

    private static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if condition {
            passed += 1
        } else {
            failed += 1
            print("DTPhotosCheck: FAILED \(name) \(detail())")
        }
    }

    private static func run() async {
        let sections: [(String, () async -> Void)] = [("import", checkImport), ("records", checkKeeping), ("camera", checkCamera), ("closing", checkClosing),
                                                      ("editing", checkEditing), ("signature", checkSignature), ("questions", checkQuestions)]
        for (name, section) in sections {
            let start = Date(), before = failed
            await section()
            print(String(format: "DTPhotosCheck: %@ %@ (%.1f s)", name, failed == before ? "ok" : "FAILED", Date().timeIntervalSince(start)))
            fflush(stdout)
        }
        print("DTPhotosCheck: \(passed) of \(passed + failed) checks, " + (failed == 0 ? "passed" : "FAILED \(failed)"))
    }

    // MARK: A badge to work on

    /// A badge with a photo and a signature on it, and two people.
    private final class Bench {
        let document: BadgeDocument
        let window: BadgeWindowController
        let photo = DataField(name: "Photo", kind: .picture), signature = DataField(name: "Signature", kind: .picture)
        var controller: DesignController { window.controller }
        var records: [BadgeRecord] { controller.data.records }

        init(withFields: Bool = true) {
            var design = BadgeDesign.blank()
            let name = DataField(name: "Full Name")
            design.data = BadgeData(fields: withFields ? [name, photo, signature] : [name],
                                    records: ["Ana Silva", "Bo Chen"].map { BadgeRecord(values: [name.id: $0]) })
            design.front.layers = [
                Layer(name: "Photo", content: .placeholder(PlaceholderContent(kind: .photo, field: withFields ? photo.id : nil)),
                      placement: Placement(x: 5, y: 10, width: 24, height: 30)),
                Layer(name: "Signature", content: .placeholder(PlaceholderContent(kind: .signature, field: withFields ? signature.id : nil)),
                      placement: Placement(x: 35, y: 35, width: 40, height: 10)),
            ]
            document = BadgeDocument(design: design)
            document.makeWindowControllers()
            window = document.windowControllers[0] as! BadgeWindowController
            window.window?.makeKeyAndOrderFront(nil)
            controller.showRecord(records[0].id)
        }

        func target(_ kind: PlaceholderKind) -> PhotoTarget { controller.photoTarget(for: kind)! }

        /// Closes the window without asking about its changes.
        func end() {
            document.updateChangeCount(.changeCleared)
            window.window?.close()
        }
    }

    /// Lets the window, its sheets and any work catch up, until a condition holds.
    @discardableResult
    private static func wait(_ seconds: Double = 30, until condition: () -> Bool) async -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while !condition() {
            guard Date() < end else { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    /// Ends the event going on, as the next click or key would, so what comes after is an undo step of its own.
    private static func endEvent() async {
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                          subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
        try? await Task.sleep(for: .milliseconds(60))
    }

    private static func isValid(_ action: Selector, in bench: Bench, field: String? = nil) -> Bool? {
        let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
        item.representedObject = field
        return bench.window.validatePhotoItem(item)
    }

    // MARK: Checks

    private static func checkImport() async {
        let use = PictureUse(kind: .photo, aspect: 0.8), image = SyntheticPerson.picture()
        let faces = FaceFinder.faces(in: image)
        check("Vision finds the drawn face", faces.count == 1, "\(faces.count) faces")
        guard let face = faces.first, let eyes = face.eyes else { return check("Vision finds the eyes", false) }
        check("the eyes are where they were drawn", abs(eyes.x - SyntheticPerson.eyes.x) < 0.02 && abs(eyes.y - SyntheticPerson.eyes.y) < 0.02, "\(eyes)")
        let crop = FaceFinder.crop(of: image, for: use)
        check("the crop puts the eyes 45% down and centers the face",
              abs((eyes.y - crop.y) / crop.height - 0.45) < 0.01 && abs(crop.x + crop.width / 2 - eyes.x) < 0.03, "\(crop)")
        check("the crop has the placeholder's proportions", abs(crop.width * 1200 / (crop.height * 900) - 0.8) < 0.01)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DTPhotosCheck-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = SyntheticPerson.jpeg(image)
        let files = (0..<24).map { folder.appendingPathComponent("\($0).jpg") }
        for (index, file) in files.enumerated() { try? (index == 5 ? Data("no".utf8) : data).write(to: file) }
        var photos: [Int: ImportedPhoto] = [:], failures: [Int: RecordPhotoError] = [:]
        let start = Date()
        for await (index, result) in RecordPhotoImport.photos(from: files, for: use) {
            switch result {
            case let .success(photo): photos[index] = photo
            case let .failure(error): failures[index] = error
            }
        }
        print(String(format: "DTPhotosCheck: read and cropped %d photos in %.2f s", photos.count, Date().timeIntervalSince(start)))
        check("many files come in, each cropped to its face", photos.count == 23 && photos.values.allSatisfy { abs($0.crop.x - crop.x) < 0.02 && $0.crop.height < 1 })
        check("one that isn't a picture says so", failures == [5: .notAPicture])

        // As Photos hands one over.
        if let provider = NSItemProvider(contentsOf: files[0]) {
            let photo = try? await PhotoChooser.read(.photo(provider), for: use)
            check("a picture picked in Photos is read", photo?.pixelWidth == 1200 && photo?.fileExtension == "jpg" && (photo?.crop.height ?? 1) < 1)
        }
        let nothing = NSItemProvider(object: "Ana Silva" as NSString)
        do {
            _ = try await PhotoChooser.read(.photo(nothing), for: use)
            check("something that isn't a picture is refused", false)
        } catch {
            check("something that isn't a picture is refused", error as? RecordPhotoError == .notAPicture)
        }
    }

    private static func checkKeeping() async {
        let bench = Bench(), controller = bench.controller, undo = bench.document.undoManager!
        defer { bench.end() }
        let take = #selector(BadgeCommands.dtTakePhoto(_:)), choose = #selector(BadgeCommands.dtChoosePhoto(_:)), draw = #selector(BadgeCommands.dtDrawSignature(_:))
        let edit = #selector(BadgeCommands.dtEditPicture(_:)), remove = #selector(BadgeCommands.dtRemovePicture(_:))
        check("commands need a record", [take, choose, draw].allSatisfy { isValid($0, in: bench) == true })
        check("editing and removing need a picture", isValid(edit, in: bench) == false && isValid(remove, in: bench) == false)
        check("other items aren't claimed", isValid(#selector(BadgeCommands.dtMatchPhotos(_:)), in: bench) == nil)
        controller.showRecord(nil)
        check("with no record shown or selected there's nowhere to put a picture", [take, choose, draw].allSatisfy { isValid($0, in: bench) == false })
        controller.selectRecords(Set(bench.records.map(\.id)))
        check("nor with two selected", isValid(take, in: bench) == false)
        controller.selectRecords([bench.records[1].id])
        check("one selected will do", isValid(take, in: bench) == true && controller.photoRecord?.id == bench.records[1].id)
        controller.showRecord(bench.records[0].id)
        check("the one shown comes first", controller.photoRecord?.id == bench.records[0].id)
        check("photos go to the photo field, signatures to the signature's", bench.target(.photo).choices.map(\.title) == ["Photo", "Signature"]
              && bench.target(.signature).choices.map(\.title) == ["Signature", "Photo"] && bench.target(.photo).choices[0].use.aspect == 0.8)

        controller.select([controller.design.front.layers[1].id])
        check("the placeholder selected on the card comes first, unless it's of the other kind", bench.target(.photo).choices[0].title == "Photo"
              && controller.photoTarget(for: .photo, orEither: true)?.choices[0].title == "Signature")
        controller.select([])

        // A file, chosen.
        undo.removeAllActions()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("DTPhotosCheck-ana.jpg")
        try? SyntheticPerson.jpeg(SyntheticPerson.picture()).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        bench.window.photoRead(.file(file), at: .field(bench.photo.id), for: bench.target(.photo))
        await wait { bench.records[0].pictures[bench.photo.id] != nil }
        let picture = bench.records[0].pictures[bench.photo.id]
        check("a chosen file ends up in the record", picture?.originalName == "DTPhotosCheck-ana.jpg" && (picture?.crop.height ?? 1) < 1)
        check("its bytes are kept in the badge", picture.flatMap { controller.assets[$0.asset] } != nil)
        check("editing and removing work now", isValid(edit, in: bench) == true && isValid(remove, in: bench) == true
              && isValid(remove, in: bench, field: bench.photo.id.uuidString) == true && isValid(remove, in: bench, field: bench.signature.id.uuidString) == false)
        check("it's one undo step", undo.undoActionName == "Choose Photo")
        await endEvent()
        bench.window.dtRemovePicture(nil)
        check("Remove Picture takes it away at once when there's just one", bench.records[0].pictures.isEmpty && undo.undoActionName == "Remove Picture")
        await endEvent()
        undo.undo()
        check("and undo brings it back", bench.records[0].pictures[bench.photo.id] == picture)
        undo.undo()
        check("the next undo takes back the choosing", bench.records[0].pictures.isEmpty && !undo.canUndo)

        // Files that can't be used say so.
        let bad = FileManager.default.temporaryDirectory.appendingPathComponent("DTPhotosCheck-bad.jpg")
        try? Data("not a picture".utf8).write(to: bad)
        defer { try? FileManager.default.removeItem(at: bad) }
        bench.window.photoRead(.file(bad), at: .field(bench.photo.id), for: bench.target(.photo))
        await wait { bench.window.window?.attachedSheet != nil }
        check("a file that isn't a picture brings up an alert, and changes nothing", bench.window.window?.attachedSheet != nil && bench.records[0].pictures.isEmpty)
        check("with a sheet up, the commands wait", isValid(take, in: bench) == false)
        if let alert = bench.window.window?.attachedSheet { bench.window.window?.endSheet(alert) }

        // A record that's gone by the time its picture is ready.
        let target = bench.target(.photo), photo = try! RecordPhotoImport.photo(from: SyntheticPerson.picture())
        controller.deleteRecords([target.record])
        check("a picture for a deleted record isn't kept", !controller.keepPhoto(photo, at: .field(bench.photo.id), in: target.record, actionName: "Take Photo"))

        // A badge with no picture fields.
        let bare = Bench(withFields: false), before = bare.controller.design
        defer { bare.end() }
        bare.document.undoManager?.removeAllActions()
        let offered = bare.target(.photo)
        check("a badge with no picture field is offered a new one", offered.asksForField && offered.choices.map(\.title) == ["New Field “Photo”"]
              && bare.target(.signature).choices.map(\.title) == ["New Field “Signature”"] && offered.choices[0].use.aspect == 0.8)
        check("offering changes nothing", bare.controller.design == before)
        bare.controller.keepPhoto(photo, at: offered.choices[0].destination, in: offered.record, actionName: "Take Photo")
        let added = bare.controller.data.fields.last
        check("the field and the picture go in together", added?.name == "Photo" && added?.kind == .picture && added.map { bare.records[0].pictures[$0.id] != nil } == true)
        check("and the placeholder waiting for a field shows it", bare.controller.design.front.layers[0].placeholder?.field == added?.id
              && bare.controller.design.front.layers[1].placeholder?.field == nil)
        bare.document.undoManager?.undo()
        check("one undo takes back both", bare.controller.design == before && bare.document.undoManager?.canUndo == false)
    }

    private static func checkCamera() async {
        let bench = Bench(), window = bench.window.window!
        defer { bench.end() }
        let camera = StillCamera()
        var kept: (ImportedPhoto, PictureDestination)?
        let sheet = TakePhotoSheet.present(on: window, target: bench.target(.photo), camera: camera, chooseInstead: {}, keep: { kept = ($0, $1) })
        await wait { camera.isRunning && window.attachedSheet != nil }
        check("the camera starts once the sheet is up", camera.isRunning && camera.starts == 1 && window.attachedSheet === sheet.window)
        let stage = await stage(in: sheet)
        check("the camera's picture has the keyboard", stage != nil && sheet.window.firstResponder === stage)
        let layout = CropGuideView.layout(for: CGSize(width: 1200, height: 900), use: bench.target(.photo).choices[0].use, in: CGRect(x: 0, y: 0, width: 520, height: 390))
        check("the frame has the placeholder's proportions", abs(layout.frame.width / layout.frame.height - 0.8) < 0.01 && layout.picture.width == 520)
        let pressed = Date()
        press(" ", 49, in: sheet.window)
        let cropper = await wait { find(PictureCropView.self, in: sheet.window.contentView) != nil }
        check("Space takes the photo", cropper && camera.photos == 1, "\(camera.photos) photos")
        print(String(format: "DTPhotosCheck: took and cropped a photo in %.2f s", Date().timeIntervalSince(pressed)))
        guard let view = find(PictureCropView.self, in: sheet.window.contentView) else { return sheet.close() }
        await wait { view.crop != .unit && sheet.window.firstResponder === view }
        check("the crop has the keyboard", sheet.window.firstResponder === view, "\(String(describing: sheet.window.firstResponder))")
        // The person is drawn to the right of the middle.
        check("the photo isn't mirrored, and is cropped to the face", abs(view.crop.x + view.crop.width / 2 - SyntheticPerson.eyes.x) < 0.03, "\(view.crop)")
        let before = view.crop
        press(String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!)), 123, in: sheet.window)
        await wait { view.crop != before }
        check("the arrow keys move the crop", view.crop.x < before.x)
        check("nothing is kept until it's used", kept == nil)
        press("\r", 36, in: sheet.window)
        await wait { kept != nil && window.attachedSheet == nil }
        check("Return uses the photo and closes the sheet", kept?.0.crop.x == view.crop.x && kept?.1 == .field(bench.photo.id) && window.attachedSheet == nil)
        check("the camera is off", !camera.isRunning && camera.stops == 1)
    }

    /// However the sheet closes, the camera goes off.
    private static func checkClosing() async {
        func open(_ camera: StillCamera, on bench: Bench) -> PhotoSheet {
            TakePhotoSheet.present(on: bench.window.window!, target: bench.target(.photo), camera: camera, chooseInstead: {}, keep: { _, _ in })
        }
        let bench = Bench(), window = bench.window.window!
        let escaped = StillCamera(), first = open(escaped, on: bench)
        await wait { escaped.isRunning }
        press("\u{1B}", 53, in: first.window)
        await wait { window.attachedSheet == nil }
        check("Escape closes the sheet and stops the camera", window.attachedSheet == nil && !escaped.isRunning && escaped.stops == 1)

        let ended = StillCamera(), second = open(ended, on: bench)
        await wait { ended.isRunning }
        window.endSheet(second.window)
        await wait { ended.stops > 0 }
        check("so does ending the sheet some other way", !ended.isRunning && ended.stops == 1)

        // Closed while macOS is still asking: the answer comes later, and the camera stays off.
        let asking = StillCamera(access: .notAsked), third = open(asking, on: bench)
        await wait { asking.asked == 1 }
        check("permission is asked for once the sheet is up, and the camera waits", asking.asked == 1 && asking.starts == 0)
        third.close()
        asking.answer(true)
        try? await Task.sleep(for: .milliseconds(200))
        check("a camera allowed after the sheet closed never starts", asking.starts == 0 && !asking.isRunning)

        let allowed = StillCamera(access: .notAsked), fourth = open(allowed, on: bench)
        await wait { allowed.asked == 1 }
        allowed.answer(true)
        await wait { allowed.isRunning }
        check("allowed, it starts", allowed.isRunning)
        fourth.close()

        let denied = StillCamera(access: .notAsked), fifth = open(denied, on: bench)
        await wait { denied.asked == 1 }
        denied.answer(false)
        try? await Task.sleep(for: .milliseconds(200))
        check("denied, it doesn't", denied.starts == 0 && denied.access == .denied)
        fifth.close()
        await wait { window.attachedSheet == nil }

        // The camera's own light goes out only once nothing holds the camera.
        weak var held: StillCamera?
        weak var shown: NSWindow?
        func openAndClose() async {
            let camera = StillCamera(), sheet = open(camera, on: bench)
            (held, shown) = (camera, sheet.window)
            await wait { camera.isRunning }
            sheet.close()
        }
        await openAndClose()
        await wait { held == nil && shown == nil }
        check("nothing holds on to the camera or the sheet once it's closed", held == nil && shown == nil, "\(held == nil) \(shown == nil)")

        let orphan = StillCamera()
        _ = open(orphan, on: bench)
        await wait { orphan.isRunning }
        bench.end()
        await wait { !orphan.isRunning }
        check("closing the badge's window stops the camera", !orphan.isRunning && orphan.stops == 1)

        let retaking = Bench(), flaky = StillCamera()
        flaky.failsNextPhoto = true
        let model = TakePhotoModel(target: retaking.target(.photo), camera: flaky, keep: { _, _ in })
        await model.begin()
        await model.take()
        check("a photo that fails says so and the camera stays live", model.phase == .live && model.problem != nil)
        await model.take()
        check("the next one works", model.phase == .review && model.problem == nil && !model.faces.isEmpty)
        model.destination = .field(retaking.signature.id)
        check("for a field shown whole, the whole photo is kept", model.crop == .unit)
        model.retake()
        check("Retake goes back to the camera", model.phase == .live && model.photo == nil)
        flaky.unplug()
        check("with the camera unplugged, the sheet says there's none", model.phase == .noCamera)
        model.end()
        retaking.end()

        // The sheet may close before the camera gets its turn to start.
        let early = Bench(), unused = StillCamera()
        let closed = TakePhotoModel(target: early.target(.photo), camera: unused, keep: { _, _ in })
        closed.end()
        await closed.begin()
        check("a sheet that closed before the camera's turn never starts it", unused.starts == 0 && !unused.isRunning)
        early.end()
    }

    private static func checkEditing() async {
        let bench = Bench(), controller = bench.controller, undo = bench.document.undoManager!, field = PictureDestination.field(bench.photo.id)
        defer { bench.end() }
        let record = bench.records[0].id, use = controller.design.pictureUse(of: bench.photo.id)
        controller.keepPhoto(try! RecordPhotoImport.photo(from: SyntheticPerson.picture(), name: "Ana.jpg"), at: field, in: record, actionName: "Take Photo")
        func picture() -> RecordPicture { bench.records[0].pictures[bench.photo.id]! }
        func open(_ picture: RecordPicture, _ use: PictureUse) async -> EditPictureModel {
            let model = EditPictureModel(picture: picture, use: use, recordTitle: "Ana Silva", assets: controller.assets)
            model.open()
            await model.finishWork()
            return model
        }
        func finish(_ model: EditPictureModel) async -> String? {
            await endEvent()
            guard let result = model.result(keep: { controller.addAsset($0.data, fileExtension: $0.fileExtension) }) else { return nil }
            controller.keepPicture(result.picture, at: field, in: record, actionName: result.actionName)
            return result.actionName
        }
        let first = picture()
        var model = await open(first, use)
        check("the picture opens, and its face is found", model.image != nil && model.faces.count == 1 && model.problem == nil)
        check("Done with nothing changed changes nothing", await finish(model) == nil)
        model.centerOnFace()
        check("Center on Face crops it", await finish(model) == "Crop Picture" && picture().asset == first.asset && picture().crop.height < 1)
        let cropped = picture()

        model = await open(cropped, use)
        model.removeBackground()
        await model.finishWork()
        check("the background comes off", model.hasBackgroundRemoved && model.problem == nil, model.problem ?? "")
        check("Done keeps it, and the original", await finish(model) == "Remove Background" && picture().original == first.asset && picture().asset.fileExtension == "png"
              && picture().crop == cropped.crop && picture().originalName == "Ana.jpg")
        if let data = controller.assets[picture().asset], let image = try? RecordPhotoImport.decode(data) {
            check("the corner is clear and the face isn't", alpha(of: image, x: 0.02, y: 0.02) < 20
                  && alpha(of: image, x: SyntheticPerson.eyes.x, y: SyntheticPerson.eyes.y + 0.05) > 230)
        }
        check("the badge would save both pictures", controller.design.assetIDs.isSuperset(of: [picture().asset, first.asset]))

        model = await open(picture(), use)
        model.putBackgroundBack()
        check("the background goes back", await finish(model) == "Put Background Back" && picture() == cropped)
        undo.undo()
        undo.undo()
        check("each edit was one undo step", picture() == cropped)
        await endEvent()

        // Another picture, and one that isn't.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("DTPhotosCheck-new.jpg")
        try? SyntheticPerson.jpeg(SyntheticPerson.picture(width: 600, height: 800)).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        model = await open(cropped, use)
        model.replace(with: .file(FileManager.default.temporaryDirectory.appendingPathComponent("DTPhotosCheck-missing.jpg")))
        await model.finishWork()
        check("a file that can't be read says so", model.problem != nil)
        check("and leaves the picture as it was", await finish(model) == nil)
        model.replace(with: .file(file))
        await model.finishWork()
        check("Replace puts another in its place", await finish(model) == "Replace Picture" && picture().pixelWidth == 600 && picture().originalName == "DTPhotosCheck-new.jpg"
              && picture().original == nil && model.problem == nil)

        // A picture the badge can't show.
        model = await open(RecordPicture(asset: AssetID(rawValue: "gone.jpg"), pixelWidth: 10, pixelHeight: 10), use)
        check("a picture that's missing says so, and Done waits for another", model.image == nil && model.problem != nil && !model.canFinish)
        check("and nothing changes", await finish(model) == nil)
    }

    private static func checkSignature() async {
        let bench = Bench(), window = bench.window.window!
        defer { bench.end() }
        var kept: (ImportedPhoto, PictureDestination)?
        let (sheet, model) = SignatureSheet.present(on: window, target: bench.target(.signature), keep: { kept = ($0, $1) })
        await wait { window.attachedSheet != nil && model.pad.window != nil && sheet.window.firstResponder === model.pad }
        check("the pad has the keyboard", sheet.window.firstResponder === model.pad)
        sign(on: model.pad)
        check("a drag draws a stroke", model.pad.ink.strokeCount == 1 && !model.isEmpty)
        sign(on: model.pad, offset: 12)
        check("Undo Stroke takes back the last", { model.undoStroke(); return model.pad.ink.strokeCount == 1 && model.canUndo }())
        check("Edit ▸ Undo comes to the pad, not the badge", sheet.window.firstResponder?.responds(to: #selector(UndoCommands.undo(_:))) == true)
        if let event = padEvent(.rightMouseDown, on: model.pad), let menu = model.pad.menu(for: event) {
            menu.update()
            check("the pad's menu has its own commands", menu.items.map(\.title) == ["Undo Stroke", "Clear"] && menu.items.allSatisfy(\.isEnabled))
            check("and no item for devices, which would keep AppKit from adding any",
                  !menu.items.contains { $0.identifier == NSMenuItem.importFromDeviceIdentifier })
            menu.performActionForItem(at: 1)
            menu.update()
            check("its Clear empties the pad, and then there's nothing to undo or clear", model.isEmpty && !menu.items.contains(where: \.isEnabled))
            sign(on: model.pad)
        } else {
            check("the pad has a menu", false)
        }
        // What a sketch sent from an iPad looks like: black on white.
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("DTPhotosCheck-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.setData(NSBitmapImageRep(cgImage: SyntheticPerson.sketch()).representation(using: .png, properties: [:]), forType: .png)
        check("the pad takes pictures from an iPhone or iPad", model.pad.validRequestor(forSendType: nil, returnType: .png) as AnyObject? === model.pad
              && model.pad.validRequestor(forSendType: nil, returnType: .string) as AnyObject? !== model.pad)
        check("and reads one", model.pad.readSelection(from: pasteboard))
        await wait { model.pad.picture != nil }
        check("its ink takes the place of what was drawn", model.pad.picture != nil && model.pad.ink.isEmpty && !model.canUndo && !model.isEmpty,
              "\(model.isReading ? "still reading" : model.problem ?? "read")")
        model.clear()
        check("Clear empties the pad", model.isEmpty && model.pad.picture == nil)
        sign(on: model.pad)
        // Use Signature waits for the pad to have something on it, and only then takes Return.
        try? await Task.sleep(for: .milliseconds(200))
        press("\r", 36, in: sheet.window)
        await wait { kept != nil && window.attachedSheet == nil }
        check("Return uses it", kept?.1 == .field(bench.signature.id) && window.attachedSheet == nil)
        if let photo = kept?.0, let image = try? RecordPhotoImport.decode(photo.data) {
            check("it's a clear PNG trimmed to the ink", photo.fileExtension == "png" && photo.pixelWidth == 1200 && photo.crop == .unit
                  && alpha(of: image, x: 0.001, y: 0.001) == 0)
        } else {
            check("it's a clear PNG trimmed to the ink", false)
        }

        // A signature's background is its paper.
        guard let page = try? RecordPhotoImport.photo(from: SyntheticPerson.sketch()) else { return check("a sketch is a picture", false) }
        let controller = bench.controller
        controller.keepPhoto(page, at: .field(bench.signature.id), in: bench.records[0].id, actionName: "Choose Photo")
        let editing = EditPictureModel(picture: bench.records[0].pictures[bench.signature.id]!, use: controller.design.pictureUse(of: bench.signature.id),
                                       recordTitle: "Ana Silva", assets: controller.assets)
        editing.open()
        await editing.finishWork()
        editing.removeBackground()
        await editing.finishWork()
        let result = editing.result { controller.addAsset($0.data, fileExtension: $0.fileExtension) }
        check("a scanned signature's paper comes off", result?.actionName == "Remove Background" && result?.picture.crop == .unit
              && (result?.picture.pixelWidth ?? 0) < Double(page.pixelWidth) && result?.picture.asset.fileExtension == "png")
    }

    private static func checkQuestions() {
        let fields = [DataField(name: "Photo", kind: .picture), DataField(name: "Signature", kind: .picture)]
        let (alert, popUp) = BadgeWindowController.photoFieldQuestion("Edit which picture?", record: "Ana Silva", button: "Edit", fields: fields)
        check("the question lists the fields", popUp.itemTitles == ["Photo", "Signature"] && alert.buttons.count == 2)
    }

    private static func showDeviceMenu() async {
        NSApp.activate()
        let bench = Bench(), (sheet, model) = SignatureSheet.present(on: bench.window.window!, target: bench.target(.signature), keep: { _, _ in })
        await wait { model.pad.window != nil }
        // The menu runs its own loop while it's open, so it's looked at from inside that.
        let token = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            nonisolated(unsafe) let menu = note.object as? NSMenu
            let timer = Timer(timeInterval: 1, repeats: false) { _ in
                MainActor.assumeIsolated {
                    guard let menu else { return }
                    let own = menu.items.filter { ["Undo Stroke", "Clear"].contains($0.title) }.count
                    print("DTPhotosDeviceMenu: \(own) of the pad's items and \(menu.items.count - own) of AppKit's")
                    menu.cancelTrackingWithoutAnimation()
                }
            }
            RunLoop.main.add(timer, forMode: .eventTracking)
        }
        if let event = padEvent(.leftMouseDown, on: model.pad, modifiers: .control) { model.pad.window?.sendEvent(event) }
        NotificationCenter.default.removeObserver(token)
        print("DTPhotosDeviceMenu: \(model.isEmpty ? "nothing drawn by the click" : "the click drew on the pad"), done")
        sheet.close()
        bench.end()
    }

    // MARK: Acting as a person would

    private static func press(_ characters: String, _ code: UInt16, in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: code) else { continue }
            window.sendEvent(event)
        }
    }

    /// A click in the middle of the pad.
    private static func padEvent(_ type: NSEvent.EventType, on pad: SignaturePad, modifiers: NSEvent.ModifierFlags = []) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: pad.convert(CGPoint(x: pad.bounds.midX, y: pad.bounds.midY), to: nil), modifierFlags: modifiers,
                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: pad.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                           clickCount: 1, pressure: 1)
    }

    /// Drags a loop across the pad.
    private static func sign(on pad: SignaturePad, offset: Double = 0) {
        guard let window = pad.window else { return }
        let start = ProcessInfo.processInfo.systemUptime, count = 90
        for step in 0...count {
            let t = Double(step) / Double(count)
            let x = 90 + t * 320 + sin(t * 32) * 14, y = 96 + offset + cos(t * 32) * (38 - 22 * t)
            let type: NSEvent.EventType = step == 0 ? .leftMouseDown : step == count ? .leftMouseUp : .leftMouseDragged
            guard let event = NSEvent.mouseEvent(with: type, location: pad.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: start + t * 1.2,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: step, clickCount: 1, pressure: 1) else { continue }
            switch type {
            case .leftMouseDown: pad.mouseDown(with: event)
            case .leftMouseUp: pad.mouseUp(with: event)
            default: pad.mouseDragged(with: event)
            }
        }
    }

    private static func find<Wanted: NSView>(_ type: Wanted.Type, in view: NSView?) -> Wanted? {
        guard let view else { return nil }
        if let found = view as? Wanted { return found }
        for child in view.subviews {
            if let found = find(type, in: child) { return found }
        }
        return nil
    }

    private static func stage(in sheet: PhotoSheet) async -> CameraStageView? {
        await wait { find(CameraStageView.self, in: sheet.window.contentView).map { sheet.window.firstResponder === $0 } ?? false }
        return find(CameraStageView.self, in: sheet.window.contentView)
    }

    /// A pixel's alpha, 0 to 255, at fractions of a picture from its top left.
    private static func alpha(of image: CGImage, x: Double, y: Double) -> Int {
        var pixel: [UInt8] = [0, 0, 0, 0]
        pixel.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            let column = (x * Double(image.width)).rounded(.down), row = (y * Double(image.height)).rounded(.down)
            context.draw(image, in: CGRect(x: -column, y: -(Double(image.height) - 1 - row), width: Double(image.width), height: Double(image.height)))
        }
        return Int(pixel[3])
    }

    // MARK: Snapshots

    private static func takeSnapshots() async {
        let only = UserDefaults.standard.string(forKey: "DTPhotosOnly")?.components(separatedBy: ",")
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            NSApp.activate()
            let bench = Bench(), window = bench.window.window!, controller = bench.controller
            controller.keepPhoto(try! RecordPhotoImport.photo(from: SyntheticPerson.picture()) { FaceFinder.crop(of: $0, for: PictureUse(kind: .photo, aspect: 0.8)) },
                                 at: .field(bench.photo.id), in: bench.records[0].id, actionName: "Take Photo")
            func shoot(_ title: String, _ sheet: PhotoSheet) async {
                try? await Task.sleep(for: .milliseconds(450))
                snapshot(sheet.window, name: "\(title)-\(name)")
                sheet.close()
                await wait { window.attachedSheet == nil }
            }
            func wants(_ title: String) -> Bool { only?.contains(title) ?? true }
            func camera(_ camera: StillCamera, target: PhotoTarget? = nil) -> PhotoSheet {
                TakePhotoSheet.present(on: window, target: target ?? bench.target(.photo), camera: camera, chooseInstead: {}, keep: { _, _ in })
            }
            if wants("camera") { await shoot("camera", camera(StillCamera(cameraNames: ["Built-in Camera", "iPhone"]))) }
            if wants("review") {
                let sheet = camera(StillCamera())
                _ = await stage(in: sheet)
                press(" ", 49, in: sheet.window)
                await wait { find(PictureCropView.self, in: sheet.window.contentView).map { $0.crop != .unit } ?? false }
                await shoot("review", sheet)
            }
            if wants("denied") { await shoot("denied", camera(StillCamera(access: .denied))) }
            if wants("nocamera") { await shoot("nocamera", camera(StillCamera(cameraNames: []))) }
            func edit(_ change: (EditPictureModel) async -> Void) async -> PhotoSheet {
                let model = EditPictureModel(picture: bench.records[0].pictures[bench.photo.id]!, use: PictureUse(kind: .photo, aspect: 0.8, mask: .ellipse),
                                             recordTitle: "Ana Silva", assets: controller.assets)
                let sheet = EditPictureSheet.present(on: window, model: model, keep: {})
                await wait { !model.isBusy }
                await change(model)
                return sheet
            }
            if wants("edit") { await shoot("edit", await edit { _ in }) }
            if wants("background") {
                await shoot("background", await edit { model in
                    model.removeBackground()
                    await model.finishWork()
                })
            }
            if wants("problem") {
                await shoot("problem", await edit { model in
                    model.replace(with: .file(URL(fileURLWithPath: "/missing.jpg")))
                    await model.finishWork()
                })
            }
            if wants("signature") {
                let bare = Bench(withFields: false)
                let (sheet, model) = SignatureSheet.present(on: bare.window.window!, target: bare.target(.signature), keep: { _, _ in })
                await wait { model.pad.window != nil }
                sign(on: model.pad)
                try? await Task.sleep(for: .milliseconds(450))
                snapshot(sheet.window, name: "signature-\(name)")
                sheet.close()
                bare.end()
            }
            if wants("options") {
                let panel = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
                panel.isReleasedWhenClosed = false
                panel.contentView = NSHostingView(rootView: VStack {
                    ChoosePhotoOptions(target: bench.target(.photo), choose: { _ in }, openPhotos: {})
                    Divider()
                    PhotoProgressView(message: "Getting the picture…", cancel: {})
                })
                panel.setContentSize(NSSize(width: 520, height: 180))
                panel.center()
                panel.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .milliseconds(300))
                snapshot(panel, name: "options-\(name)")
                panel.close()
            }
            if wants("question") {
                let (alert, _) = BadgeWindowController.photoFieldQuestion("Edit which picture?", record: "Ana Silva", button: "Edit", fields: [bench.photo, bench.signature])
                alert.beginSheetModal(for: window) { _ in }
                try? await Task.sleep(for: .milliseconds(450))
                snapshot(alert.window, name: "question-\(name)")
                window.endSheet(alert.window)
            }
            bench.end()
        }
        print("DTPhotosSnapshots: done")
    }

    /// A PNG of one window as the window server draws it, or failing that, as its views draw themselves. (The window list
    /// function is deprecated, but a debug build may still use it; it's looked up at run time.)
    private static func snapshot(_ window: NSWindow, name: String) {
        typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        var png: Data?
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
           let image = unsafeBitCast(symbol, to: Create.self)(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 4)?.takeRetainedValue() {
            png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        } else if let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            print("DTPhotosSnapshots: \(name) was drawn by the window's views")
            view.cacheDisplay(in: view.bounds, to: rep)
            png = rep.representation(using: .png, properties: [:])
        }
        print("DTPhotosSnapshot \(name): \(png?.base64EncodedString() ?? "")")
    }
}
#endif
