import CryptoKit
import Foundation
import Testing
@testable import DogTagsKit

/// What goes to a PostgreSQL server and what comes back, byte by byte. A server may send anything at all.
struct PostgresWireTests {
    private typealias S = PostgresStandInLine

    private static func message(_ bytes: [UInt8]) throws -> PostgresMessage? {
        var inbox = PostgresInbox()
        inbox.add(bytes)
        return try inbox.next()
    }

    // MARK: Requests

    @Test func requestsAreAsTheProtocolHasThem() {
        #expect(PostgresRequest.encryption == [0, 0, 0, 8, 4, 210, 22, 47])
        #expect(PostgresRequest.stop(PostgresKey(process: 258, secret: [9, 8, 7, 6])) == [0, 0, 0, 16, 4, 210, 22, 46, 0, 0, 1, 2, 9, 8, 7, 6])
        #expect(PostgresRequest.start([("user", "ana")]) == [0, 0, 0, 18, 0, 3, 0, 0] + Array("user\0ana\0\0".utf8))
        #expect(PostgresRequest.password("é") == Array("p".utf8) + [0, 0, 0, 7, 0xC3, 0xA9, 0])
        #expect(PostgresRequest.run("X") == Array("Q".utf8) + [0, 0, 0, 6] + Array("X\0".utf8))
        #expect(PostgresRequest.signIn(with: "W", "ab") == Array("p".utf8) + [0, 0, 0, 12] + Array("W\0".utf8) + [0, 0, 0, 2] + Array("ab".utf8))
        #expect(PostgresRequest.sync == [UInt8(ascii: "S"), 0, 0, 0, 4])
        #expect(PostgresRequest.goodbye == [UInt8(ascii: "X"), 0, 0, 0, 4])
    }

    /// 0 rows would be all of them to a server.
    @Test(arguments: [(5, 5), (0, 1), (-3, 1), (Int.max, Int(Int32.max))]) func asManyRowsAreAskedFor(mostRows: Int, sent: Int) throws {
        let request = PostgresRequest.rows(of: "SELECT 1", mostRows: mostRows), execute = request.dropLast(5).suffix(10)
        #expect(Array(execute.prefix(6)) == [UInt8(ascii: "E"), 0, 0, 0, 9, 0])
        var count = PostgresReader(execute.suffix(4))
        #expect(try Int(count.number()) == sent)
    }

    // MARK: Answers

    @Test func answersAreRead() throws {
        guard case let .refusal(notice)? = try Self.message(S.refusal("28P01", "No.", hint: "Try again.", severity: "FATAL")) else { Issue.record("not a refusal"); return }
        #expect(notice == PostgresNotice(code: "28P01", message: "No.", hint: "Try again.", isFatal: true))
        guard case let .columns(columns)? = try Self.message(S.columns([("name", 25), ("", 4_000_000_000)], modifier: 7)) else { Issue.record("no columns"); return }
        #expect(columns == [PostgresColumn(name: "name", type: 25, modifier: 7), PostgresColumn(name: "", type: 4_000_000_000, modifier: 7)])
        guard case var .row(row)? = try Self.message(S.row(["Ana", nil, ""])) else { Issue.record("not a row"); return }
        #expect(try row.count() == 3)
        #expect(try row.cell().map(Array.init) == Array("Ana".utf8))
        #expect(try row.cell() == nil)
        #expect(try row.cell()?.isEmpty == true)
        #expect(throws: PostgresGarble.self) { try row.cell() }
        guard case let .key(key)? = try Self.message(S.say("K") { $0.raw([0, 0, 0, 7] + [UInt8](repeating: 1, count: 32)) }) else { Issue.record("not a key"); return }
        #expect(key == PostgresKey(process: 7, secret: [UInt8](repeating: 1, count: 32)))
        guard case .signIn(.steps(["A", "B"]))? = try Self.message(S.signIn(10, Array("A\0B\0\0".utf8))) else { Issue.record("no ways"); return }
        guard case .signIn(.md5([1, 2, 3, 4]))? = try Self.message(S.signIn(5, [1, 2, 3, 4])) else { Issue.record("no salt"); return }
        guard case .ready? = try Self.message(S.ready), case .finished? = try Self.message(S.finished), case .other? = try Self.message(S.say("N")) else { Issue.record("not those"); return }
    }

