import Foundation
import Testing
@testable import DogTagsKit

/// What SQL Server sends, read without a server: its values as text people write, and tokens that are cut short or make no sense.
struct SQLServerValueTests {
    /// Reads one value the way a row's are, from its column's type and its bytes, both in hex.
    private static func cell(_ type: String, _ value: String) throws -> TableCell {
        var reader = TDSTokenReader()
        reader.add(TDSPacket(type: 4, isLast: true, payload: TDSWords.columns([("A", TDSWords.bytes(type))]) + TDSWords.row([TDSWords.bytes(value)])))
        _ = try reader.next()
        guard case let .row(cells) = try reader.next(), try reader.next() == nil, cells.count == 1 else { throw TDSError.nonsense }
        return cells[0]
    }

    // MARK: Values

    @Test(arguments: [
        // tinyint, smallint, int and bigint, never empty and maybe empty.
        ("30", "FF", "255"), ("34", "0080", "-32768"), ("38", "FFFFFFFF", "-1"), ("7F", "0000000000000080", "-9223372036854775808"),
        ("2601", "01 FF", "255"), ("2602", "02 0080", "-32768"), ("2604", "04 2A000000", "42"), ("2608", "08 FFFFFFFFFFFFFF7F", "9223372036854775807"),
        // real and float, in as few digits as say the same.
        ("6D04", "04 CDCCCC3D", "0.1"), ("6D08", "08 9A9999999999B93F", "0.1"), ("6D08", "08 343333333333D33F", "0.30000000000000004"),
        ("3E", "000000000000F03F", "1"), ("3B", "0000C0BF", "-1.5"), ("3B", "0000804B", "16777216"), ("6D08", "08 48AFBC9AF2D77A3E", "0.0000001"),
        ("6D08", "08 350F63BAB4697B43", "123456789012345680"),
        // decimal: all of its digits, but for zeros that say nothing.
        ("6A050502", "05 0196000000", "1.5"), ("6C050502", "05 0005000000", "-0.05"), ("6A050502", "05 0000000000", "0"), ("6A050900", "05 0100000000", "0"),
        ("6A112600", "11 01FFFFFFFF3F228A097AC4865AA84C3B4B", "99999999999999999999999999999999999999"),
        ("6A112626", "11 00FFFFFFFF3F228A097AC4865AA84C3B4B", "-0.99999999999999999999999999999999999999"),
        ("6A0D1C00", "0D 01000000000000000001000000", "18446744073709551616"), ("6A0D1C04", "0D 01000000000000000001000000", "1844674407370955.1616"),
        ("6A091300", "09 01FFFFE7890423C78A", "9999999999999999999"),
        // money and smallmoney.
        ("6E08", "08 0000000008E20100", "12.34"), ("3C", "FFFFFFFFF0D8FFFF", "-1"), ("6E08", "08 0000008000000000", "-922337203685477.5808"),
        ("6E08", "08 FFFFFFFFFFFFFFFF", "-0.0001"), ("6E04", "04 00000080", "-214748.3648"), ("7A", "FFFFFF7F", "214748.3647"),
    ])
    func numbers(type: String, value: String, text: String) throws {
        #expect(try Self.cell(type, value) == TableCell(text, kind: .number))
    }

    @Test(arguments: [
        ("28", "03 000000", "0001-01-01"), ("28", "03 DAB937", "9999-12-31"), ("28", "03 C5460B", "2024-05-08"),
        // datetime2: at midnight it's only a date.
        ("2A07", "08 FFBF692AC9DAB937", "9999-12-31 23:59:59"), ("2A00", "06 000000C5460B", "2024-05-08"),
        // datetimeoffset, on its own clock and not in UTC.
        ("2B07", "0A 075B9DDC02C5460BDF02", "2024-05-08 12:35:29"), ("2B07", "0A 00B0BD5875C5460BB8FC", "2024-05-08"), ("2B07", "0A 0010ACD153C4460B4803", "2024-05-08"),
        ("6F08", "08 462EFFFF00000000", "1753-01-01"), ("6F08", "08 7F242D00FF818B01", "9999-12-31 23:59:59"), ("3D", "6AB100001180CF00", "2024-05-08 12:35:29"),
        ("6F04", "04 FFFF9F05", "2079-06-06 23:59"), ("3A", "6AB1F302", "2024-05-08 12:35"), ("3A", "6AB10000", "2024-05-08"),
        ("2907", "05 FFBF692AC9", "23:59:59"), ("2903", "04 952CB302", "12:34:56"), ("2902", "03 000000", "00:00"),
    ])
    func moments(type: String, value: String, text: String) throws {
        let cell = try Self.cell(type, value)
        #expect(cell.text == text && (cell.kind == .date) == (text.count == 10))
    }

