import DogTagsKit
import Foundation
import Observation

/// The Magnetic Stripe sheet's state: what each track holds as it's typed, how strong the cards' stripes are, and where the card is
/// marked as having one. Nothing reaches the badge until Done.
@Observable
final class StripeSheetModel {
    private(set) var stripe: MagneticStripe
    /// Whether the card, which has no stripe marked, gets one, and on which side.
    var marksPlace: Bool
    var placeSide: SideKind
    /// Whether the card's two-track stripe becomes a three-track one.
    private(set) var makesThreeTracks = false
    /// How the tracks come out for everyone, once they've been looked at.
    var report: StripeReport?

    /// The badge's stripe as the sheet opened; nil when it has none.
    @ObservationIgnored let original: MagneticStripe?
    @ObservationIgnored let data: BadgeData
    @ObservationIgnored let sides: [SideKind]
    /// The stripes marked on the card.
    @ObservationIgnored let zones: [ZoneKind]
    @ObservationIgnored let samples: [StripeSample]
    /// Whose stripe is shown: the person on the card, or else the first. An invented one when there are no records.
    @ObservationIgnored let person: BadgeRecord
    /// Nil for the invented one.
    @ObservationIgnored let personName: String?
    @ObservationIgnored let context: ValueContext

    /// The most that's kept of what's typed or pasted into a track: far more than it can hold, and little enough to be quick.
    static let longest = 1_000

    init(design: BadgeDesign, shown: BadgeRecord?, context: ValueContext = ValueContext()) {
        original = design.stripe
        stripe = design.stripe ?? MagneticStripe()
        data = design.data
        sides = design.sides
        zones = design.stripeZones
        samples = StripeSamples.samples(for: design.data, context: context)
        self.context = context
        let real = shown ?? design.data.records.first
        person = real ?? design.data.exampleRecord(context: context)
        personName = real.map { person in
            let title = design.data.title(of: person, context: context)
            return title.count > 40 ? title.prefix(39) + "…" : title
        }
        // Offered to begin with on a badge with a back, where cards have theirs. Turned down once, it stays turned down.
        marksPlace = design.stripe == nil && design.isDoubleSided
        placeSide = design.isDoubleSided ? .back : .front
    }

    // MARK: Changes

    subscript(track: StripeTrack) -> String {
        get { stripe[track] }
        set { stripe[track] = String(newValue.prefix(Self.longest)) }
    }

    var coercivity: MagneticStripe.Coercivity {
        get { stripe.coercivity }
        set { stripe.coercivity = newValue }
    }

    /// Fills the tracks in from a starting point. The cards stay what they are.
    func start(with sample: StripeSample) {
        let coercivity = stripe.coercivity
        stripe = sample.stripe
        stripe.coercivity = coercivity
    }

    /// Marks the card's stripe as one with three tracks, for a badge that puts something on the third.
    func markThreeTracks() { makesThreeTracks = true }

    // MARK: What it comes to

    /// Whether the third track has something on it and the card's stripe is marked as having only two.
    var lacksThirdTrack: Bool {
        !stripe.track3.isBlank && !zones.isEmpty && !zones.contains(.magneticStripe) && !makesThreeTracks
    }

    /// The stripe as the badge keeps it: tracks with nothing but spaces are empty, and nil when they all are.
    var result: MagneticStripe? {
        var stripe = stripe
        for track in StripeTrack.allCases where stripe[track].isBlank { stripe[track] = "" }
        return stripe.isEmpty ? nil : stripe
    }

    /// What the change is called in the Edit menu.
    var actionName: String { original == nil ? "Add Magnetic Stripe" : result == nil ? "Remove Magnetic Stripe" : "Change Magnetic Stripe" }

    /// Puts the stripe in the badge, and marks its place on the card when that was asked for and there's something to write.
    func apply(to design: inout BadgeDesign) {
        design.stripe = result
        guard design.stripe != nil else { return }
        if marksPlace, design.stripeZones.isEmpty, design.sides.contains(placeSide) { design[placeSide].zones.append(Zone(kind: .magneticStripe)) }
        guard makesThreeTracks else { return }
        for side in design.sides {
            for index in design[side].zones.indices where design[side].zones[index].kind == .magneticStripeTwoTrack { design[side].zones[index].kind = .magneticStripe }
        }
    }

    /// Looks at every record, a moment after the typing pauses, away from the main thread.
    func check(_ stripe: MagneticStripe) async {
        guard !data.records.isEmpty, StripeTrack.allCases.contains(where: { data.usesFields(in: stripe[$0]) }) else {
            report = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let data = data, context = context
        let work = Task.detached(priority: .userInitiated) { StripeReport(stripe, data: data, context: context) { Task.isCancelled } }
        let made = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        if !Task.isCancelled { report = made }
    }
}

extension BadgeDesign {
    /// The magnetic stripes marked on the card.
    var stripeZones: [ZoneKind] {
        sides.flatMap { self[$0].zones.map(\.kind) }.filter { $0 == .magneticStripe || $0 == .magneticStripeTwoTrack }
    }
}

private extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
}
