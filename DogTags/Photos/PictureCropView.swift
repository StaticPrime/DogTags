import AppKit
import DogTagsKit
import SwiftUI

/// The place a picture has on the card, drawn over the picture or the camera: what's outside it is dimmed.
enum PictureFrame {
    static let stage = NSColor(white: 0.13, alpha: 1)

    /// The largest frame of an aspect in the middle of `area`.
    static func rect(aspect: Double, in area: CGRect) -> CGRect {
        let width = min(area.width, area.height * aspect), height = width / aspect
        return CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
    }

    /// The frame's outline: its mask's shape on the card.
    static func outline(of use: PictureUse, in frame: CGRect) -> CGPath {
        switch use.mask {
        case .none: return CGPath(rect: frame, transform: nil)
        case .ellipse: return CGPath(ellipseIn: frame, transform: nil)
        case .roundedRectangle:
            let radius = min(frame.width * use.cornerFraction, min(frame.width, frame.height) / 2)
            return CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
    }

    /// Dims everything in `area` but the frame, and outlines it.
    static func draw(_ use: PictureUse, frame: CGRect, over area: CGRect, in context: CGContext) {
        let outline = outline(of: use, in: frame)
        context.saveGState()
        context.addRect(area)
        context.addPath(outline)
        context.setFillColor(CGColor(gray: 0, alpha: 0.55))
        context.fillPath(using: .evenOdd)
        // White over a dark edge, to show on any picture.
        for (color, width) in [(CGColor(gray: 0, alpha: 0.35), 3.0), (CGColor(gray: 1, alpha: 0.95), 1.5)] {
            context.addPath(outline)
            context.setStrokeColor(color)
            context.setLineWidth(width)
            context.strokePath()
        }
        context.restoreGState()
    }

    /// What shows through a picture's clear parts.
    static func drawChecks(in rect: CGRect, context: CGContext) {
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.setFillColor(CGColor(gray: 0.85, alpha: 1))
        let side = 8.0
        context.saveGState()
        context.clip(to: rect)
        for row in 0...Int((rect.height / side).rounded(.up)) {
            for column in 0...Int((rect.width / side).rounded(.up)) where (row + column) % 2 == 1 {
                context.fill(CGRect(x: rect.minX + Double(column) * side, y: rect.minY + Double(row) * side, width: side, height: side))
            }
        }
        context.restoreGState()
    }
}

/// A picture under a frame of its place on the card, to choose the part that shows: drag the picture, or use the arrow keys;
/// pinch, turn the mouse wheel or press + and - to zoom.
final class PictureCropView: NSView {
    var image: CGImage? { didSet { if image !== oldValue { needsDisplay = true } } }
    var use = PictureUse(kind: .photo) { didSet { if use != oldValue { needsDisplay = true } } }
    var crop = Rect.unit { didSet { if crop != oldValue { needsDisplay = true } } }
    /// Told of every change made here.
    var onCrop: ((Rect) -> Void)?

    private var dragged: (from: CGPoint, crop: Rect)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var pictureSize: CGSize { CGSize(width: image?.width ?? 1, height: image?.height ?? 1) }
    private var aspect: Double { use.cropAspect(for: pictureSize) }
    var frameRect: CGRect { PictureFrame.rect(aspect: aspect, in: bounds.insetBy(dx: 28, dy: 28)) }

    /// Where the whole picture goes for the crop to fill the frame.
    private var pictureRect: CGRect {
        let frame = frameRect, width = frame.width / crop.width, height = frame.height / crop.height
        return CGRect(x: frame.minX - crop.x * width, y: frame.minY - crop.y * height, width: width, height: height)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Picture")
        setAccessibilityHelp("Drag the picture to choose the part that shows in the frame.")
        let moves: [(String, Double, Double)] = [("Show More of the Left", -0.05, 0), ("Show More of the Right", 0.05, 0),
                                                 ("Show More of the Top", 0, -0.05), ("Show More of the Bottom", 0, 0.05)]
        setAccessibilityCustomActions(moves.map { name, x, y in
            NSAccessibilityCustomAction(name: name) { [weak self] in
                self?.move(x: x, y: y)
                return true
            }
        })
        focusRingType = NSApp.isFullKeyboardAccessEnabled ? .default : .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        takeKeyboard()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        PictureFrame.stage.setFill()
        bounds.fill()
        guard let image else { return }
        let picture = pictureRect, frame = frameRect
        PictureFrame.drawChecks(in: picture.intersection(bounds), context: context)
        context.saveGState()
        context.interpolationQuality = dragged == nil ? .high : .medium
        context.translateBy(x: picture.minX, y: picture.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: picture.size))
        context.restoreGState()
        PictureFrame.draw(use, frame: frame, over: bounds, in: context)
    }

