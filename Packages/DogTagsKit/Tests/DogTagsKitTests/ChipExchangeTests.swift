import Foundation
import Testing
@testable import DogTagsKit

/// The same talk with a card by two programs that share nothing: DogTags, and libfreefare (LGPL), whose commands were kept as it said them to
/// the simulated card. It took each answer: it checks them as it does a real card's.
@Suite struct ChipExchangeTests {
    /// What was told and answered, from making an application to a wrong key. Whoever signs in makes up `made(1)`, `made(2)` and so on.
    private static let exchanges: [(told: String, answer: String)] = [
        ("90CA0000050018F50B8300", "9100"),
        ("905A0000030018F500", "9100"),
        ("90640000010000", "009100"),
        ("90AA0000010000", "690F03155447C04AB2130866266DCECC91AF"),
        ("90AF000020370E7141EFB9114170239934263A3D4B8F9A50A31FB7F96C0F9CFB840B78C91500", "D17EEAED6AE5E2B1B911F2590C3D8F989100"),
        ("90C400002100717375156E2D92266DD3E198BB39BF2DFF7A2C03A6CE34A66B2D4C16D33EE22200", "9100"),
        ("90AA0000010000", "F569E3C6640399EF4D1335B62585615391AF"),
        ("90AF000020734CC2EAB8AAABFFCC45DBDF108DEEAD83A0404721E32938E6B121DA7CD4C71200", "FDA55CFABBE1F343BE373A9BA9D7CD209100"),
        ("90C400002101630ABDB72A848352709720E90B5CCEB73BE4FBFAB99E20A7C6422922CB283D5700", "52F5A44A525DB6DA9100"),
        ("90C400002102F92C52F3287B8CF80F97F9D172C72101863198FF16D2537BF0525C205B7BBBED00", "650773F9EFAE77849100"),
        ("90640000010200", "0100B4A1A0D45DC2859100"),
        ("9045000000", "0B832396567675B45A169100"),
        ("90CD0000070103F02160000000", "09E73A6B763DEBEF9100"),
        ("906F000000", "01B9C5011D7013EB529100"),
        ("90F50000010100", "0003F02160000030842CFBBF82041F9100"),
        ("906E000000", "800F00D1337B80A590A4C49100"),
        ("90AA0000010100", "CC98DF62F61BE869CFCE31F7A0B40D3891AF"),
        ("90AF0000208EE7D10513C4B81FB697C475484659AD343F93E008B7C92FB43BB2DC1AA75F0300", "162895AD515F4070E3919607CE2233C89100"),
        ("903D000027010000001C00000D779FE48D07FC0B368D7CCF98CA0DC9CDFD6BA071D60792E72FADA67817466F00", "5467B916D8645B3D9100"),
        ("90F50000010100", "0003F0216000006336A2AC348635859100"),
        ("903D000017011C00000C00002FF2FA174DC0F187C4932D3876A6B29E00", "B972BE063C3825329100"),
        ("90AA0000010200", "0F7D87855D6AEF8422E75DAD79DA477891AF"),
        ("90AF000020642F6F8CCA562FD06B47FB1DC20BE65A7EFD12F0D01B37D98EF567CFC75340D200", "6F897F2754A4419ED42A4E47657C37779100"),
        ("90F50000010100", "0003F021600000D6620459B6D8DF9E9100"),
        ("90BD000007010000002C000000", "425E0A1FDA28BACEBB0943CDACD89BCA90845FC6DC9696834D017CB40740DF84D7412546B612EF5F8074B02B989412A79100"),
        ("90AA0000010000", "C017BEC4EF827E7EDB7D87292303A74E91AF"),
        ("90AF0000205FD998CF754D0172C4C2ADA794FC6B6F60350FEFB942278B8ED40A6472FB6D8800", "E23ECCE7EB812D1CBB1317FE7F5E2A289100"),
        ("90C400002102826F69220209311597DB2D34E7188457BEDAB671C28AEF12862454518FB5672200", "911E"),
        ("90AA0000010000", "4E88BB4544FDD952D0AD2D605665374091AF"),
        ("90AF000020D5C346ACD6B8DE5D46C834A7D1F58C3A90DFD51D05AEA81C92DCF9DE851264C500", "1CDCE855165945F69F978A3EDFCF22B19100"),
        ("90CD0000070203F0E120000000", "FAE03C8020D0109F9100"),
        ("90AA0000010100", "556E3A993A37C2B24D36183E838232F291AF"),
        ("90AF000020BB979A1E940A0664B30D2C722136FB1C2B241D9E251699B2E4F94E16EFC7A02500", "026CD475739DCB8C5C54B760A6286FDB9100"),
        ("90F50000010200", "0003F0E120000092ED5D8A08A410AC9100"),
        ("903D000027020000001000008086EDA5D0571A7BF7052FFBFAAB0BC64FE2F74A20516A6BE24BCB02EBB0654000", "329BFF24E1CDEC4C9100"),
        ("90F50000010200", "0003F0E12000002F4BA0ADA888B42F9100"),
        ("90BD0000070200000010000000", "4142434445464748494A4B4C4D4E4F50785DACF978174A739100"),
        ("90AA0000010000", "5B28F7A3EFAD139D1119910477C8FCE391AF"),
        ("90AF000020C4BD26457E1AC5AB5EAF8ABFFFEFED37BA369AF8F0FB47420659D064B613447100", "00583D3B4460F897F83AB983AA6669C59100"),
        ("90DF0000010100", "C4D61830CD7AAB5A9100"),
        ("906F000000", "02EDA9F97A69CA8D259100"),
        ("90AA0000010100", "0AA69E195EEE0518FDC58094CD05AEE591AF"),
        ("90AF0000204A4BE9255DDE0F409ED1CBBEDAEFCB9D7880A1942F21BFA308221D6C535E614700", "91AE")
    ]

