import Foundation

/// Makes sure that a query somebody typed only reads, before it's sent: one SELECT (or WITH … SELECT, VALUES or TABLE, where the database has
/// them), and nothing after it but a semicolon.
///
/// It's one lock of two. The other is the session, which only reads where the database has a way to say so, and which this doesn't replace: a
/// function somebody made in the database may do anything, and only the server knows what's in it.
///
/// What it gives back is what it looked at and nothing else, so it's that which has to be sent, not what was typed. Comments are taken out, as
/// servers don't agree on where one ends, and quotes in MySQL's strings are doubled rather than escaped, so they end in the same place however
/// the server is set up. It takes a session with PostgreSQL's `standard_conforming_strings` on, as it is unless somebody turned it off.
public enum DatabaseQueryCheck {
    /// The longest query taken, in bytes.
    static let longest = 1 << 20

    /// The query to send. Throws `DatabaseError.notASelect` when it isn't one that only reads, or can't be told to be.
    public static func check(_ query: String, for kind: DatabaseKind) throws -> String {
        guard query.utf8.count <= longest else { throw DatabaseError.refused("The query is too long.") }
        guard !query.utf8.contains(0) else { throw DatabaseError.notASelect }
        var reader = QueryReader(query, kind: kind)
        try reader.read()
        try QueryShape(kind: kind, tokens: reader.tokens).check()
        return reader.sent
    }
}

/// A piece of a query that isn't a comment or space.
private struct QueryToken {
    enum Kind { case word, quotedName, string, number, mark }

    var kind: Kind
    /// A word in lower case, a name without its quotes, or the mark. Nothing for strings and numbers.
    var text = ""

    func isWord(_ word: String) -> Bool { kind == .word && text == word }
    func isMark(_ mark: String) -> Bool { kind == .mark && text == mark }
}

// MARK: Reading

/// Takes a query apart by the rules of one kind of database, and puts together what's to be sent as it goes.
private struct QueryReader {
    private let kind: DatabaseKind
    private let scalars: [Unicode.Scalar]
    private var index = 0
    private var out = String.UnicodeScalarView()
    private(set) var tokens: [QueryToken] = []
    /// Whether the semicolon at the end has been read.
    private var isEnded = false
    /// Whether nothing but space has come since the start of a line.
    private var isAtLineStart = true
    /// Where something is that isn't a last GO: none before it is one either, which needn't be looked for again.
    private var somethingElse = 0
    /// PostgreSQL goes on with an `E'…'` string on the next line, with its escapes.
    private var mayGoOnEscaping = false

    init(_ query: String, kind: DatabaseKind) {
        self.kind = kind
        scalars = Array(query.unicodeScalars)
    }

    /// What's to be sent, once it's read.
    var sent: String { String(out).trimmingCharacters(in: .whitespacesAndNewlines) }

    mutating func read() throws {
        while let scalar = peek() {
            if scalar == "\n" || scalar == "\r" {
                keep(1)
                isAtLineStart = true
            } else if Self.isSpace(scalar) {
                // Spaces of other kinds come along when text is pasted, and not every server takes them for space.
                index += 1
                out.append(" ")
            } else if let end = try endOfComment(at: index) {
                index = end
                out.append(" ")
            } else if try isLastGo(scalar) {
                return
            } else {
                guard !isEnded else { throw DatabaseError.notASelect }
                try token(scalar)
                isAtLineStart = false
            }
        }
    }

    // MARK: Between tokens

    /// Where the comment ends that starts here; nil when none does. One that never ends is refused.
    private func endOfComment(at start: Int) throws -> Int? {
        func scalar(_ index: Int) -> Unicode.Scalar? { index < scalars.count ? scalars[index] : nil }
        var index = start
        switch scalar(start) {
        case "#" where kind == .mySQL, "-" where scalar(start + 1) == "-" && (kind != .mySQL || scalar(start + 2).map(Self.isSpace) ?? true):
            // To MySQL, "5--1" is a sum.
            while let next = scalar(index), next != "\n", next != "\r" { index += 1 }
            return index
        case "/" where scalar(start + 1) == "*":
            // MySQL runs what's in "/*! … */", and MariaDB what's in "/*M! … */".
            if kind == .mySQL, scalar(start + 2) == "!" || (scalar(start + 2) == "M" && scalar(start + 3) == "!") { throw DatabaseError.notASelect }
            let nests = kind == .postgreSQL || kind == .sqlServer
            var depth = 1
            index += 2
            while let next = scalar(index) {
                if next == "*", scalar(index + 1) == "/" {
                    index += 2
                    depth -= 1
                    if depth == 0 { return index }
                } else if nests, next == "/", scalar(index + 1) == "*" {
                    index += 2
                    depth += 1
                } else {
                    index += 1
                }
            }
            throw DatabaseError.notASelect
        default: return nil
        }
    }

