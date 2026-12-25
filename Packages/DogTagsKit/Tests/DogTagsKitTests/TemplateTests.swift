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

    /// The templates with something on them.
    private var designed: [BadgeTemplate] { BadgeTemplates.all.filter { !$0.design.front.layers.isEmpty } }

    @Test func templatesAreReadyForRecords() throws {
        #expect(designed.count == BadgeTemplates.all.count - 2)
        for template in designed {
            let design = template.design, fields = design.data.fields
            #expect(design.data.field(named: "Full Name") != nil && design.data.records.isEmpty, "\(template.name)")
            #expect(Set(fields.map { BadgeData.key(for: $0.name) }).count == fields.count, "\(template.name)")
            // Every field is on the card, and everything in braces is a field.
            #expect(design.usedFields == fields, "\(template.name): \(design.usedFields.map(\.name))")
            for (side, layer) in layers(of: template) {
                for token in FieldTokens.tokens(in: layer.content.words ?? "") {
                    #expect(design.data.field(named: token.name) != nil, "\(template.name), \(side.title): {\(token.name)}")
                }
                if let placeholder = layer.placeholder {
                    #expect(placeholder.field.flatMap(design.data.field(id:))?.kind == .picture, "\(template.name): \(layer.name)")
                }
            }
        }
        let names = Set(designed.flatMap { $0.design.data.fields.map(\.name) })
        #expect(names.isSuperset(of: ["Full Name", "Job Title", "ID Number", "Expires", "Photo"]))
        #expect(designed.filter { $0.design.front.allLayers.contains { $0.kind == .placeholder } }.count == 6)
    }

    @Test func peopleFitTheTemplates() throws {
        for template in designed {
            var data = template.design.data
            var record = data.makeRecord()
            for field in data.fields where field.kind == .text { record[field.id] = "Alexandra Montgomery-Whitfield" }
            for field in data.fields where field.kind == .date { record[field.id] = "2027-09-30" }
            for field in data.fields where field.kind == .picture { record.pictures[field.id] = RecordSamples.picture() }
            let problems = template.design.problems(for: record, context: RecordSamples.context())
            #expect(problems.isEmpty, "\(template.name): \(problems.map(\.message))")
            let merged = template.design.merged(with: record, context: RecordSamples.context())
            let texts = merged.sides.flatMap { merged[$0].allLayers }.compactMap { $0.text?.string }
            #expect(!texts.contains { $0.contains("{") } && !merged.front.allLayers.contains { $0.kind == .placeholder })
        }
    }

    @Test func previewsLookFinished() throws {
        let strings = designed.flatMap { template in
            let preview = template.preview
            return preview.sides.flatMap { preview[$0].allLayers }.compactMap { $0.text?.string }
        }
        #expect(!strings.contains { $0.contains("{") })
        #expect(strings.contains("Full Name") && strings.contains("Job Title") && strings.contains("ID 000001"))
        // "Valid Through 12/2028", whatever the day.
        #expect(strings.contains { $0.wholeMatch(of: /Valid Through \d\d\/\d{4}/) != nil })
    }

    @Test func templatesHaveWordingToReplaceAndBacks() {
        let strings = BadgeTemplates.all.flatMap { template in
            layers(of: template).compactMap { $0.layer.text?.string }
        }
        #expect(strings.contains("Organization Name"))
        #expect(strings.contains("ID {ID Number}"))
        #expect(strings.contains("Valid Through {Expires}"))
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

    /// Some show what the security layers are for. Nobody's key can be in a template, so no code is signed, or looks as if it were.
    @Test func securityLayersArePutToUse() throws {
        let all = designed.flatMap { layers(of: $0).map(\.layer) }
        #expect(Set(all.compactMap(\.pattern?.kind)).isSuperset(of: [.fineLines, .rosette, .ribbon, .frame, .rays, .words, .copyMark]))
        #expect(all.contains { $0.placeholder?.look.isPlain == false })
        #expect(all.contains { if case .iridescent? = $0.shape?.fill { true } else { false } })
        #expect(all.compactMap(\.barcode).count >= 4 && all.allSatisfy { $0.barcode?.signing == nil })
        for layer in all {
            // Panels only some printers have would leave most people with warnings, and an empty place.
            #expect(layer.channel == .color || layer.channel == .resinBlack, "\(layer.name)")
            guard let microtext = layer.microtext else { continue }
            var filled = microtext
            filled.string = "Alexandra Montgomery-Whitfield 000001"
            let fit = CardRenderer.microtextFit(of: filled, width: layer.placement.width, height: layer.placement.height)
            #expect(!fit.isCut && fit.repeats >= 1, "\(layer.name)")
        }
    }

    /// Nothing in them is too fine for an ordinary card printer, once a person's details are in.
    @Test func templatesPrintAt300DotsAnInch() throws {
        var plan = CardProbe.color
        plan.dotsPerInch = 300
        for template in designed {
            var data = template.design.data
            let record = data.makeRecord()
            let advice = template.design.merged(with: record).advice(for: CardProbe.printer(), plan: plan, turnsCards: true)
            #expect(!advice.contains { $0.kind == .tooFine || $0.kind == .microtextCut }, "\(template.name): \(advice.map(\.message))")
            for side in template.design.sides {
                for layer in template.design.merged(with: record)[side].allLayers {
                    guard let barcode = layer.barcode else { continue }
                    let fineness = try barcode.fineness(in: CGSize(width: layer.placement.width, height: layer.placement.height), dotsPerInch: 300)
                    #expect(!fineness.isTooFine, "\(template.name): \(layer.name)")
                }
            }
        }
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