    @Test func otherKinds() throws {
        #expect(try Self.cell("6801", "01 01") == .truth(true) && Self.cell("32", "00") == .truth(false))
        #expect(try Self.cell("2410", "10 0403020106050807090A0B0C0D0E0F10").text == "01020304-0506-0708-090A-0B0C0D0E0F10")
        // nchar and char are filled up with spaces, nvarchar isn't.
        #expect(try Self.cell("EF 0800 0904D00034", "0800 4100 6E00 2000 2000").text == "An")
        #expect(try Self.cell("E7 0800 0904D00034", "0800 4100 6E00 2000 2000").text == "An  ")
        #expect(try Self.cell("AF 0400 0904D00034", "0400 E9202020").text == "é")
        // text and ntext, with a pointer and a time before them.
        let pointer = "10" + String(repeating: "00", count: 24)
        #expect(try Self.cell("23 FFFFFF7F 0904D00034 01 0100 7400", pointer + "03000000 41 E9 42").text == "AéB")
        #expect(try Self.cell("63 FFFFFF7F 0904D00034 01 0100 7400", pointer + "04000000 4100 E900").text == "Aé")
        #expect(try Self.cell("63 FFFFFF7F 0904D00034 01 0100 7400", "00") == .empty)
        // xml, with its mark.
        #expect(try Self.cell("F1 00", "0800000000000000 08000000 FFFE 3C00 6100 3E00 00000000").text == "<a>")
    }

    @Test func piecesAreJoined() throws {
        let type = "E7 FFFF 0904D00034"
        #expect(try Self.cell(type, "FEFFFFFFFFFFFFFF 03000000 410042 01000000 00 02000000 4300 00000000").text == "ABC")
        #expect(try Self.cell(type, "0000000000000000 00000000") == .empty)
        #expect(try Self.cell(type, "FFFFFFFFFFFFFFFF") == .empty)
        // An emoji in halves.
        #expect(try Self.cell(type, "0400000000000000 02000000 3DD8 02000000 36DC 00000000").text == "🐶")
    }

    /// A text of half a million letters, each sent by itself, takes no longer than the letters do.
    @Test func manyPiecesAreJoinedQuickly() throws {
        let count = 500_000, letter = TDSWords.bytes("02000000 4100")
        let row = [0xD1] + TDSWords.bytes("FEFFFFFFFFFFFFFF") + [[UInt8]](repeating: letter, count: count).joined() + [0, 0, 0, 0]
        var reader = TDSTokenReader()
        reader.add(TDSPacket(type: 4, isLast: true, payload: TDSWords.columns([("A", TDSWords.bytes("E7 FFFF 0904D00034"))]) + row))
        _ = try reader.next()
        var token: TDSToken?
        #expect(try WorkTimer.seconds { token = try reader.next() } < 3)
        #expect(token == .row([TableCell(String(repeating: "A", count: count))]))
    }

    @Test(arguments: ["2604", "6D08", "6E08", "6A050502", "6F08", "28", "2907", "2A07", "2B07", "2410", "6801", "62 401F0000"])
    func nothingIsEmpty(type: String) throws {
        #expect(try Self.cell(type, type.hasPrefix("62") ? "00000000" : "00") == .empty)
    }

