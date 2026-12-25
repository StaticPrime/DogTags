import AppKit
import AVFoundation
import DogTagsKit

/// Whether DogTags may use the camera.
enum CameraAccess {
    /// Not asked yet; asking shows the system's question.
    case notAsked
    case allowed
    /// Turned off in System Settings.
    case denied
    /// Not allowed on this Mac, and not for this person to change.
    case restricted
}

struct CameraChoice: Identifiable, Hashable {
    var id: String
    var name: String
}

/// What the camera sees at one moment, not mirrored.
nonisolated enum CameraFrame: @unchecked Sendable {
    /// The camera's own memory, which it uses again: it's read at once and not kept.
    case live(CVPixelBuffer)
    case still(CGImage)
}

/// Where Take Photo's pictures come from, and what Verify Badge reads codes in: the Mac's cameras (`SystemCamera`), or in debug checks,
/// still pictures, so a check never turns a camera on.
protocol CameraSource: AnyObject {
    var access: CameraAccess { get }
    /// Asks the person, if they haven't been. Returns whether DogTags may use the camera.
    func askForAccess() async -> Bool

    /// The cameras there are now. Empty until `lookForCameras`.
    var cameras: [CameraChoice] { get }
    var selectedCamera: CameraChoice.ID? { get }
    /// The size of the live picture, once there is one.
    var frameSize: CGSize? { get }
    /// What's wrong with the camera, in words for the person.
    var problem: String? { get }
    /// Called when any of these changes.
    var onChange: (() -> Void)? { get set }

    /// Hands over what the camera sees while it's on, about ten times a second, in place of taking photos. It's asked for before `start`.
    /// `handler` is called on a thread of the camera's; frames that come while it's busy are passed over.
    func readFrames(_ handler: @escaping @Sendable (CameraFrame) -> Void)
    /// Finds the cameras, picks the likeliest and starts it.
    func start()
    /// Starts another camera.
    func select(_ id: CameraChoice.ID)
    /// Turns the camera off, for good.
    func stop()
    /// The live picture, mirrored, as people expect to see themselves.
    func makePreview() -> NSView
    /// A photo as the camera sees it, not mirrored: a picture file's bytes.
    func takePhoto() async throws -> Data
}

enum CameraError: LocalizedError {
    case noPhoto

    var errorDescription: String? { "The camera didn’t take the photo." }
}

/// The Mac's cameras: built in, plugged in, or an iPhone nearby through Continuity Camera.
final class SystemCamera: CameraSource {
    private(set) var cameras: [CameraChoice] = []
    private(set) var selectedCamera: CameraChoice.ID?
    private(set) var frameSize: CGSize?
    private(set) var problem: String?
    var onChange: (() -> Void)?

    private let engine = CaptureEngine()
    private let previewLayer: AVCaptureVideoPreviewLayer
    private var discovery: AVCaptureDevice.DiscoverySession?
    private var watching: NSKeyValueObservation?
    private var observers: [any NSObjectProtocol] = []
    private var isStopped = false

    init() {
        previewLayer = AVCaptureVideoPreviewLayer(session: engine.session)
        previewLayer.videoGravity = .resizeAspect
    }

    var access: CameraAccess {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .allowed
        case .notDetermined: .notAsked
        case .restricted: .restricted
        default: .denied
        }
    }

    func askForAccess() async -> Bool { await AVCaptureDevice.requestAccess(for: .video) }

    func readFrames(_ handler: @escaping @Sendable (CameraFrame) -> Void) { engine.readFrames(handler) }

    // MARK: Cameras

    func start() {
        guard !isStopped, access == .allowed else { return }
        if discovery == nil {
            let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .external], mediaType: .video,
                                                             position: .unspecified)
            self.discovery = discovery
            // Cameras come and go: a webcam is plugged in, an iPhone is put on its stand.
            watching = discovery.observe(\.devices) { [weak self] _, _ in
                Task { @MainActor in self?.camerasChanged() }
            }
            for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification,
                         AVCaptureSession.interruptionEndedNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: engine.session, queue: .main) { [weak self] note in
                    let name = note.name
                    MainActor.assumeIsolated { self?.sessionChanged(name) }
                })
            }
        }
        camerasChanged()
    }

    private var devices: [AVCaptureDevice] { discovery?.devices ?? [] }

    private func camerasChanged() {
        guard !isStopped else { return }
        cameras = devices.map { CameraChoice(id: $0.uniqueID, name: $0.localizedName) }
        if let selectedCamera, cameras.contains(where: { $0.id == selectedCamera }) {
            onChange?()
        } else {
            // The one macOS picks: the one last chosen, or an iPhone that's ready.
            let preferred = AVCaptureDevice.systemPreferredCamera?.uniqueID
            open(cameras.first { $0.id == preferred }?.id ?? cameras.first?.id)
        }
    }

    func select(_ id: CameraChoice.ID) {
        guard let device = devices.first(where: { $0.uniqueID == id }) else { return }
        // macOS remembers it, for DogTags alone.
        AVCaptureDevice.userPreferredCamera = device
        open(id)
    }

    private func open(_ id: CameraChoice.ID?) {
        guard !isStopped else { return }
        selectedCamera = id
        frameSize = nil
        problem = nil
        if let id {
            engine.start(cameraID: id) { [weak self] size in
                Task { @MainActor in self?.started(id, size: size) }
            }
        } else {
            engine.stop()
        }
        onChange?()
    }

    private func started(_ id: CameraChoice.ID, size: CGSize?) {
        guard !isStopped, id == selectedCamera else { return }
        frameSize = size
        problem = size == nil ? "The camera couldn’t be started. Another app may be using it." : nil
        if let connection = previewLayer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        onChange?()
    }

    private func sessionChanged(_ name: Notification.Name) {
        guard !isStopped else { return }
        if name == AVCaptureSession.interruptionEndedNotification {
            open(selectedCamera)
        } else {
            frameSize = nil
            problem = name == AVCaptureSession.wasInterruptedNotification ? "The camera is paused." : "The camera stopped."
            onChange?()
        }
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        onChange = nil
        watching = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        engine.stop()
    }

    // MARK: Pictures

    func makePreview() -> NSView {
        let view = NSView()
        view.layer = previewLayer
        view.wantsLayer = true
        return view
    }

    func takePhoto() async throws -> Data { try await engine.takePhoto() }
}

