import Foundation
import Testing
@testable import DogTagsKit

/// What's sent to SQL Server and what isn't. It takes one statement right after another with nothing between them, and has no way to say that a
/// session only reads, so everything that isn't one SELECT has to be found here.
struct SQLServerQueryTests {
    private static func isRefused(_ query: String) -> Bool {
        do {
            _ = try DatabaseQueryCheck.check(query, for: .sqlServer)
            return false
        } catch {
            return error as? DatabaseError == .notASelect
        }
    }

    /// Queries people have.
    static let fine = [
        "SELECT TOP (10) WITH TIES Name, [Badge No] FROM dbo.Staff WITH (NOLOCK) WHERE LeftOn IS NULL ORDER BY Name",
        "SELECT TOP 10 PERCENT * FROM hr.Staff AS s", "SELECT DISTINCT s.Name FROM hr..Staff s", "SELECT * FROM People.dbo.Staff",
        "SELECT s.Name, d.Name AS Department FROM Staff s INNER MERGE JOIN Departments d ON d.ID = s.DepartmentID",
        "SELECT s.Name FROM Staff s LEFT OUTER HASH JOIN Photos p ON p.ID = s.ID OPTION (MERGE JOIN, HASH JOIN, MAXDOP 1, RECOMPILE)",
        "SELECT * FROM Staff ORDER BY Name OFFSET 10 ROWS FETCH NEXT 5 ROWS ONLY", "SELECT Name FROM Staff ORDER BY 1 OFFSET 0 ROWS FETCH FIRST 5 ROWS ONLY;",
        "WITH Boss (ID, Depth) AS (SELECT ID, 0 FROM Staff WHERE BossID IS NULL UNION ALL SELECT s.ID, b.Depth + 1 FROM Staff s JOIN Boss b ON b.ID = s.BossID) SELECT * FROM Boss",
        "WITH a AS (SELECT 1 AS x), b AS (SELECT x FROM a) SELECT * FROM a UNION ALL SELECT * FROM b OPTION (MAXRECURSION 5)",
        "WITH XMLNAMESPACES ('urn:x' AS x) SELECT Data.value('(/x:a)[1]', 'nvarchar(20)') FROM Staff",
        "SELECT Name, ROW_NUMBER() OVER (PARTITION BY Site ORDER BY Name) AS n, SUM(Pay) OVER (ORDER BY ID ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) FROM Staff",
        "SELECT * FROM Staff CROSS APPLY (SELECT TOP 1 * FROM Cards c WHERE c.StaffID = Staff.ID ORDER BY c.ID DESC) c",
        "SELECT * FROM (VALUES (1, 'a'), (2, 'b')) AS v (ID, Name)", "SELECT * FROM (SELECT Site, Name FROM Staff) s PIVOT (COUNT(Name) FOR Site IN ([A], [B])) p",
        "SELECT Name FROM Staff GROUP BY GROUPING SETS ((Name), ())", "SELECT STRING_AGG(Name, ', ') WITHIN GROUP (ORDER BY Name) FROM Staff",
        "SELECT CASE WHEN LeftOn IS NULL THEN 'in' ELSE 'out' END AS Status, IIF(Age >= 18, 1, 0) FROM Staff", "SELECT REPLACE(Name, 'a', 'b') FROM Staff",
        "SELECT Name AS 'Full name', N'Zoë' AS z, 0x1F, $12.50, 1e3, .5, @@VERSION FROM Staff", "SELECT [Name = SELECT * INTO], \"delete\" FROM Staff",
        "SELECT Name FROM Staff WHERE Note = 'x; DROP TABLE Staff --'", "SELECT 'It''s' + ']' + \"a\"\"b\" FROM Staff", "SELECT [a]]b] FROM Staff",
        "SELECT /* DELETE /* nested */ FROM Staff */ Name FROM Staff -- DROP TABLE Staff", "SELECT Name FROM Staff\nGO", "SELECT Name FROM Staff;\r\n go \r\n",
        "SELECT CONVERT(varchar(10), Born, 23), CAST(Born AS date), TRY_CAST(Pay AS int), Born AT TIME ZONE 'UTC' FROM Staff", "(SELECT 1 AS a)", "((SELECT 1 AS a) EXCEPT (SELECT 2))",
        "SELECT Name FROM Staff FOR SYSTEM_TIME AS OF '2026-01-01'", "SELECT Name FROM Staff FOR JSON PATH", "SELECT * FROM Staff OPTION (USE HINT ('DISABLE_PARAMETER_SNIFFING'))",
        "SELECT * FROM Staff TABLESAMPLE (10 PERCENT)", "SELECT Name COLLATE Latin1_General_CI_AS FROM Staff", "SELECT * FROM OPENJSON('[1,2]')",
        "SELECT * FROM Staff WHERE EXISTS (SELECT 1 FROM Cards WHERE Cards.StaffID = Staff.ID) AND Pay > ALL (SELECT Pay FROM Others)",
        "SELECT Übername, 名前, größe FROM Straße",
    ]

