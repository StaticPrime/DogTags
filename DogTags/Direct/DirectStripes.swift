import AppKit
import DogTagsKit

/// Keeps one person's magnetic stripe off another's card, on a printer that may write a track again that it was sent for an earlier card
/// (`DirectDriver.keepsTracks`): what's asked before a print, and what's remembered of the prints before it.
enum DirectStripes {
    /// The tracks printers were sent since DogTags was opened, by their numbers alone.
    private(set) static var sent = SentTracks()

    #if DEBUG
    /// As if DogTags had just been opened, for checks.
    static func forget() { sent = SentTracks() }
    #endif

    // MARK: What's remembered

    private static func model(of printer: DirectPrinter) -> String {
        printer.profile.match.map { "\($0.maker.id)/\($0.model?.id ?? "")" } ?? printer.profile.name
    }

    /// Notes the tracks a card has, just before it goes to a printer.
    static func note(_ tracks: Set<StripeTrack>, sentTo printer: DirectPrinter) { sent.note(tracks, sentTo: printer.id, model: model(of: printer)) }

    /// What an earlier print may have left in the printer that this one leaves out. `printers` are the ones that are there now.
    static func leftOut(by tracks: Set<StripeTrack>, in printer: DirectPrinter, among printers: [DirectPrinter]) -> [StripeTrack] {
        func isPluggedIn(_ printer: DirectPrinter) -> Bool { if case .usb = printer.way { true } else { false } }
        // Two that are plugged in at once are two printers. Anything else could be this one, found another way.
        let others = isPluggedIn(printer) ? Set(printers.filter { $0.id != printer.id && isPluggedIn($0) }.map(\.id)) : []
        return sent.leftOut(by: tracks, in: printer.id, model: model(of: printer), others: others)
    }

    static func restarted(_ printer: DirectPrinter) { sent.restarted(printer.id) }

    // MARK: Which cards go together

    /// Which of these people's cards can go one after another; nobody's own card counts for a design by itself.
    @concurrent nonisolated static func shared(by records: [BadgeRecord], of run: BadgeRun, tracks: [StripeTrack]) async -> SharedTracks {
        // Only the stripe matters, so the rest of the badge isn't filled in for each of thousands.
        var bare = run.design
        bare.front.layers = []
        bare.back?.layers = []
        let run = BadgeRun(design: bare, assets: run.assets, context: run.context)
        let people: [BadgeRecord?] = records.isEmpty ? [nil] : records
        return SharedTracks(people.map { person in autoreleasepool { CardPrinterModel.stripe(of: run.badge(for: person), tracks: tracks) } })
    }

    // MARK: What's said

    /// "track 2", "tracks 1 and 2".
    static func words(for tracks: [StripeTrack]) -> String {
        "\(tracks.count == 1 ? "track" : "tracks") \(tracks.map { "\($0.rawValue)" }.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))"
    }

    /// Whose cards can't go with the others, and why. `names` are everybody's, in the order of the cards.
    static func words(for shared: SharedTracks, names: [String]) -> (title: String, detail: String) {
        let gaps = shared.gaps, count = names.count
        var kinds: [[StripeTrack]] = []
        for gap in gaps where !kinds.contains(gap.tracks) { kinds.append(gap.tracks) }
        let who = kinds.sorted { $0.map(\.rawValue).lexicographicallyPrecedes($1.map(\.rawValue)) }.map { tracks in
            let people = gaps.filter { $0.tracks == tracks }.map { names.indices.contains($0.place) && !names[$0.place].isEmpty ? names[$0.place] : "Card \(($0.place + 1).formatted())" }
            return "\(CardPrintFlow.list(people)) \(people.count == 1 ? "has" : "have") nothing on \(words(for: tracks))."
        }.joined(separator: " ")
        let why = "This printer may keep a track of the magnetic stripe from the card before, and write it on a card that leaves it out: one person’s details would be on somebody else’s card."
        guard gaps.count < count else {
            return ("These cards can’t print together.", "\(who)\n\n\(why)\n\nPrint the ones with the same tracks together: select those records in the sidebar, and then choose “Selected”.")
        }
        let isOne = gaps.count == 1
        return ("\(gaps.count.formatted()) of these \(count.formatted()) cards can’t print with the others.",
                "\(who) The others do.\n\n\(why)\n\nPrint \(isOne ? "it by itself" : "them by themselves") afterward.")
    }

    /// That the printer is to be turned off and on, for what an earlier print may have left in it.
    static func words(for left: [StripeTrack], in printer: DirectPrinter) -> (title: String, detail: String) {
        ("Turn the printer off and on first.",
         "An earlier print wrote \(words(for: left)) of the magnetic stripe, and this one leaves \(left.count == 1 ? "it" : "them") out. The \(printer.name) may still have what was on \(left.count == 1 ? "it" : "them"), and write somebody else’s details on these cards.\n\n"
            + "Turn the printer off, wait a few seconds, and turn it on again.")
    }

    // MARK: What's asked

    /// Asks whether the cards that can go together print without the others. False to stop.
    static func ask(about shared: SharedTracks, names: [String], on window: NSWindow) async -> Bool {
        let rest = names.count - shared.gaps.count, words = words(for: shared, names: names)
        return await ask(words, goOn: rest == 0 ? nil : rest == 1 ? "Print the Other Card" : "Print the Other \(rest.formatted())", on: window)
    }

    /// Asks for the printer to be turned off and on. False to stop.
    static func askForRestart(of printer: DirectPrinter, left: [StripeTrack], on window: NSWindow) async -> Bool {
        guard await ask(words(for: left, in: printer), goOn: "I’ve Turned It Off and On", isPlain: false, on: window) else { return false }
        restarted(printer)
        return true
    }

    /// With nothing to go on with, there's only OK. One that isn't `isPlain` has to be pressed: Return doesn't, for whoever presses it unread.
    private static func ask(_ words: (title: String, detail: String), goOn: String?, isPlain: Bool = true, on window: NSWindow) async -> Bool {
        guard await window.isReadyForSheet() else { return false }
        let alert = NSAlert()
        alert.alertStyle = .warning
        (alert.messageText, alert.informativeText) = words
        if let goOn {
            let button = alert.addButton(withTitle: goOn)
            if !isPlain { button.keyEquivalent = "" }
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1B}"
        } else {
            alert.addButton(withTitle: "OK")
        }
        let answer = await alert.beginSheetModal(for: window)
        await window.waitForSheets()
        return goOn != nil && answer == .alertFirstButtonReturn
    }
}
