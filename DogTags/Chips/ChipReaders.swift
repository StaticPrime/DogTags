import DogTagsKit
import Foundation
import Observation

/// The smart card readers plugged into the Mac, and the card on each. PLACEHOLDER (cards worker)
@Observable
final class ChipReaders {
    static let shared = ChipReaders()

    struct Reader: Identifiable, Hashable {
        var id: String { name }
        /// What the reader calls itself.
        var name: String
        var hasCard = false
    }

    private(set) var readers: [Reader] = []

    /// Starts keeping `readers` up to date, until `stop()` has been called as many times.
    func watch() {}
    func stop() {}

    /// Waits for a card on a reader and opens it; it's let go of when `body` ends. Throws `ChipError.cardGone` when none comes in time.
    func withCard<T>(on reader: Reader, within patience: Duration, _ body: (any ChipChannel) async throws -> T) async throws -> T { throw ChipError.cardGone }

    #if DEBUG
    /// Readers for checks, in place of real ones.
    static var standIn: (readers: [Reader], card: (Reader) async throws -> any ChipChannel)?
    #endif
}
