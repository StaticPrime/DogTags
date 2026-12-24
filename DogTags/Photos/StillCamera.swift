#if DEBUG
import AppKit
import DogTagsKit

/// A camera that's only a drawing, for debug checks and snapshots: it counts how often it's turned on and off.
final class StillCamera: CameraSource {
    private(set) var access: CameraAccess
    private(set) var cameras: [CameraChoice] = []
    private(set) var selectedCamera: CameraChoice.ID?
    private(set) var frameSize: CGSize?
    private(set) var problem: String?
    var onChange: (() -> Void)?

    private(set) var isRunning = false
    private(set) var starts = 0, stops = 0, photos = 0, asked = 0
    var failsNextPhoto = false
    private let names: [String]
    private let frame = SyntheticPerson.picture()
    private var question: CheckedContinuation<Bool, Never>?

    init(access: CameraAccess = .allowed, cameraNames: [String] = ["Still Camera"]) {
        self.access = access
        names = cameraNames
    }

    func askForAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            question = continuation
            asked += 1
        }
    }

    func answer(_ allowed: Bool) {
        access = allowed ? .allowed : .denied
        question?.resume(returning: allowed)
        question = nil
    }

    func start() {
        starts += 1
        cameras = names.map { CameraChoice(id: $0, name: $0) }
        if let first = names.first { select(first) } else { onChange?() }
    }

    func select(_ id: CameraChoice.ID) {
        selectedCamera = id
        isRunning = true
        frameSize = CGSize(width: frame.width, height: frame.height)
        onChange?()
    }

    func unplug() {
        cameras = []
        selectedCamera = nil
        frameSize = nil
        isRunning = false
        onChange?()
    }

    func stop() {
        stops += 1
        isRunning = false
        onChange = nil
    }

    func makePreview() -> NSView { Preview(frame) }

    func takePhoto() async throws -> Data {
        guard isRunning, !failsNextPhoto else {
            failsNextPhoto = false
            throw CameraError.noPhoto
        }
        photos += 1
        return SyntheticPerson.jpeg(frame)
    }

    /// The drawing, mirrored.
    private final class Preview: NSView {
        private let picture: CGImage

        init(_ picture: CGImage) {
            self.picture = picture
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            let place = PictureFrame.rect(aspect: Double(picture.width) / Double(picture.height), in: bounds)
            context.translateBy(x: place.maxX, y: place.minY)
            context.scaleBy(x: -1, y: 1)
            context.draw(picture, in: CGRect(origin: .zero, size: place.size))
        }
    }
}
#endif
