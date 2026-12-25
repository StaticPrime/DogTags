import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// What there is to say about microtext before it's printed: type the printer's dots are too coarse for, and text there's no room for.
@Suite struct MicrotextAdviceTests {
    private typealias P = CardProbe
    private let blue = RGBAColor(red: 0.1, green: 0.25, blue: 0.5)

    private func micro(_ string: String = "Ana Silva A-1042", path: MicrotextPath = .frame, size: Double = 3, color: RGBAColor = .black,
                       in frame: CGRect = CGRect(x: 10, y: 10, width: 40, height: 24), on channel: PrintChannel = .color) -> Layer {
        P.layer(.microtext(MicrotextContent(string: string, path: path, font: FontSpec.bold.withSize(size), color: color)), frame, channel)
    }

    private func advice(_ layers: [Layer], _ plan: CardPlan = P.color, dots: Double = 300) -> [PrintAdvice] {
        var plan = plan
        plan.dotsPerInch = dots
        return RenderProbe.design(layers).advice(for: P.printer(), plan: plan, turnsCards: true)
    }

    private func named(_ name: String, _ layer: Layer) -> Layer {
        var layer = layer
        layer.name = name
        return layer
    }

    @Test func microtextTooSmallForThePrinter() {
        // The usual 3 points are clear at 600 dots to the inch, and just about readable at 300.
        #expect(advice([micro(on: .resinBlack)], dots: 600).isEmpty && advice([micro(color: blue)], dots: 600).isEmpty)
        let resin = advice([named("Border", micro(on: .resinBlack))]), color = advice([named("Border", micro(color: blue))])
        #expect(resin.map(\.kind) == [.tooFine] && color.map(\.kind) == [.tooFine])
        #expect(resin.first?.message == "“Border” is about as small as this printer can print: a magnifier shows the words, but some letters blur or fill in. From 3.9 pt, microtext should be clear.")
        // Colors need more: their panels don't line up exactly.
        #expect(color.first?.message.hasSuffix("From 4.8 pt, microtext should be clear.") == true)
        #expect(advice([micro(size: 3.9, on: .resinBlack)]).isEmpty && !advice([micro(size: 3.8, on: .resinBlack)]).isEmpty)
        #expect(advice([micro(size: 4.8, color: blue)]).isEmpty && !advice([micro(size: 4.7, color: blue)]).isEmpty)

        let lost = advice([named("Border", micro(size: 2, on: .resinBlack)), named("Lines", micro(path: .lines, size: 2, on: .resinBlack)), micro(size: 3, on: .resinBlack)])
        #expect(lost.count == 2 && lost[0].message == "“Border” and “Lines” are too small for this printer to print so they can be read: even a magnifier shows little more than a line. From 3.9 pt, microtext should be clear.")
        // With no resin on the ribbon, or black set to print in color, black is made of colors too.
        #expect(advice([micro(size: 4, on: .resinBlack)]).isEmpty)
        #expect(advice([micro(size: 4, on: .resinBlack)], P.colorAlone).contains { $0.kind == .tooFine })
        #expect(advice([micro(size: 4, on: .resinBlack)], P.plan([.color, .resinBlack, .overlay], black: .color)).contains { $0.kind == .tooFine })
        #expect(!advice([micro(size: 4, color: blue)], P.resinAlone).contains { $0.kind == .tooFine })
        // Nothing to say of a printer whose dots aren't known.
        #expect(RenderProbe.design([micro(size: 1)]).advice(for: PrinterProfile(name: "Office"), choices: PrinterChoices()).isEmpty)
    }

    @Test func blackMicrotextLeftToTheColors() {
        #expect(advice([micro(size: 5)]).map(\.kind) == [.blackInColor])
    }

    @Test func microtextThatsCut() {
        let long = String(repeating: "Ana Silva ", count: 30)
        let found = advice([named("Border", micro(long, size: 5, on: .resinBlack))])
        #expect(found.map(\.kind) == [.microtextCut])
        #expect(found.first?.message == "“Border” is longer than its frame has room for, so the end is cut off.")
        let none = advice([named("Dot", micro(size: 5, in: CGRect(x: 10, y: 10, width: 1, height: 1), on: .resinBlack))])
        #expect(none.map(\.message) == ["“Dot” has no room for letters of its size, so nothing of it prints."])
        // Each person's is as long as what's in their record.
        #expect(advice([micro("{Full Name}" + long, size: 5, on: .resinBlack)]).isEmpty)
        #expect(advice([micro("  ", size: 2)]).isEmpty)
    }

    @Test func aBorderInTheBareEdge() {
        let card = CGRect(x: 0.5, y: 0.5, width: 84.6, height: 53), plan = P.plan([.color, .resinBlack, .overlay], margin: 1.5)
        #expect(advice([micro(size: 5, in: card, on: .resinBlack)], plan).map(\.kind) == [.inBareEdge])
        #expect(advice([micro(path: .lines, size: 5, in: card, on: .resinBlack)], plan).isEmpty)
    }
}
