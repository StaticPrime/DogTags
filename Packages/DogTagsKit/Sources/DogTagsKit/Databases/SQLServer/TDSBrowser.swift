import Foundation
import Network

/// The SQL Server Browser: a service beside SQL Server that knows on which port each of a computer's named instances listens. They usually get
/// a new one each time they start.
enum TDSBrowser {
    @TaskLocal static var port: UInt16 = 1434

    /// For how many seconds an answer is waited for.
    @TaskLocal static var patience = 5.0

    /// Asks which port `instance` has.
    static func port(of instance: String, on host: String) async throws -> Int {
        let found = try await ask([0x04] + Array(instance.utf8.filter { $0 != 0 }.prefix(32)) + [0], host: host) { answer in
            instances(answer).first { $0.name.caseInsensitiveCompare(instance) == .orderedSame }
        }
        guard let found else {
            throw DatabaseError.cantReach("Nobody there knows an instance called “\(instance.shortened(to: 40))”. Type its port instead of its name.")
        }
        guard let port = found.port else { throw DatabaseError.cantReach("The instance doesn’t take connections over the network.") }
        return port
    }

    /// What an answer says: "ServerName;DB1;InstanceName;HR;IsClustered;No;Version;16.0.1000.6;tcp;50123;;" for each instance.
    static func instances(_ answer: [UInt8]) -> [(name: String, port: Int?)] {
        guard answer.count >= 3, answer[0] == 0x05, answer.count - 3 == Int(answer[1]) | Int(answer[2]) << 8 else { return [] }
        return String(decoding: answer.dropFirst(3), as: UTF8.self).components(separatedBy: ";;").compactMap { record in
            let words = record.components(separatedBy: ";")
            func value(_ name: String) -> String? {
                stride(from: 0, to: words.count - 1, by: 2).first { words[$0].lowercased() == name }.map { words[$0 + 1] }
            }
            return value("instancename").map { ($0, value("tcp").flatMap(Int.init).flatMap { (1...65_535).contains($0) ? $0 : nil }) }
        }
    }

    /// Sends a question, to both kinds of address a name can have, and again after one second and after two, since it may get lost on the way. An
    /// answer to any of them will do, also one that takes its time. What `make` makes nothing of is passed over.
    private static func ask<Answer: Sendable>(_ question: [UInt8], host: String, _ make: @escaping @Sendable ([UInt8]) -> Answer?) async throws -> Answer? {
        guard let port = NWEndpoint.Port(rawValue: port) else { return nil }
        let queue = DispatchQueue(label: "DogTags.sqlserver.browser"), answered = TDSOnce<Answer?>()
        let connections = [NWProtocolIP.Options.Version.v4, .v6].map { version in
            let parameters = NWParameters.udp
            (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = version
            return NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters)
        }
        @Sendable func listen(_ connection: NWConnection) {
            connection.receiveMessage { data, _, _, _ in
                guard let data else { return }
                if let answer = make([UInt8](data)) { answered.give(.success(answer)) } else { listen(connection) }
            }
        }
        for connection in connections {
            listen(connection)
            connection.start(queue: queue)
            for second in 0..<3 {
                queue.asyncAfter(deadline: .now() + Double(second)) { connection.send(content: Data(question), completion: .contentProcessed { _ in }) }
            }
        }
        queue.asyncAfter(deadline: .now() + patience) { answered.give(.success(nil)) }
        defer { for connection in connections { connection.forceCancel() } }
        return try await withTaskCancellationHandler {
            try await answered.value()
        } onCancel: {
            answered.give(.failure(CancellationError()))
        }
    }
}
