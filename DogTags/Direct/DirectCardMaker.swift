import CoreGraphics
import DogTagsKit
import Foundation

/// Makes what a printer is sent for each card of a print, one person at a time and from any thread.
nonisolated struct DirectCardMaker: Sendable {
    let run: BadgeRun
    let profile: PrinterProfile
    let driver: any DirectDriver
    let choices: PrinterChoices
    /// The dots cards are drawn on for the printer.
    let raster: CardRaster
    /// The tracks of a magnetic stripe that are written; none to leave stripes alone.
    let tracks: [StripeTrack]
    /// What every card writes, for a printer that may keep a track from the card before; nil for one that forgets them. A card with other
    /// tracks isn't made.
    var sharedTracks: Set<StripeTrack>?

    /// Throws `DirectError.cardSize` for a card the printer doesn't take.
    init(run: BadgeRun, profile: PrinterProfile, driver: any DirectDriver, choices: PrinterChoices, tracks: [StripeTrack] = []) throws {
        self.run = run
        self.profile = profile
        self.driver = driver
        self.choices = choices
        self.tracks = tracks
        raster = try driver.raster(for: run.design.size)
    }

    /// How cards are drawn when these sides print together.
    func plan(for sides: [SideKind]) -> CardPlan? { profile.plan(for: choices, sides: sides) }

    /// How far the artwork runs past the card's edge, in millimeters. These printers take the whole card, a little more than its edges, so
    /// its colors run off it as they do on the maker's card papers (`BadgePrintView.bleed`), and its round corners aren't left bare.
    var bleed: Double { run.design.margins.bleed }

    /// What one side's panels print.
    func panels(_ side: SideKind, of badge: BadgeDesign, plan: CardPlan) throws -> CardPanels {
        guard let panels = CardComposer.panels(side, of: badge, assets: run.assets, plan: plan, raster: raster, bleed: bleed) else { throw DirectError.wrongDots }
        return panels
    }

    /// Everything the printer needs to make one card, for the sides that print together. `setup` is what it said of how it's set up.
    ///
    /// Nothing is kept of the person whose card it is, so a print of thousands takes no more room than one of a few.
    func job(for record: BadgeRecord?, sides: [SideKind], setup: [String: String] = [:]) throws -> Data {
        try autoreleasepool {
            let badge = run.badge(for: record)
            guard let plan = plan(for: sides) else { throw DirectError.nothingToPrint }
            var card = DirectCard(setup: setup)
            for side in sides {
                let panels = try panels(side, of: badge, plan: plan)
                if side == .back { card.back = panels } else { card.front = panels }
            }
            // An encoder writes on the side of the card that isn't being printed.
            if writesStripe(with: sides) {
                card.stripe = stripe(of: badge)
                if let sharedTracks, card.stripe?.tracks ?? [] != sharedTracks { throw OtherTracks() }
            }
            return try driver.job(for: card, choices: choices)
        }
    }

    /// What's written on somebody's card: nothing when some of it can't be, or can't be sent to this printer. Whose cards those are is said
    /// before a print begins, with everything else that would come out wrong.
    func stripe(of badge: BadgeDesign) -> MagneticStripe? {
        CardPrinterModel.stripe(of: badge, tracks: tracks).flatMap { driver.refusal(of: $0) == nil ? $0 : nil }
    }

    /// Whether a card's stripe is written while these sides print.
    func writesStripe(with sides: [SideKind]) -> Bool { !tracks.isEmpty && sides.contains { $0 != run.design.stripeSide } }

    /// A card that would have gone after others with other tracks. Those are found before a print begins, so this is DogTags' own mistake.
    private struct OtherTracks: LocalizedError {
        var errorDescription: String? { "This card’s magnetic stripe doesn’t have the same tracks as the others, so it can’t print with them." }
    }

    /// The same, away from the main thread.
    @concurrent func made(for record: BadgeRecord?, sides: [SideKind], setup: [String: String] = [:]) async throws -> Data {
        try Task.checkCancellation()
        return try job(for: record, sides: sides, setup: setup)
    }

    /// A card's side as it will look, from the very dots that are sent.
    @concurrent func picture(of side: SideKind, for record: BadgeRecord?, printedWith sides: [SideKind]) async -> CGImage? {
        autoreleasepool {
            guard !Task.isCancelled, let plan = plan(for: sides) else { return nil }
            return PrintSimulator.image(of: side, in: run.badge(for: record), assets: run.assets, plan: plan, raster: raster, bleed: bleed,
                                        bare: driver.barePlaces(on: side, of: run.design.size, choices: choices, printedWith: sides))
        }
    }
}
