import Foundation
import Testing
@testable import DogTagsKit

/// What's sent to a database, and what isn't.
struct DatabaseQueryCheckTests {
    private static func isRefused(_ query: String, _ kind: DatabaseKind) -> Bool {
        do {
            _ = try DatabaseQueryCheck.check(query, for: kind)
            return false
        } catch {
            return error as? DatabaseError == .notASelect
        }
    }

    private static func pairs(_ queries: [DatabaseKind: [String]]) -> [(DatabaseKind, String)] {
        DatabaseKind.allCases.flatMap { kind in (queries[kind] ?? []).map { (kind, $0) } }
    }

    // MARK: Everywhere

    @Test(arguments: DatabaseKind.allCases, [
        "SELECT 1", "select name, badge_no from staff where left_on is null order by name", "SELECT 1;", " \n\tSELECT 1 ;\n ",
        "SELECT count(*) FROM staff s JOIN sites t ON t.id = s.site_id WHERE s.name LIKE 'A%' GROUP BY s.site_id HAVING count(*) > 1",
        "SELECT id FROM a UNION SELECT id FROM b UNION ALL SELECT id FROM c EXCEPT SELECT id FROM d",
        "SELECT * FROM (SELECT id FROM a) x WHERE id IN (SELECT id FROM b) AND EXISTS (SELECT 1 FROM c WHERE c.id = x.id)",
        "(SELECT 1) UNION (SELECT 2)", "((SELECT 1))", "SELECT (SELECT max(id) FROM a), (SELECT min(id) FROM a)",
        "WITH a AS (SELECT 1 AS x) SELECT * FROM a", "WITH a (x) AS (SELECT 1), b AS (SELECT x FROM a UNION ALL SELECT 2) SELECT * FROM b, a;",
        "SELECT CASE WHEN a = 1 THEN 'x' ELSE 'y' END FROM t", "SELECT 'DROP TABLE staff; DELETE FROM staff'", "SELECT 'It''s; INSERT INTO x' AS a",
        "SELECT updated_at, inserted, deleted_by, created FROM staff", "SELECT coalesce((SELECT 1), 2)", "SELECT -1, 1.5, .5, 1e3, 1.5e-3, 5 - 3",
        "SELECT \"update\", \"into\" FROM \"insert\"", "SELECT replace(name, 'a', 'b') FROM staff", "SELECT nome, prénom, 名前 FROM pessoas",
    ]) func queriesThatOnlyReadAreSent(kind: DatabaseKind, query: String) throws {
        let sent = try DatabaseQueryCheck.check(query, for: kind)
        let expected = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(sent.split(whereSeparator: \.isWhitespace).joined(separator: " ") == (expected.hasSuffix(";") ? String(expected.dropLast()).trimmed : expected))
    }

    @Test(arguments: DatabaseKind.allCases, [
        "", " ", ";", "-- only a comment", "()", "(", ")", "name", "'SELECT 1'", "\"SELECT\" 1", "1",
        "INSERT INTO staff VALUES (1)", "UPDATE staff SET name = 'x'", "DELETE FROM staff", "DROP TABLE staff", "CREATE TABLE x (a int)", "ALTER TABLE staff ADD x int",
        "TRUNCATE TABLE staff", "GRANT ALL ON staff TO bo", "EXPLAIN SELECT 1", "CALL do_it()", "EXEC do_it", "SET x = 1", "BEGIN", "SHOW x", "PRAGMA x", "ATTACH 'x' AS y",
        "SELECT 1; SELECT 2", "SELECT 1;;", "SELECT 1; DROP TABLE staff", "SELECT 1;\n-- fine\nDELETE FROM staff", "; DELETE FROM staff", "SELECT 1; x",
        "SELECT * INTO copy FROM staff", "select id into copy from staff", "SELECT id\nINTO\nx FROM staff", "SELECT id/**/INTO/**/x FROM staff",
        "WITH a AS (SELECT 1) DELETE FROM staff", "WITH a AS (SELECT 1) UPDATE staff SET name = 'x'", "WITH a AS (SELECT 1) INSERT INTO staff SELECT * FROM a",
        "WITH a AS (SELECT 1)", "WITH a AS (SELECT 1) name", "WITH", "WITH a AS (DELETE FROM staff) SELECT 1",
        "SELECT 1 FROM staff FOR UPDATE", "SELECT 1 SELECT 2", "SELECT 1) ; (SELECT 1", "SELECT 1)", "(SELECT 1) SELECT 2", "SELECT * FROM a WHERE x = 'y' (SELECT 2)",
        "SELECT 'unfinished", "SELECT \"unfinished", "SELECT 1 /* unfinished", "SELECT 1.INTO x FROM y", "SELECT 1e5INTO x FROM y", "SELECT .5INTO x FROM y",
        "SELECT 1\u{0} FROM x", "SELECT '\u{0}'", "ＳＥＬＥＣＴ 1", "SELECT 1 ｉｎｔｏ x",
    ]) func everythingElseIsRefused(kind: DatabaseKind, query: String) {
        #expect(Self.isRefused(query, kind), "\(kind.title): \(query)")
    }

