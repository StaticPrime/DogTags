import Foundation

// Reading designs leniently: a value that's missing or can't be read takes its default, and a layer that can't be read
// is skipped, so a file from a newer DogTags, or a damaged one, opens with everything that can be kept.

extension KeyedDecodingContainer {
    /// The value for `key`, or `fallback` when it's missing or can't be read.
    func decode<T: Decodable>(_ key: Key, or fallback: @autoclosure () -> T) -> T {
        guard contains(key), let value = try? decode(T.self, forKey: key) else { return fallback() }
        return value
    }

    /// The elements of the array for `key` that can be read, skipping the rest; empty if there's no array.
    func decodeLossyArray<T: Decodable>(_ key: Key, of type: T.Type = T.self) -> [T] {
        guard contains(key), let items = try? decode([Lossy<T>].self, forKey: key) else { return [] }
        return items.compactMap(\.value)
    }
}

/// One element of an array, or nil when it can't be read.
struct Lossy<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}
