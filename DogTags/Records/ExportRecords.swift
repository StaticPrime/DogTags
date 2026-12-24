import AppKit
import DogTagsKit

/// Export Records' options in the save panel: the kind of file, and which records.
final class ExportRecordsOptionsView: NSView {
    private let formats = NSPopUpButton(), records = NSPopUpButton()
    private weak var panel: NSSavePanel?

    /// The kind of file last chosen.
    private static let formatKey = "ExportRecordsFormat"

    var format: TableFormat { TableFormat.allCases[max(formats.indexOfSelectedItem, 0)] }
    /// Whether only the records selected in the list go into the file.
    var isSelectionOnly: Bool { records.numberOfItems > 1 && records.indexOfSelectedItem == 1 }

    init(total: Int, selected: Int, hasPictures: Bool) {
        super.init(frame: .zero)
        for format in TableFormat.allCases { formats.addItem(withTitle: format.title) }
        let remembered = UserDefaults.standard.string(forKey: Self.formatKey).flatMap(TableFormat.init(rawValue:)) ?? .csv
        formats.selectItem(at: TableFormat.allCases.firstIndex(of: remembered) ?? 0)
        formats.target = self
        formats.action = #selector(formatChosen(_:))
        records.addItem(withTitle: total == 1 ? "1 Record" : "All \(total.formatted()) Records")
        if (1..<total).contains(selected) { records.addItem(withTitle: selected == 1 ? "1 Selected Record" : "\(selected.formatted()) Selected Records") }
        // Somebody who picked a few out most likely wants those.
        if records.numberOfItems > 1, selected > 1 { records.selectItem(at: 1) }
        var rows: [[NSView]] = [[NSTextField(labelWithString: "Format:"), formats], [NSTextField(labelWithString: "Records:"), records]]
        if hasPictures {
            let note = NSTextField(wrappingLabelWithString: "Pictures aren’t in the file, only their names.")
            note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            note.textColor = .secondaryLabelColor
            rows.append([NSGridCell.emptyContentView, note])
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
        ])
        setFrameSize(fittingSize)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Shows the options in a save panel, whose file's extension follows the format.
    func attach(to panel: NSSavePanel) {
        self.panel = panel
        panel.accessoryView = self
        panel.allowedContentTypes = [format.contentType]
    }

    @objc private func formatChosen(_ sender: Any?) {
        UserDefaults.standard.set(format.rawValue, forKey: Self.formatKey)
        panel?.allowedContentTypes = [format.contentType]
    }

    /// Picks a format without a click, for checks. It isn't remembered.
    func choose(_ format: TableFormat) { formats.selectItem(at: TableFormat.allCases.firstIndex(of: format) ?? 0) }
}

/// The records' file, made off the main thread.
nonisolated enum RecordsExport {
    /// `records` nil is all of them.
    static func file(_ data: BadgeData, only records: Set<RecordID>?, format: TableFormat) throws -> Data {
        let chosen = records.map { ids in data.records.filter { ids.contains($0.id) } } ?? data.records
        var table = RecordImport.table(of: chosen, in: data)
        table.name = "Records"
        return try TableFile.write(table, format: format)
    }
}
