import AppKit
import DogTagsKit

/// Why somebody's card couldn't be written in a printer. None of them has a chip's number, a key or what's on a card in it.
enum StationProblem: LocalizedError, Equatable {
    /// The printer doesn't say how it is.
    case silent
    case noStation
    case noReader(String)
    /// There was a card on the reader before the printer was told to bring one: the last one printed, if it's `after` somebody's.
    case alreadyThere(String, after: String?)
    case unreached
    case noCard(String)
    /// A card came to another reader.
    case otherReader(String, not: String)
    case unreadable
    /// The card that was being written isn't the one that's there now.
    case anotherCard
    /// The card that was written is gone before its print.
    case cardLeft
    /// The card was written in this print already.
    case sameCard
    /// It gives another number each time, and has what was written for somebody else in this print.
    case writtenBefore
    case inUse
    case noNumber
    case chip(ChipError)
    /// The chip's number is in the record of this person.
    case somebodyElses(String)
    case stripe
    case notInBadge

    /// Whether the next card would be no better.
    var stopsEverybody: Bool {
        switch self {
        case .silent, .noStation, .noReader, .alreadyThere, .unreached, .noCard, .otherReader, .anotherCard, .cardLeft, .sameCard, .writtenBefore, .inUse: true
        case .chip(.missingKey): true
        case let .chip(error): error.isAboutRecipe
        case .unreadable, .noNumber, .somebodyElses, .stripe, .notInBadge: false
        }
    }

    /// Whether there was a card at the reader that isn't to be used now.
    var hadCard: Bool {
        switch self {
        case .silent, .noStation, .noReader, .alreadyThere, .unreached, .noCard, .otherReader: false
        case .unreadable, .anotherCard, .cardLeft, .sameCard, .writtenBefore, .inUse, .noNumber, .chip, .somebodyElses, .stripe, .notInBadge: true
        }
    }

    var errorDescription: String? { words }

    /// What went wrong, and what to look at.
    var words: String {
        switch self {
        case .silent: "The printer doesn’t say how it is, so DogTags can’t tell when it’s done with a card. Write the chips with Encode Smart Cards, in the File menu."
        case .noStation: "DogTags can’t have this printer take a card to a reader."
        case let .noReader(reader): "The card reader “\(reader)” isn’t there. Check that the printer is on, and that its reader is connected to this Mac."
        case let .alreadyThere(reader, nil):
            "There’s a card on the reader “\(reader)” already, and DogTags only writes to one the printer has just brought. Take it away. If “\(reader)” isn’t the reader in the printer, choose the one that is."
        case let .alreadyThere(reader, _): "The card before is still on the reader “\(reader)”, though it was sent to print. Check that “\(reader)” is the reader in the printer."
        case .unreached: "The printer couldn’t be told to bring a card. Check that it’s on and connected."
        case let .noCard(reader): "No card came to the reader “\(reader)”. Check that it’s the one in the printer, that it’s for contactless cards, and that the cards have a chip."
        case let .otherReader(other, reader):
            "A card came to the reader “\(other)” while the printer was bringing one to “\(reader)”. If “\(other)” is the one in the printer, choose it. If it isn’t, keep cards off it until the print is over."
        case .unreadable: "The reader can’t make the card out. It may have no chip, or a kind the reader doesn’t know."
        case .anotherCard: "Another card was on the reader before the first was done. Check that it’s the reader in the printer."
        case .cardLeft: "The card was gone from the reader before it could print. Check that it’s the reader in the printer."
        case .sameCard: "A card that was done came back to the reader. Check that it’s the reader in the printer."
        case .writtenBefore: "The card has what was written for somebody else in this print, so it may be one that was done. Check that it’s the reader in the printer, and that the cards are new."
        case .inUse: "Another app is using the card. Quit it, and print again."
        case .noNumber: "The chip has no number of its own: it gives another one each time it’s read. Use other cards."
        case .chip(.cardGone): "The reader lost the card before it was done."
        case .chip(.notKept): "What was written didn’t read back the same."
        case .chip(.refused): "The reader couldn’t write to the card."
        case let .chip(error): error.localizedDescription
        case let .somebodyElses(name): "The card is \(name.isEmpty ? "somebody else" : name)’s, going by the number in their record."
        case .stripe: "The chip’s number can’t be written on the magnetic stripe."
        case .notInBadge: "Their record isn’t in the badge any more, so there’s nowhere to keep the chip’s number."
        }
    }
}

