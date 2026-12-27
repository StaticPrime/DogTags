import Foundation

/// Reading from PostgreSQL.
enum PostgresDatabase {
    static func open(_ address: DatabaseAddress, password: String, timeout: Double) async throws -> any DatabaseSession {
        try await PostgresSession.open(address, password: password, timeout: timeout)
    }
}

/// What a server's refusals are to the person.
enum PostgresProblem {
    static let otherServer = DatabaseError.unsupported("What answered there isn’t a PostgreSQL server. Check the address and the port.")

    /// One that came before they were in.
    static func signingIn(_ notice: PostgresNotice, database: String) -> DatabaseError {
        switch notice.code {
        // There's none, or they may not open it.
        case "3D000", "42501": .noSuchDatabase(database)
        case let code where code.hasPrefix("28"): .signInRefused(notice.message)
        default: .refused(notice.message)
        }
    }

    /// One that came instead of rows. What a server says of values that don't fit has them in it, and what somebody's function says can have
    /// anything, so those are told in DogTags' own words. `hasStarted`: the server has taken the query and works on the rows. What isn't there or is
    /// written wrong by then is what the query makes of a value, such as the name of a table or of a setting.
    static func reading(_ notice: PostgresNotice, hasStarted: Bool = false) -> DatabaseError {
        if hasStarted, ["0A", "3D", "3F", "42"].contains(notice.code.prefix(2)), notice.code != "42501" {
            return .refused("Something in a column doesn’t fit what the query does with it.")
        }
        return switch notice.code.prefix(2) {
        case "42": .refused(notice.hint.isEmpty ? notice.message : "\(notice.message). \(notice.hint)")
        case "0A", "25", "28", "3D", "3F", "40", "53", "54", "55", "57", "58": .refused(notice.message)
        case "22":
            switch notice.code {
            case "22P02", "22007", "22008": .refused("Something in a column isn’t the kind of value the query takes it for.")
            case "22003": .refused("A number is too large for what the query does with it.")
            case "22012": .refused("The query divides by zero.")
            default: .refused("Something in a column doesn’t fit what the query does with it.")
            }
        default: .refused("A rule or a function in the database stopped it.")
        }
    }
}
