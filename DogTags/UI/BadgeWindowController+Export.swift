import AppKit
import DogTagsKit
import UniformTypeIdentifiers

/// File ▸ Export as PDF and Export as PNG. A badge with people in it asks whose badges to export first, and then where: one
/// PDF with all of them, or files named after them in a folder.
extension BadgeWindowController {
    /// A PDF of the card, a page a side, with or without the bleed, chosen in the save panel.
    @objc func dtExportPDF(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { return }
        canvas.endTextEditing(commit: true)
        whenKeysAreReady { [weak self] in self?.exportPDF(on: window) }
    }

    private func exportPDF(on window: NSWindow) {
        if let run = badgeDocument?.badgeRun(), run.hasRecords { return askWhatToExport(run, as: .pdf, on: window) }
        let design = controller.design, assets = controller.assets
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = BadgeExport.baseName(of: badgeDocument) + ".pdf"
        let options = PDFExportOptionsView(design: design)
        panel.accessoryView = options
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            UserDefaults.standard.set(options.includesBleed, forKey: ExportDefaults.pdfBleedKey)
            let sides = options.sides.sides(of: design), includesBleed = options.includesBleed
            self?.ifCodesCanBeSigned(in: design, on: sides) { _ in
                self?.writeExport([(BadgeExport.pdfData(of: sides, in: design, assets: assets, includesBleed: includesBleed), url)])
            }
        }
    }

    /// PNGs of the current side or both sides, at 300 or 600 dpi. One side is saved where the save panel says. Both
    /// go in a folder the person chooses, since the sandbox lets DogTags write only where they've said it may.
    @objc func dtExportPNG(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { return }
        canvas.endTextEditing(commit: true)
        whenKeysAreReady { [weak self] in self?.exportPNG(on: window) }
    }

    private func exportPNG(on window: NSWindow) {
        if let run = badgeDocument?.badgeRun(), run.hasRecords { return askWhatToExport(run, as: .png, on: window) }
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
                self?.ifCodesCanBeSigned(in: design, on: options.exportsBothSides ? design.sides : [current]) { codes in
                    if options.exportsBothSides {
                        self?.exportPNGsToFolder(design: design, assets: assets, dpi: options.dpi, codes: codes)
                    } else {
                        self?.exportPNG(of: current, design: design, assets: assets, dpi: options.dpi, codes: codes)
                    }
                }
            }
        }
    }

    /// Goes on with an export of the design alone: at once, unless a code on it can't be signed. That's asked about first. What goes on
    /// is given a watch over the codes, to look again after another panel.
    private func ifCodesCanBeSigned(in design: BadgeDesign, on sides: [SideKind], _ goOn: @escaping (SignedCodeWatch) -> Void) {
        let watch = watchSignedCodes(in: BadgeRun(design: design, assets: controller.assets)) { ([], sides) }
        let codes = design.hasSignedCodes ? design.unsignedCodes(on: sides) : []
        guard !codes.isEmpty, let window else { return goOn(watch) }
        Task {
            // The panel that asked where is still closing.
            await Task.yield()
            guard await askAboutUnsignedCodes(codes, on: window, for: .exporting) == .goOn, await watch.check() == .goOn else { return }
            await printWaitForSheets()
            goOn(watch)
        }
    }

    /// Goes on once the panel that asked where has been answered: at once, unless a key has gone while it was up.
    private func ifKeysAreStillHere(_ codes: SignedCodeWatch, _ goOn: @escaping () -> Void) {
        guard codes.hasLostAKey else { return goOn() }
        Task {
            await Task.yield()
            if await codes.check() == .goOn { goOn() }
        }
    }

    // MARK: People's badges

    private func askWhatToExport(_ run: BadgeRun, as kind: BadgeExportOptions.Kind, on window: NSWindow) {
        let options = BadgeExportOptions(run: run, kind: kind), alert = Self.exportQuestion(options)
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            options.remember()
            // The alert's sheet is still closing: the panel follows it.
            DispatchQueue.main.async { self?.checkCodesToExport(options) }
        }
    }

    /// The question asked before people's badges are exported, with its options.
    static func exportQuestion(_ options: BadgeExportOptions) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = options.kind == .pdf ? "Export as PDF" : "Export as PNG"
        alert.informativeText = options.kind == .pdf ? "Each badge is a page, or two when both sides are exported."
            : "Each side of each badge is saved as a picture, named after the person."
        alert.accessoryView = options
        alert.addButton(withTitle: "Export…")
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    /// Asks about codes that can't be signed before anything is written.
    private func checkCodesToExport(_ options: BadgeExportOptions) {
        let exporter = options.exporter(baseName: BadgeExport.baseName(of: badgeDocument))
        guard exporter.run.design.hasSignedCodes else { return chooseWhereToExport(options) }
        let codes = watchSignedCodes(in: exporter.run) { (exporter.records, exporter.sides) }
        Task {
            if await askAboutSignedCodes(in: exporter.run, of: exporter.records, on: exporter.sides) == .goOn { chooseWhereToExport(options, codes: codes) }
        }
    }

    private func chooseWhereToExport(_ options: BadgeExportOptions, codes: SignedCodeWatch? = nil) {
        guard let window, window.attachedSheet == nil else { return }
        let exporter = options.exporter(baseName: BadgeExport.baseName(of: badgeDocument))
        if options.makesOneFile {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [options.kind == .pdf ? .pdf : .png]
            panel.nameFieldStringValue = options.kind == .pdf ? BadgeExport.baseName(of: badgeDocument) + ".pdf" : exporter.files[0].name
            panel.beginSheetModal(for: window) { [weak self] response in
                guard response == .OK, let url = panel.url else { return }
                DispatchQueue.main.async { self?.exportOneFile(exporter, to: url, codes: codes) }
            }
        } else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.prompt = "Export"
            panel.message = "Choose a folder for \(exporter.files.count.formatted()) \(options.kind == .pdf ? "PDFs" : "pictures")."
            panel.beginSheetModal(for: window) { [weak self] response in
                guard response == .OK, let folder = panel.url else { return }
                DispatchQueue.main.async { self?.exportFiles(exporter, to: folder, codes: codes) }
            }
        }
    }

    /// Writes one file where the save panel said, unless a key has gone since `codes` were looked at and that's not to be.
    func exportOneFile(_ exporter: BadgeExporter, to url: URL, codes: SignedCodeWatch? = nil) {
        guard let window else { return }
        Task {
            await printWaitForSheets()
            if let codes, await codes.check() != .goOn { return }
            do {
                try await OutputWork.run(Self.exportTitle(exporter.count), total: exporter.count, on: window) { progress in
                    if case let .png(dpi) = exporter.format {
                        guard let side = exporter.sides.first, let data = BadgeExport.pngData(of: side, in: exporter.run.badge(for: exporter.records.first),
                                                                                              assets: exporter.run.assets, dpi: dpi) else {
                            throw ExportProblem.cannotDraw(url.lastPathComponent)
                        }
                        try FinishedFile.save(data, to: url)
                    } else {
                        try await exporter.writePDF(to: url, progress: progress)
                    }
                }
            } catch is CancellationError {
            } catch {
                showExportProblem(error.localizedDescription)
            }
        }
    }

    /// Writes a file or two each into a folder, asking first when some would be written over, and says how many there are when it's
    /// stopped part of the way. Asks about `codes` too, when a key has gone since they were looked at.
    func exportFiles(_ exporter: BadgeExporter, to folder: URL, codes: SignedCodeWatch? = nil) {
        guard let window else { return }
        Task {
            await printWaitForSheets()
            let existing = exporter.existing(in: folder)
            if !existing.isEmpty {
                guard await Self.replaceQuestion(existing, of: exporter.files.count, in: folder).beginSheetModal(for: window) == .alertFirstButtonReturn else { return }
                await printWaitForSheets()
            }
            if let codes, await codes.check() != .goOn { return }
            let total = exporter.files.count, counted = WorkProgress(total: total)
            do {
                try await OutputWork.run(Self.exportTitle(exporter.count), total: total, on: window) { progress in
                    // Counted twice: the sheet's count goes with the sheet.
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask { try await exporter.writeFiles(to: folder, progress: progress) }
                        defer { counted.add(progress.done) }
                        try await group.waitForAll()
                    }
                }
            } catch {
                await printWaitForSheets()
                let alert = Self.stoppedExport(error, written: counted.done, of: total, in: folder)
                // With another sheet up, it follows that one.
                if isBadgeOpen { await alert.beginSheetModal(for: window) } else { alert.runModal() }
            }
        }
    }

    private static func exportTitle(_ count: Int) -> String { count == 1 ? "Exporting the badge…" : "Exporting \(count.formatted()) badges…" }

    /// Asked before files already in the folder are written over.
    static func replaceQuestion(_ existing: [String], of total: Int, in folder: URL) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        let name = folder.lastPathComponent
        alert.messageText = existing.count == 1 ? "“\(existing[0])” already exists. Do you want to replace it?"
            : "\(existing.count.formatted()) of the \(total.formatted()) files already exist. Do you want to replace them?"
        alert.informativeText = existing.count == 1 ? "Replacing it overwrites the file in “\(name)”." : "Replacing them overwrites the files in “\(name)”."
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    /// Says what an export that didn't finish left behind.
    static func stoppedExport(_ error: any Error, written: Int, of total: Int, in folder: URL) -> NSAlert {
        let alert = NSAlert(), wasCanceled = error is CancellationError
        alert.alertStyle = wasCanceled ? .informational : .warning
        alert.messageText = wasCanceled ? "The export was stopped." : "Not every badge could be exported."
        let left = written == 0 ? "No files were saved." : "\(written.formatted()) of \(total.formatted()) files are in “\(folder.lastPathComponent)”."
        alert.informativeText = wasCanceled ? left : "\(error.localizedDescription) \(left)"
        return alert
    }

    // MARK: The card on its own

    private func exportPNG(of side: SideKind, design: BadgeDesign, assets: AssetStore, dpi: Double, codes: SignedCodeWatch) {
        guard let window else { return }
        let base = BadgeExport.baseName(of: badgeDocument)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = design.isDoubleSided ? BadgeExport.fileName(base, side: side, fileExtension: "png") : base + ".png"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.writePNG(of: side, design: design, assets: assets, dpi: dpi, codes: codes, to: url)
        }
    }

    /// Writes a side of the design where the save panel said.
    func writePNG(of side: SideKind, design: BadgeDesign, assets: AssetStore, dpi: Double, codes: SignedCodeWatch, to url: URL) {
        ifKeysAreStillHere(codes) { [self] in
            guard let data = BadgeExport.pngData(of: side, in: design, assets: assets, dpi: dpi) else {
                return showExportProblem("The \(side.title.lowercased()) couldn’t be drawn as a picture.")
            }
            writeExport([(data, url)])
        }
    }

    private func exportPNGsToFolder(design: BadgeDesign, assets: AssetStore, dpi: Double, codes: SignedCodeWatch) {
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
            guard response == .OK, let folder = panel.url else { return }
            self?.writePNGs(design: design, assets: assets, dpi: dpi, codes: codes, named: names, in: folder)
        }
    }

    /// Writes the design's sides into the folder that was chosen, asking first when files there would be written over.
    func writePNGs(design: BadgeDesign, assets: AssetStore, dpi: Double, codes: SignedCodeWatch, named names: [String], in folder: URL) {
        ifKeysAreStillHere(codes) { [self] in
            var files: [(Data, URL)] = []
            for (side, name) in zip(design.sides, names) {
                guard let data = BadgeExport.pngData(of: side, in: design, assets: assets, dpi: dpi) else {
                    return showExportProblem("The \(side.title.lowercased()) couldn’t be drawn as a picture.")
                }
                files.append((data, folder.appendingPathComponent(name)))
            }
            let existing = files.map { $0.1 }.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !existing.isEmpty else { return writeExport(files) }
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
            for (data, url) in files { try FinishedFile.save(data, to: url) }
        } catch {
            showExportProblem(error.localizedDescription)
        }
    }

    /// Says what went wrong, once the panel or the progress that's closing has gone. It's always said: with another sheet up, after
    /// that one, and when the badge has been closed, in a window of its own.
    func showExportProblem(_ detail: String) {
        Task {
            await Task.yield()
            await printWaitForSheets()
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "The badge couldn’t be exported."
            alert.informativeText = detail
            if let window, isBadgeOpen { await alert.beginSheetModal(for: window) } else { alert.runModal() }
        }
    }
}

