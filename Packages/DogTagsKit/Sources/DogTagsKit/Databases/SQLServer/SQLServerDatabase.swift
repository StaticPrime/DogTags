import Foundation

/// Reading from SQL Server 2012 and later and Azure SQL Database, in their own protocol (TDS 7.4, and 8.0 where a server takes nothing else).
enum SQLServerDatabase {
    static func open(_ address: DatabaseAddress, password: String, timeout: Double) async throws -> any DatabaseSession {
        try await Task {
            let connection = try await TDSConnector(address: address, password: password).open()
            do {
                try await connection.settle()
                try Task.checkCancellation()
                return connection
            } catch {
                await connection.close()
                throw error
            }
        }.answer(within: timeout)
    }
}

extension TDSConnection: DatabaseSession {
    /// How the server treats this connection. Its settings are those every client has, so views and columns that are worked out behave as they do
    /// elsewhere. A lock is waited for half a minute, and in a deadlock this side gives way. A cell has at most a little more in it than an import
    /// takes, so that one with too much is noticed. A SELECT changes nothing; if one did, anything going wrong would undo it all.
    private static let settings = """
    SET ANSI_NULLS, ANSI_PADDING, ANSI_WARNINGS, ARITHABORT, CONCAT_NULL_YIELDS_NULL, QUOTED_IDENTIFIER, XACT_ABORT ON;
    SET IMPLICIT_TRANSACTIONS, NUMERIC_ROUNDABORT, CURSOR_CLOSE_ON_COMMIT OFF;
    SET LOCK_TIMEOUT 30000;
    SET DEADLOCK_PRIORITY LOW;
    SET TEXTSIZE \(2 * TableLimits.cellText + 2);
    """

    fileprivate func settle() async throws {
        try await inTurn { connection in
            do {
                try await connection.run(Self.settings)
            } catch let refusal as TDSRefusal {
                throw refusal.error
            }
        }
    }

    func tables() async throws -> [DatabaseTable] {
        try await inTurn { connection in
            // Tables of which the user may see some columns only are there too. What the server's own tools put in for their diagrams isn't.
            let cells = try await connection.cells("""
            SELECT s.name, o.name, o.type FROM sys.objects AS o JOIN sys.schemas AS s ON s.schema_id = o.schema_id
            WHERE o.type IN ('U', 'V') AND o.is_ms_shipped = 0
            AND (HAS_PERMS_BY_NAME(QUOTENAME(s.name) + '.' + QUOTENAME(o.name), 'OBJECT', 'SELECT') = 1
                OR EXISTS (SELECT 1 FROM sys.columns AS c WHERE c.object_id = o.object_id
                    AND HAS_PERMS_BY_NAME(QUOTENAME(s.name) + '.' + QUOTENAME(o.name), 'OBJECT', 'SELECT', QUOTENAME(c.name), 'COLUMN') = 1))
            AND NOT EXISTS (SELECT 1 FROM sys.extended_properties AS p
                WHERE p.class = 1 AND p.major_id = o.object_id AND p.minor_id = 0 AND p.name = 'microsoft_database_tools_support')
            ORDER BY s.name, o.name
            """, columns: 3)
            return cells.map { DatabaseTable(schema: $0[0], name: $0[1], isView: $0[2] == "V") }
        }
    }

    func rows(of content: DatabaseContent, mostRows: Int?) async throws -> DatabaseRows {
        try await inTurn { connection in
            switch content {
            case let .table(table): return try await connection.rows(of: table, mostRows: mostRows)
            case let .query(query):
                let checked = try DatabaseQueryCheck.check(query, for: .sqlServer)
                try await connection.prepare(checked)
                return try await connection.rows(checked, mostRows: mostRows)
            }
        }
    }

    /// The types whose columns are left out, as `TDSType.isText` has them, and SQL Server's own numbers for them: image, varbinary, binary,
    /// timestamp, and CLR types.
    private static let unreadableTypes: Set<String> = ["34", "165", "173", "189", "240"]

    /// A table's rows. Its pictures and other data are left out before they're sent, and so are the columns the user may not see.
    private func rows(of table: DatabaseTable, mostRows: Int?) async throws -> DatabaseRows {
        func quoted(_ name: String) -> String { "[" + name.replacingOccurrences(of: "]", with: "]]") + "]" }
        let name = (table.schema.map { quoted($0) + "." } ?? "") + quoted(table.name)
        let text = "N'" + name.replacingOccurrences(of: "'", with: "''") + "'"
        let columns = try await cells("""
        SELECT c.name, c.system_type_id FROM sys.columns AS c WHERE c.object_id = OBJECT_ID(\(text))
        AND HAS_PERMS_BY_NAME(\(text), 'OBJECT', 'SELECT', QUOTENAME(c.name), 'COLUMN') = 1
        AND ISNULL(COLUMNPROPERTY(c.object_id, c.name, 'IsHidden'), 0) = 0
        ORDER BY c.column_id
        """, columns: 2)
        guard !columns.isEmpty else { throw DatabaseError.refused("There’s no table \(name) any more, or this user can’t read it.") }
        let kept = columns.filter { !Self.unreadableTypes.contains($0[1]) }.map { quoted($0[0]) }
        let skipped = columns.filter { Self.unreadableTypes.contains($0[1]) }.map { $0[0] }
        guard !kept.isEmpty else { return try DatabaseTableBuilder(columns: skipped.map { ($0, false) }, mostRows: mostRows).rows }
        let top = mostRows.map { "TOP (\(max($0, 0))) " } ?? ""
        var rows = try await rows("SELECT \(top)\(kept.joined(separator: ", ")) FROM \(name)", mostRows: mostRows)
        rows.skippedColumns = skipped + rows.skippedColumns
        return rows
    }

