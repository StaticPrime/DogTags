import Foundation

/// Where pictures are read, cropped and cleaned up: a few at a time, off the main thread, however many are asked for. The
/// work waits on ImageIO and Vision, so it has threads of its own rather than holding up Swift's shared ones.
public enum PictureWork {
    /// The most pictures worked on at once.
    public static let parallelism = min(max(ProcessInfo.processInfo.activeProcessorCount - 2, 2), 6)

    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.pugglesoft.dogtags.pictures"
        queue.maxConcurrentOperationCount = parallelism
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// Runs `work` on one of the picture threads. Work whose task is canceled before its turn comes isn't started.
    public static func run<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        let ticket = Ticket()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.addOperation {
                    guard !ticket.isCanceled else { return continuation.resume(throwing: CancellationError()) }
                    // Pictures leave temporary objects behind; this lets go of them after each one.
                    continuation.resume(with: Result { try autoreleasepool { try work() } })
                }
            }
        } onCancel: {
            ticket.cancel()
        }
    }

    /// Whether some work is still wanted.
    private final class Ticket: @unchecked Sendable {
        private let lock = NSLock()
        private var canceled = false

        var isCanceled: Bool { lock.withLock { canceled } }
        func cancel() { lock.withLock { canceled = true } }
    }
}