/// Export choices remembered from one export to the next.
private enum ExportDefaults {
    static let pdfBleedKey = "ExportPDFIncludesBleed"
    static let pngResolutionKey = "ExportPNGResolution"
    static let pdfFilesKey = "ExportPDFFileEach"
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

/// What's asked before people's badges are exported: whose, which sides, one PDF or a file each, and the bleed or the resolution.
final class BadgeExportOptions: NSView {
    enum Kind { case pdf, png }

    let kind: Kind
    private let run: BadgeRun
    private let badgesPopup = NSPopUpButton(), sidesPopup = NSPopUpButton(), resolutionPopup = NSPopUpButton()
    private let oneRadio = NSButton(radioButtonWithTitle: "One PDF with Every Badge", target: nil, action: nil)
    private let eachRadio = NSButton(radioButtonWithTitle: "A PDF for Each Badge", target: nil, action: nil)
    private let bleedCheckbox = NSButton(checkboxWithTitle: "Include Bleed", target: nil, action: nil)

    var choice: BadgeChoice {
        get { run.choices[max(badgesPopup.indexOfSelectedItem, 0)] }
        set { badgesPopup.selectItem(at: run.choices.firstIndex(of: newValue) ?? 0); badgesChosen(nil) }
    }
    var sides: OutputSides {
        get { OutputSides.allCases[max(sidesPopup.indexOfSelectedItem, 0)] }
        set { sidesPopup.selectItem(at: OutputSides.allCases.firstIndex(of: newValue) ?? 0) }
    }
    var makesFileEach: Bool {
        get { eachRadio.state == .on }
        set { filesChosen(newValue ? eachRadio : oneRadio) }
    }
    var includesBleed: Bool { bleedCheckbox.state == .on }
    var dpi: Double { BadgeExport.resolutions[max(resolutionPopup.indexOfSelectedItem, 0)] }

