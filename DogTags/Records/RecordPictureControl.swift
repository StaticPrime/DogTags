import AppKit
import DogTagsKit
import SwiftUI

/// A picture field in the record inspector: the picture, which takes one dropped on it, and the commands for it.
struct RecordPictureControl: View {
    let controller: DesignController
    let shown: RecordInspectorShown
    let field: DataField

    var body: some View {
        if shown.records.count == 1 {
            let record = shown.records[0], use = controller.design.pictureUse(of: field.id), picture = record.pictures[field.id]
            HStack(alignment: .top, spacing: 10) {
                RecordPictureWell(controller: controller, record: record.id, field: field.id, picture: picture, kind: use.kind,
                                  label: "\(field.name) of \(shown.title)")
                    .frame(width: use.kind == .photo ? 84 : 104, height: use.kind == .photo ? 104 : 72)
                VStack(alignment: .leading, spacing: 5) {
                    if use.kind == .photo { button("Take Photo…", #selector(BadgeCommands.dtTakePhoto(_:))) }
                    if use.kind == .signature { button("Draw…", #selector(BadgeCommands.dtDrawSignature(_:))) }
                    button("Choose…", #selector(BadgeCommands.dtChoosePhoto(_:)))
                    if picture != nil {
                        button("Edit…", #selector(BadgeCommands.dtEditPicture(_:)))
                        button("Remove", #selector(BadgeCommands.dtRemovePicture(_:)))
                    }
                }
                .controlSize(.small)
            }
        } else {
            let count = shown.records.count { $0.pictures[field.id] != nil }
            HStack {
                Text(count == 0 ? "None of them has one." : count == shown.records.count ? "All of them have one." : "\(count) of \(shown.records.count) have one.")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Remove") { controller.removePictures(in: field, of: shown.ids) }.controlSize(.small).disabled(count == 0)
            }
        }
    }

    /// Runs one of the photo commands on this record's field.
    private func button(_ title: String, _ command: Selector) -> some View {
        Button(title) {
            // They work on the record on the card.
            controller.showRecord(shown.records[0].id)
            controller.badgeWindow?.tryToPerform(command, with: field.id.uuidString as NSString)
        }
        .fixedSize()
    }
}

private struct RecordPictureWell: NSViewRepresentable {
    let controller: DesignController
    let record: RecordID
    let field: FieldID
    let picture: RecordPicture?
    let kind: PlaceholderKind
    let label: String

    func makeNSView(context: Context) -> RecordPictureView { RecordPictureView() }

    func updateNSView(_ view: RecordPictureView, context: Context) {
        view.setAccessibilityLabel(label)
        view.setAccessibilityValue(picture == nil ? "None" : "")
        view.drop = { [weak controller] pasteboard in
            controller?.badgeWindow?.recordsTakeDroppedPicture(from: pasteboard, for: record, field: field) ?? false
        }
        view.show(picture, kind: kind, assets: controller.assets)
    }
}

/// A record's picture as it's cropped, or a symbol where there's none. A picture dropped on it takes its place.
final class RecordPictureView: NSView {
    var drop: ((NSPasteboard) -> Bool)?
    private var key: RecordPictureKey?
    private var image: CGImage?
    private var kind = PlaceholderKind.photo
    private var isTargeted = false { didSet { needsDisplay = true } }
    private var loading: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        registerForDraggedTypes(RecordsDrop.types)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ picture: RecordPicture?, kind: PlaceholderKind, assets: AssetStore) {
        self.kind = kind
        needsDisplay = true
        let key = picture.map { RecordPictureKey($0, pixels: 240) }
        guard key != self.key else { return }
        self.key = key
        loading?.cancel()
        image = key.flatMap(RecordPictures.cached)
        guard image == nil, let key, let data = assets[key.asset] else { return }
        loading = Task { [weak self] in
            guard let image = await RecordPictures.picture(key, from: data), let self, self.key == key else { return }
            self.image = image
            self.needsDisplay = true
        }
    }

    /// Whether the picture is up, for checks.
    var showsPicture: Bool { image != nil }

    override func draw(_ dirtyRect: NSRect) {
        let frame = bounds.insetBy(dx: 1, dy: 1), shape = NSBezierPath(roundedRect: frame, xRadius: 5, yRadius: 5)
        NSColor.quaternarySystemFill.setFill()
        shape.fill()
        if let image, let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            shape.addClip()
            context.interpolationQuality = .high
            let scale = min(frame.width / CGFloat(image.width), frame.height / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            let place = CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
            // Signatures are dark ink, usually on nothing.
            if kind == .signature { NSColor.white.setFill(); place.fill() }
            context.draw(image, in: place)
            context.restoreGState()
        } else if let symbol = NSImage(systemSymbolName: kind.symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 26, weight: .light).applying(.init(hierarchicalColor: .tertiaryLabelColor))) {
            symbol.draw(in: NSRect(x: frame.midX - symbol.size.width / 2, y: frame.midY - symbol.size.height / 2, width: symbol.size.width, height: symbol.size.height))
        }
        (isTargeted ? NSColor.controlAccentColor : .separatorColor).setStroke()
        shape.lineWidth = isTargeted ? 3 : 1
        shape.stroke()
    }

    // MARK: Dropping

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        isTargeted = RecordsDrop.isOnePicture(RecordsDrop.contents(of: sender)) && window?.attachedSheet == nil
        return isTargeted ? .copy : []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { isTargeted ? .copy : [] }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { isTargeted = false }
    override func draggingEnded(_ sender: any NSDraggingInfo) { isTargeted = false }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        isTargeted = false
        return drop?(sender.draggingPasteboard) ?? false
    }
}
