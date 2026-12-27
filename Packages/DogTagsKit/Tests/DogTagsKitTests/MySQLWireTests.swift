import Foundation
import Testing
@testable import DogTagsKit

/// The bytes a server sends, whole, in pieces, cut short and made up.
struct MySQLWireTests {
    private typealias Column = MySQLColumn

    // MARK: Packets

    @Test func aPacketSaysHowLongItIsAndWhichItIs() {
        let framed = MySQLPacket.framed([3, 0x41, 0x42], from: 7)
        #expect(framed.bytes == [3, 0, 0, 7, 3, 0x41, 0x42])
        #expect(framed.next == 8)
        #expect(MySQLPacket.framed([], from: 255).bytes == [0, 0, 0, 255])
        #expect(MySQLPacket.framed([], from: 255).next == 0)
    }

    @Test(arguments: [0, 1, 250, 65_536, MySQLPacket.fullPiece - 1, MySQLPacket.fullPiece, MySQLPacket.fullPiece + 5, 2 * MySQLPacket.fullPiece])
    func packetsComeBackWholeHoweverTheyWereCut(count: Int) throws {
        var payload = [UInt8](repeating: 0x5A, count: count)
        if count > 2 { (payload[0], payload[count - 1]) = (1, 2) }
        let first = MySQLPacket.framed(payload, from: 250), second = MySQLPacket.framed([9], from: first.next), bytes = first.bytes + second.bytes
        var random = SeededRandom(UInt64(count)), packets = MySQLPackets(), found: [MySQLPacket] = [], start = 0
        while start < bytes.count {
            let end = min(start + Int.random(in: 1...max(count / 3, 3), using: &random), bytes.count)
            packets.add(Array(bytes[start..<end]))
            start = end
            while let packet = try packets.next() { found.append(packet) }
        }
        try #require(found.count == 2)
        #expect(found[0].payload == payload)
        #expect(found[0].firstNumber == 250)
        #expect(found[0].number &+ 1 == first.next)
        #expect(found[1] == MySQLPacket(number: first.next, payload: [9]))
    }

    @Test func manySmallPacketsAreReadQuickly() throws {
        let one = MySQLPacket.framed(Array("Ana Silva, Reception".utf8), from: 0).bytes
        let bytes = Array(repeating: one, count: 100_000).flatMap { $0 }
        var count = 0
        let seconds = try WorkTimer.seconds {
            var packets = MySQLPackets()
            packets.add(bytes)
            while try packets.next() != nil { count += 1 }
        }
        #expect(count == 100_000)
        #expect(seconds < 3)
    }

    @Test func aPacketThatsTooLongIsRefusedBeforeItComes() throws {
        var packets = MySQLPackets(limit: 100)
        packets.add([101, 0, 0, 0])
        #expect(throws: DatabaseError.tooLarge) { try packets.next() }
        // And so is one that gets there a piece at a time.
        var long = MySQLPackets(limit: MySQLPacket.fullPiece + 10)
        long.add(MySQLPacket.framed([UInt8](repeating: 1, count: MySQLPacket.fullPiece), from: 0).bytes.dropLast(4))
        #expect(try long.next() == nil)
        long.add([11, 0, 0, 1])
        #expect(throws: DatabaseError.tooLarge) { try long.next() }
    }

    @Test func piecesOutOfOrderAreRefused() throws {
        var packets = MySQLPackets()
        packets.add(MySQLPacket.framed([UInt8](repeating: 1, count: MySQLPacket.fullPiece), from: 0).bytes.dropLast(4))
        #expect(try packets.next() == nil)
        packets.add([1, 0, 0, 5, 1])
        #expect(throws: MySQLProtocolError.self) { try packets.next() }
    }

    @Test func lengthsAreReadInEverySizeTheyComeIn() throws {
        for count in [0, 1, 250, 251, 252, 65_535, 65_536, 70_000] {
            var writer = MySQLWriter()
            writer.addString([UInt8](repeating: 7, count: count))
            var reader = MySQLReader(writer.bytes)
            #expect(try reader.string()?.count == count)
            #expect(reader.isAtEnd)
        }
        var missing = MySQLReader([0xFB])
        #expect(try missing.string() == nil)
        // One that says it's longer than there is, or than there can be.
        for bytes: [UInt8] in [[5, 1, 2], [0xFC, 1], [0xFE, 255, 255, 255, 255, 255, 255, 255, 255, 1], [0xFF], []] {
            var reader = MySQLReader(bytes)
            #expect(throws: MySQLProtocolError.self) { try reader.string() }
        }
    }

