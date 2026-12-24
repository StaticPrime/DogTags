import AppKit
import DogTagsKit
import SwiftUI

// The Data menu's picture commands: Take Photo, Choose Photo, Draw Signature, Edit Picture and Remove Picture. They work on
// the record shown on the card, or else the one selected in the list, each as one undo step.
//
// A sender can say which picture field it's about, with the field's id as its `representedObject` (or by being that string);
// otherwise it's the field of the placeholder selected on the card, or the likeliest, and the sheets show the others in a
// pop-up. A badge with no picture field gets one in the same step.

extension BadgeWindowController {
    /// Checks the picture commands' menu items; nil for items that aren't theirs.
    func validatePhotoItem(_ item: NSMenuItem) -> Bool? {
        let isFree = window?.attachedSheet == nil
        switch item.action {
        case #selector(BadgeCommands.dtTakePhoto(_:)), #selector(BadgeCommands.dtChoosePhoto(_:)), #selector(BadgeCommands.dtDrawSignature(_:)):
            return isFree && controller.photoRecord != nil
        case #selector(BadgeCommands.dtEditPicture(_:)), #selector(BadgeCommands.dtRemovePicture(_:)):
            guard isFree, let record = controller.photoRecord else { return false }
            return photoFieldsWithPicture(in: record, sender: item).isEmpty == false
        default:
            return nil
        }
    }

    // MARK: New pictures

    @objc func dtTakePhoto(_ sender: Any?) {
        guard let (window, target) = photoStart(.photo, sender) else { return }
        _ = TakePhotoSheet.present(on: window, target: target, chooseInstead: { [weak self] in self?.dtChoosePhoto(sender) }) { [weak self] photo, destination in
            self?.photoKeep(photo, at: destination, for: target, actionName: "Take Photo")
        }
    }

    /// Asks for a picture file, or one from Photos. A photo is cropped to its face.
    @objc func dtChoosePhoto(_ sender: Any?) {
        // It could be a scanned signature.
        guard let (window, target) = photoStart(.photo, orEither: true, sender) else { return }
        PhotoChooser.choose(on: window, target: target, message: "Choose a picture for \(target.recordTitle).", prompt: "Choose") { [weak self] choice, destination in
            self?.photoRead(choice, at: destination ?? target.choices[0].destination, for: target)
        }
    }

    @objc func dtDrawSignature(_ sender: Any?) {
        guard let (window, target) = photoStart(.signature, sender) else { return }
        _ = SignatureSheet.present(on: window, target: target) { [weak self] photo, destination in
            self?.photoKeep(photo, at: destination, for: target, actionName: "Draw Signature")
        }
    }

    /// What a new picture needs: a window with no sheet on it, and a record.
    private func photoStart(_ kind: PlaceholderKind, orEither: Bool = false, _ sender: Any?) -> (NSWindow, PhotoTarget)? {
        commandsFinishTyping()
        guard let window, window.attachedSheet == nil, let target = controller.photoTarget(for: kind, orEither: orEither, field: photoField(of: sender)) else {
            NSSound.beep()
            return nil
        }
        return (window, target)
    }

    /// The field a command's sender says it's about.
    private func photoField(of sender: Any?) -> FieldID? { commandsValue(of: sender).flatMap(FieldID.init(uuidString:)) }

    /// Reads a picture that was chosen and puts it in the record. If that takes more than a moment, a sheet says so.
    func photoRead(_ choice: PhotoChooser.Choice, at destination: PictureDestination, for target: PhotoTarget) {
        let use = target.use(of: destination)
        let reading = Task { try await PhotoChooser.read(choice, for: use) }
        Task { [weak self] in
            let waiting = Task { [weak self] in
                try await Task.sleep(for: .milliseconds(600))
                guard let window = self?.window, window.attachedSheet == nil else { return nil as PhotoSheet? }
                return PhotoSheet.present(on: window, title: "Getting the picture", cleanUp: { reading.cancel() }) { close in
                    PhotoProgressView(message: "Getting the picture…", cancel: close)
                }
            }
            let result = await reading.result
            waiting.cancel()
            let wasCanceled = reading.isCancelled
            if let sheet = try? await waiting.value { sheet.close() }
            // A picture that was ready just as it was canceled isn't kept either.
            guard let self, !wasCanceled else { return }
            switch result {
            case let .success(photo):
                self.photoKeep(photo, at: destination, for: target, actionName: "Choose Photo")
            case let .failure(error):
                guard !(error is CancellationError) else { return }
                self.photoShowProblem("The picture couldn’t be used.", error)
            }
        }
    }