    /// Pictures and shapes are known by their columns, whatever is in them.
    @Test func otherDataIsLeftOut() throws {
        let types = ["A5 FFFF", "A5 0800", "AD 0800", "22 FFFFFF7F 01 0100 7400", "F0 FFFF 00 00 00 0000", "2D08", "2508"].map(TDSWords.bytes)
        let values = ["FEFFFFFFFFFFFFFF 02000000 FFD8 00000000", "0200 0102", "FFFF", "00", "FFFFFFFFFFFFFFFF", "02 0102", "00"].map(TDSWords.bytes)
        var reader = TDSTokenReader()
        let columns = types.enumerated().map { ("P\($0.offset)", $0.element) } + [("Name", TDSWords.nvarchar)]
        reader.add(TDSPacket(type: 4, isLast: true, payload: TDSWords.columns(columns) + TDSWords.row(values + [TDSWords.text("Ada")])))
        guard case let .columns(read) = try reader.next() else { Issue.record("no columns"); return }
        #expect(read.map(\.type.isText) == [Bool](repeating: false, count: 7) + [true])
        #expect(try reader.next() == .row([TableCell](repeating: .empty, count: 7) + [TableCell("Ada")]))
    }

    @Test func aVariantSaysWhatItIs() throws {
        let type = "62 401F0000"
        #expect(try Self.cell(type, "06000000 38 00 2A000000") == TableCell("42", kind: .number))
        #expect(try Self.cell(type, "0D000000 E7 07 0904D00034 1000 4100 E900").text == "Aé")
        #expect(try Self.cell(type, "0B000000 A7 07 0904D00034 1000 41 E9").text == "Aé")
        #expect(try Self.cell(type, "09000000 6C 02 05 02 01 96000000") == TableCell("1.5", kind: .number))
        #expect(try Self.cell(type, "05000000 28 00 C5460B") == TableCell("2024-05-08", kind: .date))
        #expect(try Self.cell(type, "09000000 2A 01 00 000000 C5460B") == TableCell("2024-05-08", kind: .date))
        #expect(try Self.cell(type, "03000000 32 00 01") == .truth(true))
        for wrong in ["01000000 38", "03000000 38 05 00", "02000000 62 00", "02000000 99 00", "08000000 2A 01 09 000000 C546", "05000000 38 00 2A0000"] {
            #expect(throws: TDSError.nonsense) { try Self.cell(type, wrong) }
        }
        // None has more than 8000 bytes in it: writing out millions would take minutes.
        func bytes(_ count: Int) -> String { "\(TDSWords.long(count + 4).map { String(format: "%02X", $0) }.joined()) AD 02 0000 \(String(repeating: "07", count: count))" }
        #expect(try Self.cell(type, bytes(8_000)).text.count == 16_002)
        #expect(throws: TDSError.nonsense) { try Self.cell(type, bytes(8_100)) }
    }

    @Test(arguments: [("2604", "03 010203"), ("2410", "02 0102"), ("28", "02 0000"), ("28", "03 DBB937"), ("6A050502", "04 01020304"), ("2900", "03 805101"),
                      ("2A07", "03 000000"), ("2B07", "0A 075B9DDC02C5460B4903"), ("6F08", "08 0000000000828B01"), ("6F04", "04 0000A005"), ("6801", "02 0101"),
                      ("6D08", "03 010203"), ("6F08", "08 0000008000000000")])
    func valuesThatCantBe(type: String, value: String) {
        #expect(throws: TDSError.nonsense) { try Self.cell(type, value) }
    }

    @Test(arguments: [("1", "1"), ("1.5e-05", "0.000015"), ("-1e-07", "-0.0000001"), ("1e+16", "10000000000000000"), ("-1.25e+16", "-12500000000000000"),
                      ("1.2345678901234568e+17", "123456789012345680"), ("1e+300", "1e+300"), ("5e-324", "5e-324"), ("nan", "nan")])
    func exponentsAreWrittenOut(text: String, plain: String) {
        #expect(TDSValues.plain(text) == plain)
    }

    // MARK: Code pages