    /// However it's cut up on its way, the same comes out.
    @Test func answersComeInPieces() throws {
        let whole = S.columns([("a", 25)]) + (0..<50).flatMap { S.row(["\($0)"]) } + S.finished + S.ready
        for size in [1, 2, 3, 7, 64, whole.count] {
            var inbox = PostgresInbox(), cells: [String] = [], kinds = 0
            for start in stride(from: 0, to: whole.count, by: size) {
                inbox.add(Array(whole[start..<min(start + size, whole.count)]))
                while let message = try inbox.next() {
                    kinds += 1
                    guard case var .row(row) = message else { continue }
                    _ = try row.count()
                    cells.append(String(decoding: try row.cell() ?? [], as: UTF8.self))
                }
            }
            #expect(cells == (0..<50).map(String.init))
            #expect(kinds == 53)
            #expect(inbox.isEmpty)
        }
    }

    @Test func lengthsThatMakeNoSenseAreGarble() throws {
        for length: [UInt8] in [[0, 0, 0, 0], [0, 0, 0, 3], [0xFF, 0xFF, 0xFF, 0xFF], [0x80, 0, 0, 0], [0x7F, 0xFF, 0xFF, 0xFF]] {
            #expect(throws: PostgresGarble.self) { try Self.message([UInt8(ascii: "T")] + length) }
        }
        #expect(throws: DatabaseError.tooLarge) { try Self.message([UInt8(ascii: "D"), 0x7F, 0xFF, 0xFF, 0xFF]) }
        #expect(try Self.message([UInt8(ascii: "D"), 0, 0, 1]) == nil)
        #expect(try Self.message([UInt8(ascii: "D"), 0, 0, 1, 0, 1]) == nil)
    }

    @Test func messagesThatEndTooSoonAreGarble() {
        for whole in [S.columns([("name", 25)]), S.signIn(5, [1, 2, 3, 4]), S.refusal("42P01", "x")] {
            for count in 5..<whole.count {
                var cut = Array(whole.prefix(count))
                cut.replaceSubrange(1..<5, with: withUnsafeBytes(of: UInt32(count - 1).bigEndian, Array.init))
                // An error may end anywhere a field does; nothing else may.
                if whole.first == UInt8(ascii: "E") { _ = try? Self.message(cut) } else { #expect(throws: PostgresGarble.self) { try Self.message(cut) } }
            }
        }
        #expect(throws: PostgresGarble.self) { try Self.message(S.say("T") { $0.short(-1) }) }
        #expect(throws: PostgresGarble.self) { try Self.message(S.say("T") { $0.short(.max) }) }
        #expect(throws: PostgresGarble.self) { try Self.message(S.say("S") { $0.raw("no end".utf8) }) }
    }

    @Test func damageIsNoTrouble() {
        var generator = SystemRandomNumberGenerator()
        let whole = S.signIn(10, Array("SCRAM-SHA-256\0\0".utf8)) + S.columns([("name", 25), ("since", 1082)]) + S.row(["Ana Silva", "2026-12-24"]) + S.refusal("22P02", "x") + S.finished + S.ready
        for _ in 0..<20_000 {
            var bytes = whole
            for _ in 0..<Int.random(in: 1...6, using: &generator) { bytes[Int.random(in: bytes.indices, using: &generator)] = UInt8.random(in: 0...255, using: &generator) }
            if Bool.random(using: &generator) { bytes.removeLast(Int.random(in: 0..<bytes.count, using: &generator)) }
            var inbox = PostgresInbox()
            inbox.add(bytes)
            while let message = try? inbox.next() {
                guard case var .row(row) = message, let count = try? row.count() else { continue }
                for _ in 0..<count { guard (try? row.cell()) != nil else { break } }
            }
        }
    }
}

/// Showing a server that the password's known.
struct PostgresSignInTests {
    /// The example in RFC 7677.
    @Test func theProofIsTheStandards() throws {
        var proof = PostgresProof(password: "pencil", binding: .none, nonce: "rOprNGfwEbeRWgbNEkqO", user: "user")
        #expect(proof.way == "SCRAM-SHA-256")
        #expect(proof.first == "n,,n=user,r=rOprNGfwEbeRWgbNEkqO")
        #expect(try proof.answer(to: "r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096")
            == "c=biws,r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,p=dHzbZapWIk4jUhN+Ute9ytag9zjfMHgsqmmiz7AndVQ=")
        #expect(proof.isRight("v=6rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4="))
        for wrong in ["v=6rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95H4=", "v=", "v=AAAA", "e=invalid-proof", "", "x"] { #expect(!proof.isRight(wrong), "\(wrong)") }
    }