    private func photoKeep(_ photo: ImportedPhoto, at destination: PictureDestination, for target: PhotoTarget, actionName: String) {
        if !controller.keepPhoto(photo, at: destination, in: target.record, actionName: actionName) { photoShowGone() }
    }

    // MARK: Pictures there already

    @objc func dtEditPicture(_ sender: Any?) {
        let controller = controller!
        photoWithField(sender, question: "Edit which picture?", button: "Edit") { [weak self] window, record, field in
            guard let picture = record.pictures[field.id] else { return }
            let model = EditPictureModel(picture: picture, use: controller.design.pictureUse(of: field.id), recordTitle: controller.data.title(of: record),
                                         assets: controller.assets)
            _ = EditPictureSheet.present(on: window, model: model) {
                guard let result = model.result(keep: { controller.addAsset($0.data, fileExtension: $0.fileExtension) }) else { return }
                if !controller.keepPicture(result.picture, at: .field(field.id), in: record.id, actionName: result.actionName) { self?.photoShowGone() }
            }
        }
    }

    @objc func dtRemovePicture(_ sender: Any?) {
        photoWithField(sender, question: "Remove which picture?", button: "Remove") { [controller] _, record, field in
            controller?.setPicture(nil, for: field.id, in: record.id, actionName: "Remove Picture")
        }
    }

    /// The fields with a picture a command could work on: the sender's, or the one selected on the card, or all of them.
    private func photoFieldsWithPicture(in record: BadgeRecord, sender: Any?) -> [DataField] {
        let fields = controller.filledPictureFields(in: record)
        if let field = photoField(of: sender) { return fields.filter { $0.id == field } }
        if let selected = controller.singleSelectedLayer?.placeholder?.field, fields.first?.id == selected { return [fields[0]] }
        return fields
    }

    /// Does something with one of the record's pictures, asking which when it isn't clear.
    private func photoWithField(_ sender: Any?, question: String, button: String,
                                _ act: @escaping (_ window: NSWindow, _ record: BadgeRecord, _ field: DataField) -> Void) {
        commandsFinishTyping()
        guard let window, window.attachedSheet == nil, let record = controller.photoRecord else { return NSSound.beep() }
        let fields = photoFieldsWithPicture(in: record, sender: sender)
        guard fields.count != 1 else { return act(window, record, fields[0]) }
        guard !fields.isEmpty else { return NSSound.beep() }
        let (alert, popUp) = Self.photoFieldQuestion(question, record: controller.data.title(of: record), button: button, fields: fields)
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn, fields.indices.contains(popUp.indexOfSelectedItem) else { return }
            let field = fields[popUp.indexOfSelectedItem]
            // Once the question has gone, so the window can take the next sheet.
            DispatchQueue.main.async { act(window, record, field) }
        }
    }

    /// An alert that asks which picture field is meant.
    static func photoFieldQuestion(_ question: String, record: String, button: String, fields: [DataField]) -> (alert: NSAlert, popUp: NSPopUpButton) {
        let popUp = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26), pullsDown: false)
        // Added as items, not titles: a pop-up keeps only one of two titles that are the same.
        for field in fields { popUp.menu?.addItem(NSMenuItem(title: field.name, action: nil, keyEquivalent: "")) }
        popUp.setAccessibilityLabel("Picture")
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = "\(record) has more than one picture."
        alert.accessoryView = popUp
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = popUp
        return (alert, popUp)
    }

    // MARK: Problems

    private func photoShowGone() {
        commandsShowProblem("The picture wasn’t kept.", detail: "Its record or its field was taken away in the meantime.")
    }

    private func photoShowProblem(_ message: String, _ error: any Error) {
        let suggestion = (error as? any LocalizedError)?.recoverySuggestion
        commandsShowProblem(message, detail: [error.localizedDescription, suggestion].compactMap(\.self).joined(separator: " "))
    }
}
