import Foundation

/// Reading from PostgreSQL.
///
/// PLACEHOLDER (postgres worker)
enum PostgresDatabase {
    static func open(_ address: DatabaseAddress, password: String, timeout: Double) async throws -> any DatabaseSession {
        throw DatabaseError.unsupported("DogTags can’t read PostgreSQL yet.")
    }
}