// MARK: - Before a print

/// Whose chips can be written, as far as that's known before there's a card.
nonisolated struct StationOutlook: Equatable, Sendable {
    private(set) var count = 0
    /// Why somebody's can't be, by their places.
    private(set) var troubled: [Int: ChipError] = [:]
    /// The people with nothing to put in place of what a card that's been used can have on it: that would be somebody else's.
    private(set) var bare: Set<Int> = []
    /// How many of the others have nothing in a field that's written.
    private(set) var blanks = 0
    /// How many have something already where the chip's number goes.
    private(set) var numbered = 0

    /// Whose cards don't print.
    var heldBack: Set<Int> { bare.union(troubled.keys) }

    @concurrent static func look(at records: [BadgeRecord], with people: ChipPeople) async -> StationOutlook? {
        var found = StationOutlook()
        for (place, record) in records.enumerated() {
            if place.isMultiple(of: 64), Task.isCancelled { return nil }
            if let trouble = people.trouble(for: record) { found.troubled[place] = trouble } else if people.leavesSomething(for: record) { found.bare.insert(place) } else if !people.emptyFields(for: record).isEmpty { found.blanks += 1 }
            if let field = people.numberField, !record[field.id].isBlank { found.numbered += 1 }
        }
        found.count = records.count
        return found
    }
}

enum StationWords {
    /// Who can't be printed, and why, a line for each reason. `why` is by place.
    static func list(_ why: [Int: String], names: [String]) -> String {
        var reasons: [(words: String, places: [Int])] = []
        for (place, words) in why.sorted(by: { $0.key < $1.key }) {
            if let index = reasons.firstIndex(where: { $0.words == words }) { reasons[index].places.append(place) } else { reasons.append((words, [place])) }
        }
        let shown = reasons.prefix(6).map { reason in
            let people = reason.places.map { names.indices.contains($0) ? names[$0] : "" }.filter { !$0.isEmpty }
            return people.isEmpty ? reason.words : "\(CardPrintFlow.list(people)): \(reason.words)"
        }
        return (shown + (reasons.count > 6 ? ["And others, for other reasons."] : [])).joined(separator: "\n\n")
    }

    static func words(for outlook: StationOutlook, names: [String]) -> (title: String, detail: String) {
        var why = outlook.troubled.mapValues(\.localizedDescription)
        for place in outlook.bare { why[place] = "There’s nothing to write for them, and a card that was used before would keep what it has." }
        let held = outlook.heldBack.count, count = outlook.count
        let title = held == count ? (count == 1 ? "This card’s chip can’t be written." : "None of these cards’ chips can be written.") : "\(held.formatted()) of these \(count.formatted()) cards can’t be written."
        return (title, list(why, names: names) + (held == count ? "\n\nWhat’s written is set in Smart Card, in the Card menu." : ""))
    }

