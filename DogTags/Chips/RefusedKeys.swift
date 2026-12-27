import DogTagsKit
import Foundation

/// Which cards refused which keys, so that no card is ever given the same wrong key twice. MIFARE DESFire cards can count wrong keys and close for
/// good after too many, and a reader that loses a card for a moment finds it again as if it had just been put down.
///
/// It's kept until DogTags quits and nowhere else, and has nothing of the keys in it.
final class RefusedKeys {
    static let shared = RefusedKeys()

    /// The most that are remembered, which is more cards than anybody goes through with a wrong key.
    private static let most = 10_000

    private struct Refusal: Hashable {
        /// The card's number; nil for one that gives another each time.
        var chip: Data?
        var application: Int
        var use: ChipFile.Use
        /// The keys the badge has for that, as something that only tells whether they're the same.
        var keys: Data
    }

    private var refusals: Set<Refusal> = []

    /// Remembers a card that said no to a key, going by what went wrong.
    func note(_ error: ChipError, by chip: Data?, writing recipe: ChipRecipe, with keys: OpenSectorKeys) {
        guard case let .wrongFileKey(number, use) = error, refusals.count < Self.most, let application = recipe.applications.first(where: { $0.number == number }) else { return }
        refusals.insert(Self.refusal(chip, application, use, keys))
    }

    /// What a card would say if it were given these keys, when it's known to; nil when it isn't.
    func known(by chip: Data?, writing recipe: ChipRecipe, with keys: OpenSectorKeys) -> ChipError? {
        guard !refusals.isEmpty else { return nil }
        for application in recipe.applications {
            for use in ChipFile.Use.allCases where refusals.contains(Self.refusal(chip, application, use, keys)) { return .wrongFileKey(application: application.number, use) }
        }
        return nil
    }

    private static func refusal(_ chip: Data?, _ application: ChipApplication, _ use: ChipFile.Use, _ keys: OpenSectorKeys) -> Refusal {
        let chosen: [ChipFile.Key] = switch use {
        case .master: Array(application.keys.prefix(1))
        case .write: application.files.map(\.writeKey)
        case .read: application.files.compactMap(\.readKey)
        }
        let ids = chosen.compactMap { if case let .kept(id, _) = $0 { id } else { nil } }
        // A card's own keys are others than the ones they're made from.
        let ownness = Data([application.files.first?.hasOwnKeys == true ? 1 : 0])
        return Refusal(chip: chip, application: application.number, use: use, keys: ownness + keys.fingerprint(of: ids))
    }
}
