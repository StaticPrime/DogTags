import DogTagsKit
import Observation
import SwiftUI

/// Correcting a printer on one size of paper: what's read off a test page, and what comes of it.
@Observable
final class AlignmentModel {
    /// The edges read, in the order the test page's rulers are numbered here.
    enum Edge: Int, CaseIterable {
        case left, top, right, bottom

        var title: String {
            switch self {
            case .left: "First badge, left edge"
            case .top: "First badge, top edge"
            case .right: "Last badge, right edge"
            case .bottom: "Last badge, bottom edge"
            }
        }
    }

    /// The printer being corrected, by the name macOS shows.
    private(set) var printer: String
    let layout: SheetLayout
    /// Whether the backs have readings of their own; otherwise they move with the fronts.
    var readsBack = false
    var front = [String](repeating: "0", count: Edge.allCases.count)
    var back = [String](repeating: "0", count: Edge.allCases.count)
    /// The correction the printer has now, which a test page is printed with.
    private(set) var current: SheetCalibration
    /// Whether a test page has been sent since the sheet opened or the correction was removed.
    private(set) var hasPrinted = false
    private(set) var note: String?

    init(printer: String, layout: SheetLayout) {
        self.printer = printer
        self.layout = layout
        current = SheetPreferences.alignment(printer: PrinterFacts.id(ofPrinter: printer), paper: layout.template.paperSize)
    }

    var paperName: String { SheetPaper.name(of: layout.template.paperSize) }

    /// The furthest a ruler can be off and still be read, with room to spare: they go 4 mm each way.
    static let furthest = 10.0

    private static func reading(_ texts: [String]) -> SheetReading? {
        let values = texts.map { text -> Double? in
            let text = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−", with: "-")
            guard let value = text.isEmpty ? 0 : CustomCardSizeSheet.millimeters(text.hasPrefix("+") ? String(text.dropFirst()) : text, in: .millimeters),
                  abs(value) <= furthest else { return nil }
            return value
        }
        guard values.count == 4, let left = values[0], let top = values[1], let right = values[2], let bottom = values[3] else { return nil }
        return SheetReading(left: left, top: top, right: right, bottom: bottom)
    }

    /// The correction the readings lead to; nil when one can't be read.
    var corrected: SheetCalibration? {
        guard let front = Self.reading(front) else { return nil }
        let back = readsBack ? Self.reading(back) : nil
        if readsBack, back == nil { return nil }
        if front == SheetReading(), back == nil || back == SheetReading() { return current }
        var layout = layout
        layout.calibration = current
        return layout.calibration(correcting: front, back: back)
    }

    /// What the correction does, or what's wrong with the readings.
    var result: String {
        guard let corrected else { return "Type numbers from −\(Int(Self.furthest)) to \(Int(Self.furthest)), like 1 or −0.5." }
        guard let words = AlignmentWords.describe(corrected) else { return "No correction: badges print where the printer puts them." }
        return "Badges will print \(words)\(corrected == current ? ", as they do now" : "")."
    }

    func save() {
        guard let corrected, let id = PrinterFacts.id(ofPrinter: printer) else { return }
        SheetPreferences.setAlignment(corrected, printer: id, paper: layout.template.paperSize)
        current = corrected
        clearReadings()
    }

    /// Takes the correction away. What was read off a page printed with it no longer counts.
    func reset() {
        guard let id = PrinterFacts.id(ofPrinter: printer) else { return }
        SheetPreferences.setAlignment(.none, printer: id, paper: layout.template.paperSize)
        current = .none
        hasPrinted = false
        clearReadings()
        note = "The correction is gone. Print a new test page before reading one."
    }

    private func clearReadings() {
        front = [String](repeating: "0", count: Edge.allCases.count)
        back = front
        note = nil
    }

    /// Notes a test page that was sent, perhaps to another printer picked in the print panel, which is then the one corrected.
    func testPagePrinted(on name: String) {
        hasPrinted = true
        guard name != printer else { return note = nil }
        printer = name
        current = SheetPreferences.alignment(printer: PrinterFacts.id(ofPrinter: name), paper: layout.template.paperSize)
        clearReadings()
        note = "The test page went to “\(name)”, so that’s the printer you’re aligning now."
    }
}

/// Print on Sheets… ▸ Align…: a test page, four numbers read off it, and the correction they make.
struct AlignPrinterSheet: View {
    @Bindable var model: AlignmentModel
    let printTestPage: () -> Void
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Align Printer").font(.headline).accessibilityAddTraits(.isHeader)
                Text("For “\(model.printer)” with \(model.paperName) paper, on this Mac").font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            HStack(alignment: .firstTextBaseline) {
                step(1, "Print the test page on plain paper.")
                Spacer()
                Button("Print Test Page…", action: printTestPage)
            }
            step(2, "Hold it behind a sheet of badges, edges together, up to the light. Each ruler crosses a badge’s edge: type the number the edge is at. "
                 + "Numbers right of 0 or below it are plus; left of it or above it, minus.")
            HStack(alignment: .top, spacing: 20) {
                SheetOutline(sheet: model.layout.template, marks: marks).frame(width: 130, height: 165)
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text("")
                        Text("Front").font(.callout).foregroundStyle(.secondary)
                        if model.readsBack { Text("Back").font(.callout).foregroundStyle(.secondary) }
                    }
                    ForEach(AlignmentModel.Edge.allCases, id: \.self) { edge in
                        GridRow {
                            Text("\(edge.rawValue + 1).  \(edge.title)").fixedSize()
                            MeasurementField(title: edge.title, text: $model.front[edge.rawValue], unit: "mm", spokenTitle: "\(edge.title), front, in millimeters")
                            if model.readsBack {
                                MeasurementField(title: edge.title, text: $model.back[edge.rawValue], unit: "mm", spokenTitle: "\(edge.title), back, in millimeters")
                            }
                        }
                    }
                    GridRow {
                        Toggle("Read the back too", isOn: $model.readsBack).gridCellColumns(3)
                            .help("For two-sided printing: printers often feed the back a little differently. On the back, the first badge is the one at the top left as you read it")
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(model.result).foregroundStyle(model.corrected == nil ? Color.red : .primary)
                if let note = model.note { Text(note).foregroundStyle(.secondary) }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Remove Correction", action: model.reset).disabled(model.current == .none)
                Spacer()
                Button("Cancel", role: .cancel, action: done).keyboardShortcut(.cancelAction)
                Button("Save Correction") {
                    model.save()
                    done()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.corrected == nil || model.corrected == model.current)
            }
        }
        .padding(20)
        .frame(width: 580)
    }

    /// Where the rulers are on the test page, a little way in from the corners.
    private var marks: [CGPoint] {
        let sheet = model.layout.template
        guard sheet.isUsable else { return [] }
        let first = sheet.cellFrame(0), last = sheet.cellFrame(sheet.capacity - 1)
        return [CGPoint(x: first.minX, y: first.minY + first.height * 0.4), CGPoint(x: first.minX + first.width * 0.4, y: first.minY),
                CGPoint(x: last.maxX, y: last.maxY - last.height * 0.4), CGPoint(x: last.maxX - last.width * 0.4, y: last.maxY)]
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(number).").bold()
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
