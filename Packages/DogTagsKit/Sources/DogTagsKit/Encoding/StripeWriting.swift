import Foundation

extension StripeTrack {
    // PLACEHOLDER (stripe worker)
    /// The most characters a track holds between its marks.
    public var capacity: Int { 0 }

    // PLACEHOLDER (stripe worker)
    public func allows(_ character: Character) -> Bool { false }

    // PLACEHOLDER (stripe worker)
    /// A track's text with its start and end marks ("%…?" on track 1, ";…?" on the others), checked. Empty text gives an empty
    /// string: the track is left alone.
    public func marked(_ text: String) throws -> String { "" }

    // PLACEHOLDER (stripe worker)
    /// The bits written to the track for marked text: each character with its parity, lowest bit first, and the check character
    /// (LRC) after them.
    public func bits(_ marked: String) throws -> [Bool] { [] }
}

extension StripeError: LocalizedError {
    // PLACEHOLDER (stripe worker)
    /// A sentence for the screen: "Track 2 takes digits only, not “A”."
    public var errorDescription: String? { nil }
}
