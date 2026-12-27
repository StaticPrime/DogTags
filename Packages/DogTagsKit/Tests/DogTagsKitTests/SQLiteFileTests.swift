import Foundation
import SQLite3
import Testing
@testable import DogTagsKit

/// Reading SQLite files as they are on the disk: whole, damaged, in use, and with changes waiting beside them.
@Suite(.timeLimit(.minutes(3))) struct SQLiteFileTests {
    private static func problem(_ work: () async throws -> some Any) async -> DatabaseError? {
        do {
            _ = try await work()
            return nil
        } catch {
            return error as? DatabaseError
        }
    }

    private static func isUnreadable(_ problem: DatabaseError?) -> Bool { if case .unsupported = problem { true } else { false } }
    private static func texts(_ rows: DatabaseRows) -> [[String]] { rows.table.rows.map { $0.map(\.text) } }
    private static let staff = "CREATE TABLE staff (name TEXT); INSERT INTO staff VALUES ('Ana Silva');"

    // MARK: What isn't one

    @Test func otherFilesArentDatabases() async throws {
        let folder = try SQLiteTestFolder()
        let whole = try Data(contentsOf: folder.make("staff.db", Self.staff))
        let others = ["empty.db": Data(), "text.db": Data("name,badge\nAna Silva,7\n".utf8), "short.db": whole.prefix(60), "locked.db": Data((0..<8192).map { _ in UInt8.random(in: 0...255) })]
        for (name, contents) in others {
            let file = folder.file(name)
            try contents.write(to: file)
            #expect(await Self.problem { try await Databases.open(file: file) } == .notADatabase, "\(name)")
        }
        #expect(await Self.problem { try await Databases.open(file: folder.url) } == .notADatabase)
        // One that nobody writes to would be waited for forever.
        #expect(mkfifo(folder.file("pipe.db").path, 0o600) == 0)
        #expect(await Self.problem { try await Databases.open(file: folder.file("pipe.db")) } == .notADatabase)
        guard case let .unsupported(words) = await Self.problem({ try await Databases.open(file: folder.file("gone.db")) }) else { Issue.record("opened"); return }
        #expect(words.contains("gone.db"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.file("staff.db").path)
        guard case .unsupported = await Self.problem({ try await Databases.open(file: folder.file("staff.db")) }) else { Issue.record("opened"); return }
    }

    @Test func aFilesNameMayHaveAnythingInIt() async throws {
        let folder = try SQLiteTestFolder()
        for name in ["a?mode=rwc&b.db", "a#b.db", "a%20b%.db", "é ü 👩🏽‍🚀.db", "a'b\"c.db", "no ending"] {
            let session = try await Databases.open(file: try folder.make(name, Self.staff))
            #expect(try await session.tables() == [DatabaseTable(name: "staff")], "\(name)")
            await session.close()
        }
    }

    @Test func damageIsSaidAndNoTrouble() async throws {
        let folder = try SQLiteTestFolder()
        let whole = try Data(contentsOf: folder.make("staff.db", """
            CREATE TABLE staff (id INTEGER PRIMARY KEY, name TEXT, hired DATE, photo BLOB);
            WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n LIMIT 400) INSERT INTO staff SELECT x, 'Person ' || x, '2026-12-24', randomblob(300) FROM n;
            CREATE INDEX names ON staff (name); CREATE VIEW people AS SELECT name FROM staff ORDER BY name;
            """)), file = folder.file("damaged.db")
        // Cut short, it can't have all its rows.
        try whole.prefix(whole.count / 2).write(to: file)
        #expect(Self.isUnreadable(await Self.problem { try await SQLiteSession.open(file).rows(of: .table(DatabaseTable(name: "staff")), mostRows: nil) }))
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<150 {
            var bytes = whole
            for _ in 0..<Int.random(in: 1...30, using: &generator) {
                // The first pages have what everything else goes by.
                let end = Bool.random(using: &generator) ? 8192 : bytes.count
                bytes[Int.random(in: 16..<end, using: &generator)] = UInt8.random(in: 0...255, using: &generator)
            }
            try bytes.write(to: file)
            guard let session = try? await SQLiteSession.open(file, patience: 5) else { continue }
            _ = try? await session.tables()
            for name in ["staff", "people"] { _ = try? await session.rows(of: .table(DatabaseTable(name: name)), mostRows: nil) }
        }
    }

    // MARK: Changes beside the file

    /// Closed as it should be, such a database is all in its own file, but SQLite would still make others next to it.
    @Test func aFileWithoutALogIsReadWithoutMakingOne() async throws {
        let folder = try SQLiteTestFolder(), file = try folder.make("staff.db", "PRAGMA journal_mode = WAL; \(Self.staff)")
        // macOS leaves an empty log, and others nothing.
        #expect(try Data(contentsOf: folder.file("staff.db-wal")).isEmpty)
        for name in ["staff.db-wal", "staff.db-shm"] { try FileManager.default.removeItem(at: folder.file(name)) }
        let before = try Data(contentsOf: file)
        #expect(before[18] == 2)
        let session = try await SQLiteSession.open(file)
        #expect(Self.texts(try await session.rows(of: .table(DatabaseTable(name: "staff")), mostRows: nil)) == [["name"], ["Ana Silva"]])
        #expect(try folder.names() == ["staff.db"])
        #expect(try Data(contentsOf: file) == before)
        try Data().write(to: folder.file("staff.db-wal"))
        #expect(Self.texts(try await session.rows(of: .query("SELECT * FROM staff"), mostRows: nil)) == [["name"], ["Ana Silva"]])
    }

    /// Another app has it open, with a row that's only in the log so far. The old rows alone are never given.
    @Test func changesInTheLogAreReadOrSaidToBeMissing() async throws {
        let folder = try SQLiteTestFolder(), file = folder.file("staff.db"), app = try SQLiteTestApp(file)
        try app.run("PRAGMA journal_mode = WAL; \(Self.staff) PRAGMA wal_checkpoint(TRUNCATE);")
        let session = try await SQLiteSession.open(file)
        #expect(Self.texts(try await session.rows(of: .query("SELECT name FROM staff"), mostRows: nil)) == [["name"], ["Ana Silva"]])
        try app.run("INSERT INTO staff VALUES ('Bo Chen');")
        #expect(Self.texts(try await session.rows(of: .query("SELECT name FROM staff"), mostRows: nil)) == [["name"], ["Ana Silva"], ["Bo Chen"]])
        // As macOS has it for an app that's let in to one file only.
        for hidden in [["staff.db-wal", "staff.db-shm"], ["staff.db-wal"]] {
            for name in hidden { try folder.hide(name) }
            for work in [{ _ = try await session.rows(of: .query("SELECT name FROM staff"), mostRows: nil) }, { _ = try await session.tables() }, { _ = try await SQLiteSession.open(file) }] as [() async throws -> Void] {
                #expect(await Self.problem(work) == .changesBesideFile)
            }
            for name in hidden { try folder.show(name) }
        }
        app.close()
        #expect(Self.texts(try await session.rows(of: .query("SELECT name FROM staff"), mostRows: nil)) == [["name"], ["Ana Silva"], ["Bo Chen"]])
    }

    /// The changes are beside the file, not beside a link to it.
    @Test func aLinkIsReadAsTheFileItLeadsTo() async throws {
        let folder = try SQLiteTestFolder(), elsewhere = try SQLiteTestFolder(), app = try SQLiteTestApp(folder.file("staff.db")), link = elsewhere.file("link.db")
        try app.run("PRAGMA journal_mode = WAL; \(Self.staff) PRAGMA wal_checkpoint(TRUNCATE); INSERT INTO staff VALUES ('Bo Chen');")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.file("staff.db"))
        let session = try await SQLiteSession.open(link)
        #expect(Self.texts(try await session.rows(of: .query("SELECT name FROM staff"), mostRows: nil)) == [["name"], ["Ana Silva"], ["Bo Chen"]])
        try folder.hide("staff.db-wal")
        #expect(await Self.problem { try await session.tables() } == .changesBesideFile)
        app.close()
    }

    /// Where DogTags is let in to the whole folder, it still only reads: nothing in it is made, changed or taken away. These are copies, without the
    /// app that wrote the changes: within one process SQLite shares "-shm" between the two, and the app's connection is free to write to it.
    @Test func nothingBesideAFileIsTouched() async throws {
        let folder = try SQLiteTestFolder(), app = try SQLiteTestApp(folder.file("staff.db"))
        try app.run("PRAGMA journal_mode = WAL; \(Self.staff) PRAGMA wal_checkpoint(TRUNCATE); INSERT INTO staff VALUES ('Bo Chen');")
        func left(_ names: [String]) throws -> SQLiteTestFolder {
            let left = try SQLiteTestFolder()
            for name in names { try FileManager.default.copyItem(at: folder.file(name), to: left.file(name)) }
            return left
        }
        func contents(_ folder: SQLiteTestFolder) throws -> [String: [AnyHashable]] {
            try Dictionary(uniqueKeysWithValues: folder.names().map { name in
                let facts = try FileManager.default.attributesOfItem(atPath: folder.file(name).path)
                return (name, [try Data(contentsOf: folder.file(name)), facts[.modificationDate] as? Date, facts[.systemFileNumber] as? Int])
            })
        }
        for (place, isWhole) in [(try left(["staff.db", "staff.db-wal", "staff.db-shm"]), true), (try left(["staff.db", "staff.db-wal"]), false)] {
            let before = try contents(place)
            let problem = await Self.problem {
                let session = try await SQLiteSession.open(place.file("staff.db"))
                #expect(try await session.tables().map(\.name) == ["staff"])
                #expect(Self.texts(try await session.rows(of: .query("SELECT name FROM staff"), mostRows: nil)) == [["name"], ["Ana Silva"], ["Bo Chen"]])
                await session.close()
            }
            #expect(try contents(place) == before)
            guard !isWhole else { #expect(problem == nil); continue }
            // The old rows alone aren't given either.
            guard case let .unsupported(words) = problem else { Issue.record("\(String(describing: problem))"); continue }
            #expect(words.contains("middle of a change"))
        }
        app.close()
    }

    /// The app went away in the middle of a change, which left the file half changed.
    @Test func halfAChangeIsNeverRead() async throws {
        let folder = try SQLiteTestFolder(), file = folder.file("staff.db"), app = try SQLiteTestApp(file)
        try app.run("\(Self.staff) CREATE TABLE more (x); PRAGMA cache_size = 1; PRAGMA cache_spill = 1; BEGIN; UPDATE staff SET name = 'half';" + String(repeating: "INSERT INTO more VALUES (randomblob(3000));", count: 300))
        let left = folder.file("left.db")
        for ending in ["", "-journal"] { try FileManager.default.copyItem(atPath: file.path + ending, toPath: left.path + ending) }
        try app.run("ROLLBACK;")
        app.close()
        #expect(try Data(contentsOf: left).range(of: Data("half".utf8)) != nil)
        guard case let .unsupported(words) = await Self.problem({ try await SQLiteSession.open(left) }) else { Issue.record("read"); return }
        #expect(words.contains("middle of a change"))
        try folder.hide("left.db-journal")
        #expect(await Self.problem { try await SQLiteSession.open(left) } == .changesBesideFile)
        #expect(Self.texts(try await SQLiteSession.open(file).rows(of: .query("SELECT name FROM staff"), mostRows: nil)) == [["name"], ["Ana Silva"]])
    }

    @Test func aChangeWhileItsReadIsNoticed() async throws {
        let folder = try SQLiteTestFolder(), url = try folder.make("staff.db", "PRAGMA journal_mode = WAL; \(Self.staff)"), file = try SQLiteFile(url)
        #expect(file.isTakenAsFixed)
        try file.checkUnchanged()
        let app = try SQLiteTestApp(url)
        try app.run("INSERT INTO staff VALUES ('Bo Chen');")
        app.close()
        #expect(throws: DatabaseError.self) { try file.checkUnchanged() }
        #expect(!(try SQLiteFile(try folder.make("plain.db", Self.staff)).isTakenAsFixed))
    }

    @Test func aFileThatsBeingWrittenToIsWaitedFor() async throws {
        let folder = try SQLiteTestFolder(), file = try folder.make("staff.db", Self.staff), session = try await SQLiteSession.open(file), app = try SQLiteTestApp(file)
        try app.run("BEGIN EXCLUSIVE; INSERT INTO staff VALUES ('Bo Chen');")
        let reading = Task { try await session.rows(of: .query("SELECT name FROM staff"), mostRows: nil) }
        try await Task.sleep(for: .milliseconds(100))
        try app.run("COMMIT;")
        #expect(Self.texts(try await reading.value) == [["name"], ["Ana Silva"], ["Bo Chen"]])
        try app.run("BEGIN EXCLUSIVE;")
        let another = Task { try await session.rows(of: .query("SELECT name FROM staff"), mostRows: nil) }
        try await Task.sleep(for: .milliseconds(50))
        another.cancel()
        await #expect(throws: CancellationError.self) { try await another.value }
        // For good, it isn't.
        #expect(Self.isUnreadable(await Self.problem { try await session.tables() }))
        app.close()
    }
}

/// A folder of its own, that goes when the test does.
final class SQLiteTestFolder: Sendable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("DogTags-sqlite-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func file(_ name: String) -> URL { url.appendingPathComponent(name, isDirectory: false) }
    func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: url.path).sorted() }
    func hide(_ name: String) throws { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file(name).path) }
    func show(_ name: String) throws { try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(name).path) }

    /// A database with these statements run in it, and closed.
    func make(_ name: String, _ statements: String) throws -> URL {
        let app = try SQLiteTestApp(file(name))
        try app.run(statements)
        app.close()
        return file(name)
    }
}

/// Another app that has a database open, and writes to it.
final class SQLiteTestApp {
    enum Trouble: Error { case sqlite(String) }
    private var database: OpaquePointer?

    init(_ file: URL) throws {
        guard sqlite3_open(file.path, &database) == SQLITE_OK else { throw Trouble.sqlite("It couldn't be opened") }
    }

    deinit { close() }

    func run(_ statements: String) throws {
        guard sqlite3_exec(database, statements, nil, nil, nil) == SQLITE_OK else { throw Trouble.sqlite(String(cString: sqlite3_errmsg(database))) }
    }

    func close() {
        sqlite3_close(database)
        database = nil
    }
}