    @Test func nothingIsProvenBeforeItsAskedFor() {
        #expect(!PostgresProof(password: "pencil", binding: .none).isRight("v=6rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4="))
    }

    @Test(arguments: [
        "", "r=abcX,s=W22Z,i=4096,m=x", "m=x,r=abcX,s=W22Z,i=4096", "r=abc,s=W22Z,i=4096", "r=xyz,s=W22Z,i=4096", "r=abcX,s=,i=4096", "r=abcX,s=!!,i=4096", "r=abcX,s=W22Z,i=1", "r=abcX,s=W22Z,i=0",
        "r=abcX,s=W22Z,i=-1", "r=abcX,s=W22Z,i=2000000000", "r=abcX,s=W22Z,i=99999999999999999999", "r=abcX,s=W22Z", "r=abcX,i=4096", "s=W22Z,i=4096", "r", ",,,", "e=other-error",
    ]) func whatMakesNoSenseGetsNoProof(words: String) {
        #expect(throws: DatabaseError.lost) {
            var proof = PostgresProof(password: "pencil", binding: .none, nonce: "abc")
            _ = try proof.answer(to: words)
        }
    }

    @Test func everySignInIsNew() {
        let nonces = (0..<100).map { _ in PostgresProof.randomNonce() }
        #expect(Set(nonces).count == 100)
        #expect(nonces.allSatisfy { $0.count == 32 && !$0.contains(",") })
    }

    @Test func theOlderWayIsRight() {
        // Worked out with another program.
        #expect(PostgresSignIn.md5(user: "ana", password: "secret", salt: [1, 2, 3, 4]) == "md58f8b530763ed9afcdb2cb65189075c56")
    }

    /// The examples in RFC 4013, and what servers do with passwords that can't be in one.
    @Test func passwordsAreTheSameHoweverTheyAreTyped() {
        #expect(PreparedPassword.text("I\u{AD}X") == "IX")
        #expect(PreparedPassword.text("user") == "user")
        #expect(PreparedPassword.text("\u{AA}") == "a")
        #expect(PreparedPassword.text("\u{2168}") == "IX")
        #expect(PreparedPassword.text("a\u{A0}b") == "a b")
        #expect(PreparedPassword.text("e\u{301}") == "\u{E9}")
        // Not allowed, so it's as it was typed.
        #expect(PreparedPassword.text("a\u{7}\u{AD}") == "a\u{7}\u{AD}")
        #expect(PreparedPassword.text("\u{627}\u{31}\u{AD}") == "\u{627}\u{31}\u{AD}")
        #expect(PreparedPassword.text("\u{627}\u{AD}\u{628}") == "\u{627}\u{628}")
        #expect(PreparedPassword.text("👩🏽‍🚀") == "👩🏽‍🚀")
        #expect(PreparedPassword.text("\u{AD}") == "\u{AD}")
        #expect(PreparedPassword.text("") == "")
    }