    // MARK: Greetings

    private static let able: MySQLCapabilities = [.isMySQL, .protocol41, .secureConnection, .pluginSignIn, .noEOF, .tls]

    @Test func aGreetingIsRead() throws {
        let greeting = MySQLGreeting(version: "8.4.7", connection: 70_001, scramble: Array(1...20), capabilities: Self.able, plugin: "caching_sha2_password")
        #expect(try MySQLGreeting(greeting.packet) == greeting)
        // MariaDB says what only it can do where MySQL has zeros.
        let maria = MySQLGreeting(version: "5.5.5-11.4.2-MariaDB", connection: 3, scramble: Array(1...20),
                                  capabilities: [.protocol41, .secureConnection, .pluginSignIn, .typeNames], plugin: "mysql_native_password")
        #expect(try MySQLGreeting(maria.packet) == maria)
    }

    @Test func aRefusalInPlaceOfAGreetingIsOne() {
        let refusal = MySQLRefusal(code: 1130, message: "Host '10.0.0.9' is not allowed to connect to this MySQL server")
        #expect(throws: refusal) { try MySQLGreeting([0xFF, 0x6A, 0x04] + Array(refusal.message.utf8)) }
    }

    @Test func serversFromLongAgoAndOtherKindsArentGreeted() {
        #expect(throws: MySQLProtocolError.self) { try MySQLGreeting([9] + Array("3.20".utf8) + [0, 1, 0, 0, 0]) }
        #expect(throws: MySQLProtocolError.self) { try MySQLGreeting(Array("SSH-2.0-OpenSSH_9.9\r\n".utf8)) }
        let old = MySQLGreeting(version: "4.0.30", scramble: Array(1...20), capabilities: [.isMySQL], plugin: "")
        #expect(throws: MySQLProtocolError.self) { try MySQLGreeting(old.packet) }
    }

    @Test(arguments: [("8.4.7", false), ("5.7.44-log", false), ("5.6.51", true), ("5.5.5-10.5.29-MariaDB-1:10.5.29+maria~ubu2004", false), ("11.8.2-MariaDB", false),
                      ("5.5.5-10.4.34-MariaDB", true), ("10.3.39-MariaDB-0+deb10u2", true), ("9.1.0", false), ("8.0.36-28", false)])
    func onlyServersThatAreTooOldAreRefused(version: String, isOld: Bool) throws {
        #expect(try #require(MySQLVersion(version)).isOldEnoughToRefuse == isOld)
    }

