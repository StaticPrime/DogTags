import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

struct TemplateTests {
    /// Every layer of a side, those in groups included.
    private func layers(of template: BadgeTemplate) -> [(side: SideKind, layer: Layer)] {
        template.design.sides.flatMap { side in template.design[side].allLayers.map { (side, $0) } }
    }

    @Test func idsAreUniqueAndFindTheirTemplates() {
        let ids = BadgeTemplates.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(Set(BadgeTemplates.all.map(\.name)).count == ids.count)
        for template in BadgeTemplates.all {
            #expect(BadgeTemplates.template(id: template.id)?.name == template.name)
        }
        #expect(BadgeTemplates.template(id: "no-such-template") == nil)
        #expect(Array(ids.prefix(2)) == [BadgeTemplates.blankLandscape.id, BadgeTemplates.blankPortrait.id])
        #expect(BadgeTemplates.all.count >= 10)
    }

    @Test func everyCategoryIsKnownAndUsed() {
        let used = Set(BadgeTemplates.all.map(\.category))
        #expect(used == Set(BadgeTemplates.categories))
        // Listed in category order.
        let order = BadgeTemplates.all.compactMap { BadgeTemplates.categories.firstIndex(of: $0.category) }
        #expect(order == order.sorted())
    }

    @Test(arguments: BadgeTemplates.all.map(\.id))
    func roundTripsThroughABadgeFile(_ id: String) throws {
        let template = try #require(BadgeTemplates.template(id: id))
        // No preview, so the test asks nothing of the font server.
        let contents = try BadgeFile.read(try BadgeFile.write(template.design, assets: template.assets, includesPreview: false))
        #expect(contents.design == template.design)
        #expect(contents.assets == template.assets)
        #expect(contents.missingAssets.isEmpty)
    }

    @Test(arguments: BadgeTemplates.all.map(\.id))
    func layersLieWithinTheCardAndItsBleed(_ id: String) throws {
        let template = try #require(BadgeTemplates.template(id: id))
        let design = template.design
        let card = design.bounds.insetBy(dx: -design.margins.bleed - 1e-9, dy: -design.margins.bleed - 1e-9)
        for (side, layer) in layers(of: template) {
            #expect(card.contains(layer.placement.boundingBox), "\(side.title): \(layer.name) at \(layer.placement.boundingBox)")
            #expect(layer.placement.width > 0 && layer.placement.height > 0, "\(layer.name)")
        }
    }

    @Test(arguments: BadgeTemplates.all.map(\.id))
    func textSitsWithinTheSafeMargin(_ id: String) throws {
        let template = try #require(BadgeTemplates.template(id: id))
        let design = template.design
        let safe = design.bounds.insetBy(dx: design.margins.safe - 1e-9, dy: design.margins.safe - 1e-9)
        for (side, layer) in layers(of: template) where layer.kind == .text {
            #expect(safe.contains(layer.placement.boundingBox), "\(side.title): \(layer.name) at \(layer.placement.boundingBox)")
        }
    }

    @Test(arguments: BadgeTemplates.all.map(\.id))
    func idNumbersArePureBlackOnTheResinPanel(_ id: String) throws {
        let template = try #require(BadgeTemplates.template(id: id))
        for (_, layer) in layers(of: template) {
            guard let text = layer.text, text.string.hasPrefix("ID ") else { continue }
            #expect(text.color.isPureBlack, "\(layer.name)")
            #expect(layer.channel == .resinBlack, "\(layer.name)")
        }
    }

    @Test(arguments: BadgeTemplates.all.map(\.id))
    func zonesHaveTheirPlaceOnTheCard(_ id: String) throws {
        let template = try #require(BadgeTemplates.template(id: id))
        let design = template.design
        for side in design.sides {
            for zone in design[side].zones {
                let rect = try #require(ZoneGeometry.rect(for: zone, in: design, side: side), "\(zone.kind.title)")
                #expect(design.bounds.contains(rect), "\(zone.kind.title) at \(rect)")
                // Standard zones go where the standard puts them; the others are placed by hand.
                #expect((zone.frame == nil) == zone.kind.isStandard)
            }
        }
    }

    @Test func templatesUsePlaceholdersAndHaveBacks() {
        let strings = BadgeTemplates.all.flatMap { template in
            layers(of: template).compactMap { $0.layer.text?.string }
        }
        #expect(strings.contains("Full Name"))
        #expect(strings.contains("Organization Name"))
        #expect(strings.contains("Job Title"))
        #expect(strings.contains("ID 000123"))
        #expect(strings.contains("Valid Through 12/2027"))
        // Some have backs: return notes, a magnetic stripe, signature panels.
        let backs = BadgeTemplates.all.compactMap(\.design.back)
        #expect(backs.count >= 4)
        #expect(backs.contains { $0.zones.contains { $0.kind == .magneticStripe } })
        #expect(backs.contains { $0.zones.contains { $0.kind == .signaturePanel } })
        #expect(backs.contains { $0.allLayers.contains { $0.text?.string.contains("If found, please return") == true } })
        // Each stock and orientation the brief calls for.
        let designs = BadgeTemplates.all.map(\.design)
        #expect(designs.contains { $0.stock == .eventBadge && $0.orientation == .landscape })
        #expect(designs.contains { $0.stock == .eventBadge && $0.orientation == .portrait })
        #expect(designs.contains { $0.stock == .cr80 && $0.orientation == .portrait && $0.front.layers.count > 1 })
    }

    @Test func bandsThatReachAnEdgeRunIntoTheBleed() throws {
        // A band touching an edge goes on past it, so a card printed a little off still has no white sliver.
        for template in BadgeTemplates.all {
            let design = template.design
            for (_, layer) in layers(of: template) where layer.shape?.kind == .rectangle && layer.placement.rotation == 0 {
                let frame = layer.placement.frame
                for (edge, card) in [(frame.minX, 0.0), (frame.minY, 0.0)] where abs(edge - card) < 0.01 {
                    Issue.record("\(template.name): \(layer.name) stops at the edge")
                }
                for (edge, card) in [(frame.maxX, design.size.width), (frame.maxY, design.size.height)] where abs(edge - card) < 0.01 {
                    Issue.record("\(template.name): \(layer.name) stops at the edge")
                }
            }
        }
    }
}