    /// Text SQL Server itself turned into each of its code pages, with the collation it did that for.
    @Test(arguments: [
        ("1104D00000", "日本語ｶﾀｶﾅ①", "93FA967B8CEAB6C0B6C58740"), ("0408D00000", "中文简体", "D6D0CEC4BCF2CCE5"), ("1204D00000", "한국어똠", "C7D1B1B9BEEE8C63"),
        ("0404D00000", "中文繁體", "A4A4A4E5C163C5E9"), ("1E04D00000", "ภาษาไทย", "C0D2C9D2E4B7C2"), ("0504D00000", "Příliš žluťoučký", "50F8ED6C699A209E6C759D6F75E86BFD"),
        ("1904D00000", "Русский", "D0F3F1F1EAE8E9"), ("0804D00000", "Ελληνικά", "C5EBEBE7EDE9EADC"), ("1F04D00000", "Türkçe ığş", "54FC726BE76520FDF0FE"),
        ("0D04D00000", "עברית", "F2E1F8E9FA"), ("0104D00000", "العربية", "C7E1DAD1C8EDC9"), ("2704D00000", "Lietuvių ąčęėįšųūž", "4C696574757669F820E0E8E6EBE1F0F8FBFE"),
        ("0904D00000", "Crème brûlée €", "4372E86D65206272FB6CE9652080"), ("0904D00020", "Ç├─┼é", "80C3C4C582"), ("0904D0002A", "Çüé©®", "808182B8A9"),
        ("0904D02400", "Ünïcödé 日本", "C39C6EC3AF63C3B664C3A920E697A5E69CAC"),
        // What it reads in its own way, and not as macOS does.
        ("0904D00000", "\u{81}", "81"), ("0104D00000", "\u{0679}", "8A"), ("0D04D00000", "\u{05BA}", "CA"), ("1E04D00000", "\u{F8C1}", "DB"), ("0408D00000", "€", "80"),
        ("0408D00000", "\u{E76C}", "A2E3"), ("1204D00000", "€", "A2E6"), ("0404D00000", "\u{2550}", "F9F9"), ("1104D00000", "\u{FFFD}", "8540"), ("1104D00000", "～", "8160"),
        // Halves of characters, and bytes that are none.
        ("1104D00000", "\u{FFFD} ", "8120"), ("1104D00000", "A\u{FFFD} B", "41812042"), ("1104D00000", "A\u{FFFD}", "4181"), ("0904D02400", "A\u{FFFD}B", "41FF42"),
        // Nothing says what these are in.
        ("0000000000", "é", "C3A9"), ("0000000000", "é", "E9"), ("3904002100", "é", "E9"),
    ])
    func codePages(collation: String, text: String, bytes: String) throws {
        let value = TDSWords.bytes(bytes)
        #expect(try Self.cell("A7 6400" + collation, String(format: "%02X00", value.count) + bytes).text == text)
    }

    @Test func collationsHaveTheirPages() throws {
        func page(_ hex: String) throws -> Int? {
            var reader = TDSReader(TDSWords.bytes(hex))
            return TDSCodePages.codePage(of: try TDSCollation(&reader))
        }
        // As SQL Server 2022 reports them for its own collations.
        for (hex, codePage) in [("1C04002100", 1250), ("1C04B02400", 65001), ("4D04002100", 0), ("040C001100", 950), ("0408001100", 936), ("1A20002100", 1251),
                                ("0904D00034", 1252), ("0904D00031", 850), ("0904C0007A", 1253), ("0904D00020", 437), ("2604D0009E", 1257), ("1E04002100", 874),
                                ("2A04002100", 1258), ("0904D0008A", 1255), ("0904002600", 65001), ("4304002100", 1254), ("8004002100", 1256)] {
            #expect(try page(hex) == codePage, "\(hex)")
        }
        #expect(try page("0000000000") == nil && page("09040000FA") == nil)
    }

    // MARK: Tokens

    /// An answer with every kind of token in it.
    private static let everything = TDSWords.signedIn() + TDSWords.route("db2.example.com", 11_000) + TDSWords.message(5701, "Changed.", isError: false)
        + TDSWords.change(8, [8, 1, 0, 0, 0, 0, 0, 0, 0, 0]) + TDSWords.change(9, [0, 0]) + [0xAE, 0x0A, 1, 0, 0, 0, 1, 0xFF] + [0xED, 2, 0, 1, 2] + [0x79, 0, 0, 0, 0]
        + [0xAC, 0, 0, 2, 0x40, 0, 0x61, 0, 1, 0, 0, 0, 0, 0, 0] + TDSWords.bytes("2604 04 01000000") + [0xE4, 1, 0, 0, 0, 0] + [0xA9, 2, 0, 1, 0]
        + TDSWords.columns([("Name", TDSWords.nvarchar), ("Photo", TDSWords.varbinary), ("Age", TDSWords.bytes("2604"))])
        + TDSWords.row([TDSWords.text("Ada"), TDSWords.bytes("0200000000000000 02000000 FFD8 00000000"), TDSWords.bytes("04 24000000")])
        + [0xD2, 0b110] + TDSWords.text("Bob") + TDSWords.message(50_000, "No.") + TDSWords.done(0x12)