    /// Whether it all goes in one file, saved where a save panel says.
    var makesOneFile: Bool {
        if kind == .pdf { return !makesFileEach || run.count(choice) == 1 }
        return run.count(choice) == 1 && sides.sides(of: run.design).count == 1
    }

    init(run: BadgeRun, kind: Kind) {
        self.run = run
        self.kind = kind
        super.init(frame: .zero)
        badgesPopup.autoenablesItems = false
        for choice in run.choices {
            badgesPopup.addItem(withTitle: run.title(choice))
            badgesPopup.lastItem?.isEnabled = run.isAvailable(choice)
        }
        badgesPopup.target = self
        badgesPopup.action = #selector(badgesChosen(_:))
        badgesPopup.setAccessibilityLabel("Badges")
        sidesPopup.autoenablesItems = false
        for choice in OutputSides.allCases {
            sidesPopup.addItem(withTitle: choice.title)
            sidesPopup.lastItem?.isEnabled = choice.isAvailable(in: run.design)
        }
        sidesPopup.setAccessibilityLabel("Sides")
        var rows: [[NSView]] = [[NSTextField(labelWithString: "Badges:"), badgesPopup], [NSTextField(labelWithString: "Sides:"), sidesPopup]]
        switch kind {
        case .pdf:
            for radio in [oneRadio, eachRadio] {
                radio.target = self
                radio.action = #selector(filesChosen(_:))
            }
            bleedCheckbox.state = UserDefaults.standard.bool(forKey: ExportDefaults.pdfBleedKey) ? .on : .off
            bleedCheckbox.toolTip = "Adds \(LengthUnit.millimeters.format(run.design.margins.bleed)) past each edge, for printers and print shops that trim"
            rows += [[NSTextField(labelWithString: "Save:"), oneRadio], [NSGridCell.emptyContentView, eachRadio], [NSGridCell.emptyContentView, bleedCheckbox]]
        case .png:
            for dpi in BadgeExport.resolutions { resolutionPopup.addItem(withTitle: "\(Int(dpi)) dpi") }
            resolutionPopup.selectItem(at: BadgeExport.resolutions.firstIndex(of: UserDefaults.standard.double(forKey: ExportDefaults.pngResolutionKey)) ?? 0)
            resolutionPopup.setAccessibilityLabel("Resolution")
            rows.append([NSTextField(labelWithString: "Resolution:"), resolutionPopup])
        }
        exportOptionsLayout(NSGridView(views: rows), in: self)
        sides = .standard(for: run.design)
        makesFileEach = UserDefaults.standard.bool(forKey: ExportDefaults.pdfFilesKey)
        choice = run.standardChoice
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// One badge is one file either way.
    @objc private func badgesChosen(_ sender: Any?) {
        for radio in [oneRadio, eachRadio] { radio.isEnabled = run.count(choice) > 1 }
    }

    @objc private func filesChosen(_ sender: NSButton) {
        oneRadio.state = sender === oneRadio ? .on : .off
        eachRadio.state = sender === eachRadio ? .on : .off
    }

    /// Keeps the options for the next export.
    func remember() {
        switch kind {
        case .pdf:
            UserDefaults.standard.set(includesBleed, forKey: ExportDefaults.pdfBleedKey)
            UserDefaults.standard.set(makesFileEach, forKey: ExportDefaults.pdfFilesKey)
        case .png:
            UserDefaults.standard.set(dpi, forKey: ExportDefaults.pngResolutionKey)
        }
    }

    func exporter(baseName: String) -> BadgeExporter {
        BadgeExporter(run: run, choice: choice, sides: sides.sides(of: run.design), format: kind == .pdf ? .pdf(includesBleed: includesBleed) : .png(dpi: dpi),
                      baseName: baseName)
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