    /// Whether what's left are lines with only "GO" on them, and comments: scripts for SQL Server end with one, or several when they were put
    /// together, which are for the program that sends them. The server would take one for a name, with a semicolon after it as well.
    private mutating func isLastGo(_ scalar: Unicode.Scalar) throws -> Bool {
        guard kind == .sqlServer, isAtLineStart, scalar == "g" || scalar == "G", index >= somethingElse else { return false }
        var ahead = index, isAtStart = true
        while ahead < scalars.count {
            let next = scalars[ahead]
            if next == "\n" || next == "\r" {
                ahead += 1
                isAtStart = true
            } else if next == ";" {
                ahead += 1
                isAtStart = false
            } else if Self.isSpace(next) {
                ahead += 1
            } else if let end = try endOfComment(at: ahead) {
                ahead = end
            } else if isAtStart, next == "g" || next == "G", ahead + 1 < scalars.count, scalars[ahead + 1] == "o" || scalars[ahead + 1] == "O" {
                ahead += 2
                isAtStart = false
            } else {
                somethingElse = ahead
                return false
            }
        }
        return true
    }

    // MARK: Tokens

    private mutating func token(_ scalar: Unicode.Scalar) throws {
        let goesOnEscaping = mayGoOnEscaping && isAtLineStart && scalar == "'"
        mayGoOnEscaping = false
        switch scalar {
        case "'":
            try quoted(until: "'", escapes: kind == .mySQL || goesOnEscaping)
            mayGoOnEscaping = goesOnEscaping
            tokens.append(QueryToken(kind: .string))
        case "\"":
            let text = try quoted(until: "\"", escapes: kind == .mySQL)
            tokens.append(QueryToken(kind: .quotedName, text: text))
        case "`" where kind == .mySQL || kind == .sqlite:
            tokens.append(QueryToken(kind: .quotedName, text: try quoted(until: "`")))
        case "[" where kind == .sqlServer || kind == .sqlite:
            tokens.append(QueryToken(kind: .quotedName, text: try quoted(until: "]", doubles: kind == .sqlServer)))
        case "e" where kind == .postgreSQL && peek(1) == "'", "E" where kind == .postgreSQL && peek(1) == "'":
            keep(1)
            try quoted(until: "'", escapes: true)
            mayGoOnEscaping = true
            tokens.append(QueryToken(kind: .string))
        case "$" where kind == .postgreSQL:
            try dollar()
        case "@" where kind == .mySQL:
            variable()
        case "\\" where kind == .mySQL:
            // "\N" is NULL to MariaDB and older servers, and ends there: "\NINTO" is two words.
            guard peek(1) == "N" else { throw DatabaseError.notASelect }
            keep(2)
            tokens.append(QueryToken(kind: .mark, text: "\\N"))
        case "[" where kind == .mySQL:
            // MariaDB can be set up to take names in brackets, where a quote is only a quote. Nothing else has one outside a string.
            throw DatabaseError.notASelect
        case ";":
            // It isn't sent. For SQL Server many put one before WITH, to end whatever may come before.
            isEnded = kind != .sqlServer || !tokens.isEmpty
            index += 1
        case "0"..."9":
            try number()
        case "." where startsNumber:
            try number()
        default:
            if startsWord(scalar) {
                try word(from: index)
            } else {
                // Two of MySQL's minuses would start a comment if space came after them, as it may in place of one that's taken out.
                if kind == .mySQL, scalar == "-", out.last == "-" { out.append(" ") }
                keep(1)
                tokens.append(QueryToken(kind: .mark, text: String(scalar)))
            }
        }
    }

