import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct PrinterDescriptionTests {
    @Test func readsADriver() throws {
        let driver = try PrinterSamples.description()
        #expect(driver.manufacturer == "Acme")
        #expect(driver.modelName == "Acme Badger 5")
        #expect(driver.nickName == "Acme Badger 5 Card Printer, 2.10")
        #expect(driver.version == "2.10.4")
        #expect(driver.deviceID == ["MFG": "Acme", "MDL": "Badger 5", "CMD": "RAW,ACL", "CLS": "PRINTER"])
        #expect(driver.isColor && !driver.isAirPrint && !driver.isScannerOnly)
        #expect(driver.defaultResolution == "300dpi")
        #expect(driver.programs == ["rastertobadger", "commandtobadger"])
        #expect(driver.files == ["/Library/Printers/Acme/fine.icm", "/Library/Printers/Acme/plain.icm", "/Library/Printers/Acme/Badger Panel.plugin"])
        #expect(driver.colorProfiles == ["/Library/Printers/Acme/fine.icm", "/Library/Printers/Acme/plain.icm"])

        // The size option is there too, but not PageRegion, its double.
        #expect(driver.options.map(\.keyword) == ["PageSize", "BadgeRibbon", "BadgeCoat"])
        let ribbon = try #require(driver.option("BadgeRibbon"))
        #expect(ribbon.title == "Ribbon" && ribbon.group == "Badge Printing" && ribbon.kind == .pickOne && ribbon.defaultChoice == "YMCKO")
        #expect(ribbon.choices == [.init(id: "None", title: "No Ribbon"), .init(id: "YMCKO", title: "Color Ribbon"), .init(id: "KO", title: "Black Ribbon")])
        #expect(driver.option("BadgeCoat")?.kind == .boolean)
        #expect(driver.option("PageSize")?.group == nil)
    }

    @Test func readsPapers() throws {
        let driver = try PrinterSamples.description()
        #expect(driver.defaultPaper == "CR80")
        #expect(driver.papers.map(\.id) == ["CR80", "CR79"] && driver.papers.map(\.title) == ["Standard Card", "Smaller Card"])
        #expect(driver.papers[0].size == CGSize(width: 153, height: 243))
        #expect(driver.papers[0].printable == CGRect(x: 0, y: 0, width: 153, height: 243))
        // With no area of its own, a paper has the printer's margins.
        #expect(driver.papers[1].printable == CGRect(x: 3, y: 3, width: 142, height: 232))
    }

    @Test func papersKeepWhatMakesSense() throws {
        let driver = try PrinterSamples.description(lines: """
            *OpenUI *PageSize: PickOne
            *DefaultPageSize: Custom.10x10
            *PageSize A: ""
            *PageSize B: ""
            *PageSize C: ""
            *PageSize D: ""
            *PageSize E: ""
            *PageSize F: ""
            *CloseUI: *PageSize
            *PaperDimension A: "100 200"
            *ImageableArea A: "-5 -5 500 500"
            *PaperDimension B: "nan inf"
            *PaperDimension C: "0 100"
            *PaperDimension D: "1e300 100"
            *PaperDimension E: 100.5 200.25
            *ImageableArea E: "50 50 10 10"
            *PaperDimension G: "10 10"
            """)
        #expect(driver.papers.map(\.id) == ["A", "E"])
        #expect(driver.papers[0].printable == CGRect(x: 0, y: 0, width: 100, height: 200))
        #expect(driver.papers[1].printable == CGRect(x: 0, y: 0, width: 100.5, height: 200.25))
        #expect(driver.defaultPaper == nil)
    }

    // MARK: Syntax

    @Test(arguments: ["\n", "\r\n", "\r"]) func anyLineEnding(_ ending: String) throws {
        let text = PrinterSamples.ppd.replacingOccurrences(of: "\n", with: ending)
        #expect(try PrinterSamples.description(text) == PrinterSamples.description())
    }

    @Test func tabsAndSpacesAndMissingStars() throws {
        let driver = try PrinterSamples.description(lines: "*OpenUI\t*Feed / Card Feed :\tPickOne\t", "*DefaultFeed:\tAuto/By itself ", "*Feed\t Auto / By itself\t: \"\"",
                                                    "*Feed Hand:\"\"", "*CloseUI:*Feed", "*OpenUI Speed/Speed: PickOne", "*Speed Slow/Slow: \"\"")
        #expect(driver.options == [
            .init(keyword: "Feed", title: "Card Feed", defaultChoice: "Auto", choices: [.init(id: "Auto", title: "By itself"), .init(id: "Hand", title: "Hand")]),
            .init(keyword: "Speed", title: "Speed", choices: [.init(id: "Slow", title: "Slow")]),
        ])
    }

    @Test func groupsAndKinds() throws {
        let driver = try PrinterSamples.description(lines: """
            *OpenGroup: InstallableOptions/Options Installed
            *OpenUI *Flipper/Flipper: Boolean
            *DefaultFlipper: false
            *Flipper True/Installed: ""
            *Flipper False/Not Installed: ""
            *CloseUI: *Flipper
            *OpenSubGroup: More/More of Them
            *JCLOpenUI *JCLMode/Mode: PickMany
            *DefaultJCLMode: Unknown
            *JCLMode One/One: "@PJL SET MODE=1<0A>"
            *JCLCloseUI: *JCLMode
            *CloseSubGroup: More
            *OpenUI *After/After: Whatever
            *After One/One: ""
            *CloseUI: *After
            *CloseGroup: InstallableOptions
            *OpenUI *Last/Last: PickOne
            *Last One/One: ""
            *OpenUI *Empty/Nothing to Choose: PickOne
            *CloseUI: *Empty
            """)
        #expect(driver.options.map(\.keyword) == ["Flipper", "JCLMode", "After", "Last"])
        #expect(driver.options.map(\.group) == ["Options Installed", "More of Them", "Options Installed", nil])
        #expect(driver.options.map(\.kind) == [.boolean, .pickMany, .pickOne, .pickOne])
        #expect(driver.options.map(\.defaultChoice) == ["False", nil, nil, nil])
    }

    @Test func otherLanguagesAndRepeatsAreSkipped() throws {
        let driver = try PrinterSamples.description(lines: """
            *OpenUI *Coat/Coat: PickOne
            *Coat On/On: ""
            *fr.Coat On/Oui: ""
            *zh_TW.Coat On/<E9968B>: ""
            *Coat On/Again: ""
            *CloseUI: *Coat
            *fr.Translation Coat/Vernis: ""
            *OpenUI *Coat/Coat Again: PickOne
            *Coat Off/Off: ""
            *CloseUI: *Coat
            *?Coat: "query code
            *Coat Hidden/Hidden: nothing
            = flush"
            *End
            """)
        #expect(driver.options.count == 1)
        #expect(driver.options[0].title == "Coat" && driver.options[0].choices.map(\.title) == ["On", "Off"])
    }

    @Test func wordsInOtherAlphabets() throws {
        func title(_ encoding: String, _ bytes: [UInt8]) throws -> String? {
            var data = Data("*PPD-Adobe: \"4.3\"\n*LanguageEncoding: \(encoding)\n*OpenUI *A/".utf8)
            data += bytes
            data += Data(": PickOne\n*A B/B: \"\"\n".utf8)
            return try PrinterDescription(ppd: data).options.first?.title
        }
        #expect(try title("ISOLatin1", Array("Caf<E9>".utf8)) == "Café")
        #expect(try title("UTF-8", Array("Caf<C3A9> <e5 b1 b1>".utf8)) == "Café 山")
        #expect(try title("ISOLatin1", [0x43, 0xE9]) == "Cé")
        #expect(try title("MacStandard", [0x43, 0x8E]) == "Cé")
        #expect(try title("WindowsANSI", [0x93, 0x41, 0x94]) == "“A”")
        #expect(try title("ISOLatin2", [0xB1]) == "ą")
        #expect(try title("ISOLatin5", [0xFE]) == "ş")
        #expect(try title("JIS83-RKSJ", [0x8E, 0x52]) == "山")
        // UTF-8 in a file that says it's something else, and damage in one that says it's UTF-8.
        #expect(try title("ISOLatin1", Array("Café".utf8)) == "Café")
        #expect(try title("UTF-8", [0x43, 0xE9]) == "Cé")
        #expect(try title("Klingon", [0x43, 0x81]) == "C" || title("Klingon", [0x43, 0x81])?.hasPrefix("C") == true)
        // Angle brackets that aren't hexadecimal.
        for plain in ["Card <2x3>", "Card <10>", "A < B", "<C3A", "<>", "<C3A>"] { #expect(try title("UTF-8", Array(plain.utf8)) == plain) }
        // Nothing that hides or turns text around reaches the screen.
        #expect(try title("UTF-8", Array("A\u{202E}B".utf8)) == "A B")
    }

    @Test func programs() throws {
        func programs(_ lines: String...) throws -> [String] { try PrinterSamples.description(lines: lines.joined(separator: "\n")).programs }
        #expect(try programs("*cupsFilter: \"image/urf 10 -\"") == [])
        #expect(try programs("*cupsFilter: \"application/vnd.cups-raster 0 /Library/Printers/My Maker/raster to it\"") == ["/Library/Printers/My Maker/raster to it"])
        #expect(try programs("*cupsFilter: \"odd filter\"", "*cupsFilter: \"\"", "*cupsFilter: \"\"") == ["filter"])
        // The newer kind of line replaces the older, for a driver that has both.
        #expect(try programs("*cupsFilter: \"image/urf 10 old\"", "*cupsFilter2: \"image/urf image/x 10 new\"", "*cupsFilter2: \"image/jpeg image/jpeg 0 maxsize(16777216) -\"",
                             "*cupsFilter2: \"a/b c/d 5 maxsize( 99 ) /usr/x y\"", "*cupsFilter2: \"image/png image/x 10 new\"") == ["new", "/usr/x y"])
        #expect(try programs("*cupsFilter: \"a/b 0 old\"", "*cupsFilter2: \"a/b c/d 0 -\"") == [])
    }

    @Test func flagsAndNames() throws {
        let driver = try PrinterSamples.description(lines: "*APAirPrint: True", "*APScannerOnly: True", "*ColorDevice: False", "*Product: (Acme One)", "*Product: (Acme Two)",
                                                    "*1284DeviceID: \"MFG:Acme;MDL:;junk;:x;MFG:Other;\"", "*cupsICCProfile A..: \"mine.icc\"", "*DefaultResolution: Unknown")
        #expect(driver.isAirPrint && driver.isScannerOnly && !driver.isColor)
        #expect(driver.modelName == "Acme One" && driver.nickName.isEmpty && driver.manufacturer == "Acme")
        #expect(driver.deviceID == ["MFG": "Acme"])
        #expect(driver.files == ["/usr/share/cups/profiles/mine.icc"])
        #expect(driver.defaultResolution == nil && driver.papers.isEmpty)
    }

    // MARK: Conflicts

    @Test func conflicts() throws {
        let driver = try PrinterSamples.description()
        // Three ways to write the first, two to write the second.
        #expect(driver.conflicts.count == 2)
        #expect(driver.conflicts[0] == .init([.init(keyword: "BadgeRibbon", choice: "None"), .init(keyword: "BadgeCoat", choice: "True")]))
        #expect(driver.conflicts[1] == .init([.init(keyword: "PageSize", choice: "CR79"), .init(keyword: "BadgeCoat", choice: nil)]))
        #expect(driver.conflicts(in: [:]).isEmpty)
        // The coat is on unless it's turned off.
        #expect(driver.conflicts(in: ["BadgeRibbon": "None"]) == [driver.conflicts[0]])
        #expect(driver.conflicts(in: ["BadgeRibbon": "None", "BadgeCoat": "False"]).isEmpty)
        #expect(driver.conflicts(in: ["PageSize": "CR79"]) == [driver.conflicts[1]])
        #expect(driver.conflicts(in: ["PageSize": "CR79", "BadgeCoat": "False"]).isEmpty)
        #expect(driver.conflicts(in: ["PageSize": "CR79", "BadgeRibbon": "None"]).count == 2)
    }

    @Test func conflictsBuiltByHandAreGivenOnce() {
        var driver = PrinterDescription()
        driver.options = [.init(keyword: "A", title: "A", defaultChoice: "1", choices: []), .init(keyword: "B", title: "B", choices: [])]
        let one = PrinterDescription.Conflict([.init(keyword: "A", choice: "1"), .init(keyword: "B", choice: "2")])
        let turned = PrinterDescription.Conflict([.init(keyword: "B", choice: "2"), .init(keyword: "A", choice: nil)])
        driver.conflicts = [one, turned, one, .init([])]
        #expect(driver.conflicts(in: ["B": "2"]) == [one])
        #expect(driver.conflicts(in: [:]).isEmpty)
        #expect(driver.conflicts(in: ["B": "2", "A": "0"]) == [turned])
        #expect(driver.conflicts(in: ["B": "2", "A": "Off"]).isEmpty)
    }

    @Test func otherKindsOfConflict() throws {
        let driver = try PrinterSamples.description(lines: """
            *OpenUI *PageSize/Size: PickOne
            *DefaultPageSize: A
            *PageSize A: ""
            *CloseUI: *PageSize
            *cupsUIConstraints three: "*PageSize A
              *Tray Two *Coat"
            *NonUIConstraints: *CustomPageSize True *Tray Two
            *NonUIConstraints: *Tray Two *CustomPageSize True
            *UIConstraints: *Tray
            *UIConstraints: nothing here
            *UIConstraints: *PageSize A *PageRegion A
            """)
        #expect(driver.conflicts == [
            .init([.init(keyword: "PageSize", choice: "A"), .init(keyword: "Tray", choice: "Two"), .init(keyword: "Coat", choice: nil)]),
            .init([.init(keyword: "PageSize", choice: "Custom"), .init(keyword: "Tray", choice: "Two")]),
        ])
        #expect(driver.conflicts(in: ["Tray": "Two"]).isEmpty)
        #expect(driver.conflicts(in: ["Tray": "Two", "Coat": "On"]).count == 1)
        #expect(driver.conflicts(in: ["Tray": "Two", "PageSize": "Custom.153x243"]) == [driver.conflicts[1]])
    }

    // MARK: Damage

    @Test func aQuoteLeftOpenCostsItsOwnLine() throws {
        let whole = try PrinterSamples.description()
        let first = PrinterSamples.ppd.replacingOccurrences(of: "*BadgeRibbon YMCKO/Color Ribbon: \"\"", with: "*BadgeRibbon YMCKO/Color Ribbon: \"")
        #expect(try PrinterSamples.description(first).options == whole.options)
        let last = PrinterSamples.ppd.replacingOccurrences(of: "*BadgeCoat False/Off: \"\"", with: "*BadgeCoat False/Off: \"")
        #expect(try PrinterSamples.description(last) == whole)
    }

    @Test func whatIsAndIsNotADescription() throws {
        for text in ["", "\n", "hello", "%!PS-Adobe-3.0\n", "PPD-Adobe", "{}", " *PPD-Adobe: \"4.3\"", String(repeating: "\n", count: 2_000) + "*PPD-Adobe: \"4.3\""] {
            #expect(throws: PrinterDescriptionError.notADescription) { try PrinterSamples.description(text) }
        }
        for text in ["*PPD-Adobe: \"4.3\"", "\u{FEFF}*PPD-Adobe: \"4.3\"", "\r\n*% Hello\r\n*PPD-Adobe: \"4.3\"\r\n", "*PPD-Adobe"] {
            #expect(try PrinterSamples.description(text) == PrinterDescription())
        }
        var large = Data(PrinterSamples.ppd.utf8)
        large += Data(repeating: 0x0A, count: PrinterDescription.sizeLimit - large.count)
        #expect(try PrinterDescription(ppd: large) == PrinterSamples.description())
        large.append(0x0A)
        #expect(throws: PrinterDescriptionError.tooLarge) { try PrinterDescription(ppd: large) }
        // A part of a larger piece of data starts somewhere else than 0.
        #expect(try PrinterDescription(ppd: (Data("xyz".utf8) + Data(PrinterSamples.ppd.utf8)).dropFirst(3)) == PrinterSamples.description())
    }

    @Test func compressedDescriptions() throws {
        let plain = Data(PrinterSamples.ppd.utf8)
        func gzip(size: Int? = nil, flags: UInt8 = 0, extra: [UInt8] = []) -> Data {
            var data = Data([0x1F, 0x8B, 8, flags, 0, 0, 0, 0, 0, 3]) + Data(extra)
            data += ZipDeflate.compress(plain) ?? Data()
            for value in [ZipCRC32.checksum(plain), UInt32(size ?? plain.count)] { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
            return data
        }
        #expect(try PrinterDescription(ppd: gzip()) == PrinterSamples.description())
        #expect(try PrinterDescription(ppd: gzip(flags: 8, extra: Array("badger.ppd\0".utf8))) == PrinterSamples.description())
        #expect(try PrinterDescription(ppd: gzip(flags: 4 | 16 | 2, extra: [2, 0, 9, 9, 0x41, 0, 1, 1])) == PrinterSamples.description())
        #expect(throws: PrinterDescriptionError.tooLarge) { try PrinterDescription(ppd: gzip(size: 1 << 30)) }
        #expect(throws: PrinterDescriptionError.notADescription) { try PrinterDescription(ppd: gzip(size: 12)) }
        let whole = gzip()
        for length in stride(from: 0, to: whole.count, by: 7) { #expect(throws: PrinterDescriptionError.self) { try PrinterDescription(ppd: whole.prefix(length)) } }
    }

    @Test func countsAreCapped() throws {
        var text = "*PPD-Adobe: \"4.3\"\n*OpenUI *Many/Many: PickOne\n"
        for index in 0..<(PrinterDescription.choiceLimit + 10) { text += "*Many C\(index)/C: \"\"\n" }
        text += "*CloseUI: *Many\n"
        for index in 0..<(PrinterDescription.optionLimit + 10) { text += "*OpenUI *O\(index)/O: PickOne\n*O\(index) A/A: \"\"\n*CloseUI: *O\(index)\n*cupsFilter: \"a/b 0 f\(index)\"\n" }
        let driver = try PrinterSamples.description(text)
        #expect(driver.options.count == PrinterDescription.optionLimit)
        #expect(driver.options[0].choices.count == PrinterDescription.choiceLimit)
        #expect(driver.programs.count == PrinterDescription.fileLimit)
        let long = try PrinterSamples.description(lines: "*NickName: \"\(String(repeating: "Badger ", count: 100_000))\"")
        #expect(long.nickName.count <= 200)
    }

    /// Whatever a description says of itself holds together.
    private func expectSound(_ driver: PrinterDescription) {
        #expect(Set(driver.options.map(\.keyword)).count == driver.options.count)
        for option in driver.options {
            #expect(!option.choices.isEmpty && Set(option.choices.map(\.id)).count == option.choices.count)
            #expect(option.defaultChoice.map(option.offers) ?? true)
        }
        #expect(driver.defaultPaper.map { paper in driver.option("PageSize")?.offers(paper) ?? false } ?? true)
        for paper in driver.papers {
            #expect(paper.size.width > 0 && paper.size.width <= 100_000 && paper.size.height > 0 && paper.size.height <= 100_000)
            #expect(CGRect(origin: .zero, size: paper.size).insetBy(dx: -0.001, dy: -0.001).contains(paper.printable) && !paper.printable.isEmpty)
        }
        #expect(driver.conflicts.allSatisfy { $0.choices.count > 1 })
        #expect(Set(driver.colorProfiles).isSubset(of: driver.files))
        _ = driver.conflicts(in: [:])
    }

    @Test(arguments: 0..<8) func damageNeverStopsIt(_ seed: UInt64) {
        var random = SeededRandom(seed)
        let whole = Array(PrinterSamples.ppd.utf8), scraps = ["\"", "*", ":", "/", "\n", "\r", "\0", "<", ">", "<C3", "*End\n", "*OpenUI *", "*CloseUI: *", "*Default", " ", "%", "\u{FF}", "99999999999", "-1e308"]
        for _ in 0..<150 {
            var bytes = whole
            for _ in 0..<Int.random(in: 1...12, using: &random) {
                let place = Int.random(in: 0..<max(bytes.count, 1), using: &random)
                switch Int.random(in: 0..<4, using: &random) {
                case 0: if place < bytes.count { bytes[place] = UInt8.random(in: 0...255, using: &random) }
                case 1: bytes.insert(contentsOf: Array(scraps.randomElement(using: &random)!.utf8), at: min(place, bytes.count))
                case 2: bytes.removeSubrange(place..<min(place + Int.random(in: 1...200, using: &random), bytes.count))
                default: bytes = Array(bytes.prefix(max(place, 20)))
                }
            }
            if let driver = try? PrinterDescription(ppd: Data(bytes)) { expectSound(driver) }
        }
    }

    // MARK: Real ones

    /// Every description on this Mac, on Macs that have some.
    @Test func descriptionsOnThisMac() throws {
        for folder in ["/etc/cups/ppd", "/Library/Printers/PPDs/Contents/Resources",
                       "/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/PrintCore.framework/Versions/A/Resources"] {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where [".ppd", ".gz"].contains(where: file.lowercased().hasSuffix) {
                guard let data = FileManager.default.contents(atPath: folder + "/" + file), data.count <= PrinterDescription.sizeLimit else { continue }
                let driver = try PrinterDescription(ppd: data)
                expectSound(driver)
                #expect(!driver.modelName.isEmpty && !driver.nickName.isEmpty && !driver.manufacturer.isEmpty, "\(file)")
                #expect(driver.isScannerOnly || !driver.options.isEmpty, "\(file)")
                #expect(driver.isScannerOnly || driver.papers.contains { $0.id == driver.defaultPaper }, "\(file)")
            }
        }
    }

    @Test func isQuick() throws {
        // About 1 MB: options with a lot of choices, conflicts and PostScript over many lines.
        var text = "*PPD-Adobe: \"4.3\"\n*LanguageEncoding: ISOLatin1\n"
        for option in 0..<200 {
            text += "*OpenUI *Option\(option)/Option <4E>o \(option): PickOne\n*DefaultOption\(option): Choice5\n"
            for choice in 0..<40 { text += "*Option\(option) Choice\(choice)/Choice Number \(choice): \"<</HWResolution[600 600]\n  /cupsInteger1 \(choice)>>setpagedevice\"\n*End\n" }
            text += "*CloseUI: *Option\(option)\n"
        }
        for index in 0..<4_000 { text += "*UIConstraints: *Option\(index % 200) Choice\(index % 39) *Option\((index * 7 + 1) % 200) Choice\(index % 37)\n" }
        let data = Data(text.utf8)
        #expect(data.count > 900_000)
        var driver = PrinterDescription()
        let reading = try WorkTimer.seconds { driver = try PrinterDescription(ppd: data) }
        #expect(driver.options.count == 200 && driver.conflicts.count > 3_000)
        let chosen = Dictionary(uniqueKeysWithValues: driver.options.map { ($0.keyword, "Choice3") })
        let checking = WorkTimer.seconds { _ = driver.conflicts(in: chosen) }
        #if DEBUG
        #expect(reading < 2 && checking < 0.5)
        #else
        #expect(reading < 0.05 && checking < 0.01)
        #endif
        if ProcessInfo.processInfo.environment["DT_TIMES"] != nil { print("reading \(reading) s, checking \(checking) s, \(data.count) bytes") }
    }

    /// Files made to take long: none may take longer the more there is of the same.
    @Test(arguments: ["*A: \"\n", "\"", "*A: \"\nx\n", "*A B/<0", "<4", "*UIConstraints: *A *B\n", "*UIConstraints: \"*A 1 ", "*A 1 ", "*cupsFilter: \"a/b 0 #\"\n", "*Default#: a\n",
                      "*OpenUI *O#/<41>: PickOne\n*O# a: \"\"\n", "*PaperDimension #: \"1 1\"\n", "*\n", "*A:\n", "\r", " ", "*:", "*1284DeviceID: \"A#:b;", "*OpenGroup: a/b\n*OpenSubGroup: c\n"])
    func hostileFilesAreQuick(_ piece: String) throws {
        let length = 1_000_000
        var text = "*PPD-Adobe: \"4.3\"\n*OpenUI *A: PickOne\n", index = 0
        while text.utf8.count < length {
            text += piece.replacingOccurrences(of: "#", with: "\(index)")
            index += 1
        }
        let data = Data(text.utf8)
        let time = try WorkTimer.seconds { _ = try PrinterDescription(ppd: data).conflicts(in: ["A": "1", "B": "1"]) }
        #if DEBUG
        #expect(time < 5)
        #else
        #expect(time < 0.5)
        #endif
        if ProcessInfo.processInfo.environment["DT_TIMES"] != nil { print("reading \(time) s of \(piece.debugDescription)") }
    }
}
