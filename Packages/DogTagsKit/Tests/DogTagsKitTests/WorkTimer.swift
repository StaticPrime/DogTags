import CryptoKit
import Foundation

/// Times work for tests that say how fast something has to be.
///
/// It counts this thread's processor time, not the clock's, so tests running at the same time don't count. macOS also runs
/// everything several times slower when it holds background work back (while a game is played, say), so a fixed piece of work
/// is timed before and after, and what's measured is scaled down by however much slower than usual that went.
enum WorkTimer {
    /// How many seconds `work` takes, with the Mac at its usual speed.
    static func seconds(_ work: () throws -> Void) rethrows -> Double {
        let before = yardstick()
        let start = now
        try work()
        let spent = Double(now - start) / 1e9
        return spent / max((before + yardstick()) / 2 / usualYardstick, 1)
    }

    private static var now: UInt64 { clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) }
    private static let bytes = Data(repeating: 0xA5, count: 4 << 20)
    /// About what the yardstick takes on an Apple silicon Mac that isn't busy, in seconds. A slower Mac only gets more time.
    static let usualYardstick = 0.0018

    /// The seconds a system library takes over a fixed piece of work: the same in debug and release builds of the tests.
    static func yardstick() -> Double {
        let start = now
        for _ in 0..<3 { _ = SHA256.hash(data: bytes) }
        return Double(now - start) / 3e9
    }
}
