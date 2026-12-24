import AppKit
import DogTagsKit
import SwiftUI

/// A sheet on a badge window that always cleans up after itself: `cleanUp` runs once, however the sheet closes, even when
/// the window under it is closed first. The camera depends on it.
final class PhotoSheet {
    let window: NSWindow
    private weak var parent: NSWindow?
    private var cleanUp: (() -> Void)?
    private var observers: [any NSObjectProtocol] = []

    private init(parent: NSWindow, cleanUp: @escaping () -> Void) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        self.parent = parent
        self.cleanUp = cleanUp
    }

    /// Shows a view in a sheet on `parent`. The view closes it with the action it's given.
    @discardableResult
    static func present<Content: View>(on parent: NSWindow, title: String, cleanUp: @escaping () -> Void = {},
                                       @ViewBuilder content: (_ close: @escaping () -> Void) -> Content) -> PhotoSheet {
        let sheet = PhotoSheet(parent: parent, cleanUp: cleanUp)
        let host = NSHostingController(rootView: content { [weak sheet] in sheet?.close() })
        sheet.window.contentViewController = host
        // Not shown on a sheet, but read out by VoiceOver.
        sheet.window.title = title
        let ideal = host.view.fittingSize
        if ideal.width > 0, ideal.height > 0 { sheet.window.setContentSize(ideal) }
        for window in [parent, sheet.window] {
            sheet.observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak sheet] _ in
                MainActor.assumeIsolated { sheet?.close() }
            })
        }
        // Held on to until it ends.
        parent.beginSheet(sheet.window) { _ in sheet.finish() }
        return sheet
    }

    func close() {
        finish()
        guard let parent, parent.sheets.contains(window) else { return }
        parent.endSheet(window)
    }

    private func finish() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        let cleanUp = cleanUp
        self.cleanUp = nil
        cleanUp?()
    }
}

extension NSView {
    /// Gives the keyboard to a picture as its sheet shows it, so Space and the arrow keys work from the start. It waits a turn:
    /// what was there before may still have the keyboard, and lose it to the window as it goes.
    func takeKeyboard() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }
}

/// A sheet's heading: what it does, and whose record it's for.
struct PhotoSheetHeading: View {
    let title: String
    let record: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text("For \(record)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
    }
}

/// Which field the picture goes in, when there's a choice or a new one will be made.
struct PictureFieldPicker: View {
    let target: PhotoTarget
    @Binding var destination: PictureDestination

    var body: some View {
        Picker("Field:", selection: $destination) {
            ForEach(target.choices, id: \.destination) { choice in
                Text(choice.title).tag(choice.destination)
            }
        }
        .fixedSize()
        .help("The field of the record that keeps the picture")
    }
}

/// Something that went wrong, under the picture it's about.
struct PhotoProblemText: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Words and symbols shown where the picture would be: no camera, no permission.
struct PhotoStageMessage<Actions: View>: View {
    let symbol: String
    let title: String
    let detail: String
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 36)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack { actions }.padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: 400)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
