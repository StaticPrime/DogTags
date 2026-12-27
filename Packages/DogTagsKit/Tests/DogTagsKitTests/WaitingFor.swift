import Foundation

/// What a test waited for and never came.
struct NeverCame: Error, CustomStringConvertible {
    var what: String
    var description: String { "It was looked for again and again, and never came: \(what)" }
}

/// Waits until something is so, looking again and again, for a minute or so. The looks are counted rather than the seconds: on a Mac with much to
/// do both take longer. A test that waits for what can't come any more says what that was.
func waits(for what: String, until isSo: () -> Bool) async throws {
    for _ in 0..<10_000 {
        if isSo() { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    throw NeverCame(what: what)
}
