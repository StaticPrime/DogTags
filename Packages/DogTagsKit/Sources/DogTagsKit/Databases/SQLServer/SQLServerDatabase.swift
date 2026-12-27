import Foundation

/// Reading from SQL Server.
///
/// PLACEHOLDER (sqlserver worker)
enum SQLServerDatabase {
    static func open(_ address: DatabaseAddress, password: String, timeout: Double) async throws -> any DatabaseSession {
        throw DatabaseError.unsupported("DogTags can’t read SQL Server yet.")
    }
}
