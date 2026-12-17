import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

struct ZoneGeometryTests {
    private func rect(_ kind: ZoneKind, _ stock: CardStock, _ orientation: Orientation, _ side: SideKind) throws -> CGRect {
        try #require(ZoneGeometry.standardRect(for: kind, stock: stock, orientation: orientation, side: side))
    }

    /// On a CR80 card.
    private func rect(_ kind: ZoneKind, _ orientation: Orientation, _ side: SideKind) throws -> CGRect {
        try rect(kind, .cr80, orientation, side)
    }

    private func expect(_ actual: CGRect, _ x: Double, _ y: Double, _ width: Double, _ height: Double,
                        sourceLocation: SourceLocation = #_sourceLocation) {
        let expected = CGRect(x: x, y: y, width: width, height: height)
        let close = [actual.minX - expected.minX, actual.minY - expected.minY, actual.width - expected.width,
                     actual.height - expected.height].allSatisfy { abs($0) < 1e-9 }
        #expect(close, "\(actual) isn't \(expected)", sourceLocation: sourceLocation)
    }

    // MARK: CR80

    @Test func magneticStripeRunsAlongTheTopOfTheBackInLandscape() throws {
        expect(try rect(.magneticStripe, .landscape, .back), 0, 0, 85.6, 15.82)
        expect(try rect(.magneticStripeTwoTrack, .landscape, .back), 0, 0, 85.6, 11.89)
        // Turning the card over left to right keeps the stripe's edge at the top.
        expect(try rect(.magneticStripe, .landscape, .front), 0, 0, 85.6, 15.82)
    }

    @Test func magneticStripeInPortraitFollowsTheTurn() throws {
        // The landscape top edge becomes the portrait right edge on the front, and the left edge on the back.
        expect(try rect(.magneticStripe, .portrait, .front), 53.98 - 15.82, 0, 15.82, 85.6)
        expect(try rect(.magneticStripe, .portrait, .back), 0, 0, 15.82, 85.6)
        expect(try rect(.magneticStripeTwoTrack, .portrait, .front), 53.98 - 11.89, 0, 11.89, 85.6)
        expect(try rect(.magneticStripeTwoTrack, .portrait, .back), 0, 0, 11.89, 85.6)
    }

    @Test func contactChipIsTheContactAreaGrownBySixteenthOfAnInch() throws {
        let margin = 1.5875
        let front = try rect(.contactChip, .landscape, .front)
        expect(front, 10.25 - margin, 19.23 - margin, 9.62 + 2 * margin, 9.32 + 2 * margin)
        // On the back it's behind the chip: mirrored left to right.
        expect(try rect(.contactChip, .landscape, .back), 85.6 - 19.87 - margin, 19.23 - margin, 9.62 + 2 * margin, 9.32 + 2 * margin)
    }

    @Test func contactChipInPortraitIsTheLandscapeChipTurnedClockwise() throws {
        let margin = 1.5875
        // Down from the top by its distance from the landscape left edge; in from the right by its distance from the
        // landscape top edge.
        expect(try rect(.contactChip, .portrait, .front), 53.98 - 28.55 - margin, 10.25 - margin, 9.32 + 2 * margin, 9.62 + 2 * margin)
        expect(try rect(.contactChip, .portrait, .back), 19.23 - margin, 10.25 - margin, 9.32 + 2 * margin, 9.62 + 2 * margin)
    }

    @Test func slotPunchIsCenteredOnTheTopEdgeAsShown() throws {
        for side in SideKind.allCases {
            expect(try rect(.slotPunch, .landscape, side), (85.6 - 12.7) / 2, 3.175, 12.7, 3.175)
            expect(try rect(.slotPunch, .portrait, side), (53.98 - 12.7) / 2, 3.175, 12.7, 3.175)
        }
    }

    // MARK: Every stock and side

    @Test func otherStocksKeepTheSameDistancesFromTheEdges() throws {
        let stock = CardStock.cr100
        let margin = 1.5875
        expect(try rect(.magneticStripe, stock, .landscape, .back), 0, 0, 98.5, 15.82)
        expect(try rect(.magneticStripe, stock, .portrait, .front), 67 - 15.82, 0, 15.82, 98.5)
        expect(try rect(.contactChip, stock, .landscape, .front), 10.25 - margin, 19.23 - margin, 9.62 + 2 * margin, 9.32 + 2 * margin)
        expect(try rect(.contactChip, stock, .landscape, .back), 98.5 - 19.87 - margin, 19.23 - margin, 9.62 + 2 * margin,
               9.32 + 2 * margin)
        expect(try rect(.contactChip, stock, .portrait, .front), 67 - 28.55 - margin, 10.25 - margin, 9.32 + 2 * margin,
               9.62 + 2 * margin)
        expect(try rect(.slotPunch, .eventBadge, .portrait, .front), (76.2 - 12.7) / 2, 3.175, 12.7, 3.175)
        expect(try rect(.slotPunch, .eventBadge, .landscape, .back), (101.6 - 12.7) / 2, 3.175, 12.7, 3.175)
    }

