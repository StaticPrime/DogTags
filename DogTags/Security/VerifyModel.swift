import AppKit
import DogTagsKit
import Observation

/// File ▸ Verify Badge: reads codes from the camera, a picture or a scanner, and says what each is worth. What it reads is kept only while
/// it's shown, and goes nowhere else.
@Observable
final class VerifyModel {
    /// One code, and what checking it found.
    struct Judged: Hashable, Identifiable {
        let text: String
        var answer: CodeAnswer
        var id: String { text }
    }

    enum Source: Hashable { case camera, picture, scanner }

    /// The answer on the window.
    struct Shown: Equatable {
        /// The worst first.
        var codes: [Judged]
        var source: Source
        /// Whether what it's about is no longer held up. It stays for a moment, to be read, but can't pass for the next person's.
        var isPast = false
        /// Something about the scanner, when what it typed looks garbled.
        var hint: String?
    }

    enum CameraState: Equatable {
        /// Off until the person turns it on.
        case off
        /// macOS is asking whether DogTags may use it.
        case asking
        case denied, restricted, noCamera
        case starting, live
        /// Off for as long as the window isn't in front.
        case paused
        case problem(String)

        var isOn: Bool { self == .starting || self == .live }
    }

    private(set) var shown: Shown?
    private(set) var cameraState = CameraState.off
    private(set) var cameras: [CameraChoice] = []
    private(set) var selectedCamera: CameraChoice.ID?
    /// The camera that's on.
    private(set) var camera: (any CameraSource)?
    /// The picture being checked in place of the camera.
    private(set) var picture: CGImage?
    private(set) var isReadingPicture = false
    /// What there is to say of the picture when no code was found in it.
    private(set) var pictureProblem: String?
    /// Whether something that can be checked is being dragged over the window.
    var isTarget = false

    let keys: SigningKeys
    @ObservationIgnored private let makeCamera: () -> any CameraSource
    @ObservationIgnored private let defaults: UserDefaults?
    /// Reads an answer out.
    @ObservationIgnored var announce: (String) -> Void = { _ in }
    /// Seconds that only go forward, and today. A check has its own.
    @ObservationIgnored var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    @ObservationIgnored var today: () -> Date = { Date() }

    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var isInFront = false
    @ObservationIgnored private var wantsCamera: Bool
    /// Tells frames of the camera that's on from late ones of the camera before it.
    @ObservationIgnored private var cameraNumber = 0
    @ObservationIgnored private var pictureNumber = 0
    @ObservationIgnored private var observer: (any NSObjectProtocol)?
    @ObservationIgnored private var aging: Task<Void, Never>?

    private static let cameraKey = "VerifyBadgeUsesCamera"

    init(keys: SigningKeys, defaults: UserDefaults? = .standard, makeCamera: @escaping () -> any CameraSource) {
        self.keys = keys
        self.defaults = defaults
        self.makeCamera = makeCamera
        wantsCamera = defaults?.object(forKey: Self.cameraKey) as? Bool ?? true
    }

    // MARK: Opening and closing

    func open() {
        guard !isOpen else { return }
        isOpen = true
        // An answer changes as soon as its key is added, or goes.
        observer = NotificationCenter.default.addObserver(forName: SigningKeyring.didChange, object: keys.keyring, queue: nil) { [weak self] _ in
            Task { @MainActor in self?.judgeAgain() }
        }
        Task { await readKeys() }
        updateCamera()
    }

    /// Lets go of everything, the camera first.
    func close() {
        isOpen = false
        updateCamera()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        aging?.cancel()
        aging = nil
        shown = nil
        sightings = [:]
        clearPicture()
    }

    /// Whether the window is where the person can see it, with nothing in front.
    func setInFront(_ isInFront: Bool) {
        guard isInFront != self.isInFront else { return }
        self.isInFront = isInFront
        updateCamera()
    }

    // MARK: The keys

    private func readKeys() async {
        await keys.load()
        judgeAgain()
    }

    func tryKeysAgain() async {
        await keys.tryAgain()
        judgeAgain()
    }

    private func judge(_ text: String) -> CodeAnswer {
        // Nobody's badge is called unknown because the keys couldn't be read.
        let refusal: KeyStoreError? = if case let .refused(error) = keys.phase { error } else { nil }
        return CodeAnswer(keys.keyring.check(text, on: today())) { refusal ?? self.keys.trouble($0)?.error }
    }

    private func judgeAgain() {
        guard let shown else { return }
        show(shown.codes.map(\.text), from: shown.source, isPast: shown.isPast, hint: shown.hint)
    }

    /// Until the keys are there, no signed code can be judged. What's been read waits.
    private var isWaitingForKeys: Bool { keys.isWaiting }

    // MARK: Answers

    /// How long a code can go unseen, between two frames, and still be held up.
    static let blink = 0.8
    /// How long after a code was last seen, or typed, its answer is called the last one, and then goes.
    static let cameraPast = 2.0, scannerPast = 15.0, gone = 45.0

