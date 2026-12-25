import AppKit
import DogTagsKit

/// The overlays' colors: each has to show over any artwork, on a light or a dark canvas.
enum OverlayColor {
    static let safeArea = NSColor.systemGreen
    static let bleed = NSColor.systemRed
    static let zone = NSColor.systemOrange
    static let guide = NSColor.systemCyan
    /// The words on a zone's or a guide's tag, which is filled with its color: dark, to read on those bright colors.
    static let tagText = NSColor.black.withAlphaComponent(0.85)
}

extension CardCanvasView {
    /// What's drawn over the card to design by: zones, the bleed, the safe area and guides, as View ▸ Show… says, and
    /// the light while pictures are dragged over the canvas. None of it prints: only the canvas draws it.
    func drawOverlays(in context: CGContext) {
        let overlays = controller.state.overlays
        context.saveGState()
        defer { context.restoreGState() }
        context.saveGState()
        if light.isDark { context.setAlpha(DarkRoom.overlayStrength) }
        if overlays.showsZones { drawZones(in: context) }
        if overlays.showsBleed { drawBleed(in: context) }
        if overlays.showsSafeArea { drawSafeArea(in: context) }
        context.restoreGState()
        drawGuides(in: context, showing: overlays.showsGuides)
        drawDropTarget(in: context)
    }

    /// The card's outline, with its stock's rounded corners, grown by `outset` view points (or shrunk, if negative).
    private func overlayCardOutline(outset: CGFloat) -> CGPath {
        let rect = cardRect.insetBy(dx: -outset, dy: -outset)
        let radius = min(max(design.stock.cornerRadius * scale + outset, 0), rect.width / 2, rect.height / 2)
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    /// The card's outline grown by `outset` view points (or shrunk), moved to where a line a point wide along it covers
    /// whole device pixels: sharp, where it would otherwise be smeared over two.
    func overlayCardLine(outset: CGFloat) -> CGRect {
        let rect = cardRect.insetBy(dx: -outset, dy: -outset)
        return backingAlignedRect(rect.insetBy(dx: -0.5, dy: -0.5), options: .alignAllEdgesNearest).insetBy(dx: 0.5, dy: 0.5)
    }

    /// `line` (from `overlayCardLine`) with the card's corners, rounded as its stock's are, grown by `outset`.
    private func overlayCardLinePath(_ line: CGRect, outset: CGFloat) -> CGPath {
        let radius = max(min(design.stock.cornerRadius * scale + outset, line.width / 2, line.height / 2), 0)
        return CGPath(roundedRect: line, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    // MARK: Safe area and bleed

    /// A dashed line `margins.safe` inside the card's edge.
    private func drawSafeArea(in context: CGContext) {
        let inset = design.margins.safe * scale
        guard inset > 0, cardRect.width > inset * 2, cardRect.height > inset * 2 else { return }
        let line = overlayCardLine(outset: -inset)
        guard line.width > 0, line.height > 0 else { return }
        context.saveGState()
        context.addPath(overlayCardLinePath(line, outset: -inset))
        context.setStrokeColor(OverlayColor.safeArea.cgColor)
        context.setLineWidth(1)
        context.setLineDash(phase: 0, lengths: [4, 3])
        context.strokePath()
        context.restoreGState()
    }

    /// A line `margins.bleed` outside the card's edge, where edge-to-edge artwork should reach.
    private func drawBleed(in context: CGContext) {
        let outset = design.margins.bleed * scale
        guard outset > 0 else { return }
        let line = overlayCardLine(outset: outset)
        guard line.width > 0, line.height > 0 else { return }
        context.saveGState()
        context.addPath(overlayCardLinePath(line, outset: outset))
        context.setStrokeColor(OverlayColor.bleed.cgColor)
        context.setLineWidth(1)
        context.strokePath()
        context.restoreGState()
    }

    // MARK: Zones

    /// The side's zones (the magnetic stripe, the chip, the slot punch…), hatched, each with a small label.
    private func drawZones(in context: CGContext) {
        let side = controller.currentSide
        let zones = controller.side.zones
        guard !zones.isEmpty else { return }
        context.saveGState()
        context.addPath(overlayCardOutline(outset: 0))
        context.clip()
        for zone in zones {
            guard let rect = ZoneGeometry.rect(for: zone, in: design, side: side) else { continue }
            // Only what's on the card shows, so the hatching goes no further (a zone placed by hand in a damaged file
            // can reach any distance, and hatching all of it would never end).
            let frame = viewRect(fromCard: rect).intersection(cardRect.insetBy(dx: -2, dy: -2))
            guard !frame.isNull, frame.width.isFinite, frame.height.isFinite, frame.width > 0, frame.height > 0 else { continue }
            context.saveGState()
            context.setFillColor(OverlayColor.zone.withAlphaComponent(0.12).cgColor)
            context.fill(frame)
            context.clip(to: frame)
            // Hatching on a grid of its own, so neighboring zones line up.
            let spacing: CGFloat = 7
            var x = ((frame.minX - frame.height) / spacing).rounded(.down) * spacing
            while x < frame.maxX {
                context.move(to: CGPoint(x: x, y: frame.maxY))
                context.addLine(to: CGPoint(x: x + frame.height, y: frame.minY))
                x += spacing
            }
            context.setStrokeColor(OverlayColor.zone.withAlphaComponent(0.4).cgColor)
            context.setLineWidth(1)
            context.strokePath()
            context.restoreGState()
            context.setStrokeColor(OverlayColor.zone.withAlphaComponent(0.85).cgColor)
            context.setLineWidth(1)
            context.stroke(frame.insetBy(dx: 0.5, dy: 0.5))
            drawZoneLabel(zone.kind.title, for: frame)
        }
        context.restoreGState()
    }

    /// A zone's name on a small tag inside its top-left corner, when it fits there. (Outside the zone, it would cover
    /// the artwork beside it.)
    private func drawZoneLabel(_ title: String, for frame: CGRect) {
        let text = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 9, weight: .semibold),
            .foregroundColor: OverlayColor.tagText,
        ])
        guard let tag = Self.zoneTagRect(textSize: text.size(), in: frame) else { return }
        OverlayColor.zone.setFill()
        NSBezierPath(roundedRect: tag, xRadius: tag.height / 2, yRadius: tag.height / 2).fill()
        text.draw(at: CGPoint(x: tag.minX + 4, y: tag.minY + 1))
    }

