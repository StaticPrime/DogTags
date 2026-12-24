import AppKit
import ApplicationServices
import DogTagsKit

/// How a print to a card printer is cut into jobs, when it can't go as one: a job a card for magnetic stripes, whose data goes with
/// the job, or all the fronts and then all the backs, on a printer that doesn't turn cards over.
nonisolated struct CardJobs: Equatable, Sendable {
    /// Something that's sent to the printer by itself.
    struct Job: Equatable, Sendable {
        /// The pages, by their numbers in the whole print, in the order they print and as many times as there are copies.
        var pages: [Int]
        var sides: [SideKind]
        /// Whose card it is, by their place in the print, when the job is one card's.
        var card: Int?
        var hasStripe = false
    }

    /// What's printed before anyone has to do anything.
    private(set) var first: [Job] = []
    /// Fronts waiting for their backs, by their people's places, in the order they printed.
    private(set) var stack: [Int] = []
    /// What's printed at the end: cards that get only one side.
    private(set) var last: [Job] = []
    /// Whether the stripe is written as the backs print.
    private var stripeIsWithBacks = false
    private let sidesPerCard: [SideKind]

    /// One card of a print, and the pages of it that were asked for.
    private struct Card {
        var index: Int
        var pages: [Int]
        var sides: [SideKind]
    }

    /// Nil when the print can go as it is, in one job.
    ///
    /// - Parameters:
    ///   - chosen: The pages asked for, counting from 1, in order. Each card has a page a side, in the order of `sides`.
    ///   - isReversed: Whether the last card prints first.
    ///   - stripeSide: The side of the card a magnetic stripe is on, when there's something to write on it.
    init?(_ chosen: [Int], sides: [SideKind], copies: Int = 1, isReversed: Bool = false, way: CardPrinterModel.Sides, stripeSide: SideKind? = nil) {
        guard !sides.isEmpty, !chosen.isEmpty else { return nil }
        sidesPerCard = sides
        var cards: [Card] = []
        for page in chosen where page > 0 {
            let index = (page - 1) / sides.count, side = sides[(page - 1) % sides.count]
            if cards.last?.index == index {
                cards[cards.count - 1].pages.append(page)
                cards[cards.count - 1].sides.append(side)
            } else {
                cards.append(Card(index: index, pages: [page], sides: [side]))
            }
        }
        if isReversed { cards.reverse() }
        let copies = max(copies, 1), hasStripe = stripeSide != nil
        /// A job for each card, or as few as there can be.
        func jobs(_ cards: [Card]) -> [Job] {
            if hasStripe {
                return cards.map { card in Job(pages: (0..<copies).flatMap { _ in card.pages }, sides: card.sides, card: card.index, hasStripe: true) }
            }
            // Cards with the same sides go together.
            var groups: [[Card]] = []
            for card in cards {
                if groups.last?.last?.sides == card.sides { groups[groups.count - 1].append(card) } else { groups.append([card]) }
            }
            return groups.map { group in Job(pages: (0..<copies).flatMap { _ in group.flatMap(\.pages) }, sides: group[0].sides) }
        }

        guard way == .backsAfter else {
            // A printer that turns cards over takes pages in twos, so a range that starts or ends in the middle of a card would put
            // someone's back on someone else's card.
            let isUneven = way == .atOnce && cards.contains { $0.sides.count != sides.count }
            guard hasStripe || isUneven else { return nil }
            first = jobs(cards)
            return
        }
        let whole = cards.filter { $0.sides.count > 1 }, single = cards.filter { $0.sides.count < 2 }
        guard !whole.isEmpty else {
            guard hasStripe || Set(single.map(\.sides)).count > 1 else { return nil }
            first = jobs(single)
            return
        }
        stripeIsWithBacks = hasStripe && stripeSide == .front
        // An encoder writes on the side of the card that isn't being printed, so a stripe on the back goes with the front.
        let isWithFronts = hasStripe && !stripeIsWithBacks
        if isWithFronts {
            first = whole.map { card in Job(pages: Array(repeating: card.pages[0], count: copies), sides: [card.sides[0]], card: card.index, hasStripe: true) }
            stack = whole.flatMap { Array(repeating: $0.index, count: copies) }
        } else {
            first = [Job(pages: (0..<copies).flatMap { _ in whole.map { $0.pages[0] } }, sides: [whole[0].sides[0]])]
            stack = (0..<copies).flatMap { _ in whole.map(\.index) }
        }
        // Between fronts and backs they'd be in the way.
        last = jobs(single)
    }

    /// The backs of the cards in the stack, in the order they're fed.
    ///
    /// Cards come out on top of each other, so the first printed is at the bottom. Turned over all together it's on top, and a hopper
    /// that feeds from the bottom, so that the first card in is the first out, takes the last card printed first.
    func backs(lastCardFirst: Bool = true) -> [Job] {
        guard !stack.isEmpty, let second = sidesPerCard.last else { return [] }
        let order = lastCardFirst ? stack.reversed() : stack
        let pages = order.map { $0 * sidesPerCard.count + sidesPerCard.count }
        guard stripeIsWithBacks else { return [Job(pages: pages, sides: [second])] }
        return zip(order, pages).map { Job(pages: [$1], sides: [second], card: $0, hasStripe: true) }
    }

    /// The jobs there'll be in all.
    var count: Int { first.count + backs().count + last.count }
}

/// What a print panel leaves in the settings about which pages to print, and how often.
struct ChosenPages {
    var pages: [Int]
    var copies: Int
    /// Whether they print from the last to the first.
    var isReversed: Bool

    /// - Parameter count: How many pages there are to choose from.
    init(count: Int, in info: NSPrintInfo) {
        let settings = info.dictionary()
        func number(_ key: NSPrintInfo.AttributeKey) -> Int? { settings[key.rawValue] as? Int }
        var range = 1...max(count, 1)
        if settings[NSPrintInfo.AttributeKey.allPages.rawValue] as? Bool == false, let first = number(.firstPage), let last = number(.lastPage), first >= 1, last >= first {
            range = range.clamped(to: first...last)
            if first > count { pages = [] } else { pages = Array(range) }
        } else {
            pages = count > 0 ? Array(range) : []
        }
        switch info.printSettings[kPMPageSetStr] as? String {
        case "odd": pages.removeAll { $0.isMultiple(of: 2) }
        case "even": pages.removeAll { !$0.isMultiple(of: 2) }
        default: break
        }
        copies = min(max(number(.copies) ?? 1, 1), 1_000)
        isReversed = info.printSettings[kPMOutputOrderStr] as? String == "Reverse"
    }

    /// Sets a job's own settings to print just the pages it's given, once, in their order.
    static func reset(in info: NSPrintInfo) {
        info.dictionary().addEntries(from: [NSPrintInfo.AttributeKey.allPages.rawValue: true, NSPrintInfo.AttributeKey.firstPage.rawValue: 1,
                                            NSPrintInfo.AttributeKey.lastPage.rawValue: Int(Int32.max), NSPrintInfo.AttributeKey.copies.rawValue: 1])
        info.printSettings.removeObject(forKey: kPMPageSetStr)
        info.printSettings[kPMOutputOrderStr] = "Normal"
    }
}