    /// Asks whether the others print without the ones that can't be written. False to stop.
    static func ask(about outlook: StationOutlook, names: [String], on window: NSWindow) async -> Bool {
        guard await window.isReadyForSheet() else { return false }
        let alert = NSAlert(), rest = outlook.count - outlook.heldBack.count
        alert.alertStyle = .warning
        (alert.messageText, alert.informativeText) = words(for: outlook, names: names)
        if rest > 0 {
            alert.addButton(withTitle: rest == 1 ? "Print the Other Card" : "Print the Other \(rest.formatted())")
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1B}"
        } else {
            alert.addButton(withTitle: "OK")
        }
        let answer = await alert.answer(on: window)
        await window.waitForSheets()
        return rest > 0 && answer == .alertFirstButtonReturn
    }

    /// Whose cards aren't to be in the stack that's turned over: each card after one of them would get the wrong back.
    static func turning(without people: [String], count: Int) -> (title: String, detail: String) {
        let names = people.filter { !$0.isEmpty }
        return ("Take out the cards that weren’t printed.",
                "\(names.isEmpty ? "Some cards" : "The cards of \(CardPrintFlow.list(names))") couldn’t be written, and came out with nothing printed on them. Take \(names.isEmpty ? "those" : "all of theirs") out of the stack before you turn it over: every card after one would get somebody else’s back.\n\nThat leaves \(count == 1 ? "1 card" : "\(count.formatted()) cards").")
    }
}

// MARK: - After a print

extension DirectJob {
    /// What to say at the end, with what came of the chips; nil when there's nothing to.
    func closingWords(for outcome: DirectPrinting.Outcome) -> (title: String, detail: String)? {
        var said = words(for: outcome)
        guard let station else { return said }
        var failedAt: Int?
        if case let .failed(place, why) = outcome {
            failedAt = place
            // Cards can have gone through the printer all the same.
            if !hasSent, cutShort == nil { said?.detail = "\(why)\n\nNo badge was printed." }
        }
        let more = chipWords(besides: failedAt)
        guard !more.isEmpty else { return said }
        var title = said?.title ?? "Every card was sent to the printer."
        if outcome == .done, station.refusedCount > 0 { title = station.refusedCount == 1 ? "1 card wasn’t printed." : "\(station.refusedCount.formatted()) cards weren’t printed." }
        return (title, ([said?.detail].compactMap(\.self) + more).joined(separator: "\n\n"))
    }

    /// The same for a print that has sent nothing; nil when no card was so much as touched.
    var wordsWithNothingSent: (title: String, detail: String)? {
        let more = chipWords(besides: nil)
        return more.isEmpty ? nil : ("Printing was canceled.", more.joined(separator: "\n\n"))
    }

    /// The people who didn't get all of their cards, as chips couldn't be written.
    var withoutFronts: Set<Int> {
        guard let station else { return [] }
        return Set((0..<cardCount).filter { station.printed[$0, default: 0] < copies })
    }

    private func chipWords(besides failedAt: Int?) -> [String] {
        guard let station else { return [] }
        var words: [String] = []
        func whose(_ place: Int) -> String { names.indices.contains(place) && !names[place].isEmpty ? "\(names[place])’s card" : "The card" }
        if let failedAt, station.problems[failedAt]?.hadCard == true, !station.isCardInside {
            words.append("\(whose(failedAt)) came out with nothing printed on it. Don’t give it to anybody.")
        }
        let refused = station.problems.filter { $0.key != failedAt }
        if !refused.isEmpty {
            words.append(StationWords.list(refused.mapValues(\.words), names: names))
            let isOne = refused.count == 1
            words.append("\(isOne ? "That card" : "Those cards") came out with nothing printed on \(isOne ? "it" : "them"). Don’t give \(isOne ? "it" : "them") to anybody.")
        }
        for place in station.unprinted.sorted() {
            words.append("\(whose(place)) had its chip \(station.writes ? "written" : "read") and then wasn’t printed. It comes out with nothing on it: don’t give it to anybody.")
        }
        if let stayed = station.stayed {
            words.append("\(whose(stayed)) is still on the reader “\(ChipWords.name(ofReader: station.readerName))”, though it was sent to print. If that isn’t the reader in the printer, the chip that was \(station.writes ? "written" : "read") is another card’s: look at both before you use them.")
        }
        if station.isCardInside { words.append("There may still be a card in the printer. DogTags sees to it before it prints there again. Take it out yourself before anything else does.") }
        return words
    }
}