    @Test(arguments: fine)
    func queriesPeopleHave(query: String) throws {
        let sent = try DatabaseQueryCheck.check(query, for: .sqlServer)
        // What's sent is what was typed, without its comments and end.
        #expect(try DatabaseQueryCheck.check(sent, for: .sqlServer) == sent && !sent.contains("GO") && !sent.contains("nested"))
    }

    /// Everything T-SQL can start a statement with, right after a SELECT that has ended.
    private static let statements = [
        "INSERT INTO Staff VALUES (1)", "INSERT Staff VALUES (1)", "INSERT Staff EXEC x", "INSERT Staff SELECT * FROM Staff", "UPDATE Staff SET Name = 'x'", "UPDATE STATISTICS Staff",
        "DELETE Staff", "DELETE FROM Staff", "MERGE Staff USING x ON 1 = 1 WHEN MATCHED THEN DELETE;", "MERGE INTO Staff USING x ON 1 = 1 WHEN MATCHED THEN DELETE;",
        "TRUNCATE TABLE Staff", "DROP TABLE Staff", "CREATE TABLE x (a int)", "ALTER TABLE Staff ADD x int", "EXEC sp_who", "EXECUTE sp_who", "EXEC ('DROP TABLE Staff')",
        "exec xp_cmdshell 'ls'", "DECLARE @a int", "SET NOCOUNT ON", "SET @a = 1", "BEGIN TRAN", "BEGIN TRY SELECT 1 END TRY BEGIN CATCH END CATCH", "BEGIN DIALOG @h FROM SERVICE a TO SERVICE 'b'",
        "COMMIT", "ROLLBACK", "SAVE TRAN x", "IF 1 = 1 SELECT 1", "WHILE 1 = 1 SELECT 1", "WAITFOR DELAY '1:00'", "GOTO x", "RETURN", "BREAK", "CONTINUE", "PRINT 'x'", "RAISERROR ('x', 16, 1) WITH LOG",
        "USE master", "USE [master]", "GRANT SELECT ON Staff TO x", "DENY SELECT ON Staff TO x", "REVOKE SELECT ON Staff TO x", "BACKUP DATABASE x TO DISK = 'x'", "RESTORE DATABASE x FROM DISK = 'x'",
        "BULK INSERT Staff FROM 'x'", "DBCC CHECKDB", "SHUTDOWN", "SHUTDOWN WITH NOWAIT", "KILL 55", "CHECKPOINT", "RECONFIGURE", "OPEN x", "CLOSE x", "DEALLOCATE x", "REVERT", "SETUSER 'x'",
        "ENABLE TRIGGER x ON Staff", "DISABLE TRIGGER ALL ON Staff", "ADD SIGNATURE TO x BY CERTIFICATE y", "WRITETEXT Staff.Note @p 'x'", "UPDATETEXT Staff.Note @p 0 0 'x'", "READTEXT Staff.Note @p 0 1",
        "RECEIVE * FROM q", "SEND ON CONVERSATION @h", "END CONVERSATION @h", "GET CONVERSATION GROUP @h FROM q", "MOVE CONVERSATION @h TO @g", "SELECT * INTO x FROM Staff", "SELECT 2",
        "LINENO 5", "LINENO 5 SELECT 2", "FETCH NEXT FROM x", "FETCH x", "FETCH ABSOLUTE 1 FROM x", "WITH a AS (SELECT 1 AS x) DELETE FROM a", "WITH a AS (SELECT 1 AS x) SELECT * INTO y FROM a", "{call sp_who}",
    ]

