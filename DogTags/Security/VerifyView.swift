import AppKit
import DogTagsKit
import SwiftUI

/// Verify Badge: what's held up on the left, and the answer, large, on the right.
struct VerifyView: View {
    let model: VerifyModel
    let scanField: ScanFieldView
    let actions: VerifyActions

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VerifyStage(model: model, actions: actions).frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                VerifyAnswerPane(model: model, actions: actions).frame(minWidth: 340, idealWidth: 400, maxWidth: 460, maxHeight: .infinity)
            }
            Divider()
            HStack(spacing: 8) {
                Text("Scanner:")
                ScanField(view: scanField).frame(height: 26)
                Button("Check") { scanField.text.check() }.help("Check the code in the field (Return)")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .overlay {
            if model.isTarget { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 3).padding(3).allowsHitTesting(false) }
        }
    }
}

/// What the window's buttons do.
struct VerifyActions {
    var choosePicture: () -> Void = {}
    var addKey: () -> Void = {}
    var openCameraSettings: () -> Void = {}
}

// MARK: - What's held up

private struct VerifyStage: View {
    let model: VerifyModel
    let actions: VerifyActions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            stage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: PictureFrame.stage))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            // Two rows when one would cut a button's words short.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    status
                    cameraMenu.fixedSize()
                    turnOff
                    Spacer(minLength: 0)
                    choosePicture
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        status
                        cameraMenu
                    }
                    HStack(spacing: 12) {
                        turnOff
                        Spacer(minLength: 0)
                        choosePicture
                    }
                }
            }
            .frame(minHeight: 24)
        }
        .padding(20)
    }

    @ViewBuilder private var stage: some View {
        if let picture = model.picture {
            Image(decorative: picture, scale: 1).resizable().scaledToFit().padding(12)
                .accessibilityElement().accessibilityLabel("The picture being checked").accessibilityAddTraits(.isImage)
        } else if model.isReadingPicture {
            ProgressView("Looking for codes…").environment(\.colorScheme, .dark)
        } else {
            switch model.cameraState {
            case .off:
                message("video.slash", "The camera is off", "Turn it on and hold a badge up to it. What it sees is only looked at for codes, and none of it is kept.") {
                    Button("Use the Camera") { Task { await model.turnCameraOn() } }
                }
            case .asking:
                message("camera", "Waiting for permission", "macOS is asking whether DogTags may use the camera.") {}
            case .denied:
                message("video.slash", "DogTags isn’t allowed to use the camera", "To check badges with it, turn on DogTags in System Settings, under Privacy & Security, Camera. A picture or a scanner works without it.") {
                    Button("Open System Settings", action: actions.openCameraSettings)
                }
            case .restricted:
                message("video.slash", "The camera isn’t allowed on this Mac", "A setting made for this Mac keeps apps from using it. A picture or a scanner works without it.") {}
            case .noCamera:
                message("video.slash", "No camera found", "Connect one, or bring your iPhone near with Continuity Camera turned on in its settings. A picture or a scanner works without it.") {}
            case .paused:
                message("pause.circle", "The camera is off for now", "It’s only on while this window is in front.") {}
            case let .problem(problem):
                message("exclamationmark.triangle", problem, "Try again, or choose another camera.") {
                    Button("Try Again", action: model.tryCameraAgain)
                }
            case .starting, .live:
                ZStack {
                    if let camera = model.camera { VerifyCamera(camera: camera).id(ObjectIdentifier(camera)) }
                    if model.cameraState == .starting { ProgressView().controlSize(.large).environment(\.colorScheme, .dark) }
                }
            }
        }
    }

    private func message<Actions: View>(_ symbol: String, _ title: String, _ detail: String, @ViewBuilder actions: () -> Actions) -> some View {
        PhotoStageMessage(symbol: symbol, title: title, detail: detail, actions: actions).environment(\.colorScheme, .dark)
    }

    private var isCameraShown: Bool { model.picture == nil && model.cameraState.isOn }

    /// Whether the camera is on, in words.
    @ViewBuilder private var status: some View {
        if model.picture != nil {
            Button("Close Picture") { model.clear() }.fixedSize()
        } else if model.cameraState.isOn {
            Label("Camera on", systemImage: "video.fill").fixedSize()
        } else {
            Label("Camera off", systemImage: "video.slash").foregroundStyle(.secondary).fixedSize()
        }
    }

    @ViewBuilder private var cameraMenu: some View {
        if isCameraShown, model.cameras.count > 1 {
            Picker("Camera", selection: Binding(get: { model.selectedCamera ?? "" }, set: model.selectCamera)) {
                ForEach(model.cameras) { Text($0.name).tag($0.id) }
            }
            .labelsHidden()
        }
    }

    @ViewBuilder private var turnOff: some View {
        if isCameraShown { Button("Turn Off", action: model.turnCameraOff).help("Turn the camera off").fixedSize() }
    }

    private var choosePicture: some View {
        Button("Choose Picture…", action: actions.choosePicture).help("Check the codes in a picture. One can be pasted or dropped here too.").fixedSize()
    }
}

