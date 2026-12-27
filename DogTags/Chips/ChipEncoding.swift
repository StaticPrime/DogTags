import DogTagsKit
import Foundation

/// Reads and writes people's cards, one at a time: the same step for File ▸ Encode Smart Cards…, where somebody puts each card on a reader, and
/// for a printer with a reader inside, which holds the card there before it prints.
///
/// Making one gets the keys it needs out of the Keychain, so nobody's asked about them halfway. They're gone when it is.
struct ChipEncoding {
    let people: ChipPeople
    private let keys: OpenSectorKeys
    private let readers: ChipReaders
    private let refused: RefusedKeys
    private let unnumbered: UnnumberedCards

    /// - Parameters:
    ///   - design: The badge as it is now, with a `chip` that isn't empty.
    ///   - unnumbered: What was written before to cards that don't say which one they are, when this goes on with the same people.
    ///
    /// Throws `ChipError.missingKey` with the name of a key that isn't on this Mac, or a `SectorKeyProblem` when the Keychain says no.
    init(_ design: BadgeDesign, context: ValueContext = ValueContext(), keys: SectorKeys = .shared, readers: ChipReaders = .shared, refused: RefusedKeys = .shared,
         unnumbered: UnnumberedCards = UnnumberedCards()) async throws {
        people = ChipPeople(design, context: context)
        self.unnumbered = unnumbered
        self.readers = readers
        self.refused = refused
        self.keys = try await keys.open(for: people.recipe)
    }

    /// What's on a reader now. Writes nothing.
    func identify(on reader: ChipReaders.Reader) async throws -> ChipReading {
        try await readers.withCard(on: reader, within: .zero) { try await ChipSession($0).identify() }
    }

    /// A card that's done.
    struct Card {
        var reading: ChipReading
        /// The chip's number as the badge writes it; nil when the badge doesn't ask for it.
        var number: String?
        /// The person's record with the number in it: what the card says of them is printed from this. Nil for nobody's.
        var record: BadgeRecord?
    }

    /// Waits for a card on a reader, reads its number, writes what the person's is to hold, and reads that back. Returns once the card's done.
    ///
    /// - Parameters:
    ///   - record: Whose card it is; nil for a badge that's the same for everybody.
    ///   - patience: How long to wait for the card to be there. A printer takes some seconds to bring it.
    ///   - isAnother: Whether somebody says that a card which doesn't tell which one it is isn't the one that refused a key before.
    ///   - takesOver: Whether somebody says that such a card may be written though it has what was written for somebody else.
    ///   - approve: Told what the card is before anything's written to it. What it throws leaves the card as it was.
    ///
    /// A card that has refused one of the keys isn't given it again, however often it's put down.
    ///
    /// Throws `ChipError`, `ChipReaderError`, `ChipEncodingError` or what `approve` does; `EncodeWords.problem` says each in words. The badge
    /// isn't changed: `DesignController.keepChipNumber` puts the number in it, as an undo step.
    ///
    /// Canceled before the first byte's written, it stops there. After that it finishes the card, which takes a second or so.
    func encode(_ record: BadgeRecord?, on reader: ChipReaders.Reader, within patience: Duration = .seconds(10), isAnother: Bool = false, takesOver: Bool = false,
                approve: (ChipReading, String?) throws -> Void = { _, _ in }) async throws -> Card {
        // What's wrong whichever card it is doesn't need one.
        if let trouble = people.trouble(for: record) { throw ChipEncodingError.words(trouble) }
        return try await readers.withCard(on: reader, within: patience) { channel in
            let session = ChipSession(channel)
            var card = Card(reading: try await session.identify(), record: record)
            if let field = people.numberField, record != nil {
                guard let number = people.number(from: card.reading) else { throw ChipEncodingError.noNumber }
                card.number = number
                // A link can have the number in it.
                card.record?[field.id] = number
            }
            let recipe = people.recipe(for: card.record)
            if let trouble = recipe.problems.first { throw ChipEncodingError.words(trouble) }
            if let known = refused.known(by: card.reading.number, writing: recipe, with: keys), card.reading.number != nil || !isAnother {
                throw card.reading.number == nil ? ChipEncodingError.mayHaveRefused(known) : known
            }
            try approve(card.reading, card.number)
            guard recipe.writes else { return card }
            try Task.checkCancellation()
            // Going by what's on it, for one that has nothing else to be known by.
            let looksAtWords: @Sendable ([UUID: Data]) throws -> Void = card.reading.number == nil && !takesOver ? unnumbered.approval(of: recipe, for: card.record?.id) : { @Sendable _ in }
            do {
                // A task of its own isn't canceled with the one that waits for it, so no card's left half written by a window that closes.
                try await Task { [keys] in try await session.write(recipe, key: keys.bytes, approve: looksAtWords) }.value
            } catch let error as ChipError {
                refused.note(error, by: card.reading.number, writing: recipe, with: keys)
                throw error
            }
            if card.reading.number == nil { unnumbered.note(recipe, of: card.record?.id) }
            return card
        }
    }
}

/// Why a person's card can't be done, besides what the card and the reader say.
nonisolated enum ChipEncodingError: Error, Hashable, Sendable {
    /// The badge asks for the chip's number, and the chip gives none of its own.
    case noNumber
    case words(ChipError)
    /// A card that gives another number each time refused a key before, and this can be the same one.
    case mayHaveRefused(ChipError)
    /// A card that gives another number each time has what was written for this person before.
    case holdsAnothers(RecordID)
}

extension DesignController {
    /// Puts the number of a person's chip in their record, as one undo step. A card is one person's: `others` who had this one don't have its
    /// number any more. False when the record, or the field, isn't there any more.
    @discardableResult
    func keepChipNumber(_ number: String, in field: FieldID, of record: RecordID, takingFrom others: Set<RecordID> = []) -> Bool {
        guard let name = data.field(id: field)?.name, data.record(id: record) != nil else { return false }
        // One that was typed, or brought in from a file, can have small letters.
        let same = number.uppercased()
        editData("Read \(name)") { data in
            for index in data.records.indices {
                if data.records[index].id == record {
                    data.records[index][field] = number
                } else if others.contains(data.records[index].id), data.records[index][field].uppercased() == same {
                    data.records[index][field] = ""
                }
            }
        }
        return true
    }
}
