import CoreGraphics
import DogTagsKit
import Foundation

/// What a picture of the printed card is of. While one is being made, the last stays up only if it's of the same: one of another
/// side, person, printer or panel never shows in its place.
nonisolated struct PreviewSubject: Equatable, Sendable {
    var side: SideKind
    /// The person on the card; nil for the design itself.
    var record: RecordID?
    /// Nil for the standard printer.
    var queue: String?
    var plan: CardPlan
    /// Where the printer leaves the clear coat out; nil for a maker's driver, which only says that it does.
    var bare: [CGRect]?
    /// The one panel shown; nil for the whole card.
    var panel: Panel?
    /// The text being typed on the card, which its editor shows.
    var omitted: LayerID?
    var card: CGSize
}

/// How finely a picture is made.
nonisolated enum PreviewDetail: Equatable, Sendable {
    /// For the screen, a pixel for each of its own: so many to the inch of the card.
    case screen(dotsPerInch: Double)
    /// The printer's own dots, for the canvas to draw as large as they're seen.
    case dots

    /// From how many pixels a printed dot takes on the screen the dots are drawn as they are.
    static let visibleDot = 2.5

    init(pixelsPerMillimeter: Double, plan: CardPlan) {
        let wanted = pixelsPerMillimeter * Units.millimetersPerInch
        self = wanted.isFinite && wanted > 0 && wanted < plan.dotsPerInch * Self.visibleDot ? .screen(dotsPerInch: wanted) : .dots
    }
}

/// A picture of the printed card, and what there is to say about the design on that printer.
nonisolated struct PreviewPicture: @unchecked Sendable {
    /// Later pictures have higher numbers.
    var number: Int
    var subject: PreviewSubject
    var detail: PreviewDetail
    /// Nil for a card of a size no picture can have.
    var image: CGImage?
    var advice: [PrintAdvice]
    /// How long it took to make.
    var seconds: Double
}

/// Everything a picture is made from, copied so it can be made away from the main thread.
nonisolated struct PreviewJob: Sendable {
    let number: Int
    let subject: PreviewSubject
    let detail: PreviewDetail
    /// The design as it's shown: merged with the person on the card.
    let design: BadgeDesign
    let assets: AssetStore
    let printer: PreviewPrinter

    func make() -> PreviewPicture {
        let start = ProcessInfo.processInfo.systemUptime
        return autoreleasepool {
            var shown = design
            if let omitted = subject.omitted { shown[subject.side].updateLayer(id: omitted) { $0.isHidden = true } }
            let image = picture(of: shown)
            return PreviewPicture(number: number, subject: subject, detail: detail, image: image, advice: printer.advice(for: design),
                                  seconds: ProcessInfo.processInfo.systemUptime - start)
        }
    }

    private func picture(of design: BadgeDesign) -> CGImage? {
        // DogTags' own drivers print into the bleed, and on dots of their own, as Print Directly does: so patterns of dots are the very same.
        let own = try? printer.profile.directDriver?.raster(for: design.size)
        func simulated(_ dotsPerInch: Double?) -> CGImage? {
            PrintSimulator.image(of: subject.side, in: design, assets: assets, plan: subject.plan, dotsPerInch: dotsPerInch, panel: subject.panel,
                                 raster: own, bleed: subject.plan.shapes == nil ? 0 : design.margins.bleed, bare: subject.bare)
        }
        guard case let .screen(wanted) = detail else { return simulated(nil) }
        let printed = subject.plan.dotsPerInch
        // Seen smaller than it prints, or just as large, the simulator sizes it.
        guard wanted > printed else { return simulated(wanted) }
        // A little larger, a dot is a pixel or two wide. Each made whole pixels wide, and that made to fit, keeps them all alike.
        guard let large = simulated(printed * (wanted / printed).rounded(.up)) else { return nil }
        let raster = CardRaster(card: design.size, dotsPerInch: wanted)
        guard raster.width > 0, raster.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: raster.width, height: raster.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return large }
        context.interpolationQuality = .high
        context.draw(large, in: CGRect(x: 0, y: 0, width: raster.width, height: raster.height))
        return context.makeImage() ?? large
    }
}

/// A picture being made on another thread, for the main one to pick up or wait a moment for.
nonisolated final class PreviewWork: @unchecked Sendable {
    let job: PreviewJob
    /// Guards `picture`.
    private let done = NSCondition()
    private var picture: PreviewPicture?

    init(_ job: PreviewJob) { self.job = job }

    func run() {
        let made = job.make()
        done.lock()
        picture = made
        done.broadcast()
        done.unlock()
    }

    /// The picture, waiting for it until `deadline` at the latest.
    func result(by deadline: Date = .distantPast) -> PreviewPicture? {
        done.lock()
        defer { done.unlock() }
        while picture == nil, done.wait(until: deadline) {}
        return picture
    }
}