private struct VerifyCamera: NSViewRepresentable {
    let camera: any CameraSource

    func makeNSView(context: Context) -> NSView {
        let view = camera.makePreview()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
        view.setAccessibilityLabel("Camera")
        view.setAccessibilityHelp("Hold a badge up to the camera to check its code.")
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

// MARK: - The answer

private struct VerifyAnswerPane: View {
    let model: VerifyModel
    let actions: VerifyActions

    var body: some View {
        Group {
            if let shown = model.shown, let first = shown.codes.first {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if shown.isPast {
                            Label("The last badge. Nothing is held up now.", systemImage: "clock.arrow.circlepath").font(.headline)
                        }
                        VerifyAnswerCard(answer: first.answer, count: shown.codes.count, model: model, actions: actions)
                        if let hint = shown.hint { PhotoProblemText(message: hint) }
                        if shown.codes.count > 1 { others(Array(shown.codes.dropFirst())) }
                        Button("Clear") { model.clear() }.help("Clear the answer, for the next badge")
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // The scanner's field and the camera's picture keep their places, however long an answer is.
                .opacity(shown.isPast ? 0.6 : 1)
            } else if model.keys.isWaiting {
                ProgressView("Getting your keys…")
            } else {
                nothing
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder private var nothing: some View {
        if let problem = model.pictureProblem {
            ContentUnavailableView {
                Label("Nothing to Check", systemImage: "qrcode")
            } description: {
                Text(problem)
            }
        } else if case let .refused(error) = model.keys.phase {
            ContentUnavailableView {
                Label("The Keys Couldn’t Be Read", systemImage: "lock")
            } description: {
                Text("Until they are, signed codes can’t be checked. \(error.localizedDescription)")
            } actions: {
                Button("Try Again") { Task { await model.tryKeysAgain() } }
            }
        } else if model.keys.keys.isEmpty {
            ContentUnavailableView {
                Label("No Keys to Check With", systemImage: "key")
            } description: {
                Text("Add the key of whoever makes the badges. They get its file from File ▸ Signing Keys, with Export Public Key.")
            } actions: {
                Button("Add Key…", action: actions.addKey)
            }
        } else {
            ContentUnavailableView {
                Label("Ready to Check", systemImage: "qrcode.viewfinder")
            } description: {
                Text("Hold a badge’s code up to the camera, scan it with a handheld scanner, or drop a picture of it here.")
            }
        }
    }

    private func others(_ codes: [VerifyModel.Judged]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text(codes.count == 1 ? "1 other code beside it" : "\(codes.count.formatted()) other codes beside it").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(codes) { code in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: code.answer.verdict.symbol).foregroundStyle(code.answer.verdict.tint).frame(width: 20).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(code.answer.verdict.title).fontWeight(.medium)
                        if let value = code.answer.value { Text(value).font(.callout).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle) }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct VerifyAnswerCard: View {
    let answer: CodeAnswer
    let count: Int
    let model: VerifyModel
    let actions: VerifyActions

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: answer.verdict.symbol).font(.system(size: 64)).foregroundStyle(answer.verdict.tint).accessibilityHidden(true)
                Text(answer.verdict.title).font(.system(size: 34, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                Text(answer.explanation).font(.title3).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            if let value = answer.value {
                VStack(alignment: .leading, spacing: 2) {
                    Text(answer.valueTitle).foregroundStyle(.secondary)
                    Text(value).font(.system(size: value.count > 60 ? 15 : 24, weight: .semibold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if answer.lastDay != nil || answer.keyID != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if let lastDay = answer.lastDay { Text(lastDay).font(.title3) }
                    if let name = answer.keyName { Text(answer.isAsSigned ? "Signed with “\(name)”" : "Names the key “\(name)”") }
                    if let id = answer.keyID { KeyNumber(id: id).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary) }
                }
            }
            if answer.isAsSigned { Label(CodeAnswer.compare, systemImage: "person.text.rectangle").font(.title3.weight(.medium)).fixedSize(horizontal: false, vertical: true) }
            switch answer.verdict {
            case .unknownKey:
                Text("If you know whose badge it is, ask them for their key’s file, and compare its number with this one.").fixedSize(horizontal: false, vertical: true)
                Button("Add Key…", action: actions.addKey)
            case .keyUnread:
                Button("Try Again") { Task { await model.tryKeysAgain() } }
            default: EmptyView()
            }
        }
    }
}

private extension CodeAnswer.Verdict {
    /// Beside the words and the symbol, never in place of them.
    var tint: Color {
        switch self {
        case .genuine: .green
        case .expired, .unreadable, .unknownKey, .keyUnread: .orange
        case .forged: .red
        case .notSigned: .secondary
        }
    }
}
