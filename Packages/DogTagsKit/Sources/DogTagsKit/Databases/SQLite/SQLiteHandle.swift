import Foundation
import SQLite3

/// A SQLite file that's open, for as long as one question takes. It stays on the thread it was opened on.
final class SQLiteHandle {
    private let database: OpaquePointer
    private let file: SQLiteFile
    private let stop: SQLiteStop

    init(_ file: SQLiteFile, stop: SQLiteStop) throws {
        self.file = file
        self.stop = stop
        var opened: OpaquePointer?
        let result = sqlite3_open_v2(file.address, &opened, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_PRIVATECACHE | SQLITE_OPEN_EXRESCODE, nil)
        guard let opened else { throw DatabaseError.tooLarge }
        database = opened
        guard result == SQLITE_OK else { throw problem(result) }
        let stopping = Unmanaged.passUnretained(stop).toOpaque()
        sqlite3_progress_handler(opened, 1_000, { stop in stop.map { Unmanaged<SQLiteStop>.fromOpaque($0).takeUnretainedValue().problem != nil } ?? true ? 1 : 0 }, stopping)
        // Another app may be writing to it. That's over in a moment, or it isn't for long.
        sqlite3_busy_handler(opened, { stop, count in
            guard count < 250, let stop, Unmanaged<SQLiteStop>.fromOpaque(stop).takeUnretainedValue().problem == nil else { return 0 }
            usleep(20_000)
            return 1
        }, stopping)
        // No other file is ever opened along with this one.
        sqlite3_limit(opened, SQLITE_LIMIT_ATTACHED, 0)
        // A view can make up text of any length out of nothing. That's room for any photo, and not for all of this Mac's memory.
        sqlite3_limit(opened, SQLITE_LIMIT_LENGTH, 256 << 20)
        // Views come from whoever made the file: they may only use what does no more than work something out.
        try run("PRAGMA trusted_schema = OFF")
        try run("PRAGMA query_only = ON")
        try run("PRAGMA cell_size_check = ON")
        // A file that gets shorter while it's mapped into memory would take DogTags down with it.
        try run("PRAGMA mmap_size = 0")
        // From here on, everything is read as it is now.
        try run("BEGIN")
        try run("SELECT count(*) FROM sqlite_schema")
    }

    deinit { sqlite3_close_v2(database) }

    /// Whether an app made it with Core Data, which counts seconds from 2001.
    var isCoreData: Bool {
        get throws { try !rows(of: "SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name = 'Z_PRIMARYKEY'").isEmpty }
    }

    // MARK: Asking

    /// The rows of one of DogTags' own questions.
    func rows(of question: String) throws -> [[SQLiteValue]] {
        let statement = try prepare(question)
        defer { sqlite3_finalize(statement) }
        var rows: [[SQLiteValue]] = []
        while try step(statement) {
            guard rows.count < TableLimits.rows else { throw DatabaseError.tooLarge }
            rows.append((0..<sqlite3_column_count(statement)).map { value(statement, $0, isData: false) })
        }
        return rows
    }

    /// Reads all of a query's rows, or as many as are asked for. What they mean is only told once they're all there.
    func gather(_ query: String, mostRows: Int?) throws -> SQLiteRows {
        let statement = try prepare(query)
        defer { sqlite3_finalize(statement) }
        let count = sqlite3_column_count(statement)
        guard count > 0, sqlite3_stmt_readonly(statement) != 0 else { throw DatabaseError.notASelect }
        guard sqlite3_bind_parameter_count(statement) == 0 else { throw DatabaseError.unsupported("The query leaves a value open, as ? or :name. Write the value there instead.") }
        var gathered = SQLiteRows(columns: (0..<count).map { place in
            SQLiteColumn(name: sqlite3_column_name(statement, place).map { String(cString: $0) } ?? "", declaration: sqlite3_column_decltype(statement, place).map { String(cString: $0) } ?? "")
        })
        guard gathered.columns.count(where: { !$0.isData }) <= TableLimits.columns else { throw DatabaseError.tooLarge }
        let most = min(max(mostRows ?? .max, 0), TableLimits.rows - 1), isAll = most == TableLimits.rows - 1
        while gathered.count < most || isAll, try step(statement) {
            guard gathered.count < most else { throw DatabaseError.tooLarge }
            try gathered.add((0..<count).map { value(statement, $0, isData: gathered.columns[Int($0)].isData) })
        }
        return gathered
    }

