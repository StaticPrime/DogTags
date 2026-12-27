import AppKit
import DogTagsKit
import SwiftUI

/// A spreadsheet, text file or database that's been read, to import from.
nonisolated struct ReadTable: Sendable {
    /// What it's called: a file's name, or for a database what was read and where: "staff in hr".
    var fileName: String
    var tables: [DataTable]
    /// The kind of database it came from; nil for a file. Its columns' names are always its first row.
    var database: DatabaseKind?
    /// A database's columns that were left out, for holding pictures or other data that isn't text.
    var skippedColumns: [String] = []
    /// A text file's bytes, to read again another way; nil for a spreadsheet, which says how its text is stored.
    private(set) var text: Data?
    /// How a text file's characters were taken to be stored.
    private(set) var encoding: TableEncoding?
    /// Whether someone chose `encoding`, rather than it being worked out.
    private(set) var isEncodingChosen = false

    /// The largest file taken on, in bytes: past the largest the package reads.
    private static let largestFile = 256 << 20

    /// Reads a file's tables, a text file's characters the way someone chose if they did, unless they're plainly Unicode: a linked
    /// file can have been saved again that way since. It can take seconds for a large one: call it off the main thread.
    static func read(_ file: URL, encoding: TableEncoding? = nil) throws -> ReadTable {
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        guard let format = TableFormat(fileExtension: file.pathExtension) else { throw RecordsProblem.notATable }
        let data: Data
        do {
            guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= largestFile else { throw TableFileError.tooLarge }
            data = try Data(contentsOf: file)
        } catch let error as TableFileError {
            throw error
        } catch {
            throw RecordsProblem.cantOpen(error.localizedDescription)
        }
        let isText = format == .csv || format == .tsv, detected = isText ? TableFile.detectedEncoding(of: data) : nil
        let encoding = isUnicode(detected) ? nil : encoding
        var read = ReadTable(fileName: file.lastPathComponent, tables: try TableFile.read(data, format: format, encoding: encoding))
        if isText {
            read.text = data
            read.encoding = encoding ?? detected
            read.isEncodingChosen = encoding != nil
        }
        return read
    }

    /// Whether it's worth asking how the characters are stored: Unicode can be told for certain, and the rest can't.
    var asksForEncoding: Bool { text != nil && (isEncodingChosen || !Self.isUnicode(encoding)) }

    private static func isUnicode(_ encoding: TableEncoding?) -> Bool { encoding == .utf8 || encoding == .utf16 }

    /// The same file with its characters read another way.
    func read(as encoding: TableEncoding) -> ReadTable {
        guard let text, let tables = try? TableFile.read(text, format: .csv, encoding: encoding) else { return self }
        var read = self
        read.tables = tables
        read.encoding = encoding
        read.isEncodingChosen = true
        return read
    }

    /// The sheet with this name; with no name, or in a file with only one sheet, the first.
    func table(named name: String?) -> DataTable? {
        guard let name, tables.count > 1 else { return tables.first }
        return tables.first { $0.name == name }
    }
}

extension DataTable {
    /// Whether there's anything in the rows, headings aside.
    nonisolated func hasRows(under hasHeader: Bool) -> Bool {
        rows.dropFirst(hasHeader ? 1 : 0).contains { $0.contains { $0.text.contains { !$0.isWhitespace } } }
    }
}

/// What can go wrong with a file of records, in words for the person.
nonisolated enum RecordsProblem: LocalizedError, Equatable {
    case notATable
    case cantOpen(String)

    var errorDescription: String? {
        switch self {
        case .notATable: "It isn’t a kind of file records can come from. Use a CSV, TSV, Excel (.xlsx) or OpenDocument (.ods) file."
        case let .cantOpen(reason): reason
        }
    }
}

extension ReadTable {
    /// What was read from a database.
    init(_ answer: DatabaseAnswer) {
        self.init(fileName: answer.name, tables: [answer.rows.table], database: answer.kind, skippedColumns: answer.rows.skippedColumns)
    }
}

extension BadgeWindowController {
    /// Does slow work off the main thread. If it takes more than a moment, a sheet says what's going on, with Cancel, which stops
    /// the waiting at once: `CancellationError`. So does closing the badge.
    func recordsWork<Value: Sendable>(_ message: String, _ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let (results, answer) = AsyncStream.makeStream(of: Result<Value, any Error>.self)
        let task = Task.detached(priority: .userInitiated) {
            do { answer.yield(.success(try await work())) } catch { answer.yield(.failure(error)) }
            answer.finish()
        }
        let stop = {
            task.cancel()
            answer.yield(.failure(CancellationError()))
            answer.finish()
        }
        let waiting = Task { [weak self] in
            try await Task.sleep(for: .milliseconds(600))
            guard let self, document != nil else {
                // Closed meanwhile: a sheet would bring the window back.
                stop()
                return nil as PhotoSheet?
            }
            guard let window, window.attachedSheet == nil else { return nil }
            return PhotoSheet.present(on: window, title: message, cleanUp: stop) { close in
                PhotoProgressView(message: message, cancel: close)
            }
        }
        var result: Result<Value, any Error> = .failure(CancellationError())
        for await first in results { result = first; break }
        waiting.cancel()
        if let sheet = try? await waiting.value { sheet.close() }
        // Nor does anything that's said or asked about it come up over a badge that has been closed.
        guard document != nil else { throw CancellationError() }
        return try result.get()
    }
}
