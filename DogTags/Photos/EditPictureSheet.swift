import AppKit
import DogTagsKit
import SwiftUI

/// Data ▸ Edit Picture…: the part of a picture that shows, its background, and another picture in its place. Nothing in the
/// badge changes until Done, and then as one undo step.
@Observable
final class EditPictureModel {
    /// A picture's bytes: ones the badge already keeps, or new ones.
    private enum Bytes: Equatable {
        case kept(AssetID)
        case new(ImportedPhoto)
    }

    /// A picture that can be shown: its bytes, and a bitmap of it.
    private struct Version {
        var bytes: Bytes
        var image: CGImage
        /// The picture's own size in pixels; a picture from elsewhere can be larger than its bitmap here.
        var size: CGSize

        /// Whether a crop of one is of the same part of the other.
        func isSameShape(as other: Version) -> Bool { image.width == other.image.width && image.height == other.image.height }
    }

    let recordTitle: String
    let use: PictureUse
    var crop: Rect
    private(set) var faces: [FaceMeasure] = []
    /// Whether a picture is being read or worked on.
    private(set) var isBusy = true
    private(set) var problem: String?

    private let first: RecordPicture
    /// The picture as it stands; nil until it's read, or if it can't be.
    private var shown: Version?
    /// The picture with its background, when `shown` has none.
    private var original: Version?
    private var name: String?
    private var isReplaced = false
    @ObservationIgnored private let assets: AssetStore
    @ObservationIgnored private var work: Task<Void, Never>?

    init(picture: RecordPicture, use: PictureUse, recordTitle: String, assets: AssetStore) {
        first = picture
        self.use = use
        self.recordTitle = recordTitle
        self.assets = assets
        crop = picture.crop
        name = picture.originalName
    }

    var image: CGImage? { shown?.image }
    var pictureSize: CGSize { CGSize(width: image?.width ?? 1, height: image?.height ?? 1) }
    var hasBackgroundRemoved: Bool { original != nil }
    var canFinish: Bool { shown != nil && !isBusy }

    /// Runs one piece of work at a time, with the sheet's controls off meanwhile.
    private func run(_ body: @escaping () async throws -> Void) {
        work?.cancel()
        isBusy = true
        problem = nil
        work = Task {
            do {
                try await body()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                show(problem: error)
            }
            isBusy = false
        }
    }

    private func show(problem error: any Error) {
        let suggestion = (error as? any LocalizedError)?.recoverySuggestion
        problem = [error.localizedDescription, suggestion].compactMap(\.self).joined(separator: " ")
        AccessibilityNotification.Announcement(problem ?? "").post()
    }

    /// Stops any work going on. Called as the sheet closes.
    func end() { work?.cancel() }

    /// Waits for the work going on, for checks.
    func finishWork() async { await work?.value }

    private func read(_ asset: AssetID) async throws -> Version {
        guard let data = assets[asset] else { throw RecordPhotoError.damaged }
        let image = try await PictureWork.run { try RecordPhotoImport.decode(data) }
        let size = ImageImport.pixelSize(of: data, fileExtension: asset.fileExtension) ?? CGSize(width: image.width, height: image.height)
        return Version(bytes: .kept(asset), image: image, size: size)
    }

    private func findFaces() async throws {
        guard use.kind == .photo, let image = original?.image ?? shown?.image else { return faces = [] }
        faces = try await PictureWork.run { FaceFinder.faces(in: image) }
    }

    func open() {
        run { [self] in
            let picture = try await read(first.asset)
            try Task.checkCancellation()
            // An original that can't be read any more can't be put back, but the picture can still be cropped.
            let background = if let asset = first.original { try? await read(asset) } else { nil as Version? }
            try Task.checkCancellation()
            shown = picture
            original = background
            crop = PhotoCrop.fitted(first.crop, in: picture.size, aspect: use.cropAspect(for: picture.size))
            try await findFaces()
        }
    }

    // MARK: Changes

    func centerOnFace() { crop = use.crop(for: faces, in: pictureSize) }

    func removeBackground() {
        guard let shown, original == nil else { return }
        let kind = use.kind, name = name
        run { [self] in
            let (photo, image) = try await PictureWork.run {
                let photo = try RecordPhotoImport.photo(from: BackgroundRemover.withoutBackground(shown.image, kind: kind), name: name)
                return (photo, try RecordPhotoImport.decode(photo.data))
            }
            try Task.checkCancellation()
            let clear = Version(bytes: .new(photo), image: image, size: photo.size)
            // A signature is trimmed to its ink; a photo stays the same size, and so does its crop.
            if !clear.isSameShape(as: shown) { crop = use.crop(for: [], in: photo.size) }
            original = shown
            self.shown = clear
        }
    }

