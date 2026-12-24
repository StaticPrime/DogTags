import CoreGraphics
import DogTagsKit
import SwiftUI

/// The page being laid out, as it will print. On the first sheet, clicking a place starts there; places before it are struck
/// out, as used up. The badges are drawn off the main thread, and the last picture stays until the next is ready.
struct SheetPreview: View {
    @Bindable var model: PrintSheetsModel
    @State private var picture: CGImage?
    @State private var hovered: Int?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geometry in
                let paper = model.sheet.paperSize
                let scale = max(min(geometry.size.width / max(paper.width, 1), geometry.size.height / max(paper.height, 1)), 0.01)
                let size = CGSize(width: paper.width * scale, height: paper.height * scale)
                page(scale: scale)
                    .frame(width: size.width, height: size.height)
                    .background(.white)
                    .border(Color(nsColor: .separatorColor))
                    .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                    .task(id: PictureKey(contents: model.pictureKey, pixels: scale * displayScale)) { await draw(pixelsPerMillimeter: scale * displayScale) }
            }
            pager
        }
    }

    private struct PictureKey: Hashable {
        var contents: AnyHashable
        var pixels: Double
    }

    private func page(scale: Double) -> some View {
        ZStack {
            if let picture { Image(decorative: picture, scale: displayScale).resizable().interpolation(.high) }
            Canvas { context, _ in drawPlaces(in: &context, scale: scale) }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case let .active(point) = phase { hovered = place(at: point, scale: scale) } else { hovered = nil }
        }
        // Like a button: it's the place pressed as long as it's let go of there, however long that takes. A tap gesture gives up
        // when the pointer moves a few points or the button is held for a second.
        .gesture(DragGesture(minimumDistance: 0).onEnded { press in
            if let place = place(at: press.startLocation, scale: scale), place == self.place(at: press.location, scale: scale) { model.startCell = place }
        })
        .help(model.showsFirstSheet ? "Click a place to start there" : "")
        .accessibilityElement()
        .accessibilityLabel("Preview. \(model.pageTitle). \(model.summary), starting at place \(model.start + 1) of \(model.sheet.capacity).")
    }

    private var side: SideKind {
        let pages = model.job.pages
        return pages.indices.contains(model.shownPage) ? pages[model.shownPage].side : .front
    }

    /// The place on the first sheet at a point of the preview.
    private func place(at point: CGPoint, scale: Double) -> Int? {
        guard model.showsFirstSheet, model.sheet.isUsable else { return nil }
        let point = CGPoint(x: point.x / scale, y: point.y / scale), layout = model.layout, side = side
        return (0..<model.sheet.capacity).first { layout.onPage(model.sheet.cellFrame($0), side: side).contains(point) }
    }

    private func drawPlaces(in context: inout GraphicsContext, scale: Double) {
        guard model.sheet.isUsable else { return }
        let layout = model.layout, side = side, isFirst = model.showsFirstSheet, start = model.start
        for cell in 0..<model.sheet.capacity {
            let frame = layout.onPage(model.sheet.cellFrame(cell), side: side)
            let rect = CGRect(x: frame.minX * scale, y: frame.minY * scale, width: frame.width * scale, height: frame.height * scale)
            let outline = Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 2)
            if isFirst, cell < start {
                context.fill(outline, with: .color(.gray.opacity(0.22)))
                var strokes = Path()
                strokes.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                strokes.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                context.stroke(strokes, with: .color(.gray.opacity(0.6)), lineWidth: 1)
            }
            context.stroke(outline, with: .color(.gray.opacity(0.55)), style: StrokeStyle(lineWidth: 0.75, dash: [3, 2]))
            if isFirst, cell == hovered { context.fill(outline, with: .color(.accentColor.opacity(0.18))) }
            if isFirst, cell == start { context.stroke(Path(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: 2), with: .color(.accentColor), lineWidth: 2) }
        }
    }

    private var pager: some View {
        let last = max(model.job.pages.count - 1, 0)
        return HStack(spacing: 6) {
            Button { model.pageIndex = model.shownPage - 1 } label: { Image(systemName: "chevron.left") }
                .disabled(model.shownPage <= 0).accessibilityLabel("Previous Page").help("Show the page before")
            Text(model.pageTitle).font(.callout).monospacedDigit().frame(minWidth: 150)
            Button { model.pageIndex = model.shownPage + 1 } label: { Image(systemName: "chevron.right") }
                .disabled(model.shownPage >= last).accessibilityLabel("Next Page").help("Show the next page")
        }
        .buttonStyle(.borderless)
    }

    private func draw(pixelsPerMillimeter: Double) async {
        let job = model.job
        guard job.pages.indices.contains(model.shownPage) else { return picture = nil }
        // While a slider or a stepper is still moving, only the last page asked for is drawn.
        try? await Task.sleep(for: .milliseconds(30))
        guard !Task.isCancelled, let image = await Self.picture(of: job.pages[model.shownPage], in: job, pixelsPerMillimeter: pixelsPerMillimeter),
              !Task.isCancelled else { return }
        picture = image
    }

    @concurrent nonisolated static func picture(of page: SheetLayout.Page, in job: SheetJob, pixelsPerMillimeter: Double) async -> CGImage? {
        let paper = job.layout.template.paperSize
        guard pixelsPerMillimeter.isFinite, pixelsPerMillimeter > 0, let wide = Int(exactly: (paper.width * pixelsPerMillimeter).rounded()),
              let high = Int(exactly: (paper.height * pixelsPerMillimeter).rounded()), (1...8_000).contains(wide), (1...8_000).contains(high),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: wide, height: high))
        context.translateBy(x: 0, y: CGFloat(high))
        context.scaleBy(x: CGFloat(wide) / paper.width, y: -CGFloat(high) / paper.height)
        var options = RenderOptions.print
        options.screenSizedPictures = true
        job.draw(page, in: context, options: options)
        return context.makeImage()
    }
}
