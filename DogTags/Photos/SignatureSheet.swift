import AppKit
import DogTagsKit
import SwiftUI

/// Data ▸ Draw Signature…: a pad to sign on, here or on an iPhone or iPad.
@Observable
final class SignatureModel {
    let target: PhotoTarget
    var destination: PictureDestination
    private(set) var isEmpty = true
    private(set) var canUndo = false
    private(set) var isTrackpadSigning = false
    /// Whether a signature from an iPhone or iPad is being read.
    private(set) var isReading = false
    private(set) var problem: String?
    @ObservationIgnored let pad = SignaturePad(frame: NSRect(x: 0, y: 0, width: 520, height: 200))
    @ObservationIgnored private let keep: (ImportedPhoto, PictureDestination) -> Void
    @ObservationIgnored private var hasEnded = false

    init(target: PhotoTarget, keep: @escaping (ImportedPhoto, PictureDestination) -> Void) {
        self.target = target
        self.keep = keep
        destination = target.choices[0].destination
        pad.onChange = { [weak self] in self?.padChanged() }
        pad.onTrackpadSigning = { [weak self] in self?.isTrackpadSigning = $0 }
        pad.onImport = { [weak self] data in Task { await self?.read(data) } }
    }

    private func padChanged() {
        isEmpty = pad.isEmpty
        canUndo = !pad.ink.isEmpty && pad.picture == nil
        if !isEmpty { problem = nil }
    }

    func undoStroke() { pad.undoStroke() }
    func clear() { pad.clear() }

    /// Lifts the ink off a sketch, or a photo of a signature on paper, that came from an iPhone or iPad.
    func read(_ data: Data) async {
        isReading = true
        defer { isReading = false }
        do {
            let ink = try await PictureWork.run { try SignatureInk.lifted(from: RecordPhotoImport.decode(data)) }
            guard !hasEnded else { return }
            pad.clear()
            pad.picture = ink
        } catch {
            problem = [error.localizedDescription, (error as? any LocalizedError)?.recoverySuggestion].compactMap(\.self).joined(separator: " ")
            AccessibilityNotification.Announcement(problem ?? "").post()
        }
    }

    func useSignature() {
        guard let image = pad.picture ?? pad.ink.image(longEdge: RecordPhotoImport.longEdge), let photo = try? RecordPhotoImport.photo(from: image) else {
            problem = "The signature couldn’t be kept. Clear it and sign again."
            return
        }
        keep(photo, destination)
    }

    /// Called as the sheet closes, however it does.
    func end() {
        hasEnded = true
        pad.endTrackpadSigning()
    }

    /// Shows the nearby devices at the pad's bottom corner, over the button.
    func showImportMenu() {
        guard let window = pad.window else { return }
        let corner = pad.convert(CGPoint(x: pad.bounds.maxX - 180, y: pad.bounds.maxY + 8), to: nil)
        guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: corner, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        window.makeFirstResponder(pad)
        NSMenu.popUpContextMenu(SignaturePad.importMenu(), with: event, for: pad)
    }
}

struct SignatureSheet: View {
    @Bindable var model: SignatureModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                PhotoSheetHeading(title: "Draw Signature", record: model.target.recordTitle)
                Spacer()
                if model.target.asksForField { PictureFieldPicker(target: model.target, destination: $model.destination) }
            }
            ZStack {
                SignaturePadView(pad: model.pad)
                if model.isReading { ProgressView() }
            }
            .frame(width: 520, height: 200)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(model.isTrackpadSigning ? Color.accentColor : Color(nsColor: .separatorColor),
                                                                      lineWidth: model.isTrackpadSigning ? 2 : 1) }
            HStack {
                Button("Undo Stroke", action: model.undoStroke).disabled(!model.canUndo)
                Button("Clear", action: model.clear).disabled(model.isEmpty)
                Spacer()
                Button("Sign on Trackpad", action: model.pad.beginTrackpadSigning)
                    .disabled(model.isTrackpadSigning || (!model.isEmpty && !model.canUndo))
                    .help("Sign with a finger on the trackpad")
                Button("Sign on iPhone or iPad…", action: model.showImportMenu).help("Sign on an iPhone or iPad that’s near this Mac")
            }
            .disabled(model.isReading)
            if let problem = model.problem {
                PhotoProblemText(message: problem)
            } else {
                Text(model.isTrackpadSigning ? "Sign with a finger on the trackpad. Press any key when you’re done."
                     : "Sign with a mouse, a tablet, or by pressing down on the trackpad.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button("Use Signature", action: model.useSignature).keyboardShortcut(.defaultAction).disabled(model.isEmpty || model.isReading)
            }
        }
        .frame(width: 520)
        .padding(20)
    }

    /// Opens the sheet. `keep` gets the signature once the sheet has gone.
    static func present(on window: NSWindow, target: PhotoTarget, keep: @escaping (ImportedPhoto, PictureDestination) -> Void)
        -> (sheet: PhotoSheet, model: SignatureModel) {
        var close: () -> Void = {}
        let model = SignatureModel(target: target) { photo, destination in
            close()
            keep(photo, destination)
        }
        let sheet = PhotoSheet.present(on: window, title: "Draw Signature", cleanUp: { model.end() }) { SignatureSheet(model: model, close: $0) }
        close = { [weak sheet] in sheet?.close() }
        return (sheet, model)
    }
}

private struct SignaturePadView: NSViewRepresentable {
    let pad: SignaturePad

    func makeNSView(context: Context) -> SignaturePad { pad }

    func updateNSView(_ view: SignaturePad, context: Context) {}
}
