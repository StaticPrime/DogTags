import AppKit
import DogTagsKit
import SwiftUI

/// A spreadsheet or text file that's been read, to import from.
nonisolated struct ReadTable: Sendable {
    var fileName: String
    var tables: [DataTable]

    /// The largest file taken on, in bytes: past the largest the package reads.
    private static let largestFile = 256 << 20

    /// Reads a file's tables. It can take seconds for a large one: call it off the main thread.
    static func read(_ file: URL) throws -> ReadTable {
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
        return ReadTable(fileName: file.lastPathComponent, tables: try TableFile.read(data, format: format))
    }

    /// The sheet with this name; with no name, or in a file with only one sheet, the first.
    func table(named name: String?) -> DataTable? {
        guard let name, tables.count > 1 else { return tables.first }
        return tables.first { $0.name == name }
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

extension BadgeWindowController {
    /// Does slow work off the main thread. If it takes more than a moment, a sheet says what's going on, with Cancel, which stops
    /// the waiting at once: `CancellationError`.
    func recordsWork<Value: Sendable>(_ message: String, _ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        let (results, answer) = AsyncStream.makeStream(of: Result<Value, any Error>.self)
        let task = Task.detached(priority: .userInitiated) {
            answer.yield(Result { try work() })
            answer.finish()
        }
        let waiting = Task { [weak self] in
            try await Task.sleep(for: .milliseconds(600))
            guard let window = self?.window, window.attachedSheet == nil else { return nil as PhotoSheet? }
            return PhotoSheet.present(on: window, title: message, cleanUp: {
                task.cancel()
                answer.yield(.failure(CancellationError()))
                answer.finish()
            }) { close in
                PhotoProgressView(message: message, cancel: close)
            }
        }
        var result: Result<Value, any Error> = .failure(CancellationError())
        for await first in results { result = first; break }
        waiting.cancel()
        if let sheet = try? await waiting.value { sheet.close() }
        return try result.get()
    }
}