    /// Reads and keeps what's quoted, from the opening quote on, and gives back what's in it.
    @discardableResult
    private mutating func quoted(until close: Unicode.Scalar, doubles: Bool = true, escapes: Bool = false) throws -> String {
        var text = String.UnicodeScalarView()
        keep(1)
        while let scalar = peek() {
            if escapes, scalar == "\\", let next = peek(1) {
                if kind == .mySQL, next == close {
                    out.append(close)
                    out.append(close)
                    index += 2
                } else {
                    keep(2)
                }
                text.append(next)
            } else if scalar == close {
                keep(1)
                guard doubles, peek() == close else { return String(text) }
                keep(1)
                text.append(close)
            } else {
                keep(1)
                text.append(scalar)
            }
        }
        throw DatabaseError.notASelect
    }

    /// PostgreSQL's `$tag$ … $tag$`, or a lone `$`.
    private mutating func dollar() throws {
        var end = index + 1
        while end < scalars.count, scalars[end] != "$", isPartOfWord(scalars[end]), end > index + 1 || !Self.isDigit(scalars[end]) { end += 1 }
        guard end < scalars.count, scalars[end] == "$" else {
            keep(1)
            tokens.append(QueryToken(kind: .mark, text: "$"))
            return
        }
        let tag = scalars[index...end]
        keep(tag.count)
        while index < scalars.count {
            if scalars[index] == "$", index + tag.count <= scalars.count, scalars[index..<(index + tag.count)].elementsEqual(tag) {
                keep(tag.count)
                tokens.append(QueryToken(kind: .string))
                return
            }
            keep(1)
        }
        throw DatabaseError.notASelect
    }

    /// One of MySQL's `@variables`. Dots are part of its name, the last one too: in "@x. INTO", INTO isn't a name after a dot.
    private mutating func variable() {
        keep(1)
        guard peek() != "@" else { return tokens.append(QueryToken(kind: .mark, text: "@")) }
        while let next = peek(), next == "." || isPartOfWord(next) { keep(1) }
        tokens.append(QueryToken(kind: .mark, text: "@"))
    }

    /// Whether the dot here is a number's: ".5", but not the one in MySQL's `staff.2024`, where names may start with digits.
    private var startsNumber: Bool {
        guard let next = peek(1), Self.isDigit(next) else { return false }
        return kind != .mySQL || index == 0 || !(isPartOfWord(scalars[index - 1]) || scalars[index - 1] == "`")
    }

    /// A number, or a name that starts with digits, which MySQL has. Letters right after any other number are refused: servers don't agree on
    /// whether "1INTO" is two words.
    private mutating func number() throws {
        let start = index
        var isWhole = true
        let hasPrefix = switch peek(1) {
        case "x", "X": kind == .sqlServer || peek(2).map(Self.isHexDigit) ?? false
        case "b", "B", "o", "O": kind == .postgreSQL && peek(2).map(Self.isDigit) ?? false
        default: false
        }
        if scalars[index] == "0", hasPrefix {
            index += 2
            while let next = peek(), Self.isHexDigit(next) || (next == "_" && hasUnderscores) { index += 1 }
        } else {
            digits()
            if peek() == "." {
                isWhole = false
                index += 1
                digits()
            }
            if let mark = peek(), mark == "e" || mark == "E", let next = peek(1) {
                let isSigned = next == "+" || next == "-"
                if Self.isDigit(next) || (isSigned && peek(2).map(Self.isDigit) ?? false) {
                    isWhole = false
                    index += isSigned ? 2 : 1
                    digits()
                }
            }
        }
        if let next = peek(), isPartOfWord(next) {
            guard kind == .mySQL, isWhole else { throw DatabaseError.notASelect }
            index = start
            return try word(from: start)
        }
        send(start..<index)
        tokens.append(QueryToken(kind: .number))
    }

    /// PostgreSQL and SQLite take "1_000".
    private var hasUnderscores: Bool { kind == .postgreSQL || kind == .sqlite }

    private mutating func digits() {
        while let next = peek(), Self.isDigit(next) || (next == "_" && hasUnderscores && peek(1).map(Self.isDigit) ?? false) { index += 1 }
    }

