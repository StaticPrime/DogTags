import AppKit
import DogTagsKit
import SwiftUI

/// How far some work has come. The work counts from its own thread and the sheet reads it from the main one.
nonisolated final class WorkProgress: @unchecked Sendable {
    let total: Int
    private let lock = NSLock()
    private var count = 0

    init(total: Int) { self.total = max(total, 1) }

    var done: Int { lock.withLock { count } }
    func add(_ more: Int = 1) { lock.withLock { count += more } }
}

/// Work on many badges off the main thread. When it takes more than a moment, a sheet shows how far it's come, with Cancel.
enum OutputWork {
    /// How long work goes on before its sheet shows.
    static var patience = Duration.milliseconds(500)

    /// Runs `work` and gives back what it makes, once its sheet has gone. Throws `CancellationError` when it's canceled.
    ///
    /// - Parameter title: What's being done, with how many: "Exporting 120 badges…".
    static func run<Value: Sendable>(_ title: String, total: Int, on window: NSWindow,
                                     _ work: @escaping @Sendable (WorkProgress) async throws -> Value) async throws -> Value {
        let progress = WorkProgress(total: total)
        let working = Task.detached(priority: .userInitiated) { try await work(progress) }
        let waiting = Task { [weak window] () -> PhotoSheet? in
            try await Task.sleep(for: patience)
            guard let window, window.attachedSheet == nil else { return nil }
            // A badge that's been closed has no window for a sheet: one would bring it back. The work goes on without it.
            if let badge = window.windowController as? BadgeWindowController, !badge.isBadgeOpen { return nil }
            return PhotoSheet.present(on: window, title: title, cleanUp: { working.cancel() }) { close in
                WorkProgressView(title: title, progress: progress, cancel: close)
            }
        }
        let result = await working.result
        waiting.cancel()
        // Asked before the sheet goes, since its going cancels.
        let wasCanceled = working.isCancelled
        if let sheet = try? await waiting.value { sheet.close() }
        if wasCanceled { throw CancellationError() }
        return try result.get()
    }
}

/// The sheet over work that takes a while.
struct WorkProgressView: View {
    let title: String
    let progress: WorkProgress
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                let done = min(progress.done, progress.total)
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: Double(done), total: Double(progress.total)).accessibilityLabel(title)
                    Text("\(done.formatted()) of \(progress.total.formatted())").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 340)
    }
}
