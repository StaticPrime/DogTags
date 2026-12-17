import AppKit
import DogTagsKit

/// A ruler along the top or left of the canvas, in the window's units (millimeters or inches), counting from the
/// card's top-left corner and following the zoom and scrolling. A line across it marks where the pointer is. Dragging
/// out of it makes a guide.
final class CanvasRulerView: NSRulerView {
    private weak var canvas: CardCanvasView?

    /// The ruler's width (vertical) or height (horizontal), in points.
    static let thickness: CGFloat = 18

    init(scrollView: NSScrollView, orientation: NSRulerView.Orientation, canvas: CardCanvasView) {
        self.canvas = canvas
        super.init(scrollView: scrollView, orientation: orientation)
        clientView = canvas
        ruleThickness = Self.thickness
        reservedThicknessForMarkers = 0
        reservedThicknessForAccessoryView = 0
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var isHorizontal: Bool { orientation == .horizontalRuler }

    // MARK: Drawing

    override var isOpaque: Bool { true }

    /// A solid ruler (the rulers float over the canvas's edges, which mustn't show through), with a line along the
    /// canvas.
    override func draw(_ dirtyRect: NSRect) {
        // The rect asked for can reach past the ruler, which doesn't clip to its bounds.
        let dirty = dirtyRect.intersection(bounds)
        guard !dirty.isEmpty else { return }
        NSColor.windowBackgroundColor.setFill()
        dirty.fill()
        let rule = ruleArea
        let area = dirty.intersection(rule)
        if !area.isEmpty {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: rule).addClip()
            drawHashMarksAndLabels(in: area)
            NSGraphicsContext.restoreGraphicsState()
        }
        if let mark = pointerMark(at: pointer)?.intersection(rule).intersection(dirty), !mark.isEmpty {
            NSColor.controlAccentColor.setFill()
            mark.fill()
        }
        NSColor.separatorColor.setFill()
        let line = isHorizontal ? NSRect(x: bounds.minX, y: bounds.maxY - 1, width: bounds.width, height: 1)
            : NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height)
        line.intersection(dirty).fill()
    }

    /// Where the marks go: the ruler past the corner where the rulers meet, which neither one counts.
    private var ruleArea: NSRect {
        let corner = CanvasRulerView.thickness
        return isHorizontal ? NSRect(x: corner, y: bounds.minY, width: max(bounds.width - corner, 0), height: bounds.height)
            : NSRect(x: bounds.minX, y: corner, width: bounds.width, height: max(bounds.height - corner, 0))
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let canvas, let context = NSGraphicsContext.current?.cgContext else { return }
        let units = canvas.controller.state.units
        // Where the card's corner, and a millimeter on from it, fall along this ruler (both rulers are flipped).
        let zero = convert(canvas.viewPoint(fromCard: .zero), from: canvas)
        let one = convert(canvas.viewPoint(fromCard: CGPoint(x: 1, y: 1)), from: canvas)
        let origin = isHorizontal ? zero.x : zero.y
        let perMillimeter = isHorizontal ? one.x - zero.x : one.y - zero.y
        guard abs(perMillimeter) > 0.001 else { return }
        let perUnit = perMillimeter * units.millimeters(from: 1)
        let marks = Self.marks(pointsPerUnit: abs(perUnit), units: units)
        let tick = marks.step / Double(marks.divisions)

        // The card's extent, lighter, so the ruler shows where the card is.
        let size = canvas.design.size
        let start = origin, end = origin + (isHorizontal ? size.width : size.height) * perMillimeter
        let band = isHorizontal ? NSRect(x: min(start, end), y: bounds.minY, width: abs(end - start), height: bounds.height)
            : NSRect(x: bounds.minX, y: min(start, end), width: bounds.width, height: abs(end - start))
        context.setFillColor(NSColor.textBackgroundColor.withAlphaComponent(0.55).cgColor)
        context.fill(band.intersection(rect))

        // The values on show.
        let low = isHorizontal ? rect.minX : rect.minY, high = isHorizontal ? rect.maxX : rect.maxY
        guard let marksShown = Self.markIndexes(from: (low - origin) / perUnit, to: (high - origin) / perUnit, tick: tick) else { return }
        let first = marksShown.lowerBound, last = marksShown.upperBound

        let thickness = isHorizontal ? bounds.height : bounds.width
        let edge = isHorizontal ? bounds.maxY : bounds.maxX
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let half = marks.divisions % 2 == 0 ? marks.divisions / 2 : 0
        let rule = ruleArea
        let ruleSpan = isHorizontal ? rule.minX...max(rule.maxX, rule.minX) : rule.minY...max(rule.maxY, rule.minY)
        context.setFillColor(NSColor.tertiaryLabelColor.cgColor)
        for index in first...last {
            let position = origin + Double(index) * tick * perUnit
            let labeled = index % marks.divisions == 0
            let length = labeled ? thickness : half > 0 && index % half == 0 ? thickness * 0.4 : thickness * 0.22
            let line = isHorizontal ? NSRect(x: position - 0.5, y: edge - length, width: 1, height: length)
                : NSRect(x: edge - length, y: position - 0.5, width: length, height: 1)
            context.fill(backingAlignedRect(line, options: .alignAllEdgesNearest))
            guard labeled else { continue }
            let label = NSAttributedString(string: Self.label(Double(index) * tick), attributes: attributes)
            // A label the corner or the ruler's end would cut into is left out: "−10" mustn't read "10".
            guard Self.labelFits(from: position + 2.5, length: label.size().width, in: ruleSpan) else { continue }
            if isHorizontal {
                label.draw(at: NSPoint(x: position + 2.5, y: bounds.minY + 1))
            } else {
                // Turned a quarter clockwise, reading down from the mark.
                NSGraphicsContext.saveGraphicsState()
                let turn = NSAffineTransform()
                turn.translateX(by: bounds.minX + 1 + label.size().height, yBy: position + 2.5)
                turn.rotate(byDegrees: 90)
                turn.concat()
                label.draw(at: .zero)
                NSGraphicsContext.restoreGraphicsState()
            }
        }
    }

    /// Whether a label running `length` points along the ruler from `start` is all within `span`.
    static func labelFits(from start: CGFloat, length: CGFloat, in span: ClosedRange<CGFloat>) -> Bool {
        start >= span.lowerBound && start + length <= span.upperBound
    }

    /// Which marks, counted in ticks from the card's corner, fall between two values in the ruler's units (with one
    /// more at each end). Nil when there would be too many to draw, or the values are out of reach: a card or scroll
    /// position from a damaged file.
    static func markIndexes(from a: Double, to b: Double, tick: Double) -> ClosedRange<Int>? {
        let first = (min(a, b) / tick).rounded(.down) - 1, last = (max(a, b) / tick).rounded(.up) + 1
        guard first.isFinite, last.isFinite, abs(first) < 1e12, abs(last) < 1e12, last >= first, last - first < 20_000 else { return nil }
        return Int(first)...Int(last)
    }

    /// The spacing of the labeled marks, in the ruler's units, and how many smaller marks split each gap: as fine as
    /// the zoom leaves room for.
    static func marks(pointsPerUnit: CGFloat, units: LengthUnit) -> (step: Double, divisions: Int) {
        // Inch labels such as "0.25" run longer than millimeter ones, so they get a little more room.
        let labelRoom: CGFloat = units == .inches ? 60 : 44, markRoom: CGFloat = 5
        let steps: [Double] = units == .millimeters ? [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000]
            : [0.125, 0.25, 0.5, 1, 2, 4, 8, 16, 32]
        let step = steps.first { $0 * pointsPerUnit >= labelRoom } ?? steps[steps.count - 1]
        let choices: [Int]
        if units == .inches {
            // Inch marks go no finer than a thirty-second of an inch.
            choices = [16, 8, 4, 2].filter { step / Double($0) >= 1.0 / 32 - 1e-9 }
        } else {
            switch Int((step / pow(10, log10(step).rounded(.down))).rounded()) {
            case 1: choices = [10, 5, 2]
            case 2: choices = [10, 4, 2]
            default: choices = [5]
            }
        }
        let divisions = choices.first { step / Double($0) * pointsPerUnit >= markRoom } ?? 1
        return (step, divisions)
    }

    /// "12", "−5", "0.25".
    static func label(_ value: Double) -> String {
        let rounded = (value * 1000).rounded() / 1000
        var text = String(format: "%.3f", abs(rounded))
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return rounded < 0 && text != "0" ? "−" + text : text
    }

    // MARK: The pointer

    /// Where the pointer is on the card, in millimeters, marked across the ruler; nil when it isn't over the canvas.
    var pointer: CGPoint? {
        didSet {
            guard pointer != oldValue else { return }
            for mark in [pointerMark(at: oldValue), pointerMark(at: pointer)] {
                if let mark { setNeedsDisplay(isHorizontal ? mark.insetBy(dx: -1, dy: 0) : mark.insetBy(dx: 0, dy: -1)) }
            }
        }
    }

    /// The line across the ruler that marks a point on the card, in the ruler's coordinates, kept off the line along
    /// the canvas.
    private func pointerMark(at point: CGPoint?) -> NSRect? {
        guard let point, let canvas else { return nil }
        let at = convert(canvas.viewPoint(fromCard: point), from: canvas)
        let position = isHorizontal ? at.x : at.y
        guard position.isFinite, abs(position) < 1e7 else { return nil }
        let line = isHorizontal ? NSRect(x: position - 0.5, y: bounds.minY, width: 1, height: max(bounds.height - 1, 0))
            : NSRect(x: bounds.minX, y: position - 0.5, width: max(bounds.width - 1, 0), height: 1)
        return backingAlignedRect(line, options: .alignAllEdgesNearest)
    }

    // MARK: Making guides

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        // The corner where the rulers meet makes no guide.
        guard (isHorizontal ? point.x : point.y) >= Self.thickness else { return }
        canvas?.dragNewGuide(isHorizontal ? .horizontal : .vertical, with: event)
    }
}
