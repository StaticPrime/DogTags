import Foundation
import Testing
@testable import DogTagsKit

/// Text files from older apps: which encoding they're taken for, and choosing another.
struct TableEncodingTests {
    /// Invented people, as an older app on Windows (or a Mac) in their country saves them.
    private static let lists: [(encoding: TableEncoding, names: [String])] = [
        (.centralEuropeanWindows, ["Agnieszka Zielińska", "Paweł Wójcik", "Łukasz Dąbrowski", "Małgorzata Król", "Święta Różańska"]),
        (.centralEuropeanWindows, ["Jiří Dvořák", "Zdeněk Černý", "Kateřina Němcová", "Lukáš Růžička", "Eliška Šťastná"]),
        (.centralEuropeanWindows, ["Gergely Szűts", "Győző Kővári", "Csaba Tőkés", "Ágnes Körösi", "Zsófia Fűzfa"]),
        (.centralEuropeanWindows, ["Željko Matošević", "Ivančica Đukić", "Krešimir Šoštarić", "Vesna Čolić", "Goran Žeravić"]),
        (.cyrillicWindows, ["Иван Петров", "Ольга Смирнова", "Сергей Кузнецов", "Анна Щербакова", "Пётр Ёлкин"]),
        (.cyrillicWindows, ["Олена Коваленко", "Їжак Андрій", "Євген Шевчук", "Наталія Бондар", "Юрій Ґава"]),
        (.greekWindows, ["Γιώργος Παπαδόπουλος", "Μαρία Οικονόμου", "Νίκος Γεωργίου", "Ελένη Αγγέλου", "Κώστας Ιωάννου"]),
        (.turkishWindows, ["Ayşe Yılmaz", "Mehmet Çağlar", "Gülşen Işık", "Oğuzhan Taşkın", "Tuğba Güneşli"]),
        (.japanese, ["髙橋 一郎", "鈴木 花子", "山﨑 ひかり", "タナカ ケンジ", "渡辺 さくら"]),
        (.korean, ["김민준", "이서연", "박지훈", "최수빈", "정하은"]),
        (.simplifiedChinese, ["王小明", "李娜", "张伟强", "刘洋", "陈静怡"]),
        (.traditionalChinese, ["陳大文", "林美玲", "黃志豪", "張雅婷", "劉建國"]),
        (.westernWindows, ["Zoë Núñez", "Jürgen Größe", "Søren Kjærgaard", "François Léger", "Conceição Simões"]),
        (.westernMac, ["Zoë Núñez", "Jürgen Größe", "Søren Kjærgaard", "François Léger", "Conceição Simões"])
    ]

    private static func file(_ names: [String], _ encoding: TableEncoding) throws -> Data {
        let text = "Name,ID\r\n" + names.enumerated().map { "\($0.element),\($0.offset + 1)\r\n" }.joined()
        return try #require(text.data(using: encoding.foundation), "\(encoding)")
    }

    private static func names(in data: Data, as encoding: TableEncoding? = nil) throws -> [String] {
        try TableFile.read(data, format: .csv, encoding: encoding)[0].texts.dropFirst().map { $0.first ?? "" }
    }

    // MARK: Working it out

    @Test(arguments: lists.indices) func olderFilesAreReadAsWritten(_ index: Int) throws {
        let (encoding, names) = Self.lists[index]
        let data = try Self.file(names, encoding)
        #expect(TableFile.detectedEncoding(of: data) == encoding)
        #expect(try Self.names(in: data) == names)
        // Lines can end the old Mac's way too.
        let returns = Data(data.filter { $0 != UInt8(ascii: "\n") })
        #expect(try Self.names(in: returns) == names)
    }

    @Test func unicodeIsRecognized() throws {
        let names = Self.lists.flatMap(\.names), text = "Name\n" + names.joined(separator: "\n")
        for (data, encoding) in [(Data(text.utf8), TableEncoding.utf8), (Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8), .utf8),
                                 (try #require(text.data(using: .utf16)), .utf16), (Data(), .utf8), (Data("Ana,1".utf8), .utf8)] {
            #expect(TableFile.detectedEncoding(of: data) == encoding)
        }
        #expect(try Self.names(in: Data(text.utf8)) == names)
    }

    /// Accents side by side, no-break spaces, dashes and rows of marks aren't another alphabet.
    @Test(arguments: [
        ("Þórður Eþíóp", .westernWindows), ("« à »", .westernWindows), ("Mac\u{A0}mini\u{A0}(2)", .westernWindows),
        ("“¿Qué?” – ¡Olé!", .westernWindows), ("Maçã – Pão", .westernWindows), ("Ærøskøbing", .westernWindows),
        ("••••••", .westernMac), ("Maçã – Pão", .westernMac), ("Ærøskøbing", .westernMac)
    ] as [(String, TableEncoding)])
    func westernFilesStayWestern(_ text: String, encoding: TableEncoding) throws {
        let data = try Self.file([text], encoding)
        #expect(TableFile.detectedEncoding(of: data) == encoding)
        #expect(try Self.names(in: data) == [text])
    }

    @Test func filesThatArentTextHaveNoEncoding() throws {
        let workbook = try TableFile.write(DataTable(rows: [[TableCell("Ana")]]), format: .xlsx)
        #expect(TableFile.detectedEncoding(of: workbook) == nil)
        #expect(TableFile.detectedEncoding(of: Data([0xFF, 0xFE, 0, 0])) == nil)
    }

