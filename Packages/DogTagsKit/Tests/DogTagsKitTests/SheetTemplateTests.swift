import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct SheetTemplateTests {
    static let letter = CGSize(width: 215.9, height: 279.4), a4 = CGSize(width: 210, height: 297)

    /// Every place on a sheet, by the contract's own words: `pitch` from one's edge to the next one's same edge.
    private func places(_ template: SheetTemplate) -> [CGRect] {
        (0..<template.rows).flatMap { row in
            (0..<template.columns).map { column in
                CGRect(x: template.left + Double(column) * template.pitchX, y: template.top + Double(row) * template.pitchY,
                       width: template.cellWidth, height: template.cellHeight)
            }
        }
    }

    private func expectSound(_ template: SheetTemplate) {
        let places = places(template), paper = CGRect(origin: .zero, size: template.paperSize)
        #expect(template.isUsable, "\(template.name)")
        #expect(places.count == template.capacity && !places.isEmpty)
        for (index, place) in places.enumerated() {
            #expect(paper.insetBy(dx: -0.001, dy: -0.001).contains(place), "\(template.name) runs off its paper")
            for other in places.dropFirst(index + 1) {
                let shared = place.intersection(other)
                #expect(shared.isNull || shared.width < 0.001 || shared.height < 0.001, "\(template.name) overlaps")
            }
        }
        // Sheets are centered on their paper.
        guard let last = places.last else { return }
        #expect(abs(template.paperWidth - last.maxX - template.left) < 0.011, "\(template.name) isn't centered across")
        #expect(abs(template.paperHeight - last.maxY - template.top) < 0.011, "\(template.name) isn't centered down")
    }

    @Test func standardSheetsAreSound() {
        #expect(!SheetTemplate.standard.isEmpty)
        for template in SheetTemplate.standard {
            expectSound(template)
            #expect(template.name.hasSuffix(", \(template.capacity) per Sheet"))
            #expect(!template.products.isEmpty)
            #expect([Self.letter, Self.a4].contains(template.paperSize))
        }
        #expect(Set(SheetTemplate.standard.map(\.name)).count == SheetTemplate.standard.count)
        let products = SheetTemplate.standard.flatMap(\.products)
        #expect(Set(products).count == products.count)
    }

    @Test func standardIDsNeverChange() {
        // The last sheet used is remembered by its id. Add new ones; don't change these.
        #expect(SheetTemplate.standard.map(\.id) == ["letter-badge-4x3", "letter-badge-3.5x2.25", "letter-sticker-3.375x2.333",
                                                     "letter-label-4x3.333", "letter-card-3.5x2", "a4-label-99x68"])
    }

    @Test func badgeAndCardSheetsHaveTheirMeasurements() throws {
        let badges = try #require(SheetTemplate.standard.first { $0.products.contains("5392") })
        #expect((badges.columns, badges.rows) == (2, 3))
        for (value, inches) in [(badges.cellWidth, 4.0), (badges.cellHeight, 3), (badges.left, 0.25), (badges.top, 1), (badges.pitchX, 4),
                                (badges.pitchY, 3), (badges.paperWidth, 8.5), (badges.paperHeight, 11)] {
            #expect(abs(value - inches * 25.4) < 1e-9)
        }
        let cards = try #require(SheetTemplate.standard.first { $0.products.contains("5371") })
        #expect((cards.columns, cards.rows) == (2, 5))
        for (value, inches) in [(cards.cellWidth, 3.5), (cards.cellHeight, 2), (cards.left, 0.75), (cards.top, 0.5)] {
            #expect(abs(value - inches * 25.4) < 1e-9)
        }
    }

    // MARK: Plain paper

    @Test func plainPaperHoldsAsManyCardsAsFit() {
        for stock in CardStock.standard {
            for orientation in Orientation.allCases {
                for paper in [Self.letter, Self.a4, CGSize(width: 297, height: 210)] {
                    let card = stock.size(in: orientation), spacing = 4.0, margin = 8.0
                    let template = SheetTemplate.filling(paper, paperName: "Test", cardSize: card, spacing: spacing, margin: margin)
                    expectSound(template)
                    #expect(template.left >= margin - 0.01 && template.top >= margin - 0.01)
                    #expect(abs(template.pitchX - template.cellWidth - spacing) < 1e-9 && abs(template.pitchY - template.cellHeight - spacing) < 1e-9)
                    // Counted one card at a time, both ways round.
                    func most(_ size: Double, _ room: Double) -> Int {
                        var count = 0
                        while Double(count + 1) * size + Double(count) * spacing <= room - margin * 2 + 0.001 { count += 1 }
                        return count
                    }
                    let upright = most(card.width, paper.width) * most(card.height, paper.height)
                    let turned = most(card.height, paper.width) * most(card.width, paper.height)
                    #expect(template.capacity == max(upright, turned), "\(stock.id) \(orientation)")
                    let layout = SheetLayout(template: template, cardSize: card)
                    #expect(layout.scale == 1)
                    #expect(layout.pages(count: 1, sides: [.front])[0].places[0].isTurned == (turned > upright))
                }
            }
        }
    }

    @Test func plainPaperIsNamedAndRememberedByItsSize() {
        let small = SheetTemplate.filling(Self.letter, paperName: "Letter", cardSize: CardStock.cr80.size(in: .landscape))
        let large = SheetTemplate.filling(Self.letter, paperName: "Letter", cardSize: CardStock.eventBadge.size(in: .portrait))
        let other = SheetTemplate.filling(Self.a4, paperName: "A4", cardSize: CardStock.cr80.size(in: .landscape))
        #expect(small.name == "Plain Letter Paper, 8 per Sheet")
        #expect(small.id == large.id && small.id != other.id)
        #expect(small.products.isEmpty)
    }

    @Test func aCardTooBigForThePaperIsShrunkToIt() {
        let card = CGSize(width: 400, height: 250)
        let template = SheetTemplate.filling(Self.letter, paperName: "Letter", cardSize: card)
        expectSound(template)
        #expect(template.capacity == 1)
        let layout = SheetLayout(template: template, cardSize: card)
        let place = layout.pages(count: 1, sides: [.front])[0].places[0]
        // Turned, it's 250 × 400 in a place 199.9 × 263.4.
        #expect(place.isTurned)
        #expect(abs(layout.scale - 263.4 / 400) < 1e-9)
    }

    // MARK: Bad numbers

    static let badNumbers: [Double] = [.nan, .infinity, -.infinity, 0, -1, 1e-300, 1e300, .greatestFiniteMagnitude, .leastNonzeroMagnitude]

    @Test func badNumbersGiveNoSheetOrASoundOne() {
        let good = CGSize(width: 85.6, height: 53.98)
        for bad in Self.badNumbers {
            for other in Self.badNumbers + [100] {
                let sheets = [
                    SheetTemplate.filling(CGSize(width: bad, height: other), paperName: "Bad", cardSize: good),
                    SheetTemplate.filling(Self.letter, paperName: "Bad", cardSize: CGSize(width: bad, height: other)),
                    SheetTemplate.filling(Self.letter, paperName: "Bad", cardSize: good, spacing: bad, margin: other),
                ]
                for sheet in sheets {
                    #expect(sheet.capacity <= SheetTemplate.mostAcross * SheetTemplate.mostAcross)
                    let layout = SheetLayout(template: sheet, cardSize: good)
                    for place in layout.pages(count: 3, sides: [.front, .back]).flatMap(\.places) {
                        let isFinite = [place.frame.minX, place.frame.minY, place.frame.maxX, place.frame.maxY].allSatisfy(\.isFinite)
                        #expect(isFinite)
                    }
                }
            }
        }
        // Spacing and margins that aren't lengths count as none.
        #expect(SheetTemplate.filling(Self.letter, paperName: "Letter", cardSize: good, spacing: .nan, margin: .nan).capacity == 10)
        // Margins with nothing between them are left out.
        #expect(SheetTemplate.filling(Self.letter, paperName: "Letter", cardSize: good, margin: 150).capacity > 0)
    }

    @Test func countsThatOverflowDoNotTrap() {
        var template = SheetTemplate.standard[0]
        template.columns = .max
        template.rows = .max
        #expect(template.capacity == .max && !template.isUsable)
        template.columns = .min
        #expect(template.capacity == 0 && !template.isUsable)
    }
}
