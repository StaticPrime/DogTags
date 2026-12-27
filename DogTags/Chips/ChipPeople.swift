import DogTagsKit
import Foundation

/// What each person's card is to hold: the badge's recipe with their details in it, and what's wrong with that, known before there's a card.
nonisolated struct ChipPeople: Sendable {
    /// The badge with its fields and its recipe and nothing else, so it's quick to merge.
    private let design: BadgeDesign
    let context: ValueContext
    /// The recipe as the badge has it, with fields in its words.
    let recipe: ChipRecipe
    /// Whether everybody's card holds something else.
    let usesFields: Bool

    init(_ design: BadgeDesign, context: ValueContext = ValueContext()) {
        self.init(design.chip ?? ChipRecipe(), data: design.data, context: context)
    }

    init(_ recipe: ChipRecipe, data: BadgeData, context: ValueContext = ValueContext()) {
        var design = BadgeDesign.blank()
        design.data = BadgeData(fields: data.fields)
        design.chip = recipe
        self.design = design
        self.context = context
        self.recipe = recipe
        usesFields = data.fields.contains { design.chipUses(of: $0.id).contains(.chip) }
    }

    /// The recipe for one person; as it's written, for nobody.
    func recipe(for record: BadgeRecord?) -> ChipRecipe {
        guard let record, usesFields else { return recipe }
        return design.merged(with: record, context: context).chip ?? ChipRecipe()
    }

    /// The field each chip's number goes in; nil when the badge doesn't keep them.
    var numberField: DataField? { design.chipNumberField }

    /// A chip's number as the badge writes it; nil when the chip gives none of its own.
    func number(from reading: ChipReading) -> String? { design.chipNumber(from: reading)?.value }

    /// What keeps a person's card from being written, whichever card it is; nil when nothing's known to.
    func trouble(for record: BadgeRecord?) -> ChipError? { recipe(for: record.map(withNumber)).problems.first }

    /// Names in braces in the words that no field has, which are written as they are on everybody's card.
    var strayNames: [String] {
        design.data.chipProblems(recipe, for: BadgeRecord(), context: context).compactMap { if case let .unknownField(name) = $0 { name } else { nil } }
    }

    /// The names of the fields in the words that a person has nothing in, or that this version can't work out. The one the chip's number goes in
    /// is filled as the card's read.
    func emptyFields(for record: BadgeRecord) -> [String] {
        var seen = Set<FieldID>()
        return design.data.chipProblems(recipe, for: record, context: context).compactMap { problem in
            switch problem {
            case let .emptyField(id), let .unknownFormula(id): return seen.insert(id).inserted ? design.data.field(id: id)?.name : nil
            default: return nil
            }
        }
    }

    /// Whether some of what's on a person's card already stays there, because they have nothing to put in its place: a sector or a file of its own,
    /// or all that phones are told.
    func leavesSomething(for record: BadgeRecord) -> Bool {
        let theirs = recipe(for: withNumber(record))
        let isWritten = theirs.messages.contains { !$0.words.isBlank }, wouldBe = recipe.messages.contains { !$0.words.isBlank }
        return (wouldBe && !isWritten) || zip(recipe.sectors, theirs.sectors).contains { !$0.words.isEmpty && $1.words.isEmpty }
            || zip(recipe.files, theirs.files).contains { !$0.words.isEmpty && $1.words.isEmpty }
    }

    /// A person with some chip's number, since theirs isn't known until their card's there and the words can have it in them.
    func withNumber(_ record: BadgeRecord) -> BadgeRecord {
        guard let field = numberField?.id, record[field].isBlank else { return record }
        var record = record
        record[field] = recipe.numberFormat.example
        return record
    }
}

extension StringProtocol {
    /// Whether there's nothing in it to read.
    nonisolated var isBlank: Bool { allSatisfy(\.isWhitespace) }
}

extension ChipRecipe {
    /// Whether there's anything to put on a card, besides reading its number.
    nonisolated var writes: Bool { messages.contains { !$0.words.isBlank } || sectors.contains { !$0.words.isEmpty } || writesFiles }
    /// Whether some of that goes in files of a MIFARE DESFire card.
    nonisolated var writesFiles: Bool { files.contains { !$0.words.isEmpty } }
}

/// How a recipe comes out for everyone: how much room the longest takes, and who it can't be written for.
nonisolated struct ChipReport: Equatable, Sendable {
    struct Person: Equatable, Sendable {
        var record: RecordID
        var title: String
        var trouble: ChipError
    }

    private(set) var count = 0
    /// The most bytes anybody's messages take, and whose they are.
    private(set) var largest = 0
    private(set) var largestTitle = ""
    /// How many can't be written, and the first of them.
    private(set) var failures = 0
    private(set) var firstFailure: Person?
    /// How many have nothing in a field that's written.
    private(set) var blanks = 0

    /// Looks at every record. For thousands it takes a moment, so it's for work off the main thread: it stops, and is nil, when it's canceled.
    init?(_ people: ChipPeople, records: [BadgeRecord], data: BadgeData, isCancelled: () -> Bool = { false }) {
        var largestIndex: Int?, failure: (index: Int, trouble: ChipError)?
        for (index, record) in records.enumerated() {
            if index.isMultiple(of: 64), isCancelled() { return nil }
            let recipe = people.recipe(for: people.withNumber(record)), bytes = recipe.messageSize
            if bytes > largest { (largest, largestIndex) = (bytes, index) }
            if let trouble = recipe.problems.first {
                failures += 1
                if failure == nil { failure = (index, trouble) }
            } else if !people.emptyFields(for: record).isEmpty {
                blanks += 1
            }
        }
        count = records.count
        if let largestIndex { largestTitle = data.title(of: records[largestIndex], context: people.context) }
        firstFailure = failure.map { Person(record: records[$0.index].id, title: data.title(of: records[$0.index], context: people.context), trouble: $0.trouble) }
    }
}