    override func drawFocusRingMask() { bounds.fill() }
    override var focusRingMaskBounds: NSRect { bounds }

    // MARK: Changing it

    private func set(_ crop: Rect) {
        guard image != nil, crop != self.crop else { return }
        self.crop = crop
        onCrop?(crop)
    }

    /// Moves the frame over the picture, by fractions of what it shows.
    private func move(x: Double, y: Double) { set(PhotoCrop.moved(crop, x: x * crop.width, y: y * crop.height)) }

    /// Zooms by a factor, keeping still what's under a point of the view (the frame's middle by default).
    private func zoom(by factor: Double, around point: CGPoint? = nil) {
        guard factor.isFinite, factor > 0 else { return }
        let frame = frameRect
        var anchor = CGPoint(x: 0.5, y: 0.5)
        if let point, frame.contains(point) { anchor = CGPoint(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height) }
        let current = PhotoCrop.zoom(of: crop, in: pictureSize, aspect: aspect)
        set(PhotoCrop.zoomed(crop, to: current * factor, anchor: anchor, in: pictureSize, aspect: aspect))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        dragged = (convert(event.locationInWindow, from: nil), crop)
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragged else { return }
        let point = convert(event.locationInWindow, from: nil), picture = pictureRect
        set(PhotoCrop.moved(dragged.crop, x: (dragged.from.x - point.x) / picture.width, y: (dragged.from.y - point.y) / picture.height))
    }

    override func mouseUp(with event: NSEvent) {
        dragged = nil
        NSCursor.openHand.set()
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) { zoom(by: 1 + event.magnification, around: convert(event.locationInWindow, from: nil)) }

    override func scrollWheel(with event: NSEvent) {
        // Two fingers on a trackpad move the picture; a mouse's wheel zooms it.
        if event.hasPreciseScrollingDeltas {
            let picture = pictureRect
            set(PhotoCrop.moved(crop, x: -event.scrollingDeltaX / picture.width, y: -event.scrollingDeltaY / picture.height))
        } else {
            zoom(by: pow(1.08, event.scrollingDeltaY), around: convert(event.locationInWindow, from: nil))
        }
    }

    override func keyDown(with event: NSEvent) {
        let step = event.modifierFlags.contains(.shift) ? 0.1 : 0.02
        switch event.specialKey {
        case .leftArrow: move(x: -step, y: 0)
        case .rightArrow: move(x: step, y: 0)
        case .upArrow: move(x: 0, y: -step)
        case .downArrow: move(x: 0, y: step)
        default:
            switch event.charactersIgnoringModifiers {
            case "+", "=": zoom(by: 1.1)
            case "-": zoom(by: 1 / 1.1)
            default: super.keyDown(with: event)
            }
        }
    }
}

/// `PictureCropView` in a sheet.
struct PictureCropper: NSViewRepresentable {
    let image: CGImage?
    let use: PictureUse
    @Binding var crop: Rect

    func makeNSView(context: Context) -> PictureCropView { PictureCropView(frame: .zero) }

    func updateNSView(_ view: PictureCropView, context: Context) {
        view.image = image
        view.use = use
        view.crop = crop
        view.onCrop = { crop = $0 }
    }
}

/// How far a crop is zoomed in.
struct PictureZoomSlider: View {
    let size: CGSize
    let use: PictureUse
    @Binding var crop: Rect

    var body: some View {
        let aspect = use.cropAspect(for: size), largest = log2(PhotoCrop.largestZoom(in: size, aspect: aspect))
        // Doubling the zoom is the same distance anywhere along the slider.
        let zoom = Binding(get: { log2(PhotoCrop.zoom(of: crop, in: size, aspect: aspect)) },
                           set: { crop = PhotoCrop.zoomed(crop, to: exp2($0), in: size, aspect: aspect) })
        HStack(spacing: 8) {
            Image(systemName: "minus.magnifyingglass").accessibilityHidden(true)
            Slider(value: zoom, in: 0...max(largest, 0.01)) { Text("Zoom") }
                .labelsHidden()
                .accessibilityValue("\(Int((exp2(zoom.wrappedValue) * 100).rounded())) percent")
            Image(systemName: "plus.magnifyingglass").accessibilityHidden(true)
        }
        .foregroundStyle(.secondary)
        .disabled(largest < 0.01)
        .help("Zoom the picture in its frame")
    }
}
