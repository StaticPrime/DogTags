import DogTagsKit
import Observation
import SwiftUI

/// A sheet's measurements as they're typed.
@Observable
final class SheetEditorModel {
    enum Paper: String, CaseIterable {
        case letter, a4, other

        var title: String {
            switch self {
            case .letter: "US Letter"
            case .a4: "A4"
            case .other: "Other"
            }
        }

        var size: CGSize? {
            switch self {
            case .letter: CGSize(width: 215.9, height: 279.4)
            case .a4: CGSize(width: 210, height: 297)
            case .other: nil
            }
        }
    }

    /// The lengths, in the order they're checked.
    enum Length: String, CaseIterable {
        case paperWidth = "paper’s width", paperHeight = "paper’s height", cellWidth = "badges’ width", cellHeight = "badges’ height"
        case left = "distance from the left edge", top = "distance from the top edge", gapX = "space across", gapY = "space down"
    }

    let unit: LengthUnit
    let isNew: Bool
    /// The sheet it began from. A length whose text hasn't changed keeps its exact value.
    private let original: SheetTemplate
    private let id: String
    var name: String
    var paper: Paper
    var columns: Int
    var rows: Int
    var lengths: [Length: String]
    private let shown: [Length: String]

    /// - Parameter takenNames: The names of the sheets there already.
    init(from sheet: SheetTemplate, isNew: Bool, unit: LengthUnit, takenNames: [String] = []) {
        original = sheet
        self.isNew = isNew
        self.unit = unit
        id = isNew ? "custom-\(UUID().uuidString)" : sheet.id
        let numbers = [""] + (2...(takenNames.count + 2)).map { " \($0)" }
        name = isNew ? numbers.lazy.map { "My Sheet\($0)" }.first { !takenNames.contains($0) } ?? "My Sheet" : sheet.name
        paper = Paper.allCases.first { $0.size.map { abs($0.width - sheet.paperWidth) < 0.01 && abs($0.height - sheet.paperHeight) < 0.01 } ?? true } ?? .other
        columns = sheet.columns
        rows = sheet.rows
        let texts = Dictionary(uniqueKeysWithValues: Length.allCases.map { ($0, CustomCardSizeSheet.text(Self.value($0, of: sheet), in: unit)) })
        lengths = texts
        shown = texts
    }

    private static func value(_ length: Length, of sheet: SheetTemplate) -> Double {
        switch length {
        case .paperWidth: sheet.paperWidth
        case .paperHeight: sheet.paperHeight
        case .cellWidth: sheet.cellWidth
        case .cellHeight: sheet.cellHeight
        case .left: sheet.left
        case .top: sheet.top
        case .gapX: sheet.pitchX - sheet.cellWidth
        case .gapY: sheet.pitchY - sheet.cellHeight
        }
    }

    /// The sheet typed, or what's wrong with it. A sheet that has something wrong but can still be drawn is given too.
    var checked: (sheet: SheetTemplate?, problem: String?) {
        var values: [Length: Double] = [:]
        for length in Length.allCases {
            if let size = paper.size, length == .paperWidth || length == .paperHeight {
                values[length] = length == .paperWidth ? size.width : size.height
                continue
            }
            let text = (lengths[length] ?? "").trimmingCharacters(in: .whitespaces)
            guard let value = text == shown[length] ? Self.value(length, of: original) : CustomCardSizeSheet.millimeters(text, in: unit) else {
                return (nil, "Type a number for the \(length.rawValue).")
            }
            guard value >= 0 else { return (nil, "The \(length.rawValue) can’t be less than 0.") }
            values[length] = value
        }
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let width = values[.cellWidth] ?? 0, height = values[.cellHeight] ?? 0
        let sheet = SheetTemplate(id: id, name: String(typed.prefix(100)), paperWidth: values[.paperWidth] ?? 0, paperHeight: values[.paperHeight] ?? 0,
                                  columns: columns, rows: rows, cellWidth: width, cellHeight: height, left: values[.left] ?? 0, top: values[.top] ?? 0,
                                  pitchX: width + (values[.gapX] ?? 0), pitchY: height + (values[.gapY] ?? 0))
        func length(_ value: Double) -> String { unit.format(max(value, unit == .millimeters ? 0.1 : 0.254)) }
        let problem: String? = switch sheet.problem {
        case nil: typed.isEmpty ? "Give the sheet a name." : nil
        case .count: "A sheet can have from 1 to \(SheetTemplate.mostAcross) badges across and down."
        case .size: "The paper and the badges need a width and a height."
        case .overlap: "The badges overlap."
        case let .tooWide(over): "The badges run \(length(over)) off the side of the paper."
        case let .tooTall(over): "The badges run \(length(over)) off the end of the paper."
        }
        return (sheet.isUsable ? sheet : nil, problem)
    }
}

