import AppKit
import DogTagsKit
import SwiftUI

/// Data ▸ Take Photo…: the camera, live, and then the photo taken, to crop and use or take again.
@Observable
final class TakePhotoModel {
    enum Phase: Equatable {
        /// The system is asking whether DogTags may use the camera.
        case asking
        case denied, restricted, noCamera
        case starting, live
        /// The photo is being taken, or its face found.
        case taking
        case review
        case problem(String)
    }

    let target: PhotoTarget
    private(set) var phase = Phase.starting
    private(set) var cameras: [CameraChoice] = []
    private(set) var selectedCamera: CameraChoice.ID?
    private(set) var frameSize: CGSize?
    /// The photo taken, and the picture to show of it.
    private(set) var photo: ImportedPhoto?
    private(set) var image: CGImage?
    private(set) var faces: [FaceMeasure] = []
    var crop = Rect.unit
    /// Why the last photo couldn't be used, shown under the live camera.
    private(set) var problem: String?
    /// The field it's for. Another one may show it in other proportions.
    var destination: PictureDestination {
        didSet {
            guard destination != oldValue, let photo else { return }
            crop = use.crop(for: faces, in: photo.size)
        }
    }

    @ObservationIgnored let camera: any CameraSource
    @ObservationIgnored private let keep: (ImportedPhoto, PictureDestination) -> Void
    @ObservationIgnored private var hasEnded = false
    @ObservationIgnored private var activation: (any NSObjectProtocol)?

    init(target: PhotoTarget, camera: any CameraSource, keep: @escaping (ImportedPhoto, PictureDestination) -> Void) {
        self.target = target
        self.camera = camera
        self.keep = keep
        destination = target.choices[0].destination
    }

    var use: PictureUse { target.use(of: destination) }
    var canTake: Bool { phase == .live }

    // MARK: The camera

    /// Turns the camera on, asking first if need be. Called as the sheet opens, and not before.
    func begin() async {
        // The sheet may have closed before this got its turn.
        guard !hasEnded else { return }
        camera.onChange = { [weak self] in self?.cameraChanged() }
        // Back from System Settings, the camera may be allowed now.
        activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.phase == .denied, self.camera.access == .allowed else { return }
                self.startCamera()
            }
        }
        if camera.access == .notAsked {
            phase = .asking
            _ = await camera.askForAccess()
            // The sheet may have closed while the question was up.
            guard !hasEnded else { return }
        }
        switch camera.access {
        case .allowed: startCamera()
        case .restricted: phase = .restricted
        case .denied, .notAsked: phase = .denied
        }
    }

    private func startCamera() {
        phase = .starting
        camera.start()
        cameraChanged()
    }

    func selectCamera(_ id: CameraChoice.ID) {
        guard id != selectedCamera else { return }
        camera.select(id)
    }

    private func cameraChanged() {
        guard !hasEnded else { return }
        cameras = camera.cameras
        selectedCamera = camera.selectedCamera
        frameSize = camera.frameSize
        // A photo already taken doesn't need the camera.
        guard phase != .review, phase != .taking else { return }
        phase = if cameras.isEmpty { .noCamera } else if let problem = camera.problem { .problem(problem) } else if frameSize == nil { .starting } else { .live }
    }

    func tryAgain() { if let selectedCamera { camera.select(selectedCamera) } }

    /// Turns the camera off. Called once, however the sheet closes.
    func end() {
        hasEnded = true
        if let activation { NotificationCenter.default.removeObserver(activation) }
        activation = nil
        camera.stop()
    }

    // MARK: The photo

    func take() async {
        guard canTake else { return }
        phase = .taking
        problem = nil
        do {
            let data = try await camera.takePhoto()
            let (photo, image, faces) = try await PictureWork.run {
                let image = try RecordPhotoImport.decode(data)
                // The faces are kept, for the crop to be worked out again for another field.
                nonisolated(unsafe) var faces: [FaceMeasure] = []
                let photo = try RecordPhotoImport.photo(from: image) { picture in
                    faces = FaceFinder.faces(in: picture)
                    return .unit
                }
                return (photo, image, faces)
            }
            guard !hasEnded else { return }
            self.photo = photo
            self.image = image
            self.faces = faces
            crop = use.crop(for: faces, in: photo.size)
            phase = .review
        } catch {
            guard !hasEnded else { return }
            problem = error.localizedDescription
            phase = .live
            cameraChanged()
        }
    }

    func retake() {
        photo = nil
        image = nil
        faces = []
        phase = .live
        cameraChanged()
    }

    func centerOnFace() {
        guard let photo else { return }
        crop = use.crop(for: faces, in: photo.size)
    }

    func usePhoto() {
        guard phase == .review, var photo else { return }
        photo.crop = crop
        keep(photo, destination)
    }
}