    private mutating func word(from start: Int) throws {
        // PostgreSQL's names with characters written as numbers could be any name at all.
        if kind == .postgreSQL, scalars[index] == "u" || scalars[index] == "U", peek(1) == "&", peek(2) == "\"" { throw DatabaseError.notASelect }
        index += 1
        while let next = peek(), isPartOfWord(next) { index += 1 }
        let written = String(String.UnicodeScalarView(scalars[start..<index]))
        send(start..<index)
        let word = written.lowercased()
        if !word.utf8.allSatisfy({ $0 < 0x80 }), QueryShape.isKeyword(written.precomposedStringWithCompatibilityMapping.lowercased()) {
            // Letters that only look like plain ones, as wide ones do: a server may take them for those.
            throw DatabaseError.notASelect
        }
        tokens.append(QueryToken(kind: .word, text: word))
    }

    // MARK: Characters

    private func peek(_ offset: Int = 0) -> Unicode.Scalar? { index + offset < scalars.count ? scalars[index + offset] : nil }

    /// One at a time: adding many at once counts all there is.
    private mutating func send(_ range: Range<Int>) {
        for scalar in scalars[range] { out.append(scalar) }
    }

    private mutating func keep(_ count: Int) {
        let end = min(index + count, scalars.count)
        send(index..<end)
        index = end
    }

    /// Anything that takes no room or only leaves some: control characters, spaces of every width, and the mark some files start with.
    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        guard scalar.value >= 0x80 else { return scalar.value <= 0x20 || scalar.value == 0x7F }
        return scalar.properties.isWhitespace || scalar.properties.generalCategory == .control || scalar == "\u{FEFF}" || scalar == "\u{200B}"
    }

    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool { ("0"..."9").contains(scalar) }

    private static func isHexDigit(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.isASCIIHexDigit }

    private func startsWord(_ scalar: Unicode.Scalar) -> Bool {
        guard isPartOfWord(scalar), !Self.isDigit(scalar) else { return false }
        // To SQL Server a "$" is money, and "$INTO" two words.
        return scalar != "$" || kind == .mySQL
    }

    private func isPartOfWord(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z", "0"..."9", "_", "$": return true
        case "@", "#": return kind == .sqlServer
        default:
            guard scalar.value >= 0x80, !Self.isSpace(scalar) else { return false }
            // The others take every character past ASCII for a letter. To SQL Server a "£" is money too.
            return kind != .sqlServer || scalar.properties.isAlphabetic || scalar.properties.isIDContinue
        }
    }
}

// MARK: Checking

/// Whether what a query is made of is one SELECT.
private struct QueryShape {
    let kind: DatabaseKind
    let tokens: [QueryToken]

    /// What has been seen between a pair of parentheses, or outside them all.
    private struct Level {
        var isEmpty = true
        /// It starts with WITH, and its SELECT comes after what that names.
        var isWith = false
        var hasSelect = false
    }

