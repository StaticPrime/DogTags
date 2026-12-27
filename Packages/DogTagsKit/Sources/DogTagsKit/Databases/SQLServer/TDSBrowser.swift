import Foundation
import Network

/// The SQL Server Browser: a service beside SQL Server that knows on which port each of a computer's named instances listens. They usually get
/// a new one each time they start.
enum TDSBrowser {
    @TaskLocal static var port: UInt16 = 1434

    /// Asks which port `instance` has. The question goes three times, since it may get lost on the way.
    static func port(of instance: String, on host: String) async throws -> Int {
        let question = [0x04] + Array(instance.utf8.filter { $0 != 0 }.prefix(32)) + [0]
        for _ in 0..<3 {
            guard let answer = try await ask(question, host: host) else { continue }
            guard let instance = instances(answer).first(where: { $0.name.caseInsensitiveCompare(instance) == .orderedSame }) else { continue }
            guard let port = instance.port else { throw DatabaseError.cantReach("The instance doesn’t take connections over the network.") }
            return port
        }
        throw DatabaseError.cantReach("Nobody there knows an instance called “\(instance.shortened(to: 40))”. Type its port instead of its name.")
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

    /// Sends a question and waits a second for the answer.
    private static func ask(_ question: [UInt8], host: String) async throws -> [UInt8]? {
        guard let port = NWEndpoint.Port(rawValue: port) else { return nil }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .udp)
        let queue = DispatchQueue(label: "DogTags.sqlserver.browser"), answered = TDSOnce<[UInt8]?>()
        connection.stateUpdateHandler = { state in
            if case .failed = state { answered.give(.success(nil)) }
        }
        connection.receiveMessage { data, _, _, _ in answered.give(.success(data.map { [UInt8]($0) })) }
        connection.send(content: Data(question), completion: .contentProcessed { _ in })
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 1) { answered.give(.success(nil)) }
        defer {
            connection.stateUpdateHandler = nil
            connection.forceCancel()
        }
        return try await withTaskCancellationHandler {
            try await answered.value()
        } onCancel: {
            answered.give(.failure(CancellationError()))
        }
    }
}