/// A sheet DogTags doesn't know, measured with a ruler and typed in.
struct SheetEditor: View {
    @Bindable var model: SheetEditorModel
    let save: (SheetTemplate) -> Void
    let cancel: () -> Void

    var body: some View {
        let checked = model.checked
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.isNew ? "New Sheet" : "Edit Sheet").font(.headline).accessibilityAddTraits(.isHeader)
                Text("Measure a sheet with a ruler, or use the sizes on its box.").font(.callout).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 20) {
                fields
                SheetOutline(sheet: checked.sheet).frame(width: 170, height: 220)
            }
            Text(checked.problem ?? "\(checked.sheet?.capacity.formatted() ?? "") badges per sheet")
                .font(.callout)
                .foregroundStyle(checked.problem == nil ? Color.secondary : Color.red)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button("Save Sheet") {
                    // What's typed now, which may be newer than what's drawn.
                    let checked = model.checked
                    if let sheet = checked.sheet, checked.problem == nil { save(sheet) }
                }
                    .keyboardShortcut(.defaultAction)
                    .disabled(checked.sheet == nil || checked.problem != nil)
            }
        }
        .padding(20)
        .frame(width: 600)
    }

    private var fields: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                Text("Name:").gridColumnAlignment(.trailing)
                TextField("Name", text: $model.name).labelsHidden().gridCellColumns(2)
            }
            GridRow {
                Text("Paper:")
                Picker("Paper", selection: $model.paper) {
                    ForEach(SheetEditorModel.Paper.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .gridCellColumns(2)
            }
            if model.paper == .other { pair("Paper size:", ("wide", .paperWidth), ("high", .paperHeight)) }
            GridRow {
                Text("Badges:")
                captioned("across") { WholeNumberField(title: "Badges across", value: $model.columns, range: 1...SheetTemplate.mostAcross, width: 40) }
                captioned("down") { WholeNumberField(title: "Badges down", value: $model.rows, range: 1...SheetTemplate.mostAcross, width: 40) }
            }
            pair("Badge size:", ("wide", .cellWidth), ("high", .cellHeight))
            pair("First badge:", ("from the left", .left), ("from the top", .top))
            pair("Space between:", ("across", .gapX), ("down", .gapY))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pair(_ title: String, _ first: (String, SheetEditorModel.Length), _ second: (String, SheetEditorModel.Length)) -> some View {
        GridRow {
            Text(title)
            length(first)
            length(second)
        }
    }

    private func length(_ field: (caption: String, length: SheetEditorModel.Length)) -> some View {
        captioned(field.caption) {
            MeasurementField(title: field.length.rawValue, text: Binding(get: { model.lengths[field.length] ?? "" }, set: { model.lengths[field.length] = $0 }),
                             unit: model.unit.symbol)
        }
    }

    private func captioned(_ caption: String, @ViewBuilder _ field: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            field()
            Text(caption).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }
}

/// A sheet's places drawn to scale, with marks at some of them.
struct SheetOutline: View {
    let sheet: SheetTemplate?
    /// Numbered marks, in millimeters from the page's top-left corner.
    var marks: [CGPoint] = []

    var body: some View {
        Canvas { context, size in
            guard let sheet else { return }
            // Marks near the paper's edge reach past it.
            let room: CGFloat = marks.isEmpty ? 2 : 14
            let scale = min((size.width - room) / sheet.paperWidth, (size.height - room) / sheet.paperHeight)
            guard scale.isFinite, scale > 0 else { return }
            let paper = CGRect(x: (size.width - sheet.paperWidth * scale) / 2, y: (size.height - sheet.paperHeight * scale) / 2,
                               width: sheet.paperWidth * scale, height: sheet.paperHeight * scale)
            context.fill(Path(paper), with: .color(.white))
            context.stroke(Path(paper), with: .color(.gray), lineWidth: 1)
            var clipped = context
            clipped.clip(to: Path(paper))
            for cell in 0..<sheet.capacity {
                let frame = sheet.cellFrame(cell)
                let place = CGRect(x: paper.minX + frame.minX * scale, y: paper.minY + frame.minY * scale, width: frame.width * scale, height: frame.height * scale)
                clipped.fill(Path(roundedRect: place, cornerRadius: 1.5), with: .color(.accentColor.opacity(0.14)))
                clipped.stroke(Path(roundedRect: place, cornerRadius: 1.5), with: .color(.accentColor.opacity(0.8)), lineWidth: 0.75)
            }
            for (index, mark) in marks.enumerated() {
                let center = CGPoint(x: paper.minX + mark.x * scale, y: paper.minY + mark.y * scale)
                context.fill(Path(ellipseIn: CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16)), with: .color(.accentColor))
                context.draw(Text("\(index + 1)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white), at: center)
            }
        }
        .accessibilityHidden(true)
    }
}