    /// Has the server look at what somebody typed, as if to go through its rows one by one, which it only does with one SELECT that stores nothing.
    /// Nothing runs. It's the second lock here: there's no session that only reads, and a COMMIT among other statements would keep what they did
    /// though the transaction is undone. Any other problem than that it's something else, or makes no sense, is left for when it's run: it may only
    /// be in the way of going through rows, as FOR XML is.
    func prepare(_ query: String) async throws {
        do {
            // The query is written in digits, as a line in quotes that ends with a backslash goes on in the next one.
            try await run("""
            DECLARE @query nvarchar(max) = CAST(0x\(Self.digits(TDSText.utf16(query))) AS nvarchar(max)), @cursor int, @columns int = 1, @scroll int = 4, @lock int = 1;
            EXEC sys.sp_cursorprepare @cursor OUTPUT, NULL, @query, @columns, @scroll OUTPUT, @lock OUTPUT;
            IF @cursor IS NOT NULL EXEC sys.sp_cursorunprepare @cursor;
            """)
        } catch let refusal as TDSRefusal {
            // It's more than a SELECT, a procedure that does more, or one that isn't written in SQL.
            if [16938, 16937, 2809].contains(refusal.message.number) { throw DatabaseError.notASelect }
            if refusal.message.severity == 15 { throw refusal.error }
        }
    }

    private static func digits(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789ABCDEF".utf8)
        var text: [UInt8] = []
        text.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            text.append(digits[Int(byte >> 4)])
            text.append(digits[Int(byte & 15)])
        }
        return String(decoding: text, as: UTF8.self)
    }

    /// What `query` answers with, in a transaction that's undone however it ends.
    private func rows(_ query: String, mostRows: Int?) async throws -> DatabaseRows {
        var builder: DatabaseTableBuilder?
        let stopsWhenFull = mostRows.map { $0 < TableLimits.rows - 1 } ?? false
        do {
            do {
                try await run("BEGIN TRANSACTION")
                try await run(query) { token in
                    switch token {
                    case let .columns(columns) where !columns.isEmpty:
                        // More than one result is something else than a SELECT's.
                        guard builder == nil else { throw DatabaseError.notASelect }
                        builder = try DatabaseTableBuilder(columns: columns.map { ($0.name, $0.type.isText) }, mostRows: mostRows)
                    case let .row(cells): try builder?.add(cells)
                    default: break
                    }
                    return !(stopsWhenFull && builder?.isFull == true)
                }
            } catch {
                try? await undo()
                throw error
            }
            try await undo()
        } catch let refusal as TDSRefusal {
            throw refusal.error
        }
        guard let builder else { throw DatabaseError.notASelect }
        return builder.rows
    }

    private func undo() async throws { try await run("IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION", isTidying: true) }

    /// The rows of one of DogTags' own questions, as text, each with as many `columns` as were asked for. What doesn't have them is no SQL Server's
    /// answer.
    private func cells(_ query: String, columns: Int) async throws -> [[String]] {
        var rows: [[String]] = [], size = 0
        do {
            try await run(query) { token in
                guard case let .row(cells) = token else { return true }
                guard cells.count == columns else { throw DatabaseError.lost }
                size += cells.reduce(0) { $0 + $1.text.utf8.count }
                guard rows.count < TableLimits.rows, size <= TableLimits.text else { throw DatabaseError.tooLarge }
                rows.append(cells.map(\.text))
                return true
            }
        } catch let refusal as TDSRefusal {
            throw refusal.error
        }
        return rows
    }
}

extension TDSRefusal {
    /// The server's own words, unless they'd give away what's in somebody's record: "Conversion failed when converting the varchar value '…'".
    var error: DatabaseError {
        switch message.number {
        case 1222: .refused("Somebody else is changing those rows. Try again in a moment.")
        case let number where Self.quoting.contains(number): .refused("A value isn’t of the kind the query makes of it.")
        default: .refused(message.text)
        }
    }

    /// The messages with a value out of a row in them, as SQL Server's own list of its messages (sys.messages) has them.
    private static let quoting: Set<Int> = [168, 220, 232, 244, 245, 248, 506, 572, 573, 2628, 6522, 6549, 6603, 6926, 6927, 6930, 6931, 6937, 6938, 9818, 9819, 9820, 13607, 13609, 16508,
                                            16509, 40503, 43103]
}
