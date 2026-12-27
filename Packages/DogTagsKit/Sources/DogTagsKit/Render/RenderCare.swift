import Foundation

/// Keeps a drawing from taking long or much memory, where nobody can stop it: the pictures Finder asks for just by showing a folder,
/// whose files can be anybody's.
///
/// A drawing that has one (see `RenderOptions.care`) asks `isOver` before each layer. Once it's over, none of the layers still to come
/// are drawn, and whoever asked throws away what there is. A single layer isn't cut short: `BadgePreviewer` sees to one that never ends.
final class RenderCare: @unchecked Sendable {
    /// How much memory the program may use, in bytes: before what's kept between drawings goes, before it gives up, and before a layer that
    /// still takes more isn't waited for.
    struct Memory: Sendable {
        var tidiesAt: Int
        var givesUpAt: Int
        var endsAt = Int.max
    }

    /// When its time is up; nil while it waits for its turn, which isn't its own time.
    private var end: UInt64?
    private let memory: Memory?
    /// For a program that makes many pictures at once: taken by the one that draws, so that what drawing keeps is only ever one file's.
    private let turn: RenderTurn?
    private let letGo: @Sendable () -> Void
    private let lock = NSLock()
    private var hasGivenUp = false

    /// - Parameters:
    ///   - seconds: How long it may go on from now. Time the Mac sleeps doesn't count.
    ///   - memory: For a program that does nothing but this. Everything the program uses counts, and what every drawing in it has kept goes,
    ///     so it's nil for any other.
    ///   - turn: See `inTurn`.
    ///   - letGo: Lets go of what drawing keeps.
    init(seconds: Double, memory: Memory? = nil, turn: RenderTurn? = nil, letGo: @escaping @Sendable () -> Void = RenderCaches.empty) {
        end = DispatchTime.now().uptimeNanoseconds &+ UInt64(min(max(seconds, 0), 3600) * 1e9)
        self.memory = memory
        self.turn = turn
        self.letGo = letGo
    }

    /// Draws once nobody else does, and with a limit to memory, lets go of what drawing kept; nil when its turn never comes, its time is up, or
    /// its drawing was cut short.
    func inTurn<Drawn>(_ draw: () -> Drawn?) -> Drawn? {
        if let turn {
            let began = DispatchTime.now().uptimeNanoseconds, planned = lock.withLock {
                defer { end = nil }
                return end
            }
            let isTaken = turn.take()
            lock.withLock { end = planned.map { $0 &+ (DispatchTime.now().uptimeNanoseconds &- began) } }
            guard isTaken else { return nil }
        }
        defer {
            if memory != nil { letGo() }
            turn?.giveBack()
        }
        guard !isOver, let drawn = draw(), !isOver else { return nil }
        return drawn
    }

    /// Whether it's to stop. Once it is, it stays so.
    var isOver: Bool {
        lock.withLock {
            if hasGivenUp { return true }
            if let end, DispatchTime.now().uptimeNanoseconds >= end { hasGivenUp = true }
            if let memory, !hasGivenUp, Self.memoryUsed > memory.tidiesAt {
                letGo()
                if Self.memoryUsed > memory.givesUpAt { hasGivenUp = true }
            }
            return hasGivenUp
        }
    }

    /// Whether its time was up this many seconds ago.
    func isOverdue(by seconds: Double) -> Bool {
        guard let end = lock.withLock({ end }) else { return false }
        return DispatchTime.now().uptimeNanoseconds >= end &+ UInt64(seconds * 1e9)
    }

    /// Whether the program uses more memory than any layer may take.
    var isOutOfMemory: Bool { memory.map { $0.endsAt < .max && Self.memoryUsed > $0.endsAt } ?? false }

    /// What the program uses now, in bytes, as macOS counts it against a program's limit.
    static var memoryUsed: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(clamping: info.phys_footprint) : 0
    }
}

/// Whose turn it is to draw: one at a time, until one never gives its turn back.
final class RenderTurn: @unchecked Sendable {
    private let condition = NSCondition()
    private var isTaken = false, isOver = false

    /// Waits for a turn. False when there won't be any more.
    func take() -> Bool {
        condition.withLock {
            while isTaken, !isOver { condition.wait() }
            if !isOver { isTaken = true }
            return !isOver
        }
    }

    func giveBack() {
        condition.withLock {
            isTaken = false
            condition.signal()
        }
    }

    /// Nobody gets a turn from now on, and whoever waits for one is told. False when it was so already.
    func end() -> Bool {
        condition.withLock {
            defer { isOver = true }
            condition.broadcast()
            return !isOver
        }
    }
}

/// Everything drawing keeps between one time and the next, for the whole program.
enum RenderCaches {
    /// Lets go of all of it. What's drawn next is made again.
    static func empty() {
        RenderImageCache.shared.removeAll()
        RenderTextCache.shared.removeAll()
        RenderBarcodeCache.shared.removeAll()
        PatternCache.shared.removeAll()
        IridescenceCache.shared.removeAll()
        RenderMicrotext.forgetLayouts()
        RenderLooks.forgetFades()
        RenderPaint.forgetAlphaMasks()
    }
}
