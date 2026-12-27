import Foundation
import os

/// The bytes that go to a server and come back, once it has said its greeting and what's sent is encrypted, when it's to be.
protocol MySQLByteStream: AnyObject, Sendable {
    var greeting: MySQLGreeting { get }
    /// What both sides can do.
    var capabilities: MySQLCapabilities { get }
    var isSecure: Bool { get }
    func send(_ bytes: [UInt8]) async throws
    /// What has come next, one byte at least. Throws `DatabaseError.lost` once there's no more.
    func receive() async throws -> [UInt8]
    /// Ends it at once, from any thread. What's being sent or received fails.
    func close()
}

/// What a client asks for, by its first byte.
enum MySQLCommand: UInt8, Sendable {
    case quit = 0x01
    case query = 0x03
    case prepare = 0x16
    case execute = 0x17
    case closeStatement = 0x19
}

/// A connection's packets, in order and numbered as the protocol has them.
///
/// `@unchecked Sendable`: one task at a time uses it, which the session sees to; only `silence` and `close` are for any.
final class MySQLLine: @unchecked Sendable {
    let stream: any MySQLByteStream
    private var packets = MySQLPackets(limit: MySQLPackets.longestSigningIn)
    /// The number the next packet has, whichever side sends it.
    private var number: UInt8
    private let lastHeard = OSAllocatedUnfairLock(initialState: ContinuousClock.now)

    /// Takes over a stream that has just been greeted.
    init(_ stream: any MySQLByteStream) {
        self.stream = stream
        number = stream.isSecure ? 2 : 1
    }

    /// Lets longer packets through, now that the server has been signed in to.
    func hasSignedIn() { packets.limit = MySQLPackets.longest }

    /// Begins something new.
    func ask(_ command: MySQLCommand, _ body: [UInt8] = []) async throws {
        number = 0
        try await answer([command.rawValue] + body)
    }

    /// Goes on with what's been begun.
    func answer(_ payload: [UInt8]) async throws {
        let (bytes, next) = MySQLPacket.framed(payload, from: number)
        number = next
        lastHeard.withLock { $0 = .now }
        try await stream.send(bytes)
    }

    func next() async throws -> MySQLPacket {
        while true {
            if let packet = try packets.next() {
                // An error may come out of turn: a server that's ending the connection doesn't wait to be asked.
                guard packet.firstNumber == number || packet.isError else { throw MySQLProtocolError("a packet has the wrong number") }
                number = packet.number &+ 1
                return packet
            }
            packets.add(try await stream.receive())
            lastHeard.withLock { $0 = .now }
        }
    }

    /// How long it is since anything was sent or came.
    var silence: Duration { lastHeard.withLock { $0 }.duration(to: .now) }

    /// Says goodbye, and waits for the server to hang up: it would note a connection that just ends as trouble.
    func leave() async throws {
        try await ask(.quit)
        while true { _ = try await stream.receive() }
    }

    func close() { stream.close() }
}
