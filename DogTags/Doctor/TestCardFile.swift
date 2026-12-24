import AppKit
import DogTagsKit
import UniformTypeIdentifiers

/// Printer Doctor's Save Test Card…: the card for a printer as a badge to open in DogTags, or as a PDF.
enum TestCardFile {
    enum Format: Int, CaseIterable {
        case badge, pdf

        var title: String { self == .badge ? "DogTags Badge" : "PDF" }
        var type: UTType { self == .badge ? UTType(exportedAs: BadgeFile.typeIdentifier) : .pdf }
        var fileExtension: String { self == .badge ? BadgeFile.fileExtension : "pdf" }
    }

    /// The card, with the settings last chosen for the printer, on the first size of card it takes.
    static func design(for printer: DoctorPrinter) -> BadgeDesign {
        let choices = printer.report.queue.map { PrinterRegistry.shared.choices(forQueue: $0) } ?? PrinterChoices()
        let stock = printer.model?.cards.lazy.compactMap { CardStock.standard(id: $0) }.first ?? .cr80
        return TestCard.design(for: printer.profile, choices: choices, stock: stock)
    }

    static func data(_ design: BadgeDesign, as format: Format) throws -> Data {
        switch format {
        case .badge: try BadgeFile.write(design, assets: AssetStore())
        case .pdf: BadgeExport.pdfData(of: design.sides, in: design, assets: AssetStore(), includesBleed: false)
        }
    }

    /// "Test Card – IDP SMART-21"
    static func name(for printer: DoctorPrinter) -> String { ExportFileNames.safe("Test Card – \(printer.kind ?? printer.name)") }

    /// `name` with the extension of a format instead of the other's.
    static func name(_ name: String, as format: Format) -> String {
        let hasOne = Format.allCases.contains { name.lowercased().hasSuffix(".\($0.fileExtension)") }
        return (hasOne ? (name as NSString).deletingPathExtension : name) + ".\(format.fileExtension)"
    }

    static func save(for printer: DoctorPrinter, on window: NSWindow?) {
        guard let window, window.attachedSheet == nil else { return }
        let panel = NSSavePanel(), options = TestCardOptions(panel: panel)
        panel.title = "Save Test Card"
        panel.accessoryView = options
        panel.nameFieldStringValue = name(name(for: printer), as: options.format)
        let design = design(for: printer)
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try FinishedFile.save(data(design, as: options.format), to: url)
            } catch {
                // Once the panel has gone.
                DispatchQueue.main.async {
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = "The test card couldn’t be saved."
                    alert.informativeText = error.localizedDescription
                    alert.beginSheetModal(for: window)
                }
            }
        }
    }
}

/// The save panel's choice of what kind of file it is.
final class TestCardOptions: NSView {
    private let popup = NSPopUpButton()
    private weak var panel: NSSavePanel?

    var format: TestCardFile.Format { TestCardFile.Format(rawValue: popup.indexOfSelectedItem) ?? .badge }

    init(panel: NSSavePanel) {
        self.panel = panel
        super.init(frame: .zero)
        popup.addItems(withTitles: TestCardFile.Format.allCases.map(\.title))
        popup.target = self
        popup.action = #selector(formatChosen(_:))
        popup.setAccessibilityLabel("Format")
        let row = NSStackView(views: [NSTextField(labelWithString: "Format:"), popup])
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 20),
        ])
        panel.allowedContentTypes = [format.type]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func formatChosen(_ sender: Any?) {
        guard let panel else { return }
        let name = TestCardFile.name(panel.nameFieldStringValue, as: format)
        panel.allowedContentTypes = [format.type]
        panel.nameFieldStringValue = name
    }
}
