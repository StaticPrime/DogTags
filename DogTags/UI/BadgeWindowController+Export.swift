import AppKit
import DogTagsKit
import UniformTypeIdentifiers

/// File ▸ Export as PDF and Export as PNG.
extension BadgeWindowController {
    /// A PDF of the card, a page a side, with or without the bleed, chosen in the save panel.
    @objc func dtExportPDF(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { return }
        canvas.endTextEditing(commit: true)
        let design = controller.design, assets = controller.assets
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = BadgeExport.baseName(of: badgeDocument) + ".pdf"
        let options = PDFExportOptionsView(design: design)
        panel.accessoryView = options
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            UserDefaults.standard.set(options.includesBleed, forKey: ExportDefaults.pdfBleedKey)
            let data = BadgeExport.pdfData(of: options.sides.sides(of: design), in: design, assets: assets,
                                           includesBleed: options.includesBleed)
            self?.writeExport([(data, url)])
        }
    }

    /// PNGs of the current side or both sides, at 300 or 600 dpi. One side is saved where the save panel says. Both
    /// go in a folder the person chooses, since the sandbox lets DogTags write only where they've said it may.
    @objc func dtExportPNG(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { return }
        canvas.endTextEditing(commit: true)
        let design = controller.design, assets = controller.assets, current = controller.currentSide
        let options = PNGExportOptionsView(design: design, currentSide: current)
        let alert = NSAlert()
        alert.messageText = "Export as PNG"
        alert.informativeText = design.stock.cornerRadius > 0 ? "Each side is saved as a picture with transparent rounded corners."
            : "Each side is saved as a picture the size of the card."
        alert.accessoryView = options
        alert.addButton(withTitle: "Export…")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            UserDefaults.standard.set(options.dpi, forKey: ExportDefaults.pngResolutionKey)
            // The alert's sheet is still closing: the panel follows it.
            DispatchQueue.main.async {
                if options.exportsBothSides {
                    self?.exportPNGsToFolder(design: design, assets: assets, dpi: options.dpi)
                } else {
                    self?.exportPNG(of: current, design: design, assets: assets, dpi: options.dpi)
                }
            }
        }
    }

    private func exportPNG(of side: SideKind, design: BadgeDesign, assets: AssetStore, dpi: Double) {
        guard let window else { return }
        let base = BadgeExport.baseName(of: badgeDocument)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = design.isDoubleSided ? BadgeExport.fileName(base, side: side, fileExtension: "png") : base + ".png"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            guard let data = BadgeExport.pngData(of: side, in: design, assets: assets, dpi: dpi) else {
                self?.showExportProblem("The \(side.title.lowercased()) couldn’t be drawn as a picture.")
                return
            }
            self?.writeExport([(data, url)])
        }
    }

    private func exportPNGsToFolder(design: BadgeDesign, assets: AssetStore, dpi: Double) {
        guard let window else { return }
        let base = BadgeExport.baseName(of: badgeDocument)
        let names = design.sides.map { BadgeExport.fileName(base, side: $0, fileExtension: "png") }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Export"
        panel.message = "Choose a folder for “\(names[0])” and “\(names[names.count - 1])”."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let folder = panel.url, let self else { return }
            var files: [(Data, URL)] = []
            for (side, name) in zip(design.sides, names) {
                guard let data = BadgeExport.pngData(of: side, in: design, assets: assets, dpi: dpi) else {
                    self.showExportProblem("The \(side.title.lowercased()) couldn’t be drawn as a picture.")
                    return
                }
                files.append((data, folder.appendingPathComponent(name)))
            }
            let existing = files.map { $0.1 }.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !existing.isEmpty else {
                self.writeExport(files)
                return
            }
            DispatchQueue.main.async { self.confirmReplacing(existing, in: folder) { self.writeExport(files) } }
        }
    }

    /// Asks before files already in the folder are written over.
    private func confirmReplacing(_ existing: [URL], in folder: URL, then replace: @escaping () -> Void) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        let names = existing.map { "“\($0.lastPathComponent)”" }.joined(separator: " and ")
        alert.messageText = existing.count == 1 ? "\(names) already exists. Do you want to replace it?"
            : "\(names) already exist. Do you want to replace them?"
        alert.informativeText = existing.count == 1 ? "Replacing it overwrites the file in “\(folder.lastPathComponent)”."
            : "Replacing them overwrites the files in “\(folder.lastPathComponent)”."
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { replace() }
        }
    }

    private func writeExport(_ files: [(Data, URL)]) {
        do {
            for (data, url) in files { try data.write(to: url) }
        } catch {
            showExportProblem(error.localizedDescription)
        }
    }

    /// Says what went wrong, once the panel that's closing has gone.
    private func showExportProblem(_ detail: String) {
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.window, window.attachedSheet == nil else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "The badge couldn’t be exported."
            alert.informativeText = detail
            alert.beginSheetModal(for: window)
        }
    }
}

