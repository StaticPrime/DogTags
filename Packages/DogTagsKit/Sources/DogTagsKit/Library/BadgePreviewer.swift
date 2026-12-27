import CoreGraphics
import Foundation

/// Makes `BadgePreview`'s pictures for Finder's two extensions, a few files at a time, and answers in time whatever a file does.
///
/// A drawing stops itself between two layers once it has taken too long or too much memory. One that hangs inside a layer (a PDF crafted
/// to never end, say) can't be stopped from outside, so the answer goes out without it, and if it still goes on after that, or takes ever more
/// memory, `onStuck` is called: an extension ends itself, and macOS starts it again for the next file. Whoever waits for a turn is answered
/// first.
public final class BadgePreviewer: @unchecked Sendable {
    /// How long a picture may take once its turn has come, and how much longer it may then take to stop, in seconds.
    private let seconds: Double
    private let patience: Double
    private let memory: RenderCare.Memory?
    private let onStuck: @Sendable () -> Void
    private let queue = OperationQueue()
    /// Designs are drawn one at a time. Files that have a picture of their own don't wait for them.
    private let turn = RenderTurn()

    /// Room for a design with nested groups as deep as `PreviewLimits` lets them be. The queue's own threads have a thirtieth of it.
    private static let stackSize = 16 << 20
    /// More than any real card takes: a third of it lets go of what's kept, and all of it gives up. A layer may take twice that, since the
    /// largest pictures come close to it (see `PreviewLimits.unpackedPicture`).
    private static let usualMemory = RenderCare.Memory(tidiesAt: 128 << 20, givesUpAt: 384 << 20, endsAt: 768 << 20)
    /// How long those who still wait have to answer when one is stuck, in seconds. All they can show is the picture in their file.
    private static let lastAnswers = 0.25

    /// - Parameter onStuck: Called when a picture never ends, on any thread. Nothing asked for after that is drawn.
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

    /// The file, mapped wherever it is, so only the parts that are looked at are read, and they take no memory of the program's own. `Data` only
    /// maps one on the Mac's own disk, and reads any other whole, however large. What's gone by the time it's looked at (the disk was taken out,
    /// or the file cut short) comes out as zeros, where it would otherwise end the program. Nil when it can't be opened, or isn't a file.
    static func read(_ url: URL) -> Data? {
        // Without waiting: a pipe opens once somebody writes into it.
        let file = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, let size = Int(exactly: info.st_size),
              let bytes = mmap(nil, size, PROT_READ, MAP_PRIVATE | MAP_RESILIENT_MEDIA, file, 0), bytes != MAP_FAILED else { return nil }
        return Data(bytesNoCopy: bytes, count: size, deallocator: .unmap)
    }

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
            var isAnswered = false
            while isDone.wait(timeout: .now() + 0.05) == .timedOut {
                let isTooLarge = care.isOutOfMemory
                // A little longer than the drawing gives itself, which then has nothing to show anyway.
                if !isAnswered, isTooLarge || care.isOverdue(by: 0.5) {
                    answer(nil)
                    isAnswered = true
                }
                if isTooLarge || care.isOverdue(by: 0.5 + patience) { return end() }
            }
            if !isAnswered { answer(made.picture) }
        }
    }

    /// Has everyone who waits for a turn answer without one, and then says it's stuck, once.
    private func end() {
        guard turn.end() else { return }
        Thread.sleep(forTimeInterval: Self.lastAnswers)
        onStuck()
    }

    /// Set on the thread that draws before it says it's done, and only read after.
    private final class Made: @unchecked Sendable {
        var picture: CGImage?
    }
}