    private static let joining: Set<String> = ["union", "intersect", "except", "minus"]
    /// What starts a query.
    private static let queries: Set<String> = ["select", "values", "table"]
    /// What changes something wherever it is.
    private static let changing: Set<String> = ["into", "insert", "update", "delete", "merge", "replace"]
    /// What starts another statement in SQL Server, which needs no semicolon between two. They're never names there without brackets.
    private static let starting: Set<String> = [
        "add", "alter", "backup", "begin", "break", "bulk", "checkpoint", "close", "commit", "continue", "create", "dbcc", "deallocate", "declare",
        "deny", "drop", "dump", "exec", "execute", "exit", "goto", "grant", "if", "kill", "lineno", "load", "open", "print", "raiserror",
        "readtext", "reconfigure", "restore", "return", "revert", "revoke", "rollback", "save", "set", "setuser", "shutdown", "tran", "transaction", "trigger",
        "truncate", "updatetext", "use", "waitfor", "while", "writetext",
    ]
    /// What reads from somewhere else than the database in SQL Server.
    private static let reaching: Set<String> = ["openrowset", "openquery", "opendatasource"]
    /// What keeps others from changing a table there for as long as it's read.
    private static let locking: Set<String> = ["holdlock", "repeatableread", "serializable", "tablock", "tablockx", "updlock", "xlock"]
    /// Functions of PostgreSQL's own, and of what comes with it, that do something though the session only reads, by how their names start. Some
    /// read the server's own files, and some run a query that's in a string, where nobody has looked at it.
    private static let acting = [
        "autoprewarm_", "brin_desummarize_", "brin_summarize_", "connectby", "crosstab", "dblink", "gin_clean_pending_list", "heap_force_", "http_delete", "http_get",
        "http_head", "http_patch", "http_post", "http_put", "lo_close", "lo_creat", "lo_export", "lo_from_bytea", "lo_get", "lo_import", "lo_lseek", "lo_open", "lo_put",
        "lo_tell", "lo_truncate", "lo_unlink", "lowrite", "nextval", "pg_advisory_", "pg_backup_", "pg_buffercache_evict", "pg_cancel_", "pg_clear_", "pg_copy_",
        "pg_create_", "pg_drop_", "pg_file_", "pg_import_", "pg_log_", "pg_logical_", "pg_ls_", "pg_notify", "pg_prewarm", "pg_promote", "pg_read_", "pg_reload_",
        "pg_replication_", "pg_restore_", "pg_rotate_", "pg_set_", "pg_start_backup", "pg_stat_file", "pg_stat_reset", "pg_stat_statements_reset", "pg_stop_", "pg_switch_",
        "pg_sync_", "pg_terminate_", "pg_truncate_visibility_map", "pg_try_advisory_", "pg_wal_replay_", "query_to_xml", "setval", "ts_rewrite", "xpath_table",
    ]
    /// The same, where others' names start like it: "ts_status" is a column.
    private static let actingByName: Set<String> = ["ts_stat"]
    /// The same for MySQL and MariaDB, and for what's often added to them. MySQL brings InnoDB's along.
    private static let actingInMySQL = [
        "asynchronous_connection_failover_", "audit_api_message_emit", "audit_log_", "firewall_group_", "get_lock", "group_replication_", "innodb_", "keyring_",
        "load_file", "load_rewrite_rules", "mroonga_command", "mysql_firewall_", "mysqlbackup_page_track_", "nextval", "read_firewall_", "service_get_", "set_firewall_", "setval", "spider_", "sys_eval", "sys_exec",
        "sys_set", "version_tokens_",
    ]

    /// Functions of SQL Server's own that read files, the server's or what it can reach, which may be another computer's.
    private static let actingInSQLServer = [
        "dm_os_enumerate_filesystem", "dm_os_file_exists", "dm_xcs_enumerate_blobdirectory", "fn_dump_dblog", "fn_dump_dblog_xtp", "fn_filelog", "fn_full_dblog", "fn_get_audit_file",
        "fn_get_audit_file_v2", "fn_ledger_retrieve_digests_from_url", "fn_trace_gettable", "fn_xcs_get_file_rowcount", "fn_xe_file_target_read_file",
    ]

    /// Whether a word means something here in any kind of database.
    static func isKeyword(_ word: String) -> Bool {
        word == "with" || joining.contains(word) || queries.contains(word) || changing.contains(word) || starting.contains(word) || reaching.contains(word)
            || locking.contains(word) || acting.contains { word.hasPrefix($0) }
    }

    func check() throws {
        guard let first = tokens.first(where: { !$0.isMark("(") }), first.kind == .word, first.text == "with" || startsQuery(first.text) else {
            throw DatabaseError.notASelect
        }
        var levels = [Level()]
        for (place, token) in tokens.enumerated() {
            var level = levels.removeLast()
            if token.isMark("(") {
                try checkOpening(at: place, in: &level)
                level.isEmpty = false
                levels += [level, Level()]
                continue
            }
            if token.isMark(")") {
                guard !levels.isEmpty else { throw DatabaseError.notASelect }
                continue
            }
            if token.kind == .word { try check(token.text, at: place, in: &level, isInside: !levels.isEmpty) }
            if calls(token, at: place) || locks(token, at: place) { throw DatabaseError.notASelect }
            level.isEmpty = false
            levels.append(level)
        }
        // A WITH that no SELECT follows.
        if let whole = levels.first, whole.isWith, !whole.hasSelect { throw DatabaseError.notASelect }
    }

