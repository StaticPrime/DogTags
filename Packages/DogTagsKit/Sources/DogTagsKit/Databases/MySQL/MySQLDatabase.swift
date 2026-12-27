import Foundation

/// Reading from MySQL and MariaDB.
///
/// PLACEHOLDER (mysql worker)
enum MySQLDatabase {
    static func open(_ address: DatabaseAddress, password: String, timeout: Double) async throws -> any DatabaseSession {
        throw DatabaseError.unsupported("DogTags can’t read MySQL and MariaDB yet.")
    }
}