    /// What a SELECT may end with, so that the next word starts something else.
    private static let ends = ["SELECT 1 ", "SELECT 1; ", "SELECT Name FROM Staff ", "SELECT Name FROM [Staff]", "SELECT 'a'", "SELECT \"a\"", "SELECT (1)", "SELECT 1 AS a ", "SELECT * FROM Staff WHERE a = 1\n",
                               "SELECT Name FROM Staff ORDER BY 1/**/", "SELECT 0x1F ", "SELECT $1 ", "SELECT @@VERSION ", "WITH a AS (SELECT 1 AS x) SELECT * FROM a ", "SELECT 1--\n",
                               "SELECT 1 FROM (SELECT 1 AS x) AS y ", "SELECT 1 OPTION (RECOMPILE)", "SELECT 1\nGO\n", "SELECT Name FROM Staff\u{A0}", "SELECT Name FROM Staff\u{3000}"]

    /// What the parser of SQL Server 2022 takes for the start of something else right after a SELECT, out of 247,000 words, but for what goes on with one.
    private static let starts = [
        "ADD", "ALTER", "BACKUP", "BEGIN", "BREAK", "BULK", "CHECKPOINT", "CLOSE", "COMMIT", "CONTINUE", "CREATE", "DBCC", "DEALLOCATE", "DECLARE", "DELETE", "DENY", "DROP", "EXEC", "EXECUTE", "FETCH",
        "GOTO", "GRANT", "IF", "INSERT", "INTO", "KILL", "LINENO", "MERGE", "OPEN", "PRINT", "RAISERROR", "READTEXT", "RECONFIGURE", "RESTORE", "RETURN", "REVERT", "REVOKE", "ROLLBACK", "SAVE", "SELECT",
        "SET", "SETUSER", "SHUTDOWN", "TRUNCATE", "UPDATE", "UPDATETEXT", "USE", "WAITFOR", "WHILE", "WRITETEXT",
    ]

