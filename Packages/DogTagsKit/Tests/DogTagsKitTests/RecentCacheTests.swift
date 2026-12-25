import Foundation
import Testing
@testable import DogTagsKit

/// Values kept while they're used.
@Suite struct RecentCacheTests {
    @Test func theOldestGoFirst() {
        let cache = RecentCache<Int, String>(countLimit: 8)
        for key in 0..<8 { cache.keep("\(key)", for: key) }
        #expect(cache.count == 8 && cache[0] == "0")
        cache.keep("8", for: 8)
        // The first one was just used; the ones after it weren't.
        #expect(cache.count == 6 && cache[0] == "0" && cache[1] == nil && cache[8] == "8")
    }

    @Test func costsAreCounted() {
        let cache = RecentCache<Int, Int>(costLimit: 100, countLimit: 1_000)
        for key in 0..<500 { cache.keep(key, for: key, cost: 10) }
        #expect(cache.cost <= 100 && cache.count <= 10 && cache[499] == 499)
        for _ in 0..<50 { cache.keep(1, for: 1, cost: 10) }
        #expect(cache.cost == cache.count * 10)
        // Something larger than there's room for is kept, but alone.
        cache.keep(7, for: 7, cost: 5_000)
        #expect(cache[7] == 7 && cache.count == 1)
    }

    @Test func manyThreadsAtOnce() {
        let cache = RecentCache<Int, Int>(costLimit: 200, countLimit: 50)
        DispatchQueue.concurrentPerform(iterations: 4_000) { index in
            let key = index % 90
            if let known = cache[key] { #expect(known == key) } else { cache.keep(key, for: key, cost: key % 7) }
        }
        #expect(cache.count <= 50 && cache.cost <= 200)
    }
}