    @Test func theCertificatesHashIsMadeAsItWasSigned() throws {
        let certificate = [UInt8](SecCertificateCopyData(try PostgresTestAuthority().certificate) as Data)
        #expect(PostgresCertificate.hash(certificate) == Array(SHA256.hash(data: certificate)))
        func made(_ way: [UInt8]) -> [UInt8] {
            let item = PostgresTestAuthority.item
            return item(0x30, item(0x30, [2, 1, 1]) + item(0x30, item(0x06, way)) + item(0x03, [0, 1]))
        }
        let long = made([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 1, 1, 13]), middle = made([0x2A, 0x86, 0x48, 0xCE, 0x3D, 4, 3, 3]), old = made([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 1, 1, 5])
        #expect(PostgresCertificate.hash(long) == Array(SHA512.hash(data: long)))
        #expect(PostgresCertificate.hash(middle) == Array(SHA384.hash(data: middle)))
        #expect(PostgresCertificate.hash(old) == Array(SHA256.hash(data: old)))
        // Ed25519 has no hash of its own to go by.
        #expect(PostgresCertificate.hash(made([0x2B, 0x65, 0x70])) == nil)
        for count in 0..<certificate.count { _ = PostgresCertificate.hash(Array(certificate.prefix(count))) }
        for place in 0..<min(80, certificate.count) {
            var damaged = certificate
            for value in [0, 0x7F, 0x80, 0x84, 0xFF] as [UInt8] {
                damaged[place] = value
                _ = PostgresCertificate.hash(damaged)
            }
        }
    }

    // MARK: What's sent for what's asked

    @Test func aPlainPasswordOnlyGoesOutEncrypted() throws {
        var open = PostgresSignIn(user: "ana", password: "secret", isEncrypted: false, certificate: nil), encrypted = PostgresSignIn(user: "ana", password: "secret", isEncrypted: true, certificate: nil)
        #expect(throws: DatabaseError.self) { try open.answer(to: .plainPassword) }
        #expect(try encrypted.answer(to: .plainPassword) == PostgresRequest.password("secret"))
    }

    @Test func aServerHasToShowItKnowsThePasswordToo() throws {
        var signIn = PostgresSignIn(user: "ana", password: "secret", isEncrypted: false, certificate: nil)
        #expect(try signIn.answer(to: .steps(ways: ["SCRAM-SHA-256"])) != nil)
        #expect(throws: DatabaseError.self) { try signIn.answer(to: .done) }
        #expect(throws: DatabaseError.self) { try signIn.answer(to: .lastStep("v=AAAA")) }
        var early = PostgresSignIn(user: "ana", password: "secret", isEncrypted: false, certificate: nil)
        #expect(throws: DatabaseError.lost) { try early.answer(to: .nextStep("r=a,s=W22Z,i=4096")) }
        #expect(throws: DatabaseError.lost) { try early.answer(to: .lastStep("v=AAAA")) }
    }

