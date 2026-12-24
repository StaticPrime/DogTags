import Foundation

/// What was printed from a badge, and when. It's kept in the badge's file and nowhere else, and isn't part of the design:
/// undoing an edit doesn't unprint a badge.
public struct PrintHistory: Hashable, Sendable {
    /// Oldest first.
    public var jobs: [PrintJob]

    public init(jobs: [PrintJob] = []) {
        self.jobs = jobs
    }

    public var isEmpty: Bool { jobs.isEmpty }

    /// When a record was last printed; nil if it hasn't been.
    public func lastPrinted(_ record: RecordID) -> Date? {
        jobs.last { $0.records.contains { $0.id == record } }?.date
    }

    /// Every record that's been printed.
    public var printedRecordIDs: Set<RecordID> {
        jobs.reduce(into: Set<RecordID>()) { $0.formUnion($1.records.map(\.id)) }
    }

    /// Forgets that these records were printed (a jammed card, say), so they count as unprinted again. A job left with none
    /// goes too.
    public mutating func markUnprinted(_ records: Set<RecordID>) {
        for index in jobs.indices { jobs[index].records.removeAll { records.contains($0.id) } }
        jobs.removeAll { $0.records.isEmpty }
    }
}

/// One print: the records sent to a printer together.
public struct PrintJob: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var date: Date
    /// The printer's name as macOS shows it.
    public var printer: String
    public var sides: [SideKind]
    public var copies: Int
    public var records: [PrintedRecord]

    public init(id: UUID = UUID(), date: Date = Date(), printer: String, sides: [SideKind], copies: Int = 1, records: [PrintedRecord]) {
        self.id = id
        self.date = date
        self.printer = printer
        self.sides = sides
        self.copies = copies
        self.records = records
    }
}

/// A record in a print, with what it was called then, so the history reads the same after the record is changed or deleted.
public struct PrintedRecord: Identifiable, Hashable, Codable, Sendable {
    public var id: RecordID
    public var name: String

    public init(id: RecordID, name: String) {
        self.id = id
        self.name = name
    }
}

// MARK: Reading and writing

extension PrintHistory: Codable {
    private enum CodingKeys: String, CodingKey { case jobs }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(jobs: container.decodeLossyArray(.jobs))
    }
}

extension PrintJob: Codable {
    private enum CodingKeys: String, CodingKey { case id, date, printer, sides, copies, records }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: container.decode(.id, or: UUID()), date: try container.decode(Date.self, forKey: .date),
                  printer: container.decode(.printer, or: ""), sides: container.decodeLossyArray(.sides),
                  copies: max(container.decode(.copies, or: 1), 1), records: container.decodeLossyArray(.records))
    }
}