    private static func made(_ turn: Int) -> [UInt8] { (0..<16).map { UInt8(truncatingIfNeeded: turn * 16 + $0 * 7 + 3) } }
    private static func key(_ first: UInt8) -> [UInt8] { Array(first...first + 15) }
    private static func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02X", $0) }.joined() }

    private final class Turns: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> [UInt8] { lock.withLock { count += 1; return ChipExchangeTests.made(count) } }
    }

    /// The card that isn't there answers another program as it did when that one was content with it.
    @Test func theSimulatedCardAnswersAnotherProgram() {
        var card = SimulatedDESFire(.ev2, number: ChipSamples.number)
        for (index, (told, answer)) in Self.exchanges.enumerated() { #expect(Self.hex(card.answer(ChipCipherTests.bytes(told))) == answer, "\(index)") }
        #expect(card.applications[0xF51800]?.keys == [.init(Data(Self.key(0x10))), .init(Data(Self.key(0x20))), .init(Data(Self.key(0x30)))])
    }

    /// DogTags says the same, byte by byte, for the same work.
    @Test func dogTagsSaysWhatAnotherProgramDoes() async throws {
        let chip = WatchedChip(SimulatedChip(SimulatedDESFire(.ev2, number: ChipSamples.number))), turns = Turns()
        var card = DESFireCard(ChipSession(chip))
        card.random = { turns.next() }
        let new = ChipFilePlan.factoryKey, master = Self.key(0x10), writer = Self.key(0x20), reader = Self.key(0x30), words = (0..<40).map { UInt8(0x41 + $0 % 26) }
        _ = try await card.ask(.makeApplication, [0x00, 0x18, 0xF5, 0x0B, 0x83])
        #expect(try await card.select(0xF51800))
        #expect(try await card.ask(.keyVersion, [0]) == [0])
        #expect(try await card.signIn(0, with: new))
        try await card.changeKey(0, from: new, to: master, isSignedIn: true)
        #expect(try await card.signIn(0, with: master))
        try await card.changeKey(1, from: new, to: writer, isSignedIn: false)
        try await card.changeKey(2, from: new, to: reader, isSignedIn: false)
        #expect(try await card.ask(.keyVersion, [2]) == [1])
        #expect(try await card.ask(.settings) == [0x0B, 0x83])
        _ = try await card.ask(.makeFile, [1, 3, 0xF0, 0x21, 96, 0, 0])
        #expect(try await card.ask(.files) == [1])
        #expect(try await card.ask(.fileSettings, [1]) == [0, 3, 0xF0, 0x21, 96, 0, 0])
        #expect(try await card.ask(.room) == [0x80, 0x0F, 0])
        #expect(try await card.signIn(1, with: writer))
        try await card.write(Array(words[..<28]), to: 1, at: 0)
        _ = try await card.ask(.fileSettings, [1])
        try await card.write(Array(words[28...]), to: 1, at: 28)
        #expect(try await card.signIn(2, with: reader))
        _ = try await card.ask(.fileSettings, [1])
        #expect(try await card.read(0..<44, of: 1, isOpen: false) == words + [0, 0, 0, 0])
        // From a key it doesn't have.
        #expect(try await card.signIn(0, with: master))
        await #expect(throws: ChipError.refused(DESFireCard.Refusal.badCheck)) { try await card.changeKey(2, from: writer, to: writer, isSignedIn: false) }
        // One that anybody may read is read in plain by whoever has another key.
        #expect(try await card.signIn(0, with: master))
        _ = try await card.ask(.makeFile, [2, 3, 0xF0, 0xE1, 32, 0, 0])
        #expect(try await card.signIn(1, with: writer))
        _ = try await card.ask(.fileSettings, [2])
        try await card.write(Array(words[..<16]), to: 2, at: 0)
        _ = try await card.ask(.fileSettings, [2])
        #expect(try await card.read(0..<16, of: 2, isOpen: true) == Array(words[..<16]))
        #expect(try await card.signIn(0, with: master))
        _ = try await card.ask(.deleteFile, [1])
        #expect(try await card.ask(.files) == [2])
        #expect(try await card.signIn(1, with: reader) == false)
        #expect(await chip.commands.map { Self.hex($0) } == Self.exchanges.map(\.told))
    }
}
