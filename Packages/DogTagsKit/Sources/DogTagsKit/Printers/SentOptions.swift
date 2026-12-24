import Foundation

/// The options DogTags has put among a print's settings, and what was there before. When a choice changes, the ones the last choice
/// needed and the new one doesn't are taken out again, and nothing set in the driver's own pane is touched.
public struct SentOptions: Hashable, Sendable {
    public struct Option: Hashable, Sendable {
        public var value: String
        /// What the settings had for it before DogTags' first change; nil for nothing.
        public var before: String?

        public init(value: String, before: String? = nil) {
            self.value = value
            self.before = before
        }
    }

    /// By the driver's words.
    public private(set) var options: [String: Option]

    public init(_ options: [String: Option] = [:]) { self.options = options }

    /// Changes a print's settings from the options sent so far to `wanted`.
    ///
    /// One that's no longer wanted goes back to what it was, unless someone has set it to something else since: then it's theirs.
    ///
    /// - Parameter settings: What the print is set to, by the driver's words.
    public mutating func change(_ settings: inout [String: String], to wanted: [String: String]) {
        for (keyword, option) in options where wanted[keyword] == nil {
            if settings[keyword] == option.value { settings[keyword] = option.before }
            options[keyword] = nil
        }
        for (keyword, value) in wanted {
            options[keyword] = Option(value: value, before: options[keyword].map(\.before) ?? settings[keyword])
            settings[keyword] = value
        }
    }

    /// Takes out everything DogTags has put in, for a print that's now set to another printer. What was there before isn't put
    /// back, since it was for the last one, but what someone has set since stays.
    public mutating func takeOut(of settings: inout [String: String]) {
        for (keyword, option) in options where settings[keyword] == option.value { settings[keyword] = nil }
        options = [:]
    }

    // MARK: Kept with the settings

    /// As a list that print settings can hold, so a preset that has the options has these too.
    public var list: [String: [String]] { options.mapValues { [$0.value] + ($0.before.map { [$0] } ?? []) } }

    /// Reads such a list. It may have been changed by something else, so what can't be read is left out.
    public init(list: Any?) {
        let list = list as? [String: Any] ?? [:]
        self.init(list.compactMapValues { item in
            guard let values = item as? [String], (1...2).contains(values.count) else { return nil }
            return Option(value: values[0], before: values.count > 1 ? values[1] : nil)
        })
    }
}
