import Foundation

extension MySQLRefusal {
    /// The connection is over, whatever was asked: the server's shutting down, somebody ended it, or it was idle too long.
    private static let endings: Set = [1053, 1077, 1079, 1080, 1152, 1153, 1154, 1155, 1156, 1157, 1158, 1159, 1160, 1161, 1184, 1927, 3169, 4031]

    var isEnding: Bool { Self.endings.contains(code) }

    /// A query that was stopped because it was asked to be.
    var isInterruption: Bool { code == 1317 }

    /// What signing in was refused for.
    func signInError(database: String) -> DatabaseError {
        switch code {
        case 1044, 1049: .noSuchDatabase(database)
        case 3159: .unsupported("The server only takes connections that are encrypted. Choose to encrypt, and try again.")
        // No room, or this Mac isn't let in: the name and the password haven't been looked at.
        case 1040, 1129, 1130, 1203, 1226: .refused(message)
        case 1251, 1524: .unsupported("The server can’t sign this user in: \(message.shortened(to: 200))")
        case _ where isEnding: .lost
        default: .signInRefused(message)
        }
    }

    /// Errors that say something in quotes that's a name, or out of the query itself. What's quoted in any other may be out of a row.
    private static let quotesNames: Set = [1044, 1045, 1046, 1049, 1051, 1052, 1054, 1055, 1056, 1057, 1059, 1060, 1064, 1066, 1103, 1109, 1111, 1115, 1120, 1128, 1140,
                                           1142, 1143, 1146, 1149, 1176, 1193, 1221, 1222, 1227, 1235, 1248, 1267, 1270, 1271, 1273, 1305, 1318, 1356, 1370, 1449, 1582,
                                           1584, 1630, 1792, 3065, 3593]

    /// What a query was refused for.
    var queryError: DatabaseError {
        if isEnding { return .lost }
        guard !Self.quotesNames.contains(code), let first = message.firstIndex(of: "'"), let last = message.lastIndex(of: "'") else { return .refused(message) }
        return .refused(message[..<first] + "…" + message[message.index(after: last)...])
    }
}