    /// Only for SQL Server is there a habit of putting one there. It isn't sent.
    @Test func aSemicolonAtTheStart() throws {
        for start in [";", "\n; ", "-- x\n;;"] {
            #expect(try DatabaseQueryCheck.check(start + "WITH a AS (SELECT 1 x) SELECT * FROM a;", for: .sqlServer) == "WITH a AS (SELECT 1 x) SELECT * FROM a")
            for kind in DatabaseKind.allCases where kind != .sqlServer { #expect(Self.isRefused(start + "SELECT 1", kind)) }
        }
        #expect(Self.isRefused(";WITH a AS (SELECT 1 x) DELETE FROM a", .sqlServer) && Self.isRefused(";SELECT 1;SELECT 2", .sqlServer))
    }

    // MARK: Comments and quotes

    @Test func commentsAreNotSent() throws {
        for kind in DatabaseKind.allCases {
            #expect(try DatabaseQueryCheck.check("-- who\nSELECT 1 -- one; DROP\n, 2 /* two; ' */ FROM a -- end;", for: kind) == "SELECT 1  \n, 2   FROM a", "\(kind)")
            #expect(try DatabaseQueryCheck.check("SELECT 1 -- one\r, 2", for: kind) == "SELECT 1  \r, 2")
            #expect(try DatabaseQueryCheck.check("SELECT 1; -- end\n/* and more */", for: kind) == "SELECT 1")
            #expect(try DatabaseQueryCheck.check("SELECT a/**/b", for: kind) == "SELECT a b")
        }
        #expect(try DatabaseQueryCheck.check("SELECT 1 # one; '\n, 2", for: .mySQL) == "SELECT 1  \n, 2")
        #expect(try DatabaseQueryCheck.check("SELECT 5--1", for: .mySQL) == "SELECT 5- -1")
        // Without the comment there'd be one that hides the quote, and lets out what's in it.
        #expect(try DatabaseQueryCheck.check("SELECT 1 --/**/'\n INTO @x '", for: .mySQL) == "SELECT 1 - - '\n INTO @x '")
        #expect(try DatabaseQueryCheck.check("SELECT 5--1", for: .postgreSQL) == "SELECT 5")
        #expect(try DatabaseQueryCheck.check("SELECT 1 --\u{A0}' x\n, 2", for: .mySQL) == "SELECT 1  \n, 2")
        #expect(try DatabaseQueryCheck.check("SELECT a # b", for: .postgreSQL) == "SELECT a # b")
    }

    /// PostgreSQL and SQL Server take comments inside comments; to the others the first end ends them all.
    @Test func commentsNestWhereTheyDo() throws {
        let query = "SELECT 1 /* a /* b */ , 2 /* c */ */"
        for kind in [DatabaseKind.postgreSQL, .sqlServer] { #expect(try DatabaseQueryCheck.check(query, for: kind) == "SELECT 1") }
        for kind in [DatabaseKind.mySQL, .sqlite] {
            #expect(try DatabaseQueryCheck.check(query, for: kind) == "SELECT 1   , 2   */")
            #expect(Self.isRefused("SELECT 1 /* a /* b */ ; DROP TABLE x /* c */ */", kind))
        }
    }

    @Test func pastedSpacesBecomePlainOnes() throws {
        for kind in DatabaseKind.allCases {
            #expect(try DatabaseQueryCheck.check("\u{FEFF}SELECT\u{A0}1,\u{2003}'a\u{A0}b'\u{3000}\u{200B}", for: kind) == "SELECT 1, 'a\u{A0}b'")
            #expect(Self.isRefused("SELECT 1 x\u{A0}INTO\u{2028}y", kind))
            #expect(Self.isRefused("SELECT 1 x\u{1}INTO\u{85}y", kind))
        }
    }

    @Test func sizesAreCapped() throws {
        let list = "SELECT * FROM staff WHERE id IN (" + (0..<20_000).map(String.init).joined(separator: ",") + ")"
        #expect(try DatabaseQueryCheck.check(list, for: .postgreSQL) == list)
        #expect(throws: DatabaseError.refused("The query is too long.")) { try DatabaseQueryCheck.check(list + String(repeating: " ", count: 1 << 20), for: .postgreSQL) }
        let deep = String(repeating: "(", count: 50_000) + "SELECT 1" + String(repeating: ")", count: 50_000)
        #expect(try DatabaseQueryCheck.check(deep, for: .sqlite) == deep)
        #expect(Self.isRefused(String(repeating: "SELECT 1\nGO\n", count: 10_000), .sqlServer))
        let calls = "SELECT " + (0..<400).map { _ in "[" + String(repeating: "é", count: 100) + "q](1)" }.joined(separator: ",")
        #expect(try DatabaseQueryCheck.check(calls, for: .sqlServer) == calls)
    }

    /// Names may start with digits in MySQL. Nowhere else is it clear where a number ends.
    @Test func wordsRightAfterNumbersAreRefused() throws {
        for query in ["SELECT 1INTO x FROM y", "SELECT 0x1FINTO x FROM y"] {
            #expect(try DatabaseQueryCheck.check(query, for: .mySQL) == query)
            for kind in [DatabaseKind.postgreSQL, .sqlServer, .sqlite] { #expect(Self.isRefused(query, kind)) }
        }
    }

    // MARK: PostgreSQL

    @Test(arguments: [
        "VALUES (1, 'a'), (2, 'b')", "TABLE staff", "SELECT $$DROP; it's$$, $a$ $$ $b$ $a$", "SELECT E'it\\'s; DROP', '\\'", "SELECT E'a'\n'b\\'; DROP'",
        "SELECT 'a'\n'b\\'", "SELECT a$b, a::text, b #>> '{x,1}', c @> 'x', d ? 'y' FROM t", "SELECT 1_000, 0x1F, 0b11, 0o17", "SELECT t.delete, t.into, 1 AS update FROM t",
        "WITH a AS NOT MATERIALIZED (SELECT 1) TABLE a", "WITH RECURSIVE t AS (SELECT 1 x) SEARCH DEPTH FIRST BY x SET o SELECT * FROM t ORDER BY o",
        "WITH a AS (SELECT 1) (SELECT * FROM a) UNION (SELECT 2)", "SELECT * FROM a UNION DISTINCT SELECT 1", "SELECT ARRAY(SELECT 1), ARRAY[(SELECT 2)]",
        "SELECT * FROM a, LATERAL (SELECT a.x) b", "SELECT date '2026-12-27', x'1F', B'101' FROM t", "SELECT set, use, open, load FROM t", "SELECT u & 7 FROM t",
        "SELECT o.lo_price, (o).name, (o).lo_price, lo_price FROM o", "SELECT (a.b).c, ids[1].name FROM a", "SELECT s.ts_status, s.dept_read_only, pg_ls_dir FROM s",
        "SELECT id, delete, insert FROM staff WHERE NOT delete AND update > '2026-01-01'", "SELECT DISTINCT merge FROM staff WHERE delete = false OR 1 = update", "WITH a AS (SELECT 1) SELECT delete FROM a",
    ]) func postgreSQLReads(query: String) throws {
        #expect(try DatabaseQueryCheck.check(query, for: .postgreSQL) == query)
    }

    @Test(arguments: [
        "WITH a AS (DELETE FROM staff RETURNING *) SELECT * FROM a", "WITH a AS (INSERT INTO x VALUES (1) RETURNING *) SELECT 1", "WITH a AS (UPDATE x SET a = 1) SELECT 1",
        "WITH a AS (MERGE INTO x USING y ON true WHEN MATCHED THEN DELETE) SELECT 1", "WITH a AS MATERIALIZED (/**/delete from x) SELECT 1",
        "WITH values AS (SELECT 1) DELETE FROM x", "WITH values AS (SELECT 1) UPDATE x SET a = 1", "WITH RECURSIVE t AS (SELECT 1 x) SEARCH DEPTH FIRST BY x SET values DELETE FROM t",
        "WITH RECURSIVE t AS (SELECT 1 x) CYCLE x SET a USING \"select\" DELETE FROM t", "SELECT 1, into FROM staff", "SELECT 1 FROM staff FOR UPDATE OF staff",
        "WITH RECURSIVE t AS (SELECT 1 x) SEARCH DEPTH FIRST BY x SET o DELETE FROM t", "COPY staff TO '/tmp/x'", "COPY (SELECT 1) TO PROGRAM 'x'", "DO $$BEGIN END$$",
        "SELECT E'a\\'; DROP TABLE x; --'; DROP TABLE x", "SELECT E'a'\n'b\\''; DROP TABLE x --'", "SELECT 'a\\'; DROP TABLE x; --'", "SELECT $$a$$; DROP TABLE x; --$$", "SELECT $a$ $b$",
        "SELECT a$b$; DROP TABLE x; $b$", "SELECT dblink_exec('dbname=x', 'DROP TABLE y')", "SELECT * FROM dblink('x', 'y') AS t(a int)", "SELECT public . dblink_exec ('x')",
        "SELECT \"dblink_exec\"('x')", "SELECT U&\"\\0064blink_exec\"('x')", "SELECT pg_terminate_backend(1)", "SELECT nextval('s')", "SELECT pg_catalog.lo_export(1, '/tmp/x')",
        "SELECT 1 FOR NO KEY UPDATE", "SELECT (123).pg_cancel_backend", "SELECT (ARRAY[123])[1] . \"pg_terminate_backend\"", "SELECT a.ids[1].pg_cancel_backend FROM a", "SELECT (a).b, (123)./**/pg_cancel_backend FROM a",
        "SELECT (a).b.c.pg_cancel_backend FROM a",
        "SELECT pg_notify('a', 'b')", "SELECT pg_file_write('/tmp/x', 'y', true)", "SELECT pg_copy_logical_replication_slot('a', 'b')",
        // Rows destroyed for good, other people's work stopped, the server's own files read.
        "SELECT heap_force_kill('staff'::regclass, ARRAY['(0,1)']::tid[])", "SELECT pg_truncate_visibility_map('staff')", "SELECT pg_buffercache_evict_all()", "SELECT pg_prewarm('staff')",
        "SELECT autoprewarm_dump_now()", "SELECT pg_stat_statements_reset()", "SELECT pg_read_file('/etc/passwd')", "SELECT pg_read_binary_file('x')", "SELECT * FROM pg_ls_dir('/')", "SELECT * FROM pg_stat_file('x')",
        "SELECT x.pg_terminate_backend FROM generate_series(1, 9) AS x", "SELECT x . \"pg_read_file\" FROM concat('/etc/hosts') AS x", "SELECT (x.lo_import).lo_get FROM concat('/etc/hosts') AS x",
        // What's in the string is a query.
        "SELECT query_to_xml('SELECT pg_cancel_backend(1)', true, false, '')", "SELECT query_to_xml_and_xmlschema('x', true, false, '')", "SELECT * FROM ts_stat('x')", "SELECT x.ts_stat FROM concat('y') AS x",
        "SELECT ts_rewrite('a'::tsquery, 'x')", "SELECT * FROM crosstab('x') AS t(a int)", "SELECT * FROM crosstab2('x')", "SELECT * FROM connectby('(x) y', 'a', 'b', 'c', 0) AS t(a int)",
        "SELECT * FROM xpath_table('a', 'b', '(x) y', '/c', 'true') AS t(a int)",
    ]) func postgreSQLRefuses(query: String) {
        #expect(Self.isRefused(query, .postgreSQL), "\(query)")
    }

    // MARK: MySQL and MariaDB

    @Test(arguments: [
        "VALUES ROW(1, 'a'), ROW(2, 'b')", "TABLE staff", "SELECT `into`, `a``b` FROM `drop`", "SELECT \"it's; DROP\"", "SELECT 2024_sales, t.5col, t.1, 0x1Fz FROM 1st",
        "SELECT INSERT('abc', 1, 1, 'x'), REPLACE(a, 'b', 'c')", "SELECT @x, @@version, $total FROM t", "SELECT t.update FROM t", "SELECT * FROM a USE INDEX (b)",
        "SELECT a FROM t WHERE b LIKE '50\\%' OR c = '\\\\'", "SELECT CONVERT(a USING utf8mb4), _utf8mb4'x', N'y', X'1F'", "SELECT set, merge, open FROM t",
        "SELECT @x.y, @x:=1, @`a b`, @'c', @@session.sql_mode, @$a FROM t", "SELECT \\N, a FROM t", "SELECT share, t.lock, 'a[1]', `b[2]` FROM t FORCE INDEX FOR JOIN (c)",
        "SELECT innodb_version, load_file FROM t", "SELECT prénom(a), größe_in_cm(b), имя_сотрудника(c), 社員_名前(d), พนักงาน(e) FROM t",
    ]) func mySQLReads(query: String) throws {
        #expect(try DatabaseQueryCheck.check(query, for: .mySQL) == query)
    }

    @Test(arguments: [
        "SELECT * FROM staff INTO OUTFILE '/tmp/x'", "SELECT 1 INTO DUMPFILE '/tmp/x'", "SELECT 1 INTO @x", "SELECT /*!50000 1 INTO OUTFILE 'x' */", "SELECT 1 /*! INTO @x */",
        "SELECT 1 /*M!100500 INTO @x */", "SELECT 1 /*!INTO @x*/", "REPLACE INTO staff VALUES (1)", "WITH a AS (SELECT 1) REPLACE staff SELECT 1",
        "SELECT 'a'; DROP TABLE x", "SELECT 'a\\\\'; DROP TABLE x; -- '", "HANDLER staff OPEN", "DO SLEEP(1)", "LOAD DATA INFILE 'x' INTO TABLE y", "SELECT NEXTVAL(s)",
        "SELECT NEXT VALUE FOR s", "SELECT `setval`(s, 1)", "SELECT 1.5INTO @x", "SELECT 1 `unfinished", "SELECT 1 --'\n' INTO @x",
        "SELECT @x. INTO OUTFILE '/tmp/x'", "SELECT @x.y./**/INTO @z", "SELECT @é. INTO @x", "SELECT @ INTO @x", "SELECT @'x' INTO @y", "SELECT @`x` INTO @y",
        "SELECT \\NINTO OUTFILE '/tmp/x'", "SELECT \\N INTO @x", "SELECT \\G", "SELECT 1 AS [a'], 2 INTO @x, @y -- '", "SELECT GET_LOCK('x', 10)", "SELECT `get_lock` ('x', 10)",
        "SELECT sys_exec('x')", "SELECT group_replication_set_as_primary('x')", "SELECT a FROM t FOR SHARE", "SELECT a FROM t LOCK IN SHARE MODE", "SELECT a FROM t FOR SHARE OF t NOWAIT",
        // The server's own settings, and its own files.
        "SELECT innodb_set_open_files_limit(5000)", "SELECT `InnoDB_redo_log_consumer_register` ()", "SELECT LOAD_FILE('/etc/passwd')", "SELECT load_rewrite_rules()", "SELECT mysqlbackup_page_track_set(true)",
        // MySQL doesn't tell these from the plain ones.
        "SELECT service_gét_write_locks('a', 'b', 1)", "SELECT servİce_get_write_locks('a', 'b', 1)", "SELECT ınnodb_set_open_files_limit(1)", "SELECT `verſion_tokenß_show`()", "SELECT ﬀ(1), ｓys_exec('x')",
    ]) func mySQLRefuses(query: String) {
        #expect(Self.isRefused(query, .mySQL), "\(query)")
    }

    /// A string has to end in the same place whether or not the server takes a backslash for an escape.
    @Test func mySQLQuotesEndInTheSamePlaceEitherWay() throws {
        #expect(try DatabaseQueryCheck.check(#"SELECT 'O\'Brien', "a\"b", 'a\"b', 'x\\\'y'"#, for: .mySQL) == #"SELECT 'O''Brien', "a""b", 'a\"b', 'x\\''y'"#)
        #expect(try DatabaseQueryCheck.check(#"SELECT 'O\'Brien; DROP'"#, for: .mySQL) == "SELECT 'O''Brien; DROP'")
    }

    @Test func mySQLHintsAreNotSent() throws {
        #expect(try DatabaseQueryCheck.check("SELECT /*+ SET_VAR(sql_mode = '') */ 1", for: .mySQL) == "SELECT   1")
    }

    // MARK: SQL Server

    @Test(arguments: [
        "SELECT TOP (10) * FROM [dbo].[Staff List] WITH (NOLOCK) WHERE [a]]b] = N'x;'", "SELECT * FROM a INNER MERGE JOIN b ON a.x = b.x OPTION (MERGE JOIN, USE HINT('x'))",
        "SELECT * FROM a ORDER BY x OFFSET 10 ROWS FETCH NEXT 5 ROWS ONLY", "SELECT $12.50, £3, 0x, 0x1F, $action", "SELECT * FROM #recent, ##all, @t",
        "SELECT a FROM b FOR XML PATH('c'), ROOT('d')", "SELECT a FROM b FOR JSON AUTO", "SELECT * FROM (VALUES (1), (2)) v(x)", "SELECT x FROM a CROSS APPLY (SELECT 1 x) b",
        "WITH XMLNAMESPACES ('u' AS n) SELECT 1", "WITH a AS (SELECT 1 x) SELECT * FROM a OPTION (MAXRECURSION 5)", "SELECT {d '2026-12-27'}, {fn NOW()}",
        "SELECT @@VERSION, name AS [begin] FROM sys.databases", "SELECT * FROM hr.dbo.staff AS s WITH (INDEX(ix), READPAST)", "SELECT send, throw, enable, receive FROM t", "SELECT t.Receive, [t].Receive, Receive FROM t WHERE Receive = 1",
        "SELECT ALL a FROM b", "SELECT a'b' FROM c", "SELECT DISTINCT a FROM b INTERSECT SELECT 1",
        "SELECT * FROM a WITH (READUNCOMMITTED), b WITH (ROWLOCK, NOWAIT), c ([NOLOCK])", "SELECT [XLOCK], MAX(a.[TabLock]) FROM a ORDER BY [XLOCK]",
    ]) func sqlServerReads(query: String) throws {
        #expect(try DatabaseQueryCheck.check(query, for: .sqlServer) == query)
    }

    /// Nothing has to come between two statements there.
    @Test(arguments: [
        "DROP TABLE x", "EXEC sp_who", "EXECUTE ('DROP TABLE x')", "DELETE x", "DELETE FROM x", "UPDATE x SET a = 1", "INSERT x VALUES (1)", "INSERT x EXEC y", "MERGE x USING y ON 1 = 1 WHEN MATCHED THEN DELETE;",
        "TRUNCATE TABLE x", "CREATE TABLE x (a int)", "ALTER TABLE x ADD a int", "GRANT SELECT ON x TO y", "REVOKE SELECT ON x TO y", "DENY SELECT ON x TO y", "BACKUP DATABASE x TO DISK = 'y'",
        "RESTORE DATABASE x FROM DISK = 'y'", "DBCC FREEPROCCACHE", "KILL 55", "SHUTDOWN", "USE master", "DECLARE @x int", "SET NOCOUNT ON", "IF 1 = 1 DROP TABLE x", "WHILE 1 = 1 WAITFOR DELAY '1'",
        "BEGIN TRAN", "COMMIT", "ROLLBACK", "SAVE TRAN x", "PRINT 'x'", "RAISERROR ('x', 20, 1) WITH LOG", "RETURN", "REVERT", "EXECUTE AS USER = 'x'", "CHECKPOINT", "RECONFIGURE", "BULK INSERT x FROM 'y'",
        "OPEN SYMMETRIC KEY x DECRYPTION BY PASSWORD = 'y'", "WAITFOR DELAY '01:00'", "GOTO x", "DISABLE TRIGGER x ON y", "ENABLE TRIGGER x ON y", "RECEIVE * FROM q", "SELECT 2", "SEND ON CONVERSATION 'x' ('y')",
        "END CONVERSATION 'x'", "MOVE CONVERSATION 'x' TO 'y'", "GET CONVERSATION GROUP @x FROM q", "WRITETEXT x.y 'z' 'a'", "UPDATETEXT x.y 'z' 0 0 'a'", "SETUSER 'x'", "ADD SIGNATURE TO x BY CERTIFICATE y",
        "WITH a AS (SELECT 1 b) DELETE FROM a", "(SELECT 2)", "GO\nDROP TABLE x",
    ]) func sqlServerRefusesWhatFollows(statement: String) {
        for before in ["SELECT 1", "SELECT a FROM b WHERE c = 'd'", "SELECT f(1)", "SELECT 1 AS [x]", "SELECT a FROM b ORDER BY (1)", "WITH c AS (SELECT 1 d) SELECT d FROM c WHERE d IN (1)", "(SELECT 1)"] {
            for between in [" ", "\n", ";", " /* */ ", "--\n"] {
                // After ORDER BY and the like, a name that comes next could be any function's.
                let query = before + between + statement
                #expect(Self.isRefused(query, .sqlServer), "\(query)")
            }
        }
    }

    @Test(arguments: [
        "SELECT * INTO #x FROM y", "SELECT £INTO x FROM y", "SELECT $.RECEIVE * FROM q", "SELECT $RECEIVE * FROM q", "SELECT £RECEIVE * FROM q", "SELECT £.RECEIVE * FROM q", "SELECT * RECEIVE * FROM q", "SELECT a RECEIVE b FROM q", "SELECT $INTO x FROM y", "SELECT $.DELETE FROM y", "SELECT 0xINTO x FROM y", "SELECT 1einto x FROM y", "SELECT * FROM OPENROWSET('a', 'b', 'c')",
        "SELECT * FROM OPENROWSET(BULK 'x', SINGLE_CLOB) t", "SELECT * FROM OPENQUERY(x, 'DROP TABLE y')", "SELECT * FROM OPENDATASOURCE('a', 'b').c.d.e", "SELECT NEXT VALUE FOR dbo.s",
        "SELECT * FROM x WITH (TABLOCKX)", "SELECT * FROM x WITH (ROWLOCK, UPDLOCK)", "SELECT * FROM x WITH (TABLOCK)", "SELECT * FROM x WITH (HoldLock)",
        "SELECT * FROM x WITH (NOLOCK), y WITH (SERIALIZABLE)", "SELECT * FROM x (REPEATABLEREAD)", "SELECT * FROM x ([TabLockX])", "SELECT * FROM x (\"XLOCK \") AS y", "SELECT * FROM x OPTION (TABLE HINT(x, TABLOCK))",
        "SELECT {call sp_who}", "VALUES (1)", "TABLE staff", "SELECT [unfinished", "sp_who", "SELECT 'a\\'; DROP TABLE x --'",
        "SELECT 'a' ' DROP TABLE x --", "SELECT 1 WITH a AS (SELECT 1 b) SELECT * FROM a",
    ]) func sqlServerRefuses(query: String) {
        #expect(Self.isRefused(query, .sqlServer), "\(query)")
    }

    /// Its own functions for files would read the server's, or another computer's, and it takes many letters for the plain ones.
    @Test(arguments: [
        "sys.dm_os_file_exists('/etc/passwd')", "sys.dm_os_enumerate_filesystem('/etc', '*')", "sys.fn_trace_gettable('/x', DEFAULT)", "::fn_trace_gettable('/x', 1)", "fn_get_audit_file ('/x', NULL, NULL)",
        "sys.fn_xe_file_target_read_file('//other/x', NULL, NULL, NULL)", "fn_dump_dblog(NULL, NULL)", "fn_filelog('/x')", "master.sys.[FN_Trace_GetTable  ]('/x', 1)", "\"fn_filelog\"('/x')",
        "ｆn_trace_gettable('/x', 1)", "[fn_trácé_gettable]('/x', 1)", "[fn_trace\u{FF3F}gettable]('/x', 1)", "[dm_os_\u{AD}file_exists]('/x')", "[dm_os_ﬁle_exists]('/x')", "[ꝺm_os_file_exists]('/x')",
        "[fn_trace_get\u{651}able]('/x', 1)",
    ]) func sqlServerRefusesFiles(function: String) {
        #expect(Self.isRefused("SELECT * FROM \(function) AS t", .sqlServer), "\(function)")
        #expect(Self.isRefused("SELECT * FROM staff s CROSS APPLY \(function) AS t", .sqlServer), "\(function)")
    }

    @Test(arguments: [
        "dbo.fn_trace_gettables(1)", "dbo.größe_in_cm(b)", "dbo.fn_получить_сотрудников(1)", "dbo.fn_取得_社員名(1)", "[Staff Files](1)", "fn_helpcollations()", "hr.fn_get_prénom_complet(1)", "sys.fn_trace_gettable",
    ]) func sqlServerReadsOtherFunctions(function: String) throws {
        #expect(try DatabaseQueryCheck.check("SELECT * FROM \(function)", for: .sqlServer) == "SELECT * FROM \(function)")
    }

    @Test func aLastGoIsNotSent() throws {
        for end in ["\nGO", "\r\ngo\r\n", ";\n  Go  \n\n", " -- x\nGO", "\nGO -- end", "\nGO/* end */ -- it\n", "\nGO;", ";\nGO ; -- x", "\rGO;\r\u{FEFF}",
                    "\nGO\nGO", "\nGO;\r\nGO;\r\n", ";\nGO\n-- x\n/* y\n */ GO -- z\n\u{200B}\ngo", "\n\u{FEFF}GO\u{A0}\n\u{2028}GO;;"] {
            #expect(try DatabaseQueryCheck.check("SELECT 1" + end, for: .sqlServer) == "SELECT 1") }
        #expect(try DatabaseQueryCheck.check("SELECT 1 go", for: .sqlServer) == "SELECT 1 go")
        for query in ["GO", "GO\nGO", "SELECT 1\nGO\nSELECT 2\nGO", "SELECT 1;\nGO GO", "SELECT 1;\nGO\n;GO", "SELECT 1;\nGO\nGOING", "SELECT 1;\nGO\nDROP TABLE x\nGO"] { #expect(Self.isRefused(query, .sqlServer), "\(query)") }
        // However many there are, they're looked at once.
        #expect(try DatabaseQueryCheck.check("SELECT 1" + String(repeating: "\nGO", count: 300_000), for: .sqlServer) == "SELECT 1")
        #expect(Self.isRefused("SELECT 1;" + String(repeating: "\nGO", count: 300_000) + "\nx", .sqlServer))
        _ = try DatabaseQueryCheck.check("SELECT 1" + String(repeating: "\nGO", count: 300_000) + "\nx", for: .sqlServer)
    }

    // MARK: SQLite

    @Test(arguments: [
        "VALUES (1, 'a'), (2, 'b')", "SELECT [a b], `c``d` FROM [insert]", "SELECT 'a\\', x'1F', 1_000", "SELECT * FROM pragma_table_info('staff')", "SELECT a -> 'b', c ->> '$.d' FROM t",
        "WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n LIMIT 5) SELECT x FROM n", "SELECT set, use, load FROM t", "SELECT s.replace, replace FROM t s",
    ]) func sqliteReads(query: String) throws {
        #expect(try DatabaseQueryCheck.check(query, for: .sqlite) == query)
    }

    @Test(arguments: [
        "TABLE staff", "VACUUM INTO 'x'", "REPLACE INTO x VALUES (1)", "WITH a AS (SELECT 1) REPLACE INTO x SELECT * FROM a", "SELECT [a]]; DROP TABLE x", "DETACH x", "REINDEX", "ANALYZE",
    ]) func sqliteRefuses(query: String) {
        #expect(Self.isRefused(query, .sqlite), "\(query)")
    }

    // MARK: Damage

    /// Whatever is typed, it's looked at without trouble, and what's sent would be let through again and sent as it is.
    @Test func anythingCanBeTyped() throws {
        let pieces = ["SELECT", " ", "1", "a", "(", ")", "'", "\"", "`", "[", "]", ";", "--", "/*", "*/", "/*!", "\n", "\r", "$", "$$", "$a$", "E'", "\\", "\\'", "#", "@", ".", ",", "WITH", " AS ", "UNION", "INTO",
                      "DROP", "GO", "0x", "1e", "£", "é", "\u{A0}", "\u{FEFF}", "👩🏽‍🚀", "N'", "U&\"", "{", "-", "/", "*", "ﬁ", "\u{301}"]
        // What a script may end with.
        let ends = ["GO", "go", "\nGO", "\rGO", "\r\nGO\r\n", ";", "\n", "\r", " ", "\t", "\u{FEFF}", "\u{200B}", "\u{A0}", "\u{2028}", "\u{85}", "/* x */", "/*\n*/", "/* GO */", "-- GO\n", "--", "a"]
        let known = ["SELECT 1 \rGO;\r\u{FEFF}", "SELECT 1\nGO\nGO", "SELECT 1 ((👩🏽‍🚀\nGO;", "SELECT 1\nGO;\nGO;", "SELECT 1\n/* a */GO/* b */;-- c\n\u{FEFF}"]
        var generator = SystemRandomNumberGenerator()
        for round in 0..<6_000 {
            let start = round.isMultiple(of: 3) ? "" : "SELECT 1 ", parts = round.isMultiple(of: 2) ? pieces : ends
            let query = round < known.count ? known[round] : start + (0..<Int.random(in: 0...14, using: &generator)).map { _ in parts.randomElement(using: &generator)! }.joined()
            for kind in DatabaseKind.allCases {
                guard let sent = try? DatabaseQueryCheck.check(query, for: kind) else { continue }
                #expect((try? DatabaseQueryCheck.check(sent, for: kind)) == sent, "\(kind): \(query.debugDescription)")
            }
        }
    }
}