    private static let tokens: [TDSToken] = [
        .packetSize(8000), .signedIn(version: 0x7400_0004), .done(TDSDone(status: 0)), .route(host: "db2.example.com", port: 11_000, database: nil),
        .message(TDSServerMessage(number: 5701, isError: false, severity: 10, text: "Changed.")), .transaction(1), .transaction(0), .other, .challenge([1, 2]), .other, .other, .other, .other,
        .columns([TDSColumn(name: "Name", type: TDSType(.nVarChar, layout: .short, collation: TDSCollation(info: 0x00D0_0409, sortID: 0x34))),
                  TDSColumn(name: "Photo", type: TDSType(.varBinary, layout: .pieces)), TDSColumn(name: "Age", type: TDSType(.intN, layout: .byte))]),
        .row([TableCell("Ada"), .empty, TableCell("36", kind: .number)]), .row([TableCell("Bob"), .empty, .empty]),
        .message(TDSServerMessage(number: 50_000, isError: true, text: "No.")), .done(TDSDone(status: 0x12)),
    ]

    @Test(arguments: [1, 2, 3, 7, 50, 1000])
    func tokensGoOnFromPacketToPacket(size: Int) throws {
        var reader = TDSTokenReader(), read: [TDSToken] = []
        for start in stride(from: 0, to: Self.everything.count, by: size) {
            let end = min(start + size, Self.everything.count)
            reader.add(TDSPacket(type: 4, isLast: end == Self.everything.count, payload: Array(Self.everything[start..<end])))
            while let token = try reader.next() { read.append(token) }
        }
        #expect(read == Self.tokens && reader.isWhole)
    }

    /// Whatever is left of an answer: some of it, or an error, and never a trap or a wait for what won't come.
    @Test func whatIsCutShortIsAnError() throws {
        for count in 0..<Self.everything.count {
            var reader = TDSTokenReader(), read = 0
            reader.add(TDSPacket(type: 4, isLast: true, payload: Array(Self.everything.prefix(count))))
            do {
                while try reader.next() != nil { read += 1 }
                #expect(read < Self.tokens.count)
            } catch {
                #expect(error as? TDSError == .nonsense, "\(count)")
            }
        }
    }

