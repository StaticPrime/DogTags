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
    /// Turned on, it never gets as far as a picture.
    var isSlow = false
    private let names: [String]
    /// What it sees.
    private(set) var frame = SyntheticPerson.picture()
    private var reader: (@Sendable (CameraFrame) -> Void)?
    private weak var preview: Preview?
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

    func readFrames(_ handler: @escaping @Sendable (CameraFrame) -> Void) { reader = handler }

    /// Holds a picture up to it, and returns once it's been looked at. Turned off, it sees nothing.
    func see(_ picture: CGImage) async {
        guard isRunning, let reader else { return }
        frame = picture
        frameSize = CGSize(width: picture.width, height: picture.height)
        preview?.picture = picture
        await Task.detached { reader(.still(picture)) }.value
    }

    func start() {
        starts += 1
        cameras = names.map { CameraChoice(id: $0, name: $0) }
        if let first = names.first { select(first) } else { onChange?() }
    }

    func select(_ id: CameraChoice.ID) {
        selectedCamera = id
        isRunning = true
        frameSize = isSlow ? nil : CGSize(width: frame.width, height: frame.height)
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

    func makePreview() -> NSView {
        let view = Preview(frame)
        preview = view
        return view
    }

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
        var picture: CGImage { didSet { needsDisplay = true } }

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
