import Foundation

extension DatabaseAddress {
    /// Reads an address the way it's copied from somewhere else: "postgres://reader:secret@db.example.com:5432/hr?sslmode=disable", the same with
    /// "mysql", "mariadb", "sqlserver" or "mssql", and what Java programs write ("jdbc:sqlserver://db.example.com;databaseName=hr"). The password
    /// is "" when there's none in it. Nil when it's something else, or doesn't make sense.
    ///
    /// It's `.checked` unless the address says in so many words that nothing is encrypted, or that the certificate isn't looked at.
    public static func pasted(_ text: String) -> (address: DatabaseAddress, password: String)? {
        guard text.utf8.count <= longestText else { return nil }
        var rest = text.trimmed[...]
        let isJava = rest.lowercased().hasPrefix("jdbc:")
        if isJava { rest = rest.dropFirst(5) }
        guard let mark = rest.range(of: "://") else { return nil }
        // "postgresql+asyncpg" names a program's own way of connecting too.
        guard let scheme = rest[..<mark.lowerBound].lowercased().split(separator: "+").first, let kind = kinds[String(scheme)] else { return nil }
        rest = rest[mark.upperBound...]

        var parts = Parts(kind: kind)
        let isListed = isJava && kind == .sqlServer
        let end = rest.firstIndex { $0 == "?" || $0 == "/" || (isListed && $0 == ";") } ?? rest.endIndex
        let tail = rest[end...]
        // One after the server's name could be part of a password that was cut short by a "/" or a "?" in it.
        guard isListed || !tail.contains("@") else { return nil }
        guard parts.readServer(rest[..<end]) else { return nil }

        if isListed {
            guard tail.isEmpty || tail.first == ";", parts.readList(tail) else { return nil }
        } else {
            let question = tail.firstIndex(of: "?") ?? tail.endIndex
            guard let path = String(tail[..<question].drop { $0 == "/" }).removingPercentEncoding else { return nil }
            for pair in tail[question...].dropFirst().split(separator: "&") {
                let halves = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard halves.count == 2, let name = String(halves[0]).removingPercentEncoding else { continue }
                parts.set(name, to: String(halves[1]).removingPercentEncoding ?? String(halves[1]))
            }
            if kind == .sqlServer, !parts.database.isEmpty, !path.isEmpty {
                // With the database named after the "?", what's before it is one of several servers on that computer.
                if !parts.host.contains("\\") { parts.host += "\\" + path }
            } else if parts.database.isEmpty {
                parts.database = path
            }
        }
        return parts.address.map { ($0, parts.password) }
    }

    /// Whether some text is meant as a whole address rather than a server's name.
    public static func looksPasted(_ text: String) -> Bool { text.contains("://") }

    private static let longestText = 8_192

    private static let kinds: [String: DatabaseKind] = [
        "postgres": .postgreSQL, "postgresql": .postgreSQL, "mysql": .mySQL, "mysql2": .mySQL, "mariadb": .mySQL, "sqlserver": .sqlServer, "mssql": .sqlServer,
    ]

    /// What has been read so far.
    private struct Parts {
        let kind: DatabaseKind
        var host = "", port: Int?, database = "", user = "", password = ""
        var isPlain = false, isUnchecked = false

        /// `[user[:password]@]host[:port]`. The user's part ends at the last "@", since people leave one in a password as it is.
        mutating func readServer(_ text: Substring) -> Bool {
            var server = text
            if let at = text.lastIndex(of: "@") {
                let who = text[..<at], colon = who.firstIndex(of: ":") ?? who.endIndex
                user = Self.decoded(who[..<colon])
                password = Self.decoded(who[colon...].dropFirst())
                server = text[text.index(after: at)...]
            }
            // Of several servers with the same database, the first.
            server = server.prefix { $0 != "," }
            var digits = server[server.endIndex...]
            if server.first == "[" {
                guard let close = server.firstIndex(of: "]") else { return false }
                digits = server[server.index(after: close)...]
                host = String(server[..<close].dropFirst())
                guard digits.isEmpty || digits.first == ":" else { return false }
            } else {
                let colon = server.firstIndex(of: ":") ?? server.endIndex
                guard let name = String(server[..<colon]).removingPercentEncoding else { return false }
                host = name
                digits = server[colon...]
            }
            guard !digits.dropFirst().isEmpty else { return true }
            return readPort(digits.dropFirst())
        }

        private mutating func readPort(_ digits: Substring) -> Bool {
            guard digits.count <= 5, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(digits), (1...65_535).contains(number) else { return false }
            port = number
            return true
        }

        /// ";databaseName=hr;password={a;b}": a value in braces has whatever it likes in it, with "}}" for a brace.
        mutating func readList(_ text: Substring) -> Bool {
            var rest = text
            while !rest.isEmpty {
                guard rest.removeFirst() == ";" else { return false }
                guard !rest.isEmpty, rest.first != ";" else { continue }
                guard let equals = rest.firstIndex(of: "=") else { return false }
                let name = String(rest[..<equals])
                rest = rest[rest.index(after: equals)...]
                var value = ""
                if rest.first == "{" {
                    rest.removeFirst()
                    var isClosed = false
                    while let character = rest.popFirst() {
                        guard character == "}" else { value.append(character); continue }
                        guard rest.first == "}" else { isClosed = true; break }
                        value.append("}")
                        rest.removeFirst()
                    }
                    guard isClosed else { return false }
                } else {
                    value = String(rest.prefix { $0 != ";" })
                    rest = rest.drop { $0 != ";" }
                }
                set(name, to: value)
            }
            return true
        }

        mutating func set(_ name: String, to value: String) {
            let word = value.trimmed.lowercased(), isNo = ["false", "no", "0", "off", "disable", "disabled", "optional"].contains(word)
            switch name.lowercased().filter({ $0.isLetter }) {
            case "user", "username", "uid", "userid": user = value
            case "password", "pwd": password = value
            case "database", "databasename", "dbname", "initialcatalog": database = value
            case "host", "server", "servername": if !value.isEmpty { host = value }
            case "port", "portnumber": _ = readPort(value.trimmed[...])
            case "instancename": if !value.isEmpty, !host.contains("\\") { host += "\\" + value }
            case "sslmode", "ssl", "usessl", "tls", "encrypt", "encryption":
                isPlain = isNo
                if ["noverify", "no-verify", "skip-verify"].contains(word) { isUnchecked = true }
            case "trustservercertificate": isUnchecked = ["true", "yes", "1"].contains(word)
            case "rejectunauthorized", "verifyservercertificate": isUnchecked = isNo
            default: break
            }
        }

        /// Decoded when that makes sense. Otherwise it was written as it is ("100%sure").
        private static func decoded(_ text: Substring) -> String { String(text).removingPercentEncoding ?? String(text) }

        var address: DatabaseAddress? {
            let address = DatabaseAddress(kind: kind, host: host.trimmed, port: port, database: database.trimmed, user: user, security: isPlain ? .none : isUnchecked ? .unchecked : .checked)
            guard !address.host.isEmpty, ![address.host, address.database, address.user].contains(where: { $0.unicodeScalars.contains { $0.properties.generalCategory == .control } }),
                  !address.host.contains(where: { $0.isWhitespace || "/@".contains($0) }) else { return nil }
            return address
        }
    }
}