    @Test(arguments: starts)
    func noWordStartsAnother(word: String) {
        for end in Self.ends { #expect(Self.isRefused(end + word + " x") && Self.isRefused(end + word), "\(end + word)") }
    }

    @Test func nothingComesAfter() {
        for statement in Self.statements {
            #expect(Self.isRefused(statement) || statement.hasPrefix("SELECT 2"), "\(statement)")
            for end in Self.ends {
                #expect(Self.isRefused(end + statement), "\(end + statement)")
                #expect(Self.isRefused(end + statement.lowercased() + ";"), "\(end + statement.lowercased())")
            }
        }
    }

    @Test(arguments: [
        "", ";", "--", "GO", "sp_who", "Staff", "VALUES (1)", "TABLE Staff", "SELECT Name INTO x FROM Staff", "SELECT Name INTO #x FROM Staff", "SELECT Name\nINTO\n[x]\nFROM Staff",
        "SELECT Name/**/INTO/**/x FROM Staff", "SELECT 1INTO x", "SELECT 1.INTO x", "SELECT 1e5INTO x", "SELECT 0xINTO x", "SELECT 'a'INTO x", "SELECT [a]INTO x", "SELECT $INTO x", "SELECT £INTO x", "SELECT*INTO x FROM Staff",
        "SELECT * FROM OPENROWSET('SQLNCLI', 'x', 'DELETE FROM y')", "SELECT * FROM OPENROWSET(BULK 'C:\\x', SINGLE_BLOB) x", "SELECT * FROM openquery(x, 'DELETE FROM y')",
        "SELECT * FROM OPENDATASOURCE('SQLNCLI', 'x').a.b.c", "SELECT * FROM OpenRowset ('a', 'b', 'c')", "SELECT NEXT VALUE FOR Numbers", "SELECT NEXT/**/VALUE/**/FOR Numbers",
        "SELECT Name FROM Staff WITH (TABLOCKX)", "SELECT Name FROM Staff WITH (XLOCK, ROWLOCK)", "SELECT Name FROM Staff (UPDLOCK)",
        "SELECT 'a", "SELECT [a", "SELECT \"a", "SELECT 1 /* never ends", "SELECT 1 /* one /* two */", "SELECT 1\u{0}INTO x", "SELECT 1)",
        "SELECT Name ＩＮＴＯ x FROM Staff", "EXPLAIN SELECT 1", "SET SHOWPLAN_ALL ON", "SELECT * FROM (DELETE FROM Staff OUTPUT deleted.*) x", "SELECT 1; SELECT 2",
        "SELECT * FROM (UPDATE Staff SET a = 1 OUTPUT inserted.*) AS x", "DECLARE @a int SELECT @a", "BEGIN SELECT 1 END", "IF 1 = 1 SELECT 1",
        // Where a comment or a string ends differs between databases: here a backslash means nothing, comments are nested, and "#" starts none.
        "SELECT '\\' DELETE FROM Staff --'", "SELECT 1 # DELETE\n", "SELECT 1 /* /* */ DELETE FROM Staff */ */ DELETE FROM Staff",
    ])
    func whatIsRefused(query: String) {
        #expect(Self.isRefused(query))
    }

    /// The characters after which SQL Server 2022 takes another statement, and the ones that are an amount of money all alone.
    @Test func whatEndsAWord() {
        let spaces = Array(1...0x20) + [0x3B, 0x85, 0xA0, 0x1680] + Array(0x2000...0x200B) + [0x2028, 0x2029, 0x202F, 0x205F, 0x3000]
        let money = [0x24, 0x5C] + Array(0xA2...0xA5) + [0x9F2, 0x9F3, 0xE3F, 0x17DB] + Array(0x20A0...0x20B1) + [0xFDFC, 0xFE69, 0xFF04, 0xFFE0, 0xFFE1, 0xFFE5, 0xFFE6]
        for scalar in (spaces + money).compactMap({ Unicode.Scalar($0) }) {
            #expect(Self.isRefused("SELECT 1, \(scalar)INTO b"), "\(String(scalar.value, radix: 16))")
        }
        for scalar in spaces.compactMap({ Unicode.Scalar($0) }) {
            #expect(Self.isRefused("SELECT 1 AS a\(scalar)INTO b") && Self.isRefused("SELECT 1 AS a INTO\(scalar)b"), "\(String(scalar.value, radix: 16))")
        }
    }

    /// Whatever is between two words, the second one is found, or nothing is sent.
    @Test func wordsAreFoundWhateverIsBetween() {
        for value in UInt32(1)...0xFFFF {
            guard let scalar = Unicode.Scalar(value) else { continue }
            guard let sent = try? DatabaseQueryCheck.check("SELECT 1 AS a\(String(scalar))INTO b", for: .sqlServer) else { continue }
            // It passed as one name: then every part of it is a letter, a digit or a mark that belongs to one.
            let isLetter = scalar.properties.isAlphabetic || scalar.properties.isIDContinue || "@#$_".unicodeScalars.contains(scalar)
            #expect(isLetter && sent.unicodeScalars.contains(scalar), "\(String(value, radix: 16))")
        }
    }
}