    @Test func zonesThatDontFitHaveNoPlace() {
        let tiny = CardStock.custom(width: 30, height: 14)
        for orientation in Orientation.allCases {
            for side in SideKind.allCases {
                #expect(ZoneGeometry.standardRect(for: .magneticStripe, stock: tiny, orientation: orientation, side: side) == nil)
                #expect(ZoneGeometry.standardRect(for: .magneticStripeTwoTrack, stock: tiny, orientation: orientation, side: side) != nil)
                #expect(ZoneGeometry.standardRect(for: .contactChip, stock: tiny, orientation: orientation, side: side) == nil)
            }
            // The 12.7 mm slot fits even the 14 mm top edge of the portrait card.
            #expect(ZoneGeometry.standardRect(for: .slotPunch, stock: tiny, orientation: orientation, side: .front) != nil)
        }
        let narrow = CardStock.custom(width: 30, height: 11)
        #expect(ZoneGeometry.standardRect(for: .slotPunch, stock: narrow, orientation: .portrait, side: .front) == nil)
        #expect(ZoneGeometry.standardRect(for: .magneticStripeTwoTrack, stock: narrow, orientation: .landscape, side: .back) == nil)
    }

    @Test func everyStandardZoneLiesOnTheCardAndMirrorsOnTheBack() throws {
        let standard = ZoneKind.allCases.filter(\.isStandard)
        for stock in CardStock.standard {
            for orientation in Orientation.allCases {
                let card = CGRect(origin: .zero, size: stock.size(in: orientation))
                for kind in standard {
                    let front = try rect(kind, stock, orientation, .front)
                    let back = try rect(kind, stock, orientation, .back)
                    #expect(card.insetBy(dx: -1e-9, dy: -1e-9).contains(front) && card.insetBy(dx: -1e-9, dy: -1e-9).contains(back))
                    // The back is the front turned over like a page.
                    expect(back, card.width - front.maxX, front.minY, front.width, front.height)
                }
                // As on real cards, the chip and the stripe never overlap.
                for side in SideKind.allCases {
                    let chip = try rect(.contactChip, stock, orientation, side)
                    #expect(!chip.intersects(try rect(.magneticStripe, stock, orientation, side)))
                }
            }
        }
    }

    @Test func portraitIsLandscapeTurnedAQuarterTurnClockwise() throws {
        // A point on the landscape front at (x, y) is at (height − y, x) on the portrait front.
        let landscape = try rect(.contactChip, .landscape, .front)
        let portrait = try rect(.contactChip, .portrait, .front)
        let turn = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 53.98, ty: 0)
        let turned = landscape.applying(turn)
        expect(portrait, turned.minX, turned.minY, turned.width, turned.height)
        // The landscape left edge becomes the portrait top edge.
        #expect(CGPoint(x: 0, y: 10).applying(turn).y == 0)
    }

    // MARK: Zones in a design

    @Test func zonesInADesignUseTheirFramesOrTheStandard() {
        var design = BadgeDesign.blank(orientation: .portrait)
        let signature = Zone(kind: .signaturePanel, frame: Rect(x: 5, y: 60, width: 40, height: 9))
        #expect(ZoneGeometry.rect(for: signature, in: design, side: .back) == CGRect(x: 5, y: 60, width: 40, height: 9))
        #expect(ZoneGeometry.rect(for: Zone(kind: .signaturePanel), in: design, side: .back) == nil)
        #expect(ZoneGeometry.rect(for: Zone(kind: .holoPatch), in: design, side: .front) == nil)
        let patch = Zone(kind: .holoPatch, frame: Rect(x: 30, y: 60, width: 15, height: 15))
        #expect(ZoneGeometry.rect(for: patch, in: design, side: .front) == CGRect(x: 30, y: 60, width: 15, height: 15))
        // A standard zone follows the design's stock and orientation.
        let stripe = Zone(kind: .magneticStripe)
        #expect(ZoneGeometry.rect(for: stripe, in: design, side: .back)
            == ZoneGeometry.standardRect(for: .magneticStripe, stock: .cr80, orientation: .portrait, side: .back))
        design.orientation = .landscape
        design.stock = .cr100
        #expect(ZoneGeometry.rect(for: stripe, in: design, side: .back)?.width == 98.5)
    }
}
