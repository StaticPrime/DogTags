import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// What's said before printing patterns that are too fine for the printer.
@Suite struct PatternAdviceTests {
    private typealias P = PatternProbe
    private let blue = RGBAColor(red: 0.2, green: 0.4, blue: 0.7)

    private func advice(_ patterns: [(String, PatternContent)], dots: Double = 300, channel: PrintChannel = .color, plan: CardPlan = CardProbe.color) -> [String] {
        var plan = plan
        plan.dotsPerInch = dots
        let layers = patterns.map { name, pattern in
            var layer = P.layer(pattern, CGRect(x: 5, y: 5, width: 70, height: 40), channel)
            layer.name = name
            return layer
        }
        let found = RenderProbe.design(layers).advice(for: CardProbe.printer(), plan: plan, turnsCards: false).filter { $0.kind == .tooFine }
        #expect(found.allSatisfy { $0.side == .front && $0.layer == layers.first?.id })
        return found.map(\.message)
    }

    @Test func newPatternsNeedNone() {
        for kind in PatternKind.allCases {
            #expect(advice([("New", PatternContent(kind: kind))]).isEmpty, "\(kind)")
            #expect(advice([("New", PatternContent(kind: kind))], dots: 600, channel: .resinBlack).isEmpty, "\(kind)")
        }
    }

    @Test func linesTooThinOrTooClose() {
        let needs = "is too fine for this printer to print whole. Lines have to be at least 0.24 pt thick, with gaps of 0.09 mm."
        for kind in P.lined {
            #expect(advice([("Lines", P.pattern(kind) { $0.lineWidth = 0.2 })]) == ["“Lines” \(needs)"], "\(kind)")
            #expect(advice([("Lines", P.pattern(kind) { ($0.lineWidth, $0.spacing) = (1, 0.4) })]) == ["“Lines” \(needs)"], "\(kind)")
            #expect(advice([("Lines", P.pattern(kind) { $0.lineWidth = 0.2 })], dots: 600).isEmpty, "\(kind)")
        }
        // What it asks for is enough.
        #expect(advice([("Lines", P.pattern(.ribbon) { ($0.lineWidth, $0.spacing) = (0.24, Units.millimeters(fromPoints: 0.24) + 0.09) })]).isEmpty)
        // Waves that swing far close up until they touch.
        #expect(advice([("Folds", P.pattern(.fineLines) { ($0.spacing, $0.depth) = (0.4, 1) })]).count == 1)
        #expect(advice([("Folds", P.pattern(.fineLines) { ($0.spacing, $0.depth) = (0.4, 0.2) })]).isEmpty)
        #expect(advice([("One", P.pattern(.rays) { $0.lineWidth = 0.1 }), ("Two", P.pattern(.frame) { $0.lineWidth = 0.1 })])
            == ["“One” and “Two” are too fine for this printer to print whole. Lines have to be at least 0.24 pt thick, with gaps of 0.09 mm."])
        #expect(advice([("Lines", P.pattern(.rays) { $0.lineWidth = 0.05 })], dots: 600)
            == ["“Lines” is too fine for this printer to print whole. Lines have to be at least 0.12 pt thick, with gaps of 0.05 mm."])
    }

    @Test func wordsTooSmallAndDotsTooFine() {
        let small = P.pattern(.words) { $0.spacing = 2 }
        #expect(advice([("Words", small)]) == ["“Words” is too small for this printer to print clearly. Rows of words have to be at least 2.8 mm apart."])
        #expect(advice([("Words", P.pattern(.words) { $0.spacing = 2.8 })]).isEmpty && advice([("Words", small)], dots: 600).isEmpty)
        #expect(advice([("Mark", P.pattern(.copyMark) { $0.lineWidth = 0.3 })]) == ["“Mark” has dots too fine for this printer. They have to be at least 0.48 pt wide, with gaps of 0.17 mm."])
        #expect(advice([("Mark", P.pattern(.copyMark) { $0.spacing = 0.3 })]).count == 1)
        #expect(advice([("Mark", P.pattern(.copyMark) { ($0.lineWidth, $0.spacing) = (0.48, 0.35) })]).isEmpty)
        // Different things together get the words that suit them all.
        #expect(advice([("Words", small), ("Rays", P.pattern(.rays) { $0.lineWidth = 0.1 })]) == ["“Words” and “Rays” are too fine for this printer to print clearly."])
    }

    /// Said once, with the rest, and only of colors that take more than one panel.
    @Test func colorsDontLandExactly() {
        let end = " Colors get softer edges too: their panels don’t land exactly on each other."
        let thin = PatternContent(kind: .rosette, ink: .solid(blue), lineWidth: 0.1), black = P.pattern(.rosette) { $0.lineWidth = 0.1 }
        #expect(advice([("Seal", thin), ("Other", thin)]).map { $0.hasSuffix(end) } == [true])
        #expect(advice([("Seal", black)]).map { $0.contains("Colors") } == [false])
        #expect(advice([("Seal", thin)], channel: .resinBlack).map { $0.contains("Colors") } == [false])
        #expect(advice([("Seal", thin)], plan: CardProbe.dyeBlack).map { $0.contains("Colors") } == [false])
    }

    @Test func whatIsntDrawnIsntTooFine() {
        #expect(advice([("None", P.pattern(.rays) { ($0.ink, $0.lineWidth) = (.none, 0.1) })]).isEmpty)
        #expect(advice([("None", P.pattern(.words) { ($0.string, $0.spacing) = (" ", 1) })]).isEmpty)
        #expect(advice([("None", P.pattern(.rays) { $0.lineWidth = 0 })]).isEmpty)
    }
}