    private func run(_ statements: String) throws {
        let statement = try prepare(statements)
        defer { sqlite3_finalize(statement) }
        while try step(statement) {}
    }

    private func prepare(_ query: String) throws -> OpaquePointer {
        var statement: OpaquePointer?, hasMore = false
        let result = query.withCString { text in
            var rest: UnsafePointer<CChar>?
            defer { hasMore = rest.map { !String(cString: $0).trimmed.isEmpty } ?? false }
            return sqlite3_prepare_v3(database, text, -1, 0, &statement, &rest)
        }
        guard result == SQLITE_OK else { throw problem(result, isRunning: false) }
        guard let statement, !hasMore else {
            sqlite3_finalize(statement)
            throw DatabaseError.notASelect
        }
        return statement
    }

    /// Whether there's another row.
    private func step(_ statement: OpaquePointer) throws -> Bool {
        if let problem = stop.problem { throw problem }
        let result = sqlite3_step(statement)
        guard result == SQLITE_ROW || result == SQLITE_DONE else { throw problem(result) }
        return result == SQLITE_ROW
    }

    /// `isData`: whatever is there isn't fetched. A photo is only read from the disk when somebody asks for it.
    private func value(_ statement: OpaquePointer, _ place: Int32, isData: Bool) -> SQLiteValue {
        switch sqlite3_column_type(statement, place) {
        case SQLITE_INTEGER: return .whole(sqlite3_column_int64(statement, place))
        case SQLITE_FLOAT: return .real(sqlite3_column_double(statement, place))
        case SQLITE_TEXT:
            guard let text = sqlite3_column_text(statement, place) else { return .text("") }
            // One that's too long is found to be so without all of it.
            let count = min(Int(sqlite3_column_bytes(statement, place)), TableLimits.cellText + 1)
            return .text(String(decoding: UnsafeBufferPointer(start: text, count: count), as: UTF8.self))
        case SQLITE_BLOB:
            let count = Int(sqlite3_column_bytes(statement, place))
            guard !isData, count <= TableLimits.cellText else { return .data }
            guard let bytes = sqlite3_column_blob(statement, place) else { return .nothing }
            // Some apps keep text this way.
            guard let text = String(bytes: UnsafeRawBufferPointer(start: bytes, count: count), encoding: .utf8), !text.unicodeScalars.contains(where: { $0.value < 0x20 && !"\t\n\r".unicodeScalars.contains($0) }) else {
                return .data
            }
            return .text(text)
        default: return .nothing
        }
    }

    // MARK: Problems

    private static func halfway(_ file: SQLiteFile) -> DatabaseError {
        .unsupported("“\(file.name)” was left in the middle of a change. Open it with the app that made it, quit that app, and try again.")
    }

    /// What went wrong, in words. While rows are read, SQLite's own may have something out of them; before that they only have names.
    private func problem(_ result: Int32, isRunning: Bool = true) -> DatabaseError {
        switch result & 0xFF {
        case SQLITE_INTERRUPT: return stop.problem ?? .lost
        case SQLITE_NOTADB: return .notADatabase
        case SQLITE_CORRUPT: return .unsupported("Part of “\(file.name)” is damaged, so it can’t be read.")
        case SQLITE_BUSY, SQLITE_LOCKED: return stop.problem ?? .unsupported("Another app is writing to “\(file.name)”. Try again when it’s done.")
        // It would have to mend the file, with what's beside it, and that's not for DogTags to do.
        case SQLITE_READONLY where (result == SQLITE_READONLY | (3 << 8) || result == SQLITE_READONLY | (1 << 8)) && file.canReadChanges:
            return Self.halfway(file)
        // All of it may be read, but the changes in "-wal" can't be found without a file that isn't there any more.
        case SQLITE_CANTOPEN where !file.isTakenAsFixed && file.canReadChanges: return Self.halfway(file)
        // It would have to read or make a file beside this one.
        case SQLITE_CANTOPEN, SQLITE_AUTH, SQLITE_PERM, SQLITE_READONLY: return .changesBesideFile
        case SQLITE_IOERR: return .unsupported("“\(file.name)” couldn’t be read from the disk.")
        case SQLITE_FULL: return .unsupported("There isn’t enough free space on this Mac to work out the query.")
        case SQLITE_TOOBIG, SQLITE_NOMEM: return .tooLarge
        default:
            guard !isRunning, let words = sqlite3_errmsg(database) else { return .refused("Something in the rows doesn’t fit what the query does with it.") }
            return .refused(String(cString: words).shortened(to: 300))
        }
    }
}
