import DogTagsKit
import Foundation

/// What was written in one run to cards that don't say which one they are, by whose they are. Such a card can only be known by that when it's put
/// down again, and somebody else's words would go over it without anybody noticing.
final class UnnumberedCards {
    private var written: [RecordID: [UUID: Data]] = [:]

    /// Remembers what somebody's card has now. One that's the same for everybody can't be told from the next, and loses nothing by being written again.
    func note(_ recipe: ChipRecipe, of person: RecordID?) {
        guard let person, recipe.writesFiles else { return }
        written[person] = Self.words(of: recipe)
    }

    /// What finds out whose card it is by what's in its files, and throws `ChipEncodingError.holdsAnothers` when that would be lost.
    func approval(of recipe: ChipRecipe, for person: RecordID?) -> @Sendable ([UUID: Data]) throws -> Void {
        let others = written.filter { $0.key != person }, words = Self.words(of: recipe)
        return { held in
            // Nothing's lost where the same goes over it.
            guard words.contains(where: { held[$0.key, default: Data()] != $0.value }) else { return }
            // Somebody can have more files than this person, and those weren't looked at.
            let owner = others.first { _, theirs in
                let seen = theirs.filter { words[$0.key] != nil }
                return !seen.isEmpty && seen.allSatisfy { held[$0.key] == $0.value }
            }
            if let owner { throw ChipEncodingError.holdsAnothers(owner.key) }
        }
    }

    private static func words(of recipe: ChipRecipe) -> [UUID: Data] {
        Dictionary(recipe.files.filter { !$0.words.isEmpty }.map { ($0.id, Data($0.words.utf8.prefix { $0 != 0 })) }) { first, _ in first }
    }
}