    /// Each proof may take millions of rounds, and one that hears many learns more about the password.
    @Test func theProofIsGivenOnce() throws {
        var signIn = PostgresSignIn(user: "ana", password: "secret", isEncrypted: false, certificate: nil)
        let first = String(decoding: try #require(try signIn.answer(to: .steps(ways: ["SCRAM-SHA-256"]))), as: UTF8.self)
        #expect(throws: DatabaseError.lost) { try signIn.answer(to: .steps(ways: ["SCRAM-SHA-256"])) }
        let question = PostgresSignInRequest.nextStep("r=\(try #require(first.components(separatedBy: "r=").last))more,s=W22Z,i=4096")
        #expect(try signIn.answer(to: question) != nil)
        #expect(throws: DatabaseError.lost) { try signIn.answer(to: question) }
        #expect(throws: DatabaseError.lost) { try signIn.answer(to: .steps(ways: ["SCRAM-SHA-256"])) }
    }

    @Test func aMissingPasswordIsAskedFor() {
        for request in [PostgresSignInRequest.plainPassword, .md5(salt: [1, 2, 3, 4]), .steps(ways: ["SCRAM-SHA-256"])] {
            var signIn = PostgresSignIn(user: "ana", password: "", isEncrypted: true, certificate: nil)
            #expect(throws: DatabaseError.signInRefused("It asks for a password.")) { try signIn.answer(to: request) }
        }
    }

    @Test func waysItDoesntHaveAreSaid() {
        for request in [PostgresSignInRequest.other(7), .other(9), .steps(ways: []), .steps(ways: ["OAUTHBEARER"]), .steps(ways: ["SCRAM-SHA-256-PLUS"])] {
            var signIn = PostgresSignIn(user: "ana", password: "secret", isEncrypted: false, certificate: nil)
            do {
                _ = try signIn.answer(to: request)
                Issue.record("\(request) was answered")
            } catch {
                guard case DatabaseError.unsupported = error else { Issue.record("\(error)"); continue }
            }
        }
    }
}

/// What PostgreSQL's values become in an import.
struct PostgresValueTests {
    private static func cell(_ text: String?, _ type: UInt32, modifier: Int32 = -1) -> TableCell {
        (PostgresValue.known(type, modifier: modifier) ?? .text).cell(text.map { Array($0.utf8)[...] })
    }

