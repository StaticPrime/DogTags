import DogTagsKit
import Foundation

/// What databases, and what's read from them, are called on screen. Every name can come from a server somebody else looks after.
nonisolated enum DatabaseNames {
    /// A name fit to show: on one line, and not too long.
    static func shown(_ name: String) -> String { CodeAnswer.shown(String(name.prefix(200))) }

    /// "hr at db.example.com", or "People.sqlite".
    static func name(of place: DatabasePlace) -> String {
        switch place {
        case let .server(address): shown(address.database.isEmpty ? address.host : "\(address.database) at \(address.host)")
        case let .file(file): shown(file.name)
        }
    }

    /// What a badge that reads it calls it: "staff in hr". The server isn't in it, since the badge can go to anybody.
    static func name(of content: DatabaseContent, in place: DatabasePlace) -> String {
        let database = switch place {
        case let .server(address): address.database
        case let .file(file): file.name
        }
        let what = switch content {
        case let .table(table): name(of: table)
        case .query: "Query"
        }
        return "\(shown(String(what.prefix(60)))) in \(shown(String(database.prefix(60))))"
    }

    /// A table's name, with the schema it's in unless it's the one everything's in.
    static func name(of table: DatabaseTable) -> String {
        guard let schema = table.schema, !["", "public", "dbo"].contains(schema.lowercased()) else { return table.name }
        return "\(schema).\(table.name)"
    }

    /// Names that tell connections apart: with the user, and the port too, for those that would be called the same.
    static func names(of connections: [KeptConnection]) -> [UUID: String] {
        var names: [UUID: String] = [:]
        for (name, group) in Dictionary(grouping: connections, by: { name(of: $0.place) }) {
            for connection in group {
                guard group.count > 1 else { names[connection.id] = name; continue }
                switch connection.place {
                case let .server(address): names[connection.id] = "\(name), \(shown(address.user)), port \(address.port), \(address.kind.title)"
                case let .file(file): names[connection.id] = "\(name) in \(shown(URL(fileURLWithPath: file.path).deletingLastPathComponent().lastPathComponent))"
                }
            }
        }
        return names
    }

    /// "“photo”, “badge scan” and 3 more".
    static func list(_ names: [String], most: Int = 4) -> String {
        let shown = names.prefix(most).map { name in
            let name = Self.shown(name)
            return name.isEmpty ? "a column with no name" : "“\(name)”"
        }
        return (names.count > shown.count ? shown + ["\((names.count - shown.count).formatted()) more"] : shown).formatted(.list(type: .and))
    }

    /// What to say of columns that aren't brought along; nil when they all are.
    static func note(leftOut columns: [String]) -> String? {
        guard !columns.isEmpty else { return nil }
        return columns.count == 1 ? "\(capitalized(list(columns))) is left out: it holds pictures or other data that isn’t text."
            : "\(capitalized(list(columns))) are left out: they hold pictures or other data that isn’t text."
    }

    private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// Why something couldn't be done, in words for the person. Some of them are the server's own, so they're made fit to show as well.
    static func words(for error: any Error, at place: DatabasePlace? = nil) -> String {
        // With the whole folder to read from there's nothing DogTags isn't let in to: the file is in the middle of a change.
        if case let .file(file)? = place, file.isByFolder, error as? DatabaseError == .changesBesideFile {
            return "“\(shown(file.name))” was left in the middle of a change. Open it with the app that made it, quit that app, and try again."
        }
        var words = tidy(error.localizedDescription)
        if case DatabaseError.untrusted = error {
            words += " Many servers have a certificate they made themselves, MySQL and MariaDB ones most of all. Ask whoever looks after this one to have this Mac trust it. Choosing “\(DatabaseSecurity.unchecked.title)” gets in without, but then somebody in between could answer instead, and get the password and everybody’s records."
        }
        if case let .server(address)? = place, case DatabaseError.cantReach = error, isNearby(address.host), !words.contains("Local Network") {
            words += " If macOS asked whether DogTags may find devices on your network, it has to be allowed to, in System Settings ▸ Privacy & Security ▸ Local Network."
        }
        return words
    }

    /// Without what can't be seen, or would turn the text around, and no longer than there's room for.
    static func tidy(_ text: String, longest: Int = 500) -> String {
        let scalars = text.unicodeScalars.prefix(longest * 2).map { scalar -> Unicode.Scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: " "
            default: scalar
            }
        }
        let line = String(String.UnicodeScalarView(scalars)).split(separator: " ").joined(separator: " ")
        return line.count > longest ? line.prefix(longest) + "…" : line
    }

    /// Whether a server is on the network this Mac is on, rather than this Mac itself or somewhere on the internet: macOS asks about those.
    static func isNearby(_ host: String) -> Bool {
        let host = host.lowercased().prefix { $0 != "\\" }
        guard host != "localhost", !host.hasPrefix("127."), host != "::1" else { return false }
        if host.hasSuffix(".local") || !host.contains(where: { ".:".contains($0) }) { return true }
        if host.hasPrefix("fe80:") || host.hasPrefix("fd") && host.contains(":") { return true }
        let numbers = host.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard numbers.count == 4, let first = numbers[0], let second = numbers[1] else { return false }
        return first == 10 || first == 192 && second == 168 || first == 172 && (16...31).contains(second) || first == 169 && second == 254
    }
}