    /// Where a zone's tag goes for words `textSize` big: inside the zone's top-left corner, or nowhere when the zone is
    /// too small to hold it.
    static func zoneTagRect(textSize: CGSize, in frame: CGRect) -> CGRect? {
        let tag = CGRect(x: frame.minX + 3, y: frame.minY + 3, width: (textSize.width + 8).rounded(.up), height: (textSize.height + 2).rounded(.up))
        guard tag.maxX <= frame.maxX - 3, tag.maxY <= frame.maxY - 3 else { return nil }
        return tag
    }

    // MARK: Guides

    /// Thin cyan lines across the whole canvas, and the guide being dragged (shown even when guides are hidden).
    private func drawGuides(in context: CGContext, showing: Bool) {
        let drag = chrome.draggedGuide
        context.saveGState()
        if showing {
            context.setFillColor(OverlayColor.guide.withAlphaComponent(light.isDark ? DarkRoom.overlayStrength : 1).cgColor)
            for guide in design.guides where guide.id != drag?.guide.id {
                context.fill(guideLine(guide))
            }
        }
        context.setFillColor(OverlayColor.guide.cgColor)
        if let drag {
            let line = guideLine(drag.guide)
            if drag.removes {
                // Let go here, and it's gone.
                context.setStrokeColor(OverlayColor.guide.withAlphaComponent(0.7).cgColor)
                context.setLineWidth(1)
                context.setLineDash(phase: 0, lengths: [4, 4])
                context.move(to: CGPoint(x: drag.guide.axis == .vertical ? line.midX : line.minX, y: drag.guide.axis == .vertical ? line.minY : line.midY))
                context.addLine(to: CGPoint(x: drag.guide.axis == .vertical ? line.midX : line.maxX, y: drag.guide.axis == .vertical ? line.maxY : line.midY))
                context.strokePath()
            } else {
                context.fill(line)
                drawGuideLabel(drag.guide)
            }
        }
        context.restoreGState()
    }

    /// A guide's line across the whole canvas, as a thin rectangle on whole device pixels.
    private func guideLine(_ guide: Guide) -> CGRect {
        let position = guideViewPosition(guide)
        let rect = guide.axis == .vertical ? CGRect(x: position - 0.5, y: bounds.minY, width: 1, height: bounds.height)
            : CGRect(x: bounds.minX, y: position - 0.5, width: bounds.width, height: 1)
        return backingAlignedRect(rect, options: .alignAllEdgesNearest)
    }

    /// Where a guide being dragged is, in the window's units, beside it at the top or left of what's visible.
    private func drawGuideLabel(_ guide: Guide) {
        let text = NSAttributedString(string: controller.state.units.format(guide.position), attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: OverlayColor.tagText,
        ])
        let size = text.size()
        let visible = visibleRect, position = guideViewPosition(guide)
        let origin = guide.axis == .vertical ? CGPoint(x: position + 5, y: visible.minY + 6) : CGPoint(x: visible.minX + 6, y: position + 5)
        let tag = CGRect(origin: origin, size: CGSize(width: (size.width + 10).rounded(.up), height: (size.height + 3).rounded(.up)))
        OverlayColor.guide.setFill()
        NSBezierPath(roundedRect: tag, xRadius: tag.height / 2, yRadius: tag.height / 2).fill()
        text.draw(at: CGPoint(x: tag.minX + 5, y: tag.minY + 1.5))
    }

    // MARK: Dropping

    /// The card, or the image layer whose picture would be replaced, lit up while pictures are dragged over it.
    private func drawDropTarget(in context: CGContext) {
        guard let target = chrome.dropTarget else { return }
        let accent = NSColor.controlAccentColor
        context.saveGState()
        switch target {
        case .card:
            context.addPath(overlayCardOutline(outset: 0))
            context.setFillColor(accent.withAlphaComponent(0.08).cgColor)
            context.fillPath()
            context.addPath(overlayCardOutline(outset: 4))
            context.setStrokeColor(accent.cgColor)
            context.setLineWidth(3)
            context.strokePath()
        case let .replacing(id):
            guard let layer = controller.side.layer(id: id) else { break }
            context.addLines(between: layer.placement.corners.map(viewPoint(fromCard:)))
            context.closePath()
            context.setFillColor(accent.withAlphaComponent(0.18).cgColor)
            context.setStrokeColor(accent.cgColor)
            context.setLineWidth(3)
            context.drawPath(using: .fillStroke)
        }
        context.restoreGState()
    }
}