    private func startsQuery(_ word: String) -> Bool {
        switch word {
        case "select": true
        case "values": kind != .sqlServer
        case "table": kind == .postgreSQL || kind == .mySQL
        default: false
        }
    }

    private func token(_ place: Int) -> QueryToken? { tokens.indices.contains(place) ? tokens[place] : nil }

    /// A SELECT in parentheses comes after a word or a sign, or it's the one a WITH is for. After anything else it's a second one.
    private func checkOpening(at place: Int, in level: inout Level) throws {
        guard let previous = token(place - 1) else { return }
        if level.isWith, !level.hasSelect, previous.isMark(")") {
            level.hasSelect = true
        } else if token(place + 1)?.isWord("select") == true, previous.isMark(")") || [.quotedName, .string, .number].contains(previous.kind) {
            throw DatabaseError.notASelect
        }
    }

    private func check(_ word: String, at place: Int, in level: inout Level, isInside: Bool) throws {
        if word == "with", level.isEmpty {
            level.isWith = true
        } else if startsQuery(word), level.isEmpty || (level.isWith && !level.hasSelect) {
            level.hasSelect = true
        } else if word == "select" {
            // A second one, with nothing that joins it to the first.
            var before = place - 1
            if let previous = token(before), previous.isWord("all") || previous.isWord("distinct") { before -= 1 }
            guard let joint = token(before), joint.kind == .word, Self.joining.contains(joint.text) else { throw DatabaseError.notASelect }
        } else if changes(word, at: place) || (kind == .sqlServer && starts(word, at: place, isInside: isInside)) {
            throw DatabaseError.notASelect
        } else if kind == .mySQL, locks(word, at: place) {
            throw DatabaseError.notASelect
        } else if word == "next", token(place + 1)?.isWord("value") == true, token(place + 2)?.isWord("for") == true {
            // Moves a sequence on.
            throw DatabaseError.notASelect
        }
    }

    private func changes(_ word: String, at place: Int) -> Bool {
        guard Self.changing.contains(word) else { return false }
        let next = token(place + 1), previous = token(place - 1)
        switch kind {
        case .postgreSQL:
            // Names of columns when they come after a dot or AS, and all but INTO where no statement can start.
            return word != "replace" && previous?.isMark(".") != true && previous?.isWord("as") != true && (word == "into" || canStart(at: place))
        case .mySQL:
            return word != "merge" && previous?.isMark(".") != true && !(isFunction(word) && next?.isMark("(") == true)
        case .sqlServer:
            // "INNER MERGE JOIN" says how to join.
            return word != "replace" && !(word == "merge" && (next?.isWord("join") == true || next?.isWord("union") == true))
        case .sqlite:
            // INTO comes after REPLACE, or it's a name.
            return word != "merge" && word != "replace"
        }
    }

    /// Words that something always follows, and that are never names in PostgreSQL and SQL Server.
    private static let leading: Set<String> = ["all", "and", "case", "distinct", "else", "having", "not", "on", "or", "select", "then", "when", "where"]

    /// Whether a statement could start here: not after a comma or a sign, nor after a word that something else has to follow.
    private func canStart(at place: Int) -> Bool {
        guard let previous = token(place - 1) else { return true }
        switch previous.kind {
        case .mark: return ![",", "=", "<", ">", "+", "-", "/", "%"].contains(previous.text)
        case .word: return !Self.leading.contains(previous.text)
        case .quotedName, .string, .number: return true
        }
    }

    /// Whether it keeps others from changing the rows it reads, in MySQL: FOR SHARE, or LOCK IN SHARE MODE.
    private func locks(_ word: String, at place: Int) -> Bool {
        (word == "for" && token(place + 1)?.isWord("share") == true) || (word == "lock" && token(place + 1)?.isWord("in") == true && token(place - 1)?.isMark(".") != true)
    }

    /// Whether it's one of those as SQL Server also takes them, quoted and alone in parentheses: "FROM staff ([TABLOCKX])".
    private func locks(_ token: QueryToken, at place: Int) -> Bool {
        kind == .sqlServer && token.kind == .quotedName && self.token(place - 1)?.isMark("(") == true && self.token(place + 1)?.isMark(")") == true
            && Self.locking.contains(token.text.trimmed.lowercased())
    }

