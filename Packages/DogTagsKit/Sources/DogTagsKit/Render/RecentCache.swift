import Foundation

/// Values kept while they're used: past a cost, or a number of them, the ones that were used longest ago go. Safe from any thread.
final class RecentCache<Key: Hashable, Value>: @unchecked Sendable {
    private struct Entry {
        var value: Value
        var cost: Int
        var lastUse: UInt64
    }

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]
    private var total = 0
    private var uses: UInt64 = 0
    private let costLimit: Int
    private let countLimit: Int

    init(costLimit: Int = .max, countLimit: Int) {
        self.costLimit = costLimit
        self.countLimit = max(countLimit, 1)
    }

    subscript(key: Key) -> Value? {
        lock.withLock {
            uses += 1
            guard let index = entries.index(forKey: key) else { return nil }
            entries.values[index].lastUse = uses
            return entries.values[index].value
        }
    }

    /// Keeps a value. One that costs more than there's room for is kept alone.
    func keep(_ value: Value, for key: Key, cost: Int = 1) {
        lock.withLock { put(value, for: key, cost: cost) }
    }

    /// Keeps a value unless there's one already, from another thread that made it at the same time. Gives the one that's kept, so everyone
    /// has the same.
    func keepFirst(_ value: Value, for key: Key, cost: Int = 1) -> Value {
        lock.withLock {
            if let first = entries[key]?.value { return first }
            put(value, for: key, cost: cost)
            return value
        }
    }

    /// With the lock held.
    private func put(_ value: Value, for key: Key, cost: Int) {
        uses += 1
        if let old = entries.updateValue(Entry(value: value, cost: cost, lastUse: uses), forKey: key) { total -= old.cost }
        total += cost
        guard entries.count > countLimit || total > costLimit else { return }
        // Down to three quarters, so it isn't gone through for every one that's added.
        for (oldKey, entry) in entries.sorted(by: { $0.value.lastUse < $1.value.lastUse }) where oldKey != key {
            guard entries.count > countLimit * 3 / 4 || total > costLimit / 4 * 3 else { break }
            entries[oldKey] = nil
            total -= entry.cost
        }
    }

    func removeAll() {
        lock.withLock {
            entries.removeAll()
            total = 0
        }
    }

    var count: Int { lock.withLock { entries.count } }
    var cost: Int { lock.withLock { total } }
}
