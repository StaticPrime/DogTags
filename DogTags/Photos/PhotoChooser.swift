import AppKit
import DogTagsKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Asks for a picture: a file, or with Choose from Photos, one from the Photos library. macOS shows the library in a window of
/// its own and hands over only what's picked, so DogTags needs no permission and sees nothing else.
final class PhotoChooser: NSObject {
    enum Choice {
        case file(URL)
        case photo(NSItemProvider)
    }

    private let target: PhotoTarget?
    private var destination: PictureDestination?
    private let picked: (Choice, PictureDestination?) -> Void
    /// Kept while its panels are up.
    private static var current: PhotoChooser?

    private init(target: PhotoTarget?, picked: @escaping (Choice, PictureDestination?) -> Void) {
        self.target = target
        destination = target?.choices[0].destination
        self.picked = picked
    }

    /// Shows the open panel as a sheet. With a target, the panel shows which field the picture is for when there's a choice.
    /// `picked` is called once a picture is chosen and the sheet has gone.
    static func choose(on window: NSWindow, target: PhotoTarget? = nil, message: String, prompt: String,
                       picked: @escaping (Choice, PictureDestination?) -> Void) {
        let chooser = PhotoChooser(target: target, picked: picked)
        current = chooser
        let panel = NSOpenPanel()
        panel.allowedContentTypes = RecordPhotoImport.readableTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = message
        panel.prompt = prompt
        var wantsPhotos = false
        panel.accessoryView = NSHostingView(rootView: ChoosePhotoOptions(target: target, choose: { chooser.destination = $0 }, openPhotos: { [weak panel] in
            wantsPhotos = true
            panel?.cancel(nil)
        }))
        panel.isAccessoryViewDisclosed = true
        panel.beginSheetModal(for: window) { [weak window] response in
            let url = response == .OK ? panel.url : nil
            // After the open panel's sheet has gone.
            DispatchQueue.main.async {
                if wantsPhotos, let window {
                    chooser.openPhotos(on: window)
                } else {
                    current = nil
                    if let url { chooser.picked(.file(url), chooser.destination) }
                }
            }
        }
    }

    // MARK: Photos

    private func openPhotos(on window: NSWindow) {
        guard let content = window.contentViewController else { return }
        content.presentAsSheet(makePicker())
    }

    func makePicker() -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        // JPEG or HEIC, rather than a camera's own raw format.
        configuration.preferredAssetRepresentationMode = .compatible
        let picker = PHPickerViewController(configuration: configuration)
        picker.preferredContentSize = NSSize(width: 760, height: 520)
        picker.delegate = self
        return picker
    }

    // MARK: Reading what was picked

    /// The picture chosen, ready to keep, cropped for where it goes. A photo that's only in iCloud is downloaded first, which
    /// canceling the task stops.
    static func read(_ choice: Choice, for use: PictureUse) async throws -> ImportedPhoto {
        switch choice {
        case let .file(url):
            return try await PictureWork.run { try RecordPhotoImport.photo(from: url) { FaceFinder.crop(of: $0, for: use) } }
        case let .photo(provider):
            return try await read(provider, for: use)
        }
    }

    private static func read(_ provider: NSItemProvider, for use: PictureUse) async throws -> ImportedPhoto {
        guard let type = provider.registeredContentTypes(conformingTo: .image).first else { throw RecordPhotoError.notAPicture }
        let progress = LoadingProgress()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // The file is there only until this returns, so it's read here, on the provider's own thread.
                progress.value = provider.loadFileRepresentation(for: type) { url, _, error in
                    continuation.resume(with: Result {
                        guard let url else {
                            if (error as? CocoaError)?.code == .userCancelled { throw CancellationError() }
                            throw RecordPhotoError.unreadableFile
                        }
                        return try autoreleasepool { try RecordPhotoImport.photo(from: url) { FaceFinder.crop(of: $0, for: use) } }
                    })
                }
            }
        } onCancel: {
            progress.cancel()
        }
    }

    /// A download that can be stopped from another thread, even before it has begun.
    private nonisolated final class LoadingProgress: @unchecked Sendable {
        private let lock = NSLock()
        private var progress: Progress?
        private var isCanceled = false

        var value: Progress? {
            get { lock.withLock { progress } }
            set {
                let stop = lock.withLock {
                    progress = newValue
                    return isCanceled
                }
                if stop { newValue?.cancel() }
            }
        }

        func cancel() {
            let progress = lock.withLock {
                isCanceled = true
                return progress
            }
            progress?.cancel()
        }
    }
}

extension PhotoChooser: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(nil)
        Self.current = nil
        guard let provider = results.first?.itemProvider else { return }
        DispatchQueue.main.async { [picked, destination] in picked(.photo(provider), destination) }
    }
}

/// Under the open panel's files: the field the picture goes in, and the way to Photos.
struct ChoosePhotoOptions: View {
    let target: PhotoTarget?
    let choose: (PictureDestination) -> Void
    let openPhotos: () -> Void
    @State private var destination: PictureDestination

    init(target: PhotoTarget?, choose: @escaping (PictureDestination) -> Void, openPhotos: @escaping () -> Void) {
        self.target = target
        self.choose = choose
        self.openPhotos = openPhotos
        _destination = State(initialValue: target?.choices[0].destination ?? .newField(.photo))
    }

    var body: some View {
        HStack(spacing: 20) {
            if let target, target.asksForField {
                PictureFieldPicker(target: target, destination: $destination).onChange(of: destination) { choose(destination) }
            }
            Button("Choose from Photos…", action: openPhotos).help("Choose a picture from your Photos library")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
    }
}

/// Shown while a picture is being read, if that takes more than a moment.
struct PhotoProgressView: View {
    let message: String
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(message)
            ProgressView().progressViewStyle(.linear)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}