    /// INSERT() and REPLACE() change text, not tables.
    private func isFunction(_ word: String) -> Bool { word == "insert" || word == "replace" }

    /// Whether a word starts another statement in SQL Server, or reaches out of the database.
    private func starts(_ word: String, at place: Int, isInside: Bool) -> Bool {
        let next = token(place + 1)
        switch word {
        case "use": return !(isInside && (next?.isWord("hint") == true || next?.isWord("plan") == true))
        // "OFFSET 10 ROWS FETCH NEXT 5 ROWS ONLY" is part of a SELECT, any other one reads from a cursor.
        case "fetch": return token(place - 1)?.isWord("rows") != true && token(place - 1)?.isWord("row") != true
        // END CONVERSATION and the like, which aren't kept words.
        case "get", "move", "end": return next?.isWord("conversation") == true
        case "send": return next?.isWord("on") == true && token(place + 2)?.isWord("conversation") == true
        // Not a kept word either. After a dot it's a name, unless that's an amount of money: "$.RECEIVE".
        case "receive": return canStart(at: place) && !(token(place - 1)?.isMark(".") == true && [.word, .quotedName].contains(token(place - 2)?.kind))
        // "{call …}" runs a procedure.
        case "call": return token(place - 1)?.isMark("{") == true
        default: return Self.starting.contains(word) || Self.reaching.contains(word) || Self.locking.contains(word)
        }
    }

    /// Whether it's a call of a function that does more than read.
    private func calls(_ token: QueryToken, at place: Int) -> Bool {
        guard token.kind == .word || token.kind == .quotedName else { return false }
        let isCall = self.token(place + 1)?.isMark("(") == true
        switch kind {
        case .postgreSQL:
            // A name after a dot is a call too, when the row before it has no such column: "(123).pg_cancel_backend", and "x.pg_cancel_backend" with x
            // from anywhere.
            return (isCall || self.token(place - 1)?.isMark(".") == true) && (Self.actingByName.contains(token.text) || Self.acting.contains { token.text.hasPrefix($0) })
        case .mySQL: return isCall && Self.actingInMySQL.contains { Self.couldBe(token.text, $0, isStart: true, letters: 0...1) }
        case .sqlServer: return isCall && Self.actingInSQLServer.contains { Self.couldBe(token.text.trimmed, $0, isStart: false, letters: 0...4) }
        case .sqlite: return false
        }
    }

    /// Whether a server could take a name for this one, or for one that starts with it. Some take "gét_lock" for "get_lock", and as much for every
    /// letter they don't tell apart from a plain one, which are too many to know: any character that isn't plain stands for so many letters.
    private static func couldBe(_ name: String, _ known: String, isStart: Bool, letters: ClosedRange<Int>) -> Bool {
        guard name.utf8.contains(where: { $0 >= 0x80 }) else {
            let name = name.lowercased()
            return isStart ? name.hasPrefix(known) : name == known
        }
        // How much of it could have been read, a bit for each number of letters. None is longer than 63.
        let whole: UInt64 = 1 << known.utf8.count
        var places: UInt64 = 1
        for scalar in name.unicodeScalars {
            if isStart, places & whole != 0 { return true }
            if scalar.isASCII {
                let letter = scalar.properties.lowercaseMapping.utf8.first
                places = known.utf8.enumerated().reduce(0) { $1.element == letter ? $0 | (places & (1 << $1.offset)) << 1 : $0 }
            } else {
                guard !otherLetters.contains(where: { $0.contains(scalar.value) }) else { return false }
                places = letters.reduce(0) { $0 | places << $1 } & (whole << 1 - 1)
            }
            if places == 0 { return false }
        }
        return places & whole != 0
    }

    /// Letters that no server takes for plain ones: Greek, Cyrillic, Hebrew, Arabic, Devanagari, Thai, kana, Chinese and Korean.
    private static let otherLetters: [ClosedRange<UInt32>] = [
        0x391...0x3A1, 0x3A3...0x3C9, 0x410...0x44F, 0x5D0...0x5EA, 0x621...0x63A, 0x641...0x64A, 0x905...0x939, 0xE01...0xE2E, 0x3041...0x3094, 0x30A1...0x30FA,
        0x4E00...0x9FA5, 0xAC00...0xD7A3,
    ]
}
