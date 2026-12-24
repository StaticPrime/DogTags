import DogTagsKit
import Foundation

/// What Print on Sheets… keeps between prints, in the app's preferences: the sheet last used and how it was set up, the sheets
/// people have measured themselves, and how far off each printer is. None of it says anything about anyone's badge.
enum SheetPreferences {
    /// Checks use one of their own.
    static var store = UserDefaults.standard

    private static let templateKey = "SheetTemplate", printerKey = "SheetPrinter", flipKey = "SheetFlip", marksKey = "SheetCropMarks"
    private static let bleedKey = "SheetBleed", customKey = "SheetsMeasured", alignmentKey = "PrinterAlignments"

    /// The id of the sheet last printed on.
    static var templateID: String? {
        get { store.string(forKey: templateKey) }
        set { store.set(newValue, forKey: templateKey) }
    }

    /// The printer last used for sheets, by the name macOS shows.
    static var printer: String? {
        get { store.string(forKey: printerKey) }
        set { store.set(newValue, forKey: printerKey) }
    }

    static var flip: SheetFlip {
        get { store.string(forKey: flipKey).flatMap(SheetFlip.init(rawValue:)) ?? .longEdge }
        set { store.set(newValue.rawValue, forKey: flipKey) }
    }

    static var showsCropMarks: Bool {
        get { store.bool(forKey: marksKey) }
        set { store.set(newValue, forKey: marksKey) }
    }

    static var includesBleed: Bool {
        get { store.bool(forKey: bleedKey) }
        set { store.set(newValue, forKey: bleedKey) }
    }

    // MARK: Sheets people measured

    /// The most sheets kept.
    static let mostCustom = 200

    static var customSheets: [SheetTemplate] {
        get {
            guard let data = store.data(forKey: customKey), let sheets = try? JSONDecoder().decode([SheetTemplate].self, from: data) else { return [] }
            return Array(sheets.filter { $0.problem == nil }.prefix(mostCustom))
        }
        set { store.set(try? JSONEncoder().encode(Array(newValue.prefix(mostCustom))), forKey: customKey) }
    }

    // MARK: Alignment

    /// The correction for a printer, by the id macOS knows it by, on a paper size in millimeters: none until it's been aligned.
    static func alignment(printer: String?, paper: CGSize) -> SheetCalibration {
        guard let printer, let saved = alignments[key(printer, paper)] else { return .none }
        return saved
    }

    static func setAlignment(_ calibration: SheetCalibration, printer: String, paper: CGSize) {
        var all = alignments
        all[key(printer, paper)] = calibration == .none ? nil : calibration
        store.set(try? JSONEncoder().encode(all), forKey: alignmentKey)
    }

    private static var alignments: [String: SheetCalibration] {
        store.data(forKey: alignmentKey).flatMap { try? JSONDecoder().decode([String: SheetCalibration].self, from: $0) } ?? [:]
    }

    /// Paper on its side feeds as it does upright, but its page is laid out the other way round, so it's aligned on its own.
    private static func key(_ printer: String, _ paper: CGSize) -> String {
        func whole(_ value: Double) -> Int { Int(exactly: value.rounded()) ?? 0 }
        return "\(printer) \(whole(paper.width))x\(whole(paper.height))"
    }
}

/// The sheets offered for a card, grouped by their paper.
struct SheetLibrary {
    struct Group: Identifiable {
        let title: String
        let sheets: [SheetTemplate]
        var id: String { title }
    }

    let groups: [Group]
    var all: [SheetTemplate] { groups.flatMap(\.sheets) }

    init(cardSize: CGSize, custom: [SheetTemplate]) {
        let papers: [(name: String, title: String, size: CGSize)] = [("Letter", "US Letter", CGSize(width: 215.9, height: 279.4)),
                                                                     ("A4", "A4", CGSize(width: 210, height: 297))]
        var groups = papers.map { paper in
            Group(title: paper.title, sheets: SheetTemplate.standard.filter { $0.paperSize == paper.size }
                + [SheetTemplate.filling(paper.size, paperName: paper.name, cardSize: cardSize)])
        }
        if !custom.isEmpty { groups.append(Group(title: "My Sheets", sheets: custom)) }
        self.groups = groups
    }

    func sheet(id: String?) -> SheetTemplate? { all.first { $0.id == id } }

    /// The sheet to begin with: the one last used, or one whose places are the card's size, or plain paper.
    func first(remembered id: String?, cardSize: CGSize, usesLetter: Bool = Locale.current.measurementSystem == .us) -> SheetTemplate {
        if let last = sheet(id: id) { return last }
        func isCards(_ sheet: SheetTemplate) -> Bool { abs(sheet.cellWidth - cardSize.width) < 0.5 && abs(sheet.cellHeight - cardSize.height) < 0.5 }
        let mine = groups[usesLetter ? 0 : 1].sheets
        return mine.first(where: isCards) ?? mine[mine.count - 1]
    }

    /// A sheet as the pop-up lists it, with the numbers on its box: "Name Badges, 4 × 3 in, 6 per Sheet (5392)".
    static func title(_ sheet: SheetTemplate) -> String {
        sheet.products.isEmpty ? sheet.name : "\(sheet.name) (\(sheet.products.joined(separator: ", ")))"
    }
}
