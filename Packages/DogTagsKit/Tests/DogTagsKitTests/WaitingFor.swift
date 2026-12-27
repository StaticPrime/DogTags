import Foundation

/// What a test waited for and never came.
struct NeverCame: Error, CustomStringConvertible {
    var what: String
    var seconds: Double
    var description: String { "It waited \(seconds) seconds for this, which never came: \(what)" }
}

/// Waits until something is so, looking again and again. A Mac with much to do may take its time, but a test that waits for what can't come any
/// more says what that was.
func waits(for what: String, within seconds: Double = 60, until isSo: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(seconds)
    while !isSo() {
        guard ContinuousClock.now < end else { throw NeverCame(what: what, seconds: seconds) }
        try await Task.sleep(for: .milliseconds(5))
    }
}
