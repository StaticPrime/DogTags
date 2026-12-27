import Foundation

/// Reading from SQLite files, with the SQLite that's part of macOS.
///
/// PLACEHOLDER (postgres worker)
enum SQLiteDatabase {
    static func open(_ file: URL) async throws -> any DatabaseSession {
        throw DatabaseError.unsupported("DogTags can’t read SQLite files yet.")
    }
}