    @ObservationIgnored private var lastSeen: TimeInterval = 0

    private func show(_ texts: [String], from source: Source, isPast: Bool = false, hint: String? = nil) {
        let codes = texts.map { Judged(text: $0, answer: judge($0)) }.enumerated()
            .sorted { ($1.element.answer.verdict.rawValue, $0.offset) < ($0.element.answer.verdict.rawValue, $1.offset) }.map(\.element)
        let answer = Shown(codes: codes, source: source, isPast: isPast, hint: hint)
        guard answer != shown else { return }
        // What's been read out isn't again while it's still held up, whatever comes and goes beside it.
        let known = shown.map { $0.isPast ? [] : Set($0.codes) } ?? []
        let isNews = !isPast && !known.isSuperset(of: codes)
        shown = answer
        if isNews { announce(Self.spoken(codes)) }
        keepTime()
    }

    static func spoken(_ codes: [Judged]) -> String {
        guard let first = codes.first else { return "" }
        guard codes.count > 1 else { return first.answer.spoken }
        return "\(codes.count.formatted()) codes. " + first.answer.spoken + " Also: " + codes.dropFirst().prefix(3).map { code in
            [code.answer.verdict.title, code.answer.value].compactMap(\.self).joined(separator: ", ")
        }.joined(separator: ". ") + "."
    }

    /// Clears what's shown, for the next person.
    func clear() {
        shown = nil
        sightings = [:]
        if picture != nil || pictureProblem != nil { clearPicture() }
    }

    /// Ages the answer: a code that's gone is soon the last one, and then nobody's.
    func tick() {
        guard let shown, shown.source != .picture else { return }
        let age = clock() - lastSeen
        if age > Self.gone {
            self.shown = nil
        } else if age > (shown.source == .camera ? Self.cameraPast : Self.scannerPast), !shown.isPast {
            self.shown?.isPast = true
        }
    }