/// The camera session, used only on a thread of its own: starting a camera takes a second or more.
private nonisolated final class CaptureEngine: @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "com.pugglesoft.dogtags.camera", qos: .userInitiated)
    private var device: AVCaptureDevice?
    private var taking: PhotoTaker?
    /// For reading frames in place of taking photos.
    private let frames = AVCaptureVideoDataOutput()
    private var reader: FrameReader?

    /// If nothing stopped it, it stops now.
    deinit {
        nonisolated(unsafe) let session = session
        queue.async { if session.isRunning { session.stopRunning() } }
    }

    func readFrames(_ handler: @escaping @Sendable (CameraFrame) -> Void) {
        queue.async { [self] in
            let reader = FrameReader(handler)
            self.reader = reader
            frames.alwaysDiscardsLateVideoFrames = true
            frames.setSampleBufferDelegate(reader, queue: reader.queue)
        }
    }

    /// Switches to a camera and starts it. `started` gets the size of its pictures, or nil if it couldn't be.
    func start(cameraID: String, started: @escaping @Sendable (CGSize?) -> Void) {
        queue.async { [self] in
            let input = AVCaptureDevice(uniqueID: cameraID).flatMap { try? AVCaptureDeviceInput(device: $0) }
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            guard let input, session.canAddInput(input) else {
                session.commitConfiguration()
                // The camera before this one doesn't stay on behind a message that this one won't start.
                if session.isRunning { session.stopRunning() }
                device = nil
                return started(nil)
            }
            session.addInput(input)
            let wanted: AVCaptureOutput = reader == nil ? output : frames
            if session.outputs.isEmpty, session.canAddOutput(wanted) { session.addOutput(wanted) }
            session.sessionPreset = reader == nil && session.canSetSessionPreset(.photo) ? .photo : .high
            if let connection = frames.connection(with: .video), connection.isVideoMirroringSupported {
                // A mirrored code can't be read.
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
            session.commitConfiguration()
            if !session.isRunning { session.startRunning() }
            device = input.device
            let frame = CMVideoFormatDescriptionGetDimensions(input.device.activeFormat.formatDescription)
            started(session.isRunning && frame.width > 0 && frame.height > 0 ? CGSize(width: Int(frame.width), height: Int(frame.height)) : nil)
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            session.commitConfiguration()
            device = nil
            taking?.finish(.failure(CameraError.noPhoto))
            taking = nil
        }
    }

    /// The smallest photo the camera takes that's large enough to crop, so an iPhone doesn't send 48 megapixels. It has to be
    /// one of the sizes for what the camera is set to just then.
    private var photoSize: CMVideoDimensions? {
        let sizes = (device?.activeFormat.supportedMaxPhotoDimensions ?? []).sorted { $0.width < $1.width }
        return sizes.first { $0.width >= 2400 } ?? sizes.last
    }

    func takePhoto() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                let taker = PhotoTaker(continuation)
                // Asked for a photo without a working camera, the output would raise an exception.
                guard session.isRunning, let connection = output.connection(with: .video), connection.isActive, connection.isEnabled else {
                    return taker.finish(.failure(CameraError.noPhoto))
                }
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = false
                }
                taking = taker
                let settings = AVCapturePhotoSettings()
                if let photoSize {
                    output.maxPhotoDimensions = photoSize
                    settings.maxPhotoDimensions = photoSize
                }
                output.capturePhoto(with: settings, delegate: taker)
                // An iPhone that goes away partway might never answer.
                queue.asyncAfter(deadline: .now() + 10) { taker.finish(.failure(CameraError.noPhoto)) }
            }
        }
    }
}

/// Passes on some of the camera's frames.
private nonisolated final class FrameReader: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "com.pugglesoft.dogtags.camera-frames", qos: .userInitiated)
    private let handler: @Sendable (CameraFrame) -> Void
    /// When the last one was passed on. Only the queue uses it.
    private var latest = 0.0

    init(_ handler: @escaping @Sendable (CameraFrame) -> Void) { self.handler = handler }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - latest >= 0.09, let frame = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        latest = now
        autoreleasepool { handler(.live(frame)) }
    }
}

/// Waits for one photo, and answers once.
private nonisolated final class PhotoTaker: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data, any Error>?

    init(_ continuation: CheckedContinuation<Data, any Error>) { self.continuation = continuation }

    func finish(_ result: Result<Data, any Error>) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(with: result)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        guard let data = photo.fileDataRepresentation() else { return finish(.failure(error ?? CameraError.noPhoto)) }
        finish(.success(data))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?) {
        finish(.failure(error ?? CameraError.noPhoto))
    }
}