    @Test func whatIsMadeUpNeverTraps() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<20_000 {
            var bytes = Self.everything
            for _ in 0..<Int.random(in: 1...4, using: &random) { bytes[Int.random(in: bytes.indices, using: &random)] = UInt8.random(in: .min ... .max, using: &random) }
            var reader = TDSTokenReader()
            reader.passesRows = Bool.random(using: &random)
            reader.add(TDSPacket(type: 4, isLast: true, payload: bytes))
            while (try? reader.next()) != nil {}
        }
    }

    /// A length nobody has room for isn't waited for.
    @Test func nothingEnormousIsWaitedFor() throws {
        var reader = TDSTokenReader()
        reader.add(TDSPacket(type: 4, isLast: false, payload: TDSWords.columns([("A", TDSWords.bytes("23 FFFFFF7F 0904D00034 01 0000"))]) + [0xD1, 1, 0] + [UInt8](repeating: 0, count: 8)
                             + TDSWords.long(0x7FFF_FFFF)))
        _ = try reader.next()
        #expect(throws: DatabaseError.tooLarge) { try reader.next() }
    }

    @Test func packetsAreCutApart() throws {
        var splitter = TDSPacketSplitter()
        let packets = TDSPackets.split([UInt8](0..<100), as: .batch, size: 512) + TDSPackets.split([UInt8](repeating: 7, count: 1009), as: .batch, size: 512)
        #expect(packets.map(\.count) == [108, 512, 512, 9] && packets.map { $0[1] } == [1, 0, 0, 1] && packets.map { $0[6] } == [1, 1, 2, 3])
        var payload: [UInt8] = []
        for byte in packets.joined() {
            splitter.add([byte])
            while let packet = try splitter.next() { payload += packet.payload }
        }
        #expect(payload == [UInt8](0..<100) + [UInt8](repeating: 7, count: 1009))
        splitter.add([4, 1, 0, 7, 0, 0, 0, 0])
        #expect(throws: TDSError.nonsense) { try splitter.next() }
        #expect(TDSPackets.attention == [[6, 1, 0, 8, 0, 0, 1, 0]])
    }

    @Test func theFirstQuestionAndItsAnswer() throws {
        let question = TDSPrelogin.question(.on, instance: "HR")
        #expect(question.starts(with: [0, 0, 26, 0, 6, 1, 0, 32, 0, 1, 2, 0, 33, 0, 3, 3, 0, 36, 0, 4, 4, 0, 40, 0, 1, 0xFF]) && question.count == 41)
        #expect(question[32..<36].elementsEqual([1, 0x48, 0x52, 0]))
        #expect(try TDSPrelogin.answer(TDSPrelogin.table([(0, [16, 0, 0, 0, 0, 0]), (1, [3]), (2, [1])])) == TDSPrelogin.Answer(encryption: .required, isRightInstance: false))
        #expect(try TDSPrelogin.answer(TDSPrelogin.table([(0, [16, 0, 0, 0, 0, 0]), (1, [9])])).encryption == nil)
        for wrong in [[], [0xFF], [0, 0, 6, 0, 6, 0xFF], [1, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], Array("HTTP/1.1 400".utf8)] as [[UInt8]] {
            #expect(throws: TDSError.self) { try TDSPrelogin.answer(wrong) }
        }
    }

    // MARK: Windows accounts

    private static func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

    /// The samples of RFC 1320, and of Microsoft's own description of NTLM.
    @Test func passwordKeys() {
        for (text, digest) in [("", "31d6cfe0d16ae931b73c59d7e0c089c0"), ("abc", "a448017aaf21d8525fc10ae87aa6729d"), ("message digest", "d9130a8164549fe818874806e1c7014b"),
                               ("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789", "043f8582f241db351ce627e153e7f0e4"),
                               (String(repeating: "1234567890", count: 8), "e33b4ddc9c38f2199c3e7b164fcc0536")] {
            #expect(Self.hex(TDSNTLM.md4(Array(text.utf8))) == digest)
        }
        #expect(Self.hex(TDSNTLM.key(user: "User", domain: "Domain", password: "Password")) == "0c868a403bfd7a93a3001ef22ef02e3f")
        #expect(Self.hex(TDSNTLM.hello) == "4e544c4d5353500001000000058208a2000000002800000000000000280000000a0000000000000f")
    }

    /// The same description's sample answer: this server doesn't tell its time, so there's no seal either.
    @Test func theAnswerToAQuestion() throws {
        let facts = TDSWords.short(2) + TDSWords.short(12) + TDSText.utf16("Domain") + TDSWords.short(1) + TDSWords.short(12) + TDSText.utf16("Server") + [0, 0, 0, 0]
        let question = Array("NTLMSSP".utf8) + TDSWords.bytes("00 02000000 0000 0000 38000000 33828AE2 0123456789ABCDEF 0000000000000000") + TDSWords.short(facts.count)
            + TDSWords.short(facts.count) + TDSWords.bytes("38000000 060070170000000F") + facts
        let account = TDSNTLM(user: "User", domain: "Domain", password: "Password", computer: "COMPUTER", random: [UInt8](repeating: 0xAA, count: 8),
                              now: Date(timeIntervalSince1970: -11_644_473_600))
        let answer = try account.answer(to: question)
        #expect(Self.hex(answer[88..<112]) == "86c35097ac9cec102554764a57cccc19aaaaaaaaaaaaaaaa")
        #expect(Self.hex(answer[72..<88]) == String(repeating: "0", count: 32))
        // Its time is 0 in the sample, and no date DogTags takes is that old: the proof is over another time, and no less right.
        #expect(answer[112..<128].count == 16 && Self.hex(answer[136..<144]) == "00803ed5deb19d01")
        for wrong in [[], Array(question.prefix(47)), Array(question.prefix(60)), Array("NTLMSSQ".utf8) + question.dropFirst(7), question.prefix(8) + [1] + question.dropFirst(9)] as [[UInt8]] {
            #expect(throws: TDSError.self) { try account.answer(to: wrong) }
        }
    }

    // MARK: Addresses

    @Test(arguments: [
        ("db.example.com", 1433, "db.example.com", 1433, ""), (" tcp:db.example.com ", 1433, "db.example.com", 1433, ""), ("db.example.com\\HR", 1433, "db.example.com", 1433, "HR"),
        ("db.example.com\\HR", 0, "db.example.com", 1433, "HR"), ("db.example.com\\HR", 50_123, "db.example.com", 50_123, ""), ("db.example.com,1450", 1433, "db.example.com", 1450, ""),
        ("db\\HR, 1450", 1433, "db", 1450, ""), ("[::1]", 1433, "::1", 1433, ""), ("db.example.com", 0, "db.example.com", 1433, ""),
    ])
    func addresses(typed: String, port: Int, host: String, realPort: Int, instance: String) {
        let target = TDSTarget(DatabaseAddress(kind: .sqlServer, host: typed, port: port, database: "", user: "", security: .checked))
        #expect(target.host == host && target.port == realPort && target.instance == instance)
    }

    @Test func accounts() {
        let own = TDSLogin(user: "sa", password: "a"), windows = TDSLogin(user: "PUGS\\ada", password: "a"), here = TDSLogin(user: ".\\ada", password: "a")
        #expect(own.user == "sa" && own.domain == nil && windows.user == "ada" && windows.domain == "PUGS" && here.user == "ada" && here.domain == "")
        // A mark that joins the backslash doesn't hide it.
        #expect(TDSLogin(user: "PUGS\\\u{301}ada", password: "").domain == "PUGS")
    }

    @Test func whatTheBrowserSays() {
        let text = "ServerName;DB1;InstanceName;HR;IsClustered;No;Version;16.0.1000.6;tcp;50123;;ServerName;DB1;InstanceName;PIPES;np;\\\\DB1\\pipe;;"
        let answer = [5] + TDSWords.short(text.utf8.count) + Array(text.utf8)
        let instances = TDSBrowser.instances(answer)
        #expect(instances.map(\.name) == ["HR", "PIPES"] && instances.map(\.port) == [50_123, nil])
        #expect(TDSBrowser.instances(Array(answer.dropLast())).isEmpty && TDSBrowser.instances([5]).isEmpty)
        let odd = "InstanceName;;;;tcp;99999;InstanceName"
        #expect(TDSBrowser.instances([5] + TDSWords.short(odd.utf8.count) + Array(odd.utf8)).allSatisfy { $0.port == nil })
    }

    /// What's told of an error never has a value out of somebody's record in it.
    @Test func errorsKeepValuesToThemselves() {
        let secret = TDSRefusal(message: TDSServerMessage(number: 245, isError: true, text: "Conversion failed when converting the varchar value 'Ada' to data type int."))
        #expect(!(secret.error.errorDescription ?? "Ada").contains("Ada"))
        // These have it in other places than after "value", as a real server said them.
        for (number, text) in [(506, "The invalid escape character \"Ada\" was specified in a LIKE predicate."), (9818, "The culture parameter 'Ada' provided in the function call is not supported."),
                               (6522, "A .NET Framework error occurred during execution of user-defined routine or aggregate \"geography\": \nSystem.FormatException: 24114: The label Ada in the input well-known text (WKT) is not valid."),
                               (9820, "The time zone parameter 'Ada' provided to AT TIME ZONE clause is invalid."), (13609, "JSON text is not properly formatted. Unexpected character 'A' is found at position 0.")] {
            #expect(TDSRefusal(message: TDSServerMessage(number: number, isError: true, text: text)).error == secret.error, "\(number)")
        }
        let plain = TDSRefusal(message: TDSServerMessage(number: 208, isError: true, text: "Invalid object name 'staff'."))
        #expect(plain.error == .refused("Invalid object name 'staff'."))
    }
}