    @Test func aVersionThatSaysNothingIsLetBe() {
        for text in ["", "8", "MariaDB", "x.y", "99999999999999999999.1"] { #expect(MySQLVersion(text) == nil) }
    }

    @Test func anAnswerNeverAsksForMoreThanItShould() throws {
        #expect(!MySQLCapabilities.wanted.contains(.multiStatements))
        #expect(!MySQLCapabilities.wanted.contains(.localFiles))
        #expect(!MySQLCapabilities.wanted.contains(.multiResults))
        // A zero in a name would end it early, and what comes after would be read as something else.
        let answer = MySQLGreeting.answer([.protocol41, .connectWithDatabase], user: "ana\0root", proof: [1, 2], database: "people\0x", plugin: "p")
        #expect(Array(answer[32...]) == Array("ana".utf8) + [0, 2, 1, 2] + Array("people".utf8) + [0] + Array("p".utf8) + [0])
        #expect(MySQLGreeting.askForTLS([.protocol41]).count == 32)
    }

    // MARK: Whatever comes

    private static let samples: [[UInt8]] = {
        let able: MySQLCapabilities = [.protocol41, .secureConnection, .pluginSignIn, .typeNames, .noEOF]
        let greeting = MySQLGreeting(version: "11.4.2-MariaDB", scramble: Array(1...20), capabilities: able, plugin: "client_ed25519").packet
        let column = MySQLColumn(name: "Näme", type: .string, length: 40, typeName: "uuid").packet(able)
        return [greeting, column, [0xFF, 0x15, 0x04] + Array("#28000Access denied".utf8), [0, 0, 0, 2, 0, 0, 0], [0xFE, 0, 0, 2, 0],
                Column.textRow([Array("Ana Silva".utf8), nil, Array("7".utf8)]), Column.binaryRow(of: [Array("Bo Chen".utf8), nil, Array("8".utf8)]), MySQLTestKey.pem]
    }()

    /// All that reads what a server sent, on whatever it's given. Nothing's expected but that it comes back.
    private func readEverything(_ bytes: [UInt8]) {
        _ = try? MySQLGreeting(bytes)
        _ = try? MySQLRefusal(bytes)
        _ = try? MySQLDone(ok: bytes)
        _ = try? MySQLDone(eof: bytes)
        _ = try? MySQLPlugin.key(pem: bytes)
        for able: MySQLCapabilities in [[], .typeNames] { _ = try? MySQLColumn(bytes, capabilities: able) }
        let columns = Self.everyType
        _ = try? MySQLRow.texts(bytes, columns)
        _ = try? MySQLRow.texts(binary: bytes, columns)
        for column in columns {
            if let texts = try? MySQLRow.texts(bytes, [column]) { _ = column.cell(texts[0]) }
            if let texts = try? MySQLRow.texts(binary: [0, 0] + bytes, [column]) { _ = column.cell(texts[0]) }
            _ = column.cell(String(decoding: bytes, as: UTF8.self))
        }
        var packets = MySQLPackets(limit: 1 << 16)
        packets.add(bytes)
        while let packet = try? packets.next() { _ = packet.endsRows }
    }

    private static let everyType: [MySQLColumn] = (0...255).compactMap { MySQLColumn.WireType(rawValue: $0) }.flatMap { type in
        [MySQLColumn(name: "a", type: type), MySQLColumn(name: "b", type: type, characterSet: 63, length: 1, flags: 0x60), MySQLColumn(name: "c", type: type, length: .max, flags: 0x40)]
    }

    @Test func whatsCutShortIsRefusedAndNoMore() {
        for sample in Self.samples { for count in 0...sample.count { readEverything(Array(sample.prefix(count))) } }
    }

    @Test(arguments: 0..<8) func madeUpBytesAreRefusedAndNoMore(seed: Int) {
        var random = SeededRandom(UInt64(seed) + 900)
        for _ in 0..<250 {
            readEverything((0..<Int.random(in: 0...80, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) })
            // A real one with a few bytes changed gets further.
            var changed = Self.samples.randomElement(using: &random) ?? []
            for _ in 0..<Int.random(in: 1...4, using: &random) { changed[Int.random(in: 0..<changed.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            readEverything(changed)
        }
    }

    // MARK: Refusals

    @Test func aRefusalKeepsOnlyWhatsSaid() throws {
        let refusal = try MySQLRefusal([0xFF, 0x7A, 0x04] + Array("#42S02Table 'people.stuff' doesn't exist".utf8))
        #expect(refusal == MySQLRefusal(code: 1146, message: "Table 'people.stuff' doesn't exist"))
        #expect(refusal.queryError == .refused("Table 'people.stuff' doesn't exist"))
        #expect(try MySQLRefusal([0xFF, 0x7A, 0x04] + [UInt8](repeating: 0x41, count: 90_000)).message.count == 2_000)
    }

    /// Some errors quote what's in a row, which is somebody's.
    @Test func whatsInARowIsntRepeated() {
        #expect(MySQLRefusal(code: 1292, message: "Truncated incorrect DOUBLE value: 'Ana Silva'").queryError == .refused("Truncated incorrect DOUBLE value: …"))
        #expect(MySQLRefusal(code: 1366, message: "Incorrect integer value: 'it's Bo' for column 'n' at row 1").queryError == .refused("Incorrect integer value: … at row 1"))
        #expect(MySQLRefusal(code: 1054, message: "Unknown column 'nme' in 'field list'").queryError == .refused("Unknown column 'nme' in 'field list'"))
        #expect(MySQLRefusal(code: 1053, message: "Server shutdown in progress").queryError == .lost)
    }

    @Test func aRefusalToSignInSaysWhatItIsFor() {
        func error(_ code: Int, _ message: String = "Because.") -> DatabaseError { MySQLRefusal(code: code, message: message).signInError(database: "people") }
        #expect(error(1045) == .signInRefused("Because."))
        #expect(error(1049) == .noSuchDatabase("people"))
        #expect(error(1044) == .noSuchDatabase("people"))
        #expect(error(1040) == .refused("Because."))
        #expect(error(1130) == .refused("Because."))
        #expect(error(1053) == .lost)
        guard case .unsupported = error(3159), case .unsupported = error(1251) else {
            Issue.record("Those are what a server wants that DogTags doesn't do.")
            return
        }
    }
}
