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
        /// An encoder writes on the side of the card that isn't being printed, so it can't when that's all that prints.
        func isWritten(_ card: Card) -> Bool { hasStripe && card.sides.contains { $0 != stripeSide } }
        /// A job for each card with a stripe to write, and as few as there can be for the others.
        func jobs(_ cards: [Card]) -> [Job] {
            // Cards with the same sides go together.
            var groups: [[Card]] = []
            for card in cards {
                if let last = groups.last?.last, last.sides == card.sides, !isWritten(card) { groups[groups.count - 1].append(card) } else { groups.append([card]) }
            }
            return groups.map { group in
                let isWritten = isWritten(group[0])
                return Job(pages: (0..<copies).flatMap { _ in group.flatMap(\.pages) }, sides: group[0].sides, card: isWritten ? group[0].index : nil, hasStripe: isWritten)
            }
        }

        guard way == .backsAfter else {
            // A printer that turns cards over takes pages in twos, so a range that starts or ends in the middle of a card would put
            // someone's back on someone else's card.
            let isUneven = way == .atOnce && cards.contains { $0.sides.count != sides.count }
            // macOS prints the last page first, not the last card, so each back would go in as a front.
            let isBackFirst = way == .atOnce && isReversed && sides.count > 1
            guard isUneven || isBackFirst || cards.contains(where: isWritten) else { return nil }
            first = jobs(cards)
            return
        }
        let whole = cards.filter { $0.sides.count > 1 }, single = cards.filter { $0.sides.count < 2 }
        guard !whole.isEmpty else {
            // Fronts are what the panel's settings are for. A back by itself has some of its own.
            guard single.contains(where: { isWritten($0) || $0.sides != [sides[0]] }) else { return nil }
            first = jobs(single)
            return
        }
        stripeIsWithBacks = hasStripe && stripeSide == .front
        // A stripe on the back is written as the front prints.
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
    /// The most copies of each card.
    static let mostCopies = 1_000

    var pages: [Int]
    var copies: Int
    /// Whether they print from the last to the first.
    var isReversed: Bool

    /// Where macOS's panel puts the pages that are left when some are skipped in its list, as ranges that count from zero. It has no name
    /// in AppKit's headers. AppKit prints the pages that are in both these and the range.
    private static let keptPagesKey = "PMPageRangesKey"
    private static let rangeType = String(cString: NSValue(range: NSRange()).objCType)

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
        if let kept = settings[Self.keptPagesKey] as? [NSValue], kept.allSatisfy({ String(cString: $0.objCType) == Self.rangeType }) {
            pages.removeAll { page in !kept.contains { NSLocationInRange(page - 1, $0.rangeValue) } }
        }
        pages = Self.picked(from: pages, in: info)
        copies = min(max(number(.copies) ?? 1, 1), Self.mostCopies)
        isReversed = info.printSettings[kPMOutputOrderStr] as? String == "Reverse"
    }

    /// The pages left of a print when only its odd or even ones were asked for, which macOS counts from the first that prints,
    /// whatever its number.
    static func picked(from pages: [Int], in info: NSPrintInfo) -> [Int] {
        let start = switch info.printSettings[kPMPageSetStr] as? String {
        case "odd": 0
        case "even": 1
        default: -1
        }
        return start < 0 ? pages : stride(from: start, to: pages.count, by: 2).map { pages[$0] }
    }

    /// Sets a job's own settings to print just the pages it's given, once, in their order.
    static func reset(in info: NSPrintInfo) {
        info.dictionary().addEntries(from: [NSPrintInfo.AttributeKey.allPages.rawValue: true, NSPrintInfo.AttributeKey.firstPage.rawValue: 1,
                                            NSPrintInfo.AttributeKey.lastPage.rawValue: Int(Int32.max), NSPrintInfo.AttributeKey.copies.rawValue: 1])
        info.dictionary().removeObject(forKey: keptPagesKey)
        info.printSettings.removeObject(forKey: kPMPageSetStr)
        info.printSettings[kPMOutputOrderStr] = "Normal"
    }
}
