import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct ExportFileNameTests {
    @Test func peopleWithOneNameGetNumbers() {
        #expect(ExportFileNames.unique(["Ana Silva", "Bo Chen", "Ana Silva", "ana silva"]) == ["Ana Silva", "Bo Chen", "Ana Silva 2", "ana silva 3"])
        // Someone really called "Ana Silva 2" keeps the name, wherever they are in the list.
        #expect(ExportFileNames.unique(["Ana Silva", "Ana Silva", "Ana Silva 2"]) == ["Ana Silva", "Ana Silva 3", "Ana Silva 2"])
        // An accent written two ways is one name to a disk.
        let names = ExportFileNames.unique(["Jose\u{301}", "Jos\u{E9}"])
        #expect(names.count == 2 && names[1].hasSuffix(" 2"))
    }

    @Test(arguments: [("../../etc/passwd", "-..-etc-passwd"), ("A/B: C\\D", "A-B- C-D"), (".hidden", "hidden"), ("  Bo Chen . ", "Bo Chen"), ("", "Badge"),
                      ("...", "Badge"), ("Ana\nSilva\u{0}", "Ana Silva"), ("Ana\u{202E}gnp.exe", "Anagnp.exe"), ("王小明", "王小明")])
    func namesAreSafe(title: String, name: String) {
        #expect(ExportFileNames.safe(title) == name)
    }

    /// Characters the disk turns down can come in a spreadsheet, or in a name typed on a newer device.
    @Test(arguments: ["Ana\u{FFFF} Silva", "Ana\u{378} Silva", "Ana\u{1FFFE} Silva", "Ana\u{E1000} Silva"])
    func charactersTheDiskRefusesAreLeftOut(title: String) throws {
        let name = ExportFileNames.safe(title)
        #expect(name == "Ana Silva")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(name) \(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("x".utf8).write(to: file)
        #expect(throws: (any Error).self) { try Data("x".utf8).write(to: file.deletingLastPathComponent().appendingPathComponent(title + UUID().uuidString)) }
    }

    @Test func longNamesAreCutBetweenCharacters() {
        let name = ExportFileNames.safe(String(repeating: "👩‍👩‍👧", count: 60))
        #expect(name.utf8.count <= ExportFileNames.longest && !name.isEmpty)
        #expect(name.allSatisfy { $0 == "👩‍👩‍👧" })
        let many = ExportFileNames.unique([String](repeating: String(repeating: "x", count: 500), count: 1_200))
        #expect(Set(many).count == 1_200 && many.allSatisfy { "\($0) – Front.png".utf8.count < 255 })
    }

    @Test func manyPeopleWithOneNameAreQuick() {
        let names = ExportFileNames.unique([String](repeating: "Ana Silva", count: 20_000))
        #expect(Set(names).count == 20_000 && names.last == "Ana Silva 20000")
    }
}

@Suite struct PDFPagesTests {
    private func url() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("PDFPagesTests-\(UUID().uuidString).pdf") }

    @Test func pagesHaveTheirSizesAndBoxes() throws {
        let url = url()
        defer { try? FileManager.default.removeItem(at: url) }
        let pages = try #require(PDFPages(url: url))
        let card = CGSize(width: 85.6, height: 53.98)
        pages.addPage(size: card) { _ in }
        pages.addPage(size: card, bleed: 2) { _ in }
        pages.addPage(size: CGSize(width: 215.9, height: 279.4)) { _ in }
        #expect(pages.finish())
        let pdf = try #require(CGPDFDocument(url as CFURL))
        #expect(pdf.numberOfPages == 3)
        let points = Units.pointsPerMillimeter
        let sizes = try (1...3).map { try #require(pdf.page(at: $0)).getBoxRect(.mediaBox).size }
        for (size, expected) in zip(sizes, [card, CGSize(width: 89.6, height: 57.98), CGSize(width: 215.9, height: 279.4)]) {
            #expect(abs(size.width - expected.width * points) < 0.01 && abs(size.height - expected.height * points) < 0.01)
        }
        let trim = try #require(pdf.page(at: 2)).getBoxRect(.trimBox)
        #expect(abs(trim.minX - 2 * points) < 0.01 && abs(trim.width - card.width * points) < 0.01)
    }

    @Test func drawingIsInMillimetersFromTheTopLeft() throws {
        let url = url()
        defer { try? FileManager.default.removeItem(at: url) }
        let pages = try #require(PDFPages(url: url))
        pages.addPage(size: CGSize(width: 40, height: 20)) { context in
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 10, height: 5))
        }
        #expect(pages.finish())
        let page = try #require(CGPDFDocument(url as CFURL)?.page(at: 1))
        // A pixel a millimeter.
        var pixels = [UInt8](repeating: 0, count: 40 * 20 * 4)
        pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 160,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.scaleBy(x: 1 / Units.pointsPerMillimeter, y: 1 / Units.pointsPerMillimeter)
            context.drawPDFPage(page)
        }
        func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[(y * 40 + x) * 4 + 3] }
        #expect(alpha(1, 1) == 255 && alpha(8, 3) == 255)
        #expect(alpha(12, 1) == 0 && alpha(1, 8) == 0 && alpha(1, 18) == 0)
    }

    @Test func aFileThatCannotBeWrittenSaysSo() {
        #expect(PDFPages(url: URL(fileURLWithPath: "/nowhere/at/all.pdf"))?.finish() != true)
    }
}

@Suite struct SheetTemplateProblemTests {
    /// Two across and three down on Letter paper, as a person measures one.
    private let sheet = SheetTemplate(id: "mine", name: "Mine", paperWidth: 215.9, paperHeight: 279.4, columns: 2, rows: 3, cellWidth: 100, cellHeight: 70,
                                      left: 5, top: 20, pitchX: 105, pitchY: 75)

    private func problem(_ change: (inout SheetTemplate) -> Void) -> SheetTemplateProblem? {
        var changed = sheet
        change(&changed)
        return changed.problem
    }

    @Test func standardSheetsHaveNone() {
        #expect(sheet.problem == nil)
        #expect(SheetTemplate.standard.allSatisfy { $0.problem == nil })
    }

    @Test func mistakesAreNamed() {
        #expect(problem { $0.columns = 0 } == .count)
        #expect(problem { $0.rows = 10_000 } == .count)
        #expect(problem { $0.cellWidth = 0 } == .size)
        #expect(problem { $0.paperHeight = .nan } == .size)
        #expect(problem { $0.pitchX = 90 } == .overlap)
        #expect(problem { $0.columns = 1; $0.pitchX = 0 } == nil)
        guard case let .tooWide(wide) = problem({ $0.left = 20 }) else { return #expect(Bool(false), "it runs off the right edge") }
        #expect(abs(wide - 9.1) < 1e-9)
        #expect(problem { $0.left = -3 } == .tooWide(by: 3))
        guard case let .tooTall(tall) = problem({ $0.rows = 4 }) else { return #expect(Bool(false), "it runs off the bottom") }
        #expect(abs(tall - 35.6) < 1e-9)
        // Rounding to a tenth of a millimeter isn't a mistake.
        #expect(problem { $0.left = 10.95 } == nil)
    }
}
