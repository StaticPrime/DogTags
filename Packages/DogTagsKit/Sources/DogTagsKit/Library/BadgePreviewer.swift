import CoreGraphics
import Foundation

/// Makes `BadgePreview`'s pictures for Finder's two extensions, a few files at a time, and answers in time whatever a file does.
///
/// A drawing stops itself between two layers once it has taken too long or too much memory. One that hangs inside a layer (a PDF crafted
/// to never end, say) can't be stopped from outside, so the answer goes out without it, and if it still goes on after that, `onStuck` is
/// called: an extension ends itself, and macOS starts it again for the next file.
public final class BadgePreviewer: @unchecked Sendable {
    /// How long a picture may take once its turn has come, and how much longer it may then take to stop, in seconds.
    private let seconds: Double
    private let patience: Double
    private let memory: RenderCare.Memory?
    private let onStuck: @Sendable () -> Void
    private let queue = OperationQueue()
    /// Designs are drawn one at a time. Files that have a picture of their own don't wait for them.
    private let turn = NSLock()

    /// Room for a design with nested groups as deep as `PreviewLimits` lets them be. The queue's own threads have a thirtieth of it.
    private static let stackSize = 16 << 20
    /// More than any real card takes: a third of it lets go of what's kept, and all of it gives up.
    private static let usualMemory = RenderCare.Memory(tidiesAt: 128 << 20, givesUpAt: 384 << 20)

    /// - Parameter onStuck: Called when a picture never ends, on any thread. Nothing asked for after that may be answered.
    public convenience init(onStuck: @escaping @Sendable () -> Void) {
        self.init(seconds: BadgePreview.usualSeconds, patience: 5, memory: Self.usualMemory, onStuck: onStuck)
    }

    init(seconds: Double, patience: Double, memory: RenderCare.Memory? = nil, onStuck: @escaping @Sendable () -> Void) {
        (self.seconds, self.patience, self.memory, self.onStuck) = (seconds, patience, memory, onStuck)
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
    }

    /// The icon of the badge file at `url`, as large as fits in `box` pixels. `answer` is called once, on another thread; with nil when there's
    /// no picture of it.
    public func icon(ofFileAt url: URL, fitting box: CGSize, answer: @escaping @Sendable (CGImage?) -> Void) {
        picture(answer: answer) { care in Self.read(url).flatMap { BadgePreview.icon(of: $0, fitting: box, care: care) } }
    }

    /// Every side of the badge in the file at `url`. `answer` is called as for an icon.
    public func sides(ofFileAt url: URL, answer: @escaping @Sendable (CGImage?) -> Void) {
        picture(answer: answer) { care in Self.read(url).flatMap { BadgePreview.sides(of: $0, pixelsPerPoint: 2, care: care) } }
    }

    /// A file on this Mac's disk is mapped, so only the parts that are looked at are read, and they take no memory of the program's own.
    private static func read(_ url: URL) -> Data? { try? Data(contentsOf: url, options: .mappedIfSafe) }

    /// Makes a picture on a thread of its own, and answers when it's done or time is up.
    func picture(answer: @escaping @Sendable (CGImage?) -> Void, make: @escaping @Sendable (RenderCare) -> CGImage?) {
        queue.addOperation { [self] in
            let care = RenderCare(seconds: seconds, memory: memory, turn: turn), made = Made(), isDone = DispatchSemaphore(value: 0)
            let thread = Thread {
                autoreleasepool { made.picture = make(care) }
                isDone.signal()
            }
            thread.stackSize = Self.stackSize
            thread.qualityOfService = .userInitiated
            thread.start()
            // A little longer than the drawing gives itself, which then has nothing to show anyway.
            if isDone.wait(timeout: .now() + seconds + 0.5) == .success { return answer(made.picture) }
            answer(nil)
            if isDone.wait(timeout: .now() + patience) == .timedOut { onStuck() }
        }
    }

    /// Set on the thread that draws before it says it's done, and only read after.
    private final class Made: @unchecked Sendable {
        var picture: CGImage?
    }
}
