import Foundation

/// A SQLite file on the disk, and what's beside it.
///
/// SQLite may have its latest changes in other files next to the database: "staff.db-wal", with those not yet written back to it, or
/// "staff.db-journal", with what a change that's under way was made from. DogTags is let in to the one file somebody chose, and macOS doesn't let it
/// read those two, though it does say whether they're there. So:
///
/// - Without either, the file has everything. SQLite would still want to make files beside it for a database that has "-wal" ones at times, so it's
///   told that nobody changes it, and whether that was so is looked at afterwards.
/// - With changes waiting in one of them, SQLite needs to read it. Where it can't, the person hears about it: read by itself, the file would give old
///   rows, or half of a change, without a word.
struct SQLiteFile {
    let name: String
    private let path: String
    private let stamp: Stamp
    /// Whether it's read as one that nobody changes.
    let isTakenAsFixed: Bool

    /// What changes whenever the file does.
    private struct Stamp: Equatable {
        var file: UInt64
        var size: Int64
        var seconds: Int
        var nanoseconds: Int

        init(_ status: stat) {
            file = status.st_ino
            size = status.st_size
            seconds = status.st_mtimespec.tv_sec
            nanoseconds = status.st_mtimespec.tv_nsec
        }
    }

    init(_ url: URL) throws {
        // SQLite follows a link to the file itself, and keeps the changes beside that one.
        let real = realpath(url.path, nil)
        defer { free(real) }
        path = real.map { String(cString: $0) } ?? url.path
        name = url.lastPathComponent.shortened(to: 60)
        // Not waiting is for pipes, which would wait for somebody to write to them.
        let file = Darwin.open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { throw DatabaseError.unsupported(Self.reason(errno, name: name)) }
        defer { Darwin.close(file) }
        var status = stat(), head = [UInt8](repeating: 0, count: 100)
        guard fstat(file, &status) == 0, status.st_mode & S_IFMT == S_IFREG, pread(file, &head, head.count, 0) == head.count, head.starts(with: "SQLite format 3\0".utf8) else {
            throw DatabaseError.notADatabase
        }
        stamp = Stamp(status)
        // Which version it takes to write and to read it: 2 is for those with a "-wal" file.
        guard head[18] == 2 || head[19] == 2 else {
            // SQLite looks for itself whether a change is under way. It takes a file it isn't told about for one that isn't there.
            _ = try Self.size(of: path + "-journal")
            isTakenAsFixed = false
            return
        }
        isTakenAsFixed = try Self.size(of: path + "-wal") == 0
    }

    /// How it's opened: only to be read, and the same goes for "staff.db-shm", which SQLite otherwise makes or writes to where it may.
    var address: String { URL(fileURLWithPath: path).absoluteString + "?mode=ro&readonly_shm=1" + (isTakenAsFixed ? "&immutable=1" : "") }

    /// Throws when somebody changed the file since. Otherwise the rows may be from before and after.
    func checkUnchanged() throws {
        guard isTakenAsFixed else { return }
        var status = stat()
        guard stat(path, &status) == 0, Stamp(status) == stamp else { throw DatabaseError.unsupported("“\(name)” was changed while DogTags read it. Try again.") }
    }

    /// Whether macOS lets DogTags read the files with the latest changes, as far as there are any.
    var canReadChanges: Bool { ["-wal", "-journal"].allSatisfy { access(path + $0, R_OK) == 0 || errno == ENOENT } }

    /// 0 when there's none.
    private static func size(of path: String) throws -> Int64 {
        var status = stat()
        if stat(path, &status) == 0 { return status.st_size }
        guard errno == ENOENT else { throw DatabaseError.changesBesideFile }
        return 0
    }

    private static func reason(_ number: Int32, name: String) -> String {
        switch number {
        case ENOENT, ENOTDIR: "“\(name)” isn’t there any more. It may have been moved or renamed."
        case EPERM, EACCES: "macOS doesn’t let DogTags read “\(name)”. Choose it again."
        default: "“\(name)” couldn’t be opened. (\(String(cString: strerror(number))))"
        }
    }
}

extension DatabaseError {
    /// Why a SQLite file isn't read whose latest changes may be in another one next to it, "staff.db-wal" or "staff.db-journal", that macOS doesn't
    /// let the app read. They're there as long as another app has the file open, and stay when that one didn't get to close it. When the app is let
    /// in to the whole folder as well, SQLite reads both.
    public static let changesBesideFile = DatabaseError.unsupported("This file’s latest changes may be in another one next to it, which macOS doesn’t let DogTags read. Quit the app that uses it, or have it save a copy, and try again.")
}
