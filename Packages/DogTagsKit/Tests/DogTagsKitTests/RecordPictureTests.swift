import Foundation
import Testing
@testable import DogTagsKit

/// Finding whose picture each file is.
@Suite struct RecordPictureTests {
    /// The rows of the records files match, nil for ones that match nobody.
    private func rows(_ files: [String], _ data: BadgeData) -> [Int?] {
        let matches = PictureMatching.match(files, to: data, context: RecordSamples.context())
        #expect(matches.map(\.file) == Array(files.indices))
        return matches.map { $0.record.flatMap(data.index(ofRecord:)) }
    }

    @Test func namesAreFoundHoweverTheyreWritten() {
        let data = RecordSamples.data(["ID", "Full Name"], [["E-1001", "Ana Silva"], ["E-1002", "Bo Chen"], ["E-1003", "Jóhanna O’Neil-Ødegård"]])
        let ana = ["Ana Silva.jpg", "ana_silva.JPG", "SILVA, ANA.png", "silva-ana.heic", "Ana.Silva.jpeg", "AnaSilva.jpg", "silvaana.jpg", "Ana  Silva 2.jpg",
                   "Silva, Ana 2.jpg", "Ana Silva (1).jpg", "ana silva copy.jpg", "Ana Silva copy 3.jpg", "Photos/2026/Ana Silva.jpg", "C:\\Photos\\Ana Silva.jpg",
                   "E-1001.jpg", "e1001.png", "E_1001 (2).jpg", "E-1001 Ana Silva.jpg", "silva_ana_e-1001_2.jpg", "Ana Silva photo.jpg", "ana silva"]
        for file in ana { #expect(rows([file], data) == [0], "\(file)") }
        let accents = ["Johanna O'Neil-Odegard.jpg", "Jóhanna O’Neil-Ødegård.jpg", "Jo\u{301}hanna ONeil Ødega\u{30A}rd.jpg", "odegard oneil johanna.jpg"]
        for file in accents { #expect(rows([file], data) == [2], "\(file)") }
        for file in ["Ana.jpg", "Ana Costa.jpg", "Ana Silva Bo Chen.jpg", "Ana Maria Silva.jpg", "E-1002 Ana Silva.jpg", "Ana Silva 20260901.jpg",
                     "1001.5.jpg", "IMG_1001.jpg", "", ".jpg", "photo.jpg", "2.jpg", "Ana Silva 1099.jpg", "E-10011.jpg", "E-100.jpg", "山田.jpg"] {
            #expect(rows([file], data) == [nil], "\(file)")
        }
    }

    @Test func separateNamesArePutTogether() {
        let data = RecordSamples.data(["First Name", "Middle Name", "Last Name", "Badge"],
                                      [["Ana", "Maria", "Silva", "0012"], ["Bo", "", "Chen", "0013"], ["Ana", "", "Costa", "0014"]])
        #expect(rows(["Ana Silva.jpg", "silva_ana_maria.jpg", "AnaSilva.jpg", "costa, ana.jpg", "chenbo.jpg", "Bo.jpg", "Chen 2.jpg"], data) == [0, 0, 0, 2, 1, 1, 1])
        #expect(rows(["12.jpg", "0013.jpg", "013.png", "00014-1.jpg"], data) == [0, 1, 1, 2])
        // Two people are called Ana.
        #expect(rows(["Ana.jpg", "ana 2.jpg"], data) == [nil, nil])
    }

    @Test func aNameTwoPeopleHaveMatchesNeither() {
        let data = RecordSamples.data(["Name", "ID"], [["Ana Silva", "1"], ["Silva, Ana", "2"], ["Bo Chen", "3"], ["Cy Diaz", "03"]])
        #expect(rows(["Ana Silva.jpg", "silva ana 2.jpg", "ana silva 1.jpg", "1.jpg", "Bo Chen.jpg"], data) == [nil, nil, nil, 0, 2])
        // Each has the number in full; without its zeros it could be either's.
        #expect(rows(["3.jpg", "03.jpg", "003.jpg"], data) == [2, 3, nil])
        // A number in front says which of them it is, or that something's wrong.
        #expect(rows(["3 Bo Chen.jpg", "3 Cy Diaz.jpg", "2_Ana Silva.jpg", "3_ana silva.jpg"], data) == [2, nil, 1, nil])
    }

    @Test func aFieldOfFileNamesSaysWhose() {
        let data = RecordSamples.data(["Name", "Photo File", "Second"],
                                      [["Ana Silva", "DSC_0042.JPG", ""], ["Bo Chen", "shots\\DSC_0043", "IMG_7.png"], ["Cy Diaz", "Ana Silva.jpg", ""],
                                       ["Di Eze", "both.jpg", ""], ["Ed Fox", "both.jpg", ""]])
        #expect(rows(["DSC_0042.jpg", "dsc_0043.jpeg", "IMG_7.png", "Ana Silva.jpg", "both.jpg", "DSC_0044.jpg"], data) == [0, 1, 1, 2, nil, nil])
    }

    @Test func otherFieldsCountWhenTheySayEnough() {
        let data = RecordSamples.data(["Holder of Card", "Department", "Manager", "Email"],
                                      [["Ana Silva", "Security", "Bo Chen", "a.silva@example.com"], ["Bo Chen", "Sales", "Di Eze", "bchen@example.com"]])
        #expect(rows(["Ana Silva.jpg", "Security.jpg", "a.silva.jpg", "bchen.jpg", "Di Eze.jpg"], data) == [0, nil, 0, 1, 1])
        // Bo is on one badge and manages another: with a field that's known to be the name, that's the one that counts.
        #expect(rows(["Bo Chen.jpg"], data) == [nil])
        var named = data
        named.fields[0].name = "Name"
        #expect(rows(["Bo Chen.jpg"], named) == [1])
    }

    @Test func otherScriptsAreCompared() {
        let data = RecordSamples.data(["Name"], [["山田 太郎"], ["山田 太朗"], ["Иван Петров"], ["نور خليل"], ["Weiß Jürgen"]])
        #expect(rows(["山田 太郎.jpg", "太朗_山田.jpg", "иван_петров.JPG", "خليل نور.png", "weiss-jurgen.jpg"], data) == [0, 1, 2, 3, 4])
    }

    @Test func serialNumbersMatchByTheirNumber() {
        let id = DataField(name: "Pass", kind: .serial, serial: SerialFormat(prefix: "VIS-", digits: 6))
        let data = RecordSamples.data([id], [["VIS-000124"], ["VIS-000125"]])
        #expect(rows(["VIS-000124.jpg", "vis000125.jpg", "124.jpg", "000125.jpg", "126.jpg"], data) == [0, 1, 0, 1, nil])
    }

    @Test func nothingMatchesNothing() {
        #expect(rows(["a.jpg"], BadgeData()) == [nil] && rows([], RecordSamples.data(["Name"], [["Ana"]])).isEmpty)
        #expect(rows(["Ana Silva.jpg", ".jpg"], RecordSamples.data(["Name"], [[""], [" "]])) == [nil, nil])
    }
}
