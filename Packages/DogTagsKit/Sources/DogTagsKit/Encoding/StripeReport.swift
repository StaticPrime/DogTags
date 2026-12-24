import Foundation

/// How a magnetic stripe comes out for everyone: for each track, who it can't be written for and how many leave part of it empty.
public struct StripeReport: Hashable, Sendable {
    /// Someone whose track can't be written.
    public struct Failure: Hashable, Sendable {
        public var record: RecordID
        /// The record's name.
        public var title: String
        public var error: StripeError
    }

    public struct Track: Hashable, Sendable {
        /// How many records have something the track can't hold, and the first of them.
        public internal(set) var failures = 0
        public internal(set) var firstFailure: Failure?
        /// How many records the track is written for with a field on it empty.
        public internal(set) var blanks = 0

        public init() {}
    }

    /// How many records were looked at.
    public private(set) var count = 0
    private var tracks: [StripeTrack: Track] = [:]

    public subscript(track: StripeTrack) -> Track { tracks[track] ?? Track() }

    /// Looks at every record, finding what `BadgeDesign.problems` does. For thousands it takes a moment, so it's for work off the
    /// main thread: it stops, and is nil, when `isCancelled` says so.
    public init?(_ stripe: MagneticStripe, data: BadgeData, context: ValueContext = ValueContext(), isCancelled: () -> Bool = { false }) {
        let alone = StripeTrack.allCases.filter { !stripe[$0].isEmpty }.map { (track: $0, stripe: MagneticStripe(stripe[$0], on: $0)) }
        for record in data.records {
            if isCancelled() { return nil }
            count += 1
            var finder = ProblemFinder(data: data, record: record, context: context)
            for (track, stripe) in alone {
                finder.problems = []
                finder.check(stripe, on: .back)
                var found = self[track], isBlank = false
                for problem in finder.problems {
                    switch problem.kind {
                    case let .stripe(error):
                        found.failures += 1
                        if found.firstFailure == nil {
                            found.firstFailure = Failure(record: record.id, title: data.title(of: record, context: context), error: error)
                        }
                    case .emptyField, .unknownFormula: isBlank = true
                    default: break
                    }
                }
                if isBlank { found.blanks += 1 }
                tracks[track] = found
            }
        }
    }
}

extension BadgeData {
    /// What's wrong with a track's text for one record, the text's fields filled in, in the kinds `BadgeDesign.problems` has.
    public func stripeProblems(_ text: String, on track: StripeTrack, for record: BadgeRecord, context: ValueContext = ValueContext()) -> [RecordProblem.Kind] {
        var finder = ProblemFinder(data: self, record: record, context: context)
        finder.check(MagneticStripe(text, on: track), on: .back)
        return finder.problems.map(\.kind)
    }
}

private extension MagneticStripe {
    /// A stripe with one track.
    init(_ text: String, on track: StripeTrack) {
        self.init()
        self[track] = text
    }
}
