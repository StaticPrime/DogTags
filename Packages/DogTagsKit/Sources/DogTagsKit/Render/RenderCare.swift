import Foundation

/// Keeps a drawing from taking long or much memory, where nobody can stop it: the pictures Finder asks for just by showing a folder,
/// whose files can be anybody's.
///
/// A drawing that has one (see `RenderOptions.care`) asks `isOver` before each layer. Once it's over, none of the layers still to come
/// are drawn, and whoever asked throws away what there is. A single layer isn't cut short: `BadgePreviewer` sees to one that never ends.
final class RenderCare: @unchecked Sendable {
    /// How much memory the program may use before what's kept between drawings goes, and before it gives up, in bytes.
    struct Memory: Sendable {
        var tidiesAt: Int
        var givesUpAt: Int
    }

    private let end: UInt64
    private let memory: Memory?
    /// For a program that makes many pictures at once: held by the one that draws, so that what drawing keeps is only ever one file's.
    private let turn: NSLock?
    private let letGo: @Sendable () -> Void
    private let lock = NSLock()
    private var hasGivenUp = false

    /// - Parameters:
    ///   - seconds: How long it may go on from now. Time the Mac sleeps doesn't count.
    ///   - memory: For a program that does nothing but this. Everything the program uses counts, and what every drawing in it has kept goes,
    ///     so it's nil for any other.
    ///   - turn: See `inTurn`.
    ///   - letGo: Lets go of what drawing keeps.
    init(seconds: Double, memory: Memory? = nil, turn: NSLock? = nil, letGo: @escaping @Sendable () -> Void = RenderCaches.empty) {
        end = DispatchTime.now().uptimeNanoseconds &+ UInt64(min(max(seconds, 0), 3600) * 1e9)
        self.memory = memory
        self.turn = turn
        self.letGo = letGo
    }

    /// Draws once nobody else does, and with a limit to memory, lets go of what drawing kept; nil when its time is up first, or its drawing was cut short.
    func inTurn<Drawn>(_ draw: () -> Drawn?) -> Drawn? {
        if let turn {
            let now = DispatchTime.now().uptimeNanoseconds
            guard turn.lock(before: Date(timeIntervalSinceNow: end > now ? Double(end - now) / 1e9 : 0)) else { return nil }
        }
        defer {
            if memory != nil { letGo() }
            turn?.unlock()
        }
        guard !isOver, let drawn = draw(), !isOver else { return nil }
        return drawn
    }

    /// Whether it's to stop. Once it is, it stays so.
    var isOver: Bool {
        lock.withLock {
            if hasGivenUp { return true }
            if DispatchTime.now().uptimeNanoseconds >= end { hasGivenUp = true }
            if let memory, !hasGivenUp, Self.memoryUsed > memory.tidiesAt {
                letGo()
                if Self.memoryUsed > memory.givesUpAt { hasGivenUp = true }
            }
            return hasGivenUp
        }
    }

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