struct TakePhotoSheet: View {
    @Bindable var model: TakePhotoModel
    /// Closes the sheet and asks for a picture file instead.
    let chooseInstead: () -> Void
    let close: () -> Void

    static let stageSize = CGSize(width: 520, height: 390)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                PhotoSheetHeading(title: "Take Photo", record: model.target.recordTitle)
                Spacer()
                if model.target.asksForField { PictureFieldPicker(target: model.target, destination: $model.destination) }
            }
            stage
                .frame(width: Self.stageSize.width, height: Self.stageSize.height)
                .background(Color(nsColor: PictureFrame.stage))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            controls.frame(height: 24)
            HStack {
                if model.phase == .review {
                    Button("Retake", action: model.retake)
                } else if model.canTake {
                    Text("Fit the head and shoulders in the frame, then press Space.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                if model.phase == .review {
                    Button("Use Photo") {
                        // Holding Return down to take a photo doesn't use it too.
                        guard NSApp.currentEvent?.type != .keyDown || NSApp.currentEvent?.isARepeat == false else { return }
                        model.usePhoto()
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Take Photo", action: take).keyboardShortcut(.defaultAction).disabled(!model.canTake)
                }
            }
        }
        .frame(width: Self.stageSize.width)
        .padding(20)
        .task { await model.begin() }
    }

    private func take() { Task { await model.take() } }

    @ViewBuilder private var stage: some View {
        switch model.phase {
        case .asking:
            message("camera", "Waiting for permission", "macOS is asking whether DogTags may use the camera.") {}
        case .denied:
            message("video.slash", "DogTags isn’t allowed to use the camera",
                    "To take photos, turn on DogTags in System Settings, under Privacy & Security, Camera.") {
                Button("Open System Settings", action: openSystemSettings)
                Button("Choose a Picture…", action: chooseInstead)
            }
        case .restricted:
            message("video.slash", "The camera isn’t allowed on this Mac", "A setting made for this Mac keeps apps from using the camera.") {
                Button("Choose a Picture…", action: chooseInstead)
            }
        case .noCamera:
            message("video.slash", "No camera found",
                    "Connect a camera, or bring your iPhone near with Continuity Camera turned on in its settings.") {
                Button("Choose a Picture…", action: chooseInstead)
            }
        case let .problem(problem):
            message("exclamationmark.triangle", problem, "Try again, or choose another camera.") {
                Button("Try Again", action: model.tryAgain)
            }
        case .starting, .live, .taking:
            ZStack {
                CameraStage(camera: model.camera, use: model.use, frameSize: model.frameSize, take: take)
                if model.phase != .live { ProgressView().controlSize(.large).environment(\.colorScheme, .dark) }
            }
        case .review:
            PictureCropper(image: model.image, use: model.use, crop: $model.crop)
        }
    }

    private func message<Actions: View>(_ symbol: String, _ title: String, _ detail: String, @ViewBuilder actions: () -> Actions) -> some View {
        // The stage is dark in either appearance.
        PhotoStageMessage(symbol: symbol, title: title, detail: detail, actions: actions).environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var controls: some View {
        if model.phase == .review, let photo = model.photo {
            HStack(spacing: 12) {
                PictureZoomSlider(size: photo.size, use: model.use, crop: $model.crop).frame(width: 220)
                Button("Center on Face", action: model.centerOnFace)
                    .disabled(model.faces.isEmpty)
                    .help(model.faces.isEmpty ? "No face was found in the photo" : "Crop the photo to the face again")
                Spacer()
            }
        } else {
            HStack {
                if !model.cameras.isEmpty {
                    Picker("Camera:", selection: Binding(get: { model.selectedCamera ?? "" }, set: model.selectCamera)) {
                        ForEach(model.cameras) { Text($0.name).tag($0.id) }
                    }
                    .frame(maxWidth: 280, alignment: .leading)
                    .disabled(model.phase == .taking)
                }
                Spacer()
                if let problem = model.problem { PhotoProblemText(message: problem) }
            }
        }
    }

    private func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// The live camera, with the photo's place on the card framed over it. Space takes the photo.
private struct CameraStage: NSViewRepresentable {
    let camera: any CameraSource
    let use: PictureUse
    let frameSize: CGSize?
    let take: () -> Void

    func makeNSView(context: Context) -> CameraStageView { CameraStageView(preview: camera.makePreview()) }

    func updateNSView(_ view: CameraStageView, context: Context) {
        view.guide.use = use
        view.guide.frameSize = frameSize
        view.take = take
    }
}

final class CameraStageView: NSView {
    let guide = CropGuideView()
    var take: (() -> Void)?

    init(preview: NSView) {
        super.init(frame: .zero)
        for view in [preview, guide] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Camera")
        setAccessibilityHelp("Press Space to take the photo.")
        focusRingType = NSApp.isFullKeyboardAccessEnabled ? .default : .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { true }
    override func drawFocusRingMask() { bounds.fill() }
    override var focusRingMaskBounds: NSRect { bounds }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        takeKeyboard()
    }

    override func keyDown(with event: NSEvent) {
        guard event.charactersIgnoringModifiers == " " else { return super.keyDown(with: event) }
        if !event.isARepeat { take?() }
    }
}

/// The frame over the live camera: as much of its picture as the card's proportions take, from the middle.
final class CropGuideView: NSView {
    var use = PictureUse(kind: .photo) { didSet { if use != oldValue { needsDisplay = true } } }
    var frameSize: CGSize? { didSet { if frameSize != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Where the camera's picture is, and the frame in it.
    static func layout(for frameSize: CGSize, use: PictureUse, in bounds: CGRect) -> (picture: CGRect, frame: CGRect) {
        let picture = PictureFrame.rect(aspect: PhotoCrop.usable(frameSize.width / max(frameSize.height, 1)), in: bounds)
        return (picture, PictureFrame.rect(aspect: use.aspect, in: picture.insetBy(dx: 1, dy: 1)))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let frameSize, let context = NSGraphicsContext.current?.cgContext else { return }
        let layout = Self.layout(for: frameSize, use: use, in: bounds)
        PictureFrame.draw(use, frame: layout.frame, over: layout.picture, in: context)
    }
}

extension TakePhotoSheet {
    /// Opens the sheet; the camera goes on once it's up, and off as it closes. `keep` gets the photo once the sheet is gone.
    static func present(on window: NSWindow, target: PhotoTarget, camera: any CameraSource = SystemCamera(),
                        chooseInstead: @escaping () -> Void, keep: @escaping (ImportedPhoto, PictureDestination) -> Void) -> PhotoSheet {
        var close: () -> Void = {}
        let model = TakePhotoModel(target: target, camera: camera) { photo, destination in
            close()
            keep(photo, destination)
        }
        let sheet = PhotoSheet.present(on: window, title: "Take Photo", cleanUp: { model.end() }) { dismiss in
            TakePhotoSheet(model: model, chooseInstead: {
                dismiss()
                // Once this sheet has gone, so the window can take the next.
                DispatchQueue.main.async { chooseInstead() }
            }, close: dismiss)
        }
        close = { [weak sheet] in sheet?.close() }
        return sheet
    }
}