    @Test(arguments: [
        // Text, padded text, names and the like.
        ("Ana Silva", 25, "Ana Silva"), (" x ", 1043, " x "), ("ab   ", 1042, "ab"), ("   ", 1042, ""), ("3f2504e0-4f89-11d3-9a0c-0305e82c3301", 2950, "3f2504e0-4f89-11d3-9a0c-0305e82c3301"),
        (#"{"a": 1}"#, 3802, #"{"a": 1}"#), ("$1,000.00", 790, "$1,000.00"), ("1 year 2 mons", 1186, "1 year 2 mons"), ("10.0.0.1/8", 869, "10.0.0.1/8"), ("101", 1562, "101"),
        // Yes and no.
        ("t", 16, "TRUE"), ("f", 16, "FALSE"),
        // Numbers, exactly.
        ("9223372036854775807", 20, "9223372036854775807"), ("12.50", 1700, "12.5"), ("0.10", 1700, "0.1"), ("1e+20", 701, "100000000000000000000"), ("NaN", 701, "NaN"), ("-Infinity", 701, "-Infinity"),
        ("123456789012345678901234567890.123456789", 1700, "123456789012345678901234567890.123456789"),
        // Dates and times.
        ("2026-12-24", 1082, "2026-12-24"), ("infinity", 1082, "infinity"), ("0044-03-15 BC", 1082, "0044-03-15 BC"), ("20260-01-01", 1082, "20260-01-01"),
        ("2026-12-24 14:30:00", 1114, "2026-12-24 14:30"), ("2026-12-24 14:30:05.123456", 1114, "2026-12-24 14:30:05"), ("2026-12-24 00:00:00", 1114, "2026-12-24"),
        ("2026-12-24 14:30:00+01", 1184, "2026-12-24 14:30"), ("2026-12-24 14:30:00.5-03:30", 1184, "2026-12-24 14:30"), ("0044-03-15 12:00:00 BC", 1114, "0044-03-15 12:00:00 BC"),
        ("08:30:00", 1083, "08:30"), ("08:30:15", 1083, "08:30:15"), ("08:30:15.25", 1083, "08:30:15"), ("08:30:00+02", 1266, "08:30+02"), ("24:00:00", 1083, "24:00"),
        // Lists.
        (#"{red,"light green",NULL,"a \"b\"","NULL"}"#, 1009, #"red, light green, a "b", NULL"#), ("{}", 1009, ""), ("{1.50,2}", 1231, "1.5, 2"), ("{t,f}", 1000, "TRUE, FALSE"),
        ("{2026-12-24}", 1182, "2026-12-24"), ("{{1,2},{3,4}}", 1007, "{{1,2},{3,4}}"), ("[0:1]={1,2}", 1007, "[0:1]={1,2}"),
    ] as [(String, UInt32, String)]) func valuesAreAsSomebodyWouldWriteThem(sent: String, type: UInt32, expected: String) {
        #expect(Self.cell(sent, type).text == expected)
    }

    @Test func kindsAreKept() {
        #expect(Self.cell("12.50", 1700).kind == .number)
        #expect(Self.cell("2026-12-24", 1082).kind == .date)
        #expect(Self.cell("2026-12-24", 25).kind == .text)
        #expect(Self.cell("12", 25).kind == .text)
        #expect(Self.cell(nil, 25) == .empty)
        #expect(Self.cell("", 1700) == .empty)
    }

    @Test func oneBitIsYesOrNo() {
        #expect(Self.cell("1", 1560, modifier: 1).text == "TRUE")
        #expect(Self.cell("0", 1560, modifier: 1).text == "FALSE")
        #expect(Self.cell("101", 1560, modifier: 3).text == "101")
    }

    @Test(arguments: [17, 600, 601, 602, 603, 604, 628, 718, 1001, 1017] as [UInt32]) func picturesAndShapesHaveNoText(type: UInt32) {
        #expect(PostgresValue.known(type) == .data)
    }

    @Test func madeUpTypesAreWhatTheyAreMadeOf() {
        let described: [UInt32: PostgresValue.Description] = [
            20_000: .init(kind: "d", name: "badge_number", item: 0, base: 1700), 20_001: .init(kind: "b", name: "_badge_number", item: 20_000, base: 0), 20_002: .init(kind: "e", name: "shift", item: 0, base: 0),
            20_003: .init(kind: "b", name: "geometry", item: 0, base: 0), 20_004: .init(kind: "b", name: "_geometry", item: 20_003, base: 0), 20_005: .init(kind: "d", name: "spot", item: 0, base: 20_003),
            20_006: .init(kind: "d", name: "a", item: 0, base: 20_007), 20_007: .init(kind: "d", name: "b", item: 0, base: 20_006), 20_008: .init(kind: "d", name: "picture", item: 0, base: 17),
            20_009: .init(kind: "d", name: "x", item: 0, base: 30_000),
        ]
        func value(_ type: UInt32) -> PostgresValue? { PostgresValue.value(of: type, described: described) }
        #expect(value(20_000) == .number)
        #expect(value(20_001) == .list(.number))
        #expect(value(20_002) == .text)
        #expect(value(20_003) == .data)
        #expect(value(20_004) == .data)
        #expect(value(20_005) == .data)
        #expect(value(20_006) == .text)
        #expect(value(20_008) == .data)
        // More has to be asked for.
        #expect(value(20_009) == nil)
        #expect(value(30_000) == nil)
    }

    @Test func anyBytesAreNoTrouble() {
        var generator = SystemRandomNumberGenerator()
        let values: [PostgresValue] = [.text, .padded, .truth, .number, .date, .moment, .clock, .list(.text), .list(.moment), .list(.list(.number)), .data]
        let pieces = ["{", "}", ",", "\"", "\\", "NULL", " ", "2026-12-24", "14:30:00", ".", "+", "-", "9", "t", "\u{0}", "é", ":", "e"].map { Array($0.utf8) } + [[0xFF], [0xC3]]
        for _ in 0..<20_000 {
            let bytes = (0..<Int.random(in: 0...8, using: &generator)).flatMap { _ in pieces.randomElement(using: &generator)! }
            for value in values { _ = value.cell(bytes[...]) }
        }
    }
}