    func putBackgroundBack() {
        guard let original else { return }
        if let shown, !original.isSameShape(as: shown) { crop = use.crop(for: faces, in: original.size) }
        shown = original
        self.original = nil
        problem = nil
    }

    func replace(with choice: PhotoChooser.Choice) {
        let use = use
        run { [self] in
            let photo = try await PhotoChooser.read(choice, for: use)
            let image = try await PictureWork.run { try RecordPhotoImport.decode(photo.data) }
            try Task.checkCancellation()
            shown = Version(bytes: .new(photo), image: image, size: photo.size)
            original = nil
            isReplaced = true
            name = photo.name
            crop = photo.crop
            try await findFaces()
        }
    }

    // MARK: Done

    /// The picture as it's been changed, its new bytes kept with `keep`, and what to call the change; nil when nothing did.
    func result(keep: (ImportedPhoto) -> AssetID) -> (picture: RecordPicture, actionName: String)? {
        guard let shown else { return nil }
        func asset(_ version: Version) -> AssetID {
            switch version.bytes {
            case let .kept(asset): asset
            case let .new(photo): keep(photo)
            }
        }
        var picture = first
        if shown.bytes != .kept(first.asset) {
            picture.asset = asset(shown)
            picture.pixelWidth = shown.size.width
            picture.pixelHeight = shown.size.height
        }
        // The original there was stays, even if it couldn't be read.
        if original != nil || shown.bytes != .kept(first.asset) { picture.original = original.map(asset) }
        picture.originalName = name
        // A crop from before that's only been fitted to its place isn't a change.
        if crop != PhotoCrop.fitted(first.crop, in: shown.size, aspect: use.cropAspect(for: shown.size)) || picture.asset != first.asset {
            picture.crop = crop
        }
        guard picture != first else { return nil }
        let action = if isReplaced { "Replace Picture" } else if picture.asset == first.asset { "Crop Picture" }
            else { picture.original == nil ? "Put Background Back" : "Remove Background" }
        return (picture, action)
    }
}

struct EditPictureSheet: View {
    @Bindable var model: EditPictureModel
    /// Asks for another picture, over the sheet.
    let replace: () -> Void
    let done: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PhotoSheetHeading(title: "Edit Picture", record: model.recordTitle)
            ZStack {
                Color(nsColor: PictureFrame.stage)
                if model.image != nil {
                    PictureCropper(image: model.image, use: model.use, crop: $model.crop).disabled(model.isBusy)
                } else if !model.isBusy {
                    PhotoStageMessage(symbol: "photo.badge.exclamationmark", title: "The picture can’t be shown",
                                      detail: "It may be damaged. Replace it with another copy.") {}
                        .environment(\.colorScheme, .dark)
                }
                if model.isBusy { ProgressView().controlSize(.large).environment(\.colorScheme, .dark) }
            }
            .frame(width: 480, height: 380)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            PictureZoomSlider(size: model.pictureSize, use: model.use, crop: $model.crop).disabled(!model.canFinish)
            HStack {
                if model.use.kind == .photo {
                    Button("Center on Face", action: model.centerOnFace)
                        .disabled(model.faces.isEmpty || model.isBusy)
                        .help(model.faces.isEmpty ? "No face was found in the picture" : "Crop the picture to the face again")
                }
                if model.hasBackgroundRemoved {
                    Button("Put Background Back", action: model.putBackgroundBack).disabled(model.isBusy)
                } else {
                    Button("Remove Background", action: model.removeBackground).disabled(!model.canFinish)
                        .help(model.use.kind == .photo ? "Keep the person and make what’s behind them clear" : "Keep the ink and make the paper clear")
                }
                Spacer()
                Button("Replace…", action: replace).disabled(model.isBusy)
            }
            if let problem = model.problem { PhotoProblemText(message: problem) }
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button("Done", action: done).keyboardShortcut(.defaultAction).disabled(!model.canFinish)
            }
        }
        .frame(width: 480)
        .padding(20)
        .task { model.open() }
    }

    /// Opens the sheet on a record's picture. `keep` is called after Done, once the sheet has gone.
    static func present(on window: NSWindow, model: EditPictureModel, keep: @escaping () -> Void) -> PhotoSheet {
        weak var over: NSWindow?
        let sheet = PhotoSheet.present(on: window, title: "Edit Picture", cleanUp: { model.end() }) { close in
            EditPictureSheet(model: model, replace: {
                guard let over else { return }
                PhotoChooser.choose(on: over, message: "Choose a picture to put in this one’s place.", prompt: "Replace") { choice, _ in
                    model.replace(with: choice)
                }
            }, done: {
                close()
                keep()
            }, cancel: close)
        }
        over = sheet.window
        return sheet
    }
}