/// Export choices remembered from one export to the next.
private enum ExportDefaults {
    static let pdfBleedKey = "ExportPDFIncludesBleed"
    static let pngResolutionKey = "ExportPNGResolution"
}

/// The PDF save panel's options: which sides, and whether the artwork runs into the bleed.
private final class PDFExportOptionsView: NSView {
    private let sidesPopup = NSPopUpButton()
    private let bleedCheckbox = NSButton(checkboxWithTitle: "Include Bleed", target: nil, action: nil)

    var sides: OutputSides { OutputSides.allCases[max(sidesPopup.indexOfSelectedItem, 0)] }
    var includesBleed: Bool { bleedCheckbox.state == .on }

    init(design: BadgeDesign) {
        super.init(frame: .zero)
        sidesPopup.autoenablesItems = false
        for choice in OutputSides.allCases {
            sidesPopup.addItem(withTitle: choice.title)
            sidesPopup.lastItem?.isEnabled = choice.isAvailable(in: design)
        }
        sidesPopup.selectItem(at: OutputSides.allCases.firstIndex(of: .standard(for: design)) ?? 0)
        bleedCheckbox.state = UserDefaults.standard.bool(forKey: ExportDefaults.pdfBleedKey) ? .on : .off
        let note = NSTextField(labelWithString: "Adds \(LengthUnit.millimeters.format(design.margins.bleed)) past each edge, "
                               + "for printers and print shops that trim.")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Sides:"), sidesPopup],
                                      [NSGridCell.emptyContentView, bleedCheckbox],
                                      [NSGridCell.emptyContentView, note]])
        exportOptionsLayout(grid, in: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// Export as PNG's options: the current side or both, and the resolution.
private final class PNGExportOptionsView: NSView {
    private let currentRadio: NSButton
    private let bothRadio = NSButton(radioButtonWithTitle: "Both Sides", target: nil, action: nil)
    private let resolutionPopup = NSPopUpButton()

    var exportsBothSides: Bool { bothRadio.state == .on }
    var dpi: Double { BadgeExport.resolutions[max(resolutionPopup.indexOfSelectedItem, 0)] }

    init(design: BadgeDesign, currentSide: SideKind) {
        currentRadio = NSButton(radioButtonWithTitle: "Current Side (\(currentSide.title))", target: nil, action: nil)
        super.init(frame: .zero)
        // Radio buttons with the same superview and action work as a group.
        currentRadio.action = #selector(sidesChosen(_:))
        currentRadio.target = self
        bothRadio.action = #selector(sidesChosen(_:))
        bothRadio.target = self
        currentRadio.state = .on
        bothRadio.isEnabled = design.isDoubleSided
        for dpi in BadgeExport.resolutions { resolutionPopup.addItem(withTitle: "\(Int(dpi)) dpi") }
        let remembered = UserDefaults.standard.double(forKey: ExportDefaults.pngResolutionKey)
        resolutionPopup.selectItem(at: BadgeExport.resolutions.firstIndex(of: remembered) ?? 0)
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Sides:"), currentRadio],
                                      [NSGridCell.emptyContentView, bothRadio],
                                      [NSTextField(labelWithString: "Resolution:"), resolutionPopup]])
        grid.row(at: 2).topPadding = 6
        exportOptionsLayout(grid, in: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func sidesChosen(_ sender: NSButton) {
        currentRadio.state = sender === currentRadio ? .on : .off
        bothRadio.state = sender === bothRadio ? .on : .off
    }
}

/// Puts an options grid in its view, labels right-aligned, sized to fit.
private func exportOptionsLayout(_ grid: NSGridView, in view: NSView) {
    grid.rowSpacing = 8
    grid.column(at: 0).xPlacement = .trailing
    grid.rowAlignment = .firstBaseline
    grid.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(grid)
    NSLayoutConstraint.activate([
        grid.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
        grid.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
        grid.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
        grid.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
    ])
    view.setFrameSize(view.fittingSize)
}

#if DEBUG
extension BadgeWindowController {
    /// The export options as their panels show them, for a design: for the debug options.
    static func debugExportOptionViews(for design: BadgeDesign, currentSide: SideKind) -> [NSView] {
        [PDFExportOptionsView(design: design), PNGExportOptionsView(design: design, currentSide: currentSide)]
    }
}
#endif