    private func keepTime() {
        guard aging == nil, shown != nil, shown?.source != .picture else { return }
        aging = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                self.tick()
                if self.shown == nil || self.shown?.source == .picture {
                    self.aging = nil
                    return
                }
            }
        }
    }

    // MARK: The camera

    /// The codes seen lately: when each was last, and how often.
    @ObservationIgnored private var sightings: [String: (last: TimeInterval, count: Int)] = [:]
    /// What the camera was seeing when a scanner's answer took over, or while a picture was read. It doesn't take over again until something
    /// else is held up.
    @ObservationIgnored private var ignored: Set<String> = []

    /// What was in a frame. A code counts once it's checked out, or been read twice the same: one that's read wrong for a moment isn't
    /// called a forgery.
    func saw(_ texts: [String], at time: TimeInterval) {
        guard isOpen, picture == nil, cameraState.isOn, !isWaitingForKeys else { return }
        for text in texts { sightings[text] = (time, (sightings[text]?.count ?? 0) + 1) }
        sightings = sightings.filter { time - $0.value.last <= Self.blink }
        // The next answer is the picture's. One beside it that's about a badge in view would pass for that.
        if isReadingPicture { ignored.formUnion(sightings.keys) }
        ignored.formIntersection(sightings.keys)
        let current = sightings.filter { $0.value.count > 1 || judge($0.key).isAsSigned }.keys.filter { !ignored.contains($0) }
        guard !current.isEmpty else { return }
        lastSeen = time
        pictureProblem = nil
        // In the order they had, so nothing jumps about.
        let before = shown?.source == .camera ? shown?.codes.map(\.text) ?? [] : []
        show(before.filter(current.contains) + current.filter { !before.contains($0) }.sorted(), from: .camera)
    }

    /// Turns the camera on, asking first if need be.
    func turnCameraOn() async {
        wantsCamera = true
        defaults?.set(true, forKey: Self.cameraKey)
        clearPicture()
        let source = makeCamera()
        if source.access == .notAsked {
            cameraState = .asking
            _ = await source.askForAccess()
            source.stop()
            guard isOpen, cameraState == .asking else { return }
            cameraState = .off
        }
        updateCamera()
    }

    func turnCameraOff() {
        wantsCamera = false
        defaults?.set(false, forKey: Self.cameraKey)
        updateCamera()
    }

    func selectCamera(_ id: CameraChoice.ID) {
        if id != selectedCamera { camera?.select(id) }
    }

    func tryCameraAgain() { if let selectedCamera { camera?.select(selectedCamera) } }

    /// Turns the camera on or off, to suit the window. It's never on behind something, or while a picture is being looked at.
    private func updateCamera() {
        guard isOpen, wantsCamera, picture == nil else {
            stopCamera()
            // While macOS is asking, its question has the answer.
            if cameraState != .asking || !isOpen { cameraState = .off }
            return
        }
        // DogTags isn't in front while macOS is asking about the camera.
        guard cameraState != .asking else { return }
        guard isInFront else {
            guard camera != nil else { return }
            stopCamera()
            cameraState = .paused
            return
        }
        guard camera == nil else { return }
        let source = makeCamera()
        switch source.access {
        case .allowed: start(source)
        // Nobody is asked until they press the button.
        case .notAsked: cameraState = .off
        case .denied: cameraState = .denied
        case .restricted: cameraState = .restricted
        }
    }

    private func start(_ source: any CameraSource) {
        cameraNumber += 1
        let number = cameraNumber
        camera = source
        cameraState = .starting
        sightings = [:]
        source.onChange = { [weak self] in self?.cameraChanged() }
        source.readFrames { [weak self] frame in
            let texts = CodeReader.texts(in: frame)
            Task { @MainActor in
                guard let self, self.cameraNumber == number, self.camera != nil else { return }
                self.saw(texts, at: self.clock())
            }
        }
        source.start()
        cameraChanged()
    }

    private func stopCamera() {
        camera?.stop()
        camera = nil
        cameras = []
        selectedCamera = nil
        sightings = [:]
        ignored = []
    }

    private func cameraChanged() {
        guard let camera else { return }
        cameras = camera.cameras
        selectedCamera = camera.selectedCamera
        cameraState = if cameras.isEmpty { .noCamera } else if let problem = camera.problem { .problem(problem) } else if camera.frameSize == nil { .starting } else { .live }
    }

    // MARK: Pictures

    /// Checks the codes in a picture, in place of the camera.
    func check(picture data: Data) async {
        await check { try RecordPhotoImport.decode(data, longEdge: 4000) }
    }

    func check(file: URL) async {
        await check { try RecordPhotoImport.decode(RecordPhotoImport.read(file), longEdge: 4000) }
    }

    private func check(_ decode: @escaping @Sendable () throws -> CGImage) async {
        pictureNumber += 1
        let number = pictureNumber
        isReadingPicture = true
        pictureProblem = nil
        shown = nil
        ignored = Set(sightings.keys)
        let result: Result<(CGImage, [String]), any Error>
        do {
            result = .success(try await PictureWork.run {
                let image = try decode()
                return (image, CodeReader.texts(inPicture: image))
            })
        } catch {
            result = .failure(error)
        }
        await keys.load()
        // Another picture came meanwhile, or the window went.
        guard isOpen, number == pictureNumber else { return }
        isReadingPicture = false
        switch result {
        case let .success((image, texts)):
            picture = image
            updateCamera()
            if texts.isEmpty {
                pictureProblem = "No code was found in the picture. The whole code has to be in it, sharp, and not too small."
                announce(pictureProblem ?? "")
            } else {
                show(texts, from: .picture)
            }
        case let .failure(error):
            pictureProblem = error.localizedDescription
            announce(error.localizedDescription)
        }
    }

    /// Puts the picture away, and goes back to the camera if that was on.
    func clearPicture() {
        pictureNumber += 1
        isReadingPicture = false
        pictureProblem = nil
        guard picture != nil else { return }
        picture = nil
        if shown?.source == .picture { shown = nil }
        updateCamera()
    }

    // MARK: Scanners

    /// Checks a text that a handheld scanner typed.
    func check(typed text: String) async {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // With Caps Lock on, a scanner types capitals as small letters. Signed codes have none of those.
        let capitals = text.uppercased()
        if capitals.hasPrefix(SignedCode.prefix), !text.hasPrefix(SignedCode.prefix) { text = capitals }
        await keys.load()
        guard isOpen else { return }
        if picture != nil || pictureProblem != nil || isReadingPicture { clearPicture() }
        ignored = Set(sightings.keys)
        lastSeen = clock()
        // Scanned again, it's read out again.
        shown = nil
        show([text], from: .scanner, hint: hint(for: text))
    }

    /// Why a scanner may have typed something that can't be checked, though the badge is as it should be.
    private func hint(for text: String) -> String? {
        if Self.isGarbled(text) { return Self.garbledHint }
        // By chance, a code can have the start of another in it, and be checked all the same.
        return Self.isJoined(text) && [.notSigned, .unreadable].contains(judge(text).verdict) ? Self.joinedHint : nil
    }

    /// Whether there's a signed code in a text, after something else: a key pressed by mistake, or the code before it, from a scanner that
    /// doesn't end with Return.
    static func isJoined(_ text: String) -> Bool {
        text.count >= 100 && text.dropFirst().range(of: SignedCode.prefix, options: .caseInsensitive) != nil
    }

    static let joinedHint = "There’s something else in front of the code: a key pressed by mistake, or the last badge’s code, if the scanner doesn’t end with Return. Scan the badge again."

    /// Whether a text looks like a signed code that was typed for a keyboard laid out another way.
    static func isGarbled(_ text: String) -> Bool {
        text.count >= 100 && !text.contains("\n") && !text.uppercased().hasPrefix(SignedCode.prefix) && text.prefix(3).uppercased().hasPrefix("DT")
    }

    static let garbledHint = "If this came from a scanner, it may be set for another keyboard. Set the scanner to the same keyboard layout as this Mac, and scan it again."
}