    /// A name cut in half by an old database, as many of them do at a fixed number of bytes.
    @Test(arguments: [TableEncoding.japanese, .korean, .simplifiedChinese, .traditionalChinese])
    func halfACharacterDoesntSpoilTheRest(_ encoding: TableEncoding) throws {
        let names = try #require(Self.lists.first { $0.encoding == encoding }).names
        let half = try #require(names[1].data(using: encoding.foundation)).dropLast()
        let data = try Self.file(names, encoding) + half + Data(",6\r\nAna,7\r\n".utf8)
        for chosen in [nil, encoding] {
            let rows = try TableFile.read(data, format: .csv, encoding: chosen)[0].texts
            #expect(rows.dropFirst().prefix(5).map(\.[0]) == names)
            #expect(rows.count == 8)
            #expect(rows[6][0].hasSuffix("\u{FFFD}"))
            #expect(rows[6][1] == "6")
            #expect(rows[7] == ["Ana", "7"])
        }
    }

    // MARK: Choosing it

    @Test(arguments: lists.indices) func aChosenEncodingIsUsed(_ index: Int) throws {
        let (encoding, names) = Self.lists[index]
        // One name alone can be too little to go by.
        for name in names { #expect(try Self.names(in: try Self.file([name], encoding), as: encoding) == [name]) }
    }

    @Test func theOnesOnlyChosenAreReadToo() throws {
        let lists: [(TableEncoding, [String])] = [
            (.balticWindows, ["Žydrūnas Šimkus", "Jānis Bērziņš"]), (.hebrewWindows, ["דוד לוי"]),
            (.arabicWindows, ["محمد علي"]), (.thai, ["สมชาย ใจดี"])
        ]
        for (encoding, names) in lists {
            #expect(try Self.names(in: try Self.file(names, encoding), as: encoding) == names, "\(encoding)")
        }
    }

    /// Whatever is chosen for whatever file, there's a table to show.
    @Test func aWrongChoiceIsNeverAnError() throws {
        let everyByte = Data((1...0xFF).map { UInt8($0) } + (1...0xFF).reversed().map { UInt8($0) })
        for encoding in TableEncoding.allCases {
            for (kind, names) in Self.lists {
                #expect(!(try TableFile.read(try Self.file(names, kind), format: .csv, encoding: encoding)).isEmpty)
            }
            #expect(!(try TableFile.read(everyByte, format: .tsv, encoding: encoding)).isEmpty)
            #expect(try TableFile.read(Data(), format: .csv, encoding: encoding)[0].rows.isEmpty)
        }
        let polish = try Self.file(["Paweł"], .centralEuropeanWindows)
        #expect(try Self.names(in: polish, as: .westernWindows) == ["Pawe³"])
        #expect(try Self.names(in: polish, as: .utf8) == ["Pawe\u{FFFD}"])
        #expect(throws: TableFileError.unreadable(.csv)) {
            try TableFile.read(Data([0x50, 0x4B, 3, 4, 0, 0]), format: .csv, encoding: .japanese)
        }
    }

    @Test func aMarkIsNeverPartOfTheText() throws {
        #expect(try TableFile.read(Data([0xEF, 0xBB, 0xBF, 0x41]), format: .csv, encoding: .utf8)[0].texts == [["A"]])
        for bytes in [[0xFF, 0xFE, 0x41, 0], [0xFE, 0xFF, 0, 0x41], [0x41, 0, 0x42, 0]] as [[UInt8]] {
            #expect(try TableFile.read(Data(bytes), format: .csv, encoding: .utf16)[0].texts == [[bytes[0] == 0x41 ? "AB" : "A"]])
        }
    }

    @Test func spreadsheetsNeedNone() throws {
        let table = DataTable(rows: [[TableCell("Paweł")]])
        for format in [TableFormat.xlsx, .ods] {
            #expect(try TableFile.read(try TableFile.write(table, format: format), format: format, encoding: .greekWindows)[0].texts == [["Paweł"]])
        }
    }

    @Test func titlesTellThemApart() {
        #expect(Set(TableEncoding.allCases.map(\.title)).count == TableEncoding.allCases.count)
    }

    // MARK: Linked files

    @Test func aLinkedFileKeepsItsEncoding() throws {
        var source = LinkedSource(fileName: "Staff.csv", encoding: .centralEuropeanWindows, options: ImportOptions(columns: []))
        let data = try JSONEncoder().encode(source)
        #expect(try JSONDecoder().decode(LinkedSource.self, from: data) == source)
        // One from a newer version, or none at all, is worked out.
        let newer = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "centralEuropeanWindows", with: "klingon")
        source.encoding = nil
        #expect(try JSONDecoder().decode(LinkedSource.self, from: Data(newer.utf8)) == source)
        #expect(try JSONDecoder().decode(LinkedSource.self, from: try JSONEncoder().encode(source)) == source)
    }

    // MARK: Speed

    @Test func largeFilesAreQuick() throws {
        // Nothing but the first bytes of characters, on lines of their own and on one line: the most work there is.
        let lines = Data(repeatElement([0x81, 0x0A], count: 500_000).joined()), line = Data(repeatElement(0x81, count: 1_000_000))
        let clock = ContinuousClock()
        for encoding in [TableEncoding.japanese, .korean, .simplifiedChinese, .traditionalChinese] {
            #expect(clock.measure { _ = TableTextEncoding.decode(lines, as: encoding) } < .seconds(5))
            #expect(clock.measure { _ = TableTextEncoding.decode(line, as: encoding) } < .seconds(5))
        }
        #expect(clock.measure { _ = TableTextEncoding.detect(lines) } < .seconds(5))
        #expect(clock.measure { _ = TableTextEncoding.detect(line) } < .seconds(5))
    }
}
