import Foundation

/// Reads the rows of one table or query.
struct MySQLReading {
    let line: MySQLLine
    let stop: MySQLStop
    /// As many as were asked for; nil for as many as an import takes.
    let mostRows: Int?
    /// Gives the rows, or why there are none. Only the first counts.
    let give: (Result<DatabaseRows, any Error>) -> Void
    /// What the server has been asked to keep, to be forgotten at the end.
    private var kept: [MySQLPrepared] = []

    init(line: MySQLLine, stop: MySQLStop, mostRows: Int?, give: @escaping (Result<DatabaseRows, any Error>) -> Void) {
        self.line = line
        self.stop = stop
        self.mostRows = mostRows
        self.give = give
    }

    /// Reads them, and leaves the connection as it was. What it throws means that it couldn't.
    mutating func run(_ content: DatabaseContent) async throws {
        do {
            // The server itself stops at as many as will be read, unless the query says how many it wants.
            try await line.run("SET SESSION sql_select_limit = \(min(mostRows ?? .max, TableLimits.rows))")
            try await line.run("START TRANSACTION READ ONLY")
            if !stop.isAsked {
                switch content {
                case let .query(query): try await read(query, skipped: [])
                case let .table(table): try await read(table)
                }
            }
        } catch let refusal as MySQLRefusal where !refusal.isEnding {
            give(.failure(refusal.queryError))
        } catch DatabaseError.notASelect {
            give(.failure(DatabaseError.notASelect))
        }
        await stop.end()
        for prepared in kept { try await line.forget(prepared) }
        do {
            try await line.run("ROLLBACK")
        } catch let refusal as MySQLRefusal where refusal.isInterruption {
            // It was the query that was to be stopped.
            try await line.run("ROLLBACK")
        }
    }

    // MARK: Tables

    /// All of a table's rows, but not what's in columns that aren't text: photos would take far longer than all the rest.
    private mutating func read(_ table: DatabaseTable) async throws {
        let name = [table.schema, table.name].compactMap { $0.map(Self.quoted) }.joined(separator: ".")
        var names = "*"
        let columns: [MySQLColumn]
        do {
            columns = try await prepare("SELECT * FROM \(name)").columns
        } catch let refusal as MySQLRefusal where [1142, 1143].contains(refusal.code) {
            // This person may see only some of its columns, and "*" stands for them all.
            names = try await readableColumns(of: table).map(Self.quoted).joined(separator: ", ")
            guard !names.isEmpty else { throw refusal }
            columns = try await prepare("SELECT \(names) FROM \(name)").columns
        } catch let refusal as MySQLRefusal where !refusal.isEnding && !refusal.isInterruption {
            // It can't be asked beforehand, so what isn't text is passed over as it comes.
            return try await read("SELECT * FROM \(name)", skipped: [])
        }
        let skipped = columns.filter { $0.kind == .other }.map(\.name)
        guard skipped.count < columns.count else {
            return give(Result { DatabaseRows(table: try builder(columns).rows.table, skippedColumns: skipped) })
        }
        if !skipped.isEmpty { names = columns.filter { $0.kind != .other }.map { Self.quoted($0.name) }.joined(separator: ", ") }
        guard !stop.isAsked else { return }
        try await read("SELECT \(names) FROM \(name)", skipped: skipped)
    }

    private func readableColumns(of table: DatabaseTable) async throws -> [String] {
        let schema = table.schema.map(Self.literal) ?? "DATABASE()"
        return try await line.rows("SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = \(schema) AND TABLE_NAME = \(Self.literal(table.name)) "
            + "AND FIND_IN_SET('select', PRIVILEGES) > 0 ORDER BY ORDINAL_POSITION LIMIT 5000", atMost: 5000).compactMap { $0.first ?? nil }
    }

    static func quoted(_ name: String) -> String { "`" + name.replacingOccurrences(of: "`", with: "``") + "`" }

    /// Text as a server reads it whatever it makes of backslashes and quotes.
    static func literal(_ text: String) -> String {
        guard !text.isEmpty else { return "''" }
        return "CONVERT(0x" + text.utf8.map { String(format: "%02x", $0) }.joined() + " USING utf8mb4)"
    }

    // MARK: Queries

    private mutating func prepare(_ sql: String) async throws -> MySQLPrepared {
        let prepared = try await line.prepare(sql)
        kept.append(prepared)
        return prepared
    }

    /// Has the server take the query in first, and then runs it, so its values come as bytes. As text, a FLOAT is rounded to six digits, and
    /// one may be somebody's number.
    private mutating func begin(_ sql: String) async throws -> MySQLResult {
        let prepared: MySQLPrepared
        do {
            prepared = try await prepare(sql)
        } catch let refusal as MySQLRefusal where !refusal.isEnding && !refusal.isInterruption {
            // Some servers, and what's in front of some, don't take queries in beforehand. Any other trouble with it comes again.
            return try await line.query(sql)
        }
        // It gives no rows: it would put them in a file on the server, or somewhere else.
        if prepared.columns.isEmpty { throw DatabaseError.notASelect }
        // Text it is, when there's a "?" in it for a value to come: the server then says what's wrong.
        guard prepared.blanks == 0 else { return try await line.query(sql) }
        do {
            return try await line.execute(prepared)
        } catch let refusal as MySQLRefusal where refusal.code == 1615 {
            // A server with more tables than it keeps in mind forgets what it was told, over and over.
            return try await line.query(sql)
        }
    }

    private mutating func read(_ sql: String, skipped: [String]) async throws {
        var result = try await begin(sql)
        var builder: DatabaseTableBuilder?
        do {
            builder = try self.builder(result.columns)
        } catch {
            enough(.failure(error))
        }
        // An import that would be too large is refused, but a few rows out of many are what was asked for.
        let isPart = mostRows.map { $0 < TableLimits.rows - 1 } ?? false
        while let row = try await result.next() {
            // Once it's to stop, the rest is only passed over.
            guard !stop.isAsked, builder != nil else { continue }
            if isPart, builder?.isFull == true, let rows = builder?.rows {
                enough(.success(Self.rows(rows, skipped)))
                continue
            }
            let texts = try result.texts(row)
            do {
                try builder?.add(zip(result.columns, texts).map { $0.cell($1) })
            } catch {
                enough(.failure(error))
            }
        }
        if let rows = builder?.rows { give(.success(Self.rows(rows, skipped))) }
    }

    /// Gives an answer before the server has said all it has to, and stops it.
    private func enough(_ answer: Result<DatabaseRows, any Error>) {
        give(answer)
        stop.ask()
    }

    private func builder(_ columns: [MySQLColumn]) throws -> DatabaseTableBuilder {
        try DatabaseTableBuilder(columns: columns.map { ($0.name, $0.kind != .other) }, mostRows: mostRows)
    }

    private static func rows(_ rows: DatabaseRows, _ skipped: [String]) -> DatabaseRows {
        DatabaseRows(table: rows.table, skippedColumns: skipped + rows.skippedColumns)
    }
}
