import AppKit
import DogTagsKit
import SwiftUI
import UniformTypeIdentifiers

// Data ▸ Add, Duplicate and Delete Record; Import, Export, Link, Refresh and Unlink; and Match Photos. Each changes the badge as
// one undo step. (Edit Fields… is in `+DataLayers`, Show Next Record and its neighbors in `+ShownRecord`, the picture commands in
// `+Photos`, and what's only about databases in `Databases/BadgeWindowController+Database`.)
//
// Commands that ask for a file have two halves: the panel, and what's done with what was chosen, which files dropped on the
// Records tab go straight to.

extension DesignController {
    /// The window this badge is edited in.
    var badgeWindow: BadgeWindowController? { document?.windowControllers.lazy.compactMap { $0 as? BadgeWindowController }.first }

    /// The records a command works on: the ones selected in the list, or the one on the card when it isn't one of them (gone on to
    /// while the list was put away).
    var commandRecordIDs: Set<RecordID> {
        if let shown = state.shownRecordID, !state.selectedRecordIDs.contains(shown) { return [shown] }
        return state.selectedRecordIDs
    }

    /// Takes records' pictures in a field away, as one undo step.
    func removePictures(in field: DataField, of records: Set<RecordID>) {
        editData(records.count == 1 ? "Remove Picture" : "Remove Pictures") { data in
            for index in data.records.indices where records.contains(data.records[index].id) { data.records[index].pictures[field.id] = nil }
        }
    }
}

extension BadgeWindowController {
    /// Checks these commands' items; nil for items that aren't theirs.
    func validateRecordItem(_ item: NSMenuItem) -> Bool? {
        let isFree = window?.attachedSheet == nil, data = controller.data
        switch item.action {
        case #selector(BadgeCommands.dtAddRecord(_:)), #selector(BadgeCommands.dtImportRecords(_:)), #selector(BadgeCommands.dtLinkFile(_:)),
             #selector(BadgeCommands.dtLinkDatabase(_:)):
            return isFree
        case #selector(BadgeCommands.dtDuplicateRecords(_:)):
            let ids = controller.commandRecordIDs
            item.title = ids.count > 1 ? "Duplicate \(ids.count.formatted()) Records" : "Duplicate Record"
            return isFree && !ids.isEmpty
        case #selector(BadgeCommands.dtDeleteRecords(_:)):
            let ids = controller.commandRecordIDs
            item.title = ids.count > 1 ? "Delete \(ids.count.formatted()) Records" : "Delete Record"
            return isFree && !ids.isEmpty
        case #selector(BadgeCommands.dtExportRecords(_:)), #selector(BadgeCommands.dtMatchPhotos(_:)):
            return isFree && !data.records.isEmpty
        case #selector(BadgeCommands.dtRefreshLinkedFile(_:)), #selector(BadgeCommands.dtUnlinkFile(_:)):
            return isFree && data.source != nil
        default:
            return nil
        }
    }

    // MARK: Records

    /// Adds an empty record, shows it on the card and in the list, and puts the keyboard in its first field.
    @objc func dtAddRecord(_ sender: Any?) {
        commandsFinishTyping()
        guard window?.attachedSheet == nil else { return NSSound.beep() }
        recordsShowTab()
        if inspectorItem.isCollapsed { inspectorItem.animator().isCollapsed = false }
        // The inspector shows the layers selected on the card before the record.
        controller.select([])
        let id = controller.addRecord()
        controller.showRecord(id)
        RecordFocusRequest.shared.ask(for: id)
    }

    @objc func dtDuplicateRecords(_ sender: Any?) {
        commandsFinishTyping()
        recordsDuplicate(controller.commandRecordIDs)
    }

    @objc func dtDeleteRecords(_ sender: Any?) {
        commandsFinishTyping()
        recordsDelete(controller.commandRecordIDs)
    }

    /// Copies records, each right after its original, with serial numbers of their own. The copies are selected.
    func recordsDuplicate(_ ids: Set<RecordID>) {
        guard !ids.isEmpty else { return NSSound.beep() }
        var copies: [RecordID] = []
        controller.editData(ids.count == 1 ? "Duplicate Record" : "Duplicate Records") { copies = $0.duplicateRecords(ids) }
        controller.selectRecords(Set(copies))
        if let first = copies.first, copies.count == 1 || state.shownRecordID != nil { controller.showRecord(first) }
    }

    /// Deletes records. If they were the ones selected, the one after them is selected, as if it had moved up, and shown if one of
    /// them was on the card. Rows deleted from their menu without being selected leave the selection and the card as they are.
    func recordsDelete(_ ids: Set<RecordID>) {
        let records = controller.data.records
        guard let first = records.firstIndex(where: { ids.contains($0.id) }) else { return NSSound.beep() }
        // In a search it's the next one found: selecting somebody who can't be seen would let the next Delete take them.
        let found = RecordsListModel.onScreen(for: controller)?.matches
        func canBeNext(_ record: BadgeRecord) -> Bool { !ids.contains(record.id) && found?.contains(record.id) ?? true }
        let next = (records[first...].first(where: canBeNext) ?? records[..<first].last(where: canBeNext))?.id
        let wasShown = state.shownRecordID.map(ids.contains) ?? false, current = controller.commandRecordIDs
        controller.deleteRecords(ids)
        guard let next, !current.isEmpty, current.isSubset(of: ids) else { return }
        controller.selectRecords([next])
        if wasShown { controller.showRecord(next) }
    }

    /// Shows the records in the sidebar, opening it if it's closed.
    private func recordsShowTab() { dtShowSidebarTab(SidebarTab.records.rawValue) }

    // MARK: Importing

    /// The kinds of file records come from.
    static let recordFileTypes: [UTType] = TableFormat.allCases.map(\.contentType) + [.plainText] + [UTType(filenameExtension: "xlsm")].compactMap(\.self)

    @objc func dtImportRecords(_ sender: Any?) {
        recordsChooseFile("Choose a spreadsheet or text file to import records from.", prompt: "Choose") { [weak self] in self?.recordsImport(from: $0) }
    }

    /// Imports, and remembers the file to refresh from.
    @objc func dtLinkFile(_ sender: Any?) {
        recordsChooseFile("Choose the spreadsheet or text file to keep this badge’s records up to date with.", prompt: "Choose") { [weak self] in
            self?.recordsImport(from: $0, isLink: true)
        }
    }

    private func recordsChooseFile(_ message: String, prompt: String, chosen: @escaping (URL) -> Void) {
        commandsFinishTyping()
        guard let window, window.attachedSheet == nil else { return NSSound.beep() }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.recordFileTypes
        panel.message = message
        panel.prompt = prompt
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            // Once the panel has gone, so the window can take the next sheet.
            DispatchQueue.main.async { chosen(url) }
        }
    }

    /// Reads a file, then asks where its columns go.
    func recordsImport(from file: URL, isLink: Bool = false) {
        commandsFinishTyping()
        Task { [weak self] in
            guard let read = await self?.recordsRead(file) else { return }
            self?.recordsAsk(about: read, purpose: isLink ? .linking : .importing) { [weak self] in
                self?.recordsKeep($0, actionName: isLink ? "Link to File" : "Import Records") { try LinkedFiles.remember(file, for: $0.id) }
            }
        }
    }

    /// How tall a sheet's list is, so the sheet stays in a small window and makes use of a large one. `besides` is the height of the
    /// rest of the sheet.
    private static func recordsListHeight(in window: NSWindow, besides rest: Double) -> Double {
        min(max(window.contentLayoutRect.height - rest, 150), 300)
    }

    /// Puts what an import made in the badge, as one undo step, shows the first record it added, and says what was left out. When it made
    /// a link, `remember` keeps what that leads to on this Mac.
    func recordsKeep(_ outcome: ImportSheetModel.Outcome, actionName: String, remember: (LinkedSource) throws -> Void) {
        let before = controller.data, known = Set(before.records.map(\.id)), isLink = outcome.data.source?.id != before.source?.id
        if isLink, let source = outcome.data.source {
            do { try remember(source) } catch {
                return commandsShowProblem("“\(source.fileName)” couldn’t be linked.", detail: error.localizedDescription)
            }
        }
        controller.editData(actionName) { $0 = outcome.data }
        if isLink, let old = before.source { recordsForget(old) }
        recordsShowTab()
        if let added = outcome.data.records.first(where: { !known.contains($0.id) }) {
            controller.selectRecords([added.id])
            controller.showRecord(added.id)
        }
        recordsTellAfterwards(outcome.result)
    }

    /// Reads a file's tables, or says why it can't.
    private func recordsRead(_ file: URL, encoding: TableEncoding? = nil) async -> ReadTable? {
        do {
            return try await recordsWork("Reading “\(file.lastPathComponent)”…") { try ReadTable.read(file, encoding: encoding) }
        } catch is CancellationError {
            return nil
        } catch {
            commandsShowProblem("“\(file.lastPathComponent)” couldn’t be read.", detail: error.localizedDescription)
            return nil
        }
    }

    /// Shows the sheet that says where a file's columns go. `finish` is called with what to put in the badge once it has closed.
    @discardableResult
    func recordsAsk(about file: ReadTable, purpose: ImportSheetModel.Purpose, finish: @escaping (ImportSheetModel.Outcome) -> Void) -> ImportSheetModel? {
        guard let window, window.attachedSheet == nil else { return nil }
        let model = ImportSheetModel(file, data: controller.data, purpose: purpose)
        PhotoSheet.present(on: window, title: model.title, cleanUp: { model.stop() }) { [controller] close in
            ImportSheet(model: model, listHeight: Self.recordsListHeight(in: window, besides: 280), done: {
                guard let data = controller?.data, let outcome = model.finished(in: data) else { return }
                close()
                finish(outcome)
            }, cancel: close)
        }
        #if DEBUG
        recordsSheetModel = model
        #endif
        return model
    }

    /// Says what was left out or needs a look, if anything was.
    private func recordsTellAfterwards(_ result: ImportResult, leftOut: [String] = []) {
        guard let (message, detail) = ImportSummary.afterwards(result, leftOut: leftOut) else { return }
        commandsShowProblem(message, detail: detail)
    }

    // MARK: The linked file or database

    /// Reads the linked file or database again and brings the records up to date with it.
    @objc func dtRefreshLinkedFile(_ sender: Any?) {
        commandsFinishTyping()
        guard let source = controller.data.source, window?.attachedSheet == nil else { return NSSound.beep() }
        guard source.database == nil else { return databaseRefresh(source) }
        Task {
            let bookmark = LinkedFiles.bookmark(for: source.id)
            do {
                let found = try await recordsWork("Looking for “\(source.fileName)”…") { bookmark.flatMap(LinkedFiles.file(from:)) }
                guard let found else { return recordsAskWhere(source) }
                if found.isStale { try? LinkedFiles.remember(found.url, for: source.id) }
                await recordsRefresh(from: found.url, source: source)
            } catch {}
        }
    }

    /// Asks for a linked file that isn't where it was, or was linked on another Mac.
    private func recordsAskWhere(_ source: LinkedSource) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "“\(source.fileName)” can’t be found."
        alert.informativeText = LinkedFiles.bookmark(for: source.id) == nil ? "It may have been linked on another Mac. Choose the file on this one to go on refreshing from it."
            : "It may have been deleted, or be on a disk that isn’t connected. The records stay as they are."
        alert.addButton(withTitle: "Locate…")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            DispatchQueue.main.async {
                self?.recordsChooseFile("Choose “\(source.fileName)”.", prompt: "Choose") { file in
                    Task { await self?.recordsRefresh(from: file, source: source, isLocated: true) }
                }
            }
        }
    }

    /// Brings the records up to date with a linked file. One that has just been located is remembered, once it's been read.
    func recordsRefresh(from file: URL, source: LinkedSource, isLocated: Bool = false) async {
        guard let read = await recordsRead(file, encoding: source.encoding) else { return }
        await recordsRefresh(with: read, source: source, remember: isLocated ? { try LinkedFiles.remember(file, for: $0.id) } : nil)
    }

    /// Brings the records up to date with what has just been read. `remember` keeps the way to it, when that's new, once the records are in the
    /// badge. `leftOut` names a database's columns that hold no text, when that hasn't been said before. With `isOther` it's something else that was
    /// read from now on, which makes it another link: Undo goes back to this one, and to what it leads to.
    func recordsRefresh(with read: ReadTable, source: LinkedSource, isOther: Bool = false, leftOut: [String] = [], remember: ((LinkedSource) throws -> Void)? = nil) async {
        // It can be unlinked while it's read.
        guard controller.data.source?.id == source.id else { return }
        var source = source
        source.fileName = read.fileName
        source.database = read.database
        let sheet = read.table(named: source.sheetName), realigned = sheet.flatMap { RecordImport.realigned(source.options, to: $0) }
        // A file emptied by mistake doesn't take everyone with it, whether its headings are left or not.
        guard (sheet.map { [$0] } ?? read.tables).contains(where: { $0.hasRows(under: realigned?.hasHeader ?? false) }) else {
            return commandsShowProblem("“\(read.fileName)” has no records in it now.", detail: "Nothing was changed in the badge.")
        }
        guard let table = sheet, var options = realigned else {
            // Its columns, or its sheet, aren't the ones it was linked with.
            // (It says there which columns are left out.)
            recordsAsk(about: read, purpose: .remapping(source)) { [weak self] outcome in self?.recordsKeepRefresh(outcome, isOther: isOther, remember: remember) }
            return
        }
        let data = controller.data, updated = options
        do {
            var outcome = try await recordsWork("Refreshing from “\(read.fileName)”…") { Self.recordsOutcome(of: table, options: updated, data: data) }
            // Something was typed while it was worked out.
            guard controller.data == data else { return await recordsRefresh(with: read, source: source, isOther: isOther, leftOut: leftOut, remember: remember) }
            if outcome.result.removed > 0 {
                let answer = await recordsAskAboutMissing(outcome, before: data, fileName: read.fileName)
                guard controller.data == data else { return await recordsRefresh(with: read, source: source, isOther: isOther, leftOut: leftOut, remember: remember) }
                switch answer {
                case .alertSecondButtonReturn: break
                case .alertFirstButtonReturn:
                    guard case let .update(key, _) = options.mode else { return }
                    options.mode = .update(matching: key, removesMissing: false)
                    outcome = Self.recordsOutcome(of: table, options: options, data: data)
                default: return
                }
            }
            // Whether to delete is asked again next time.
            source.options = updated
            source.refreshed = Date()
            outcome.data.source = source
            recordsKeepRefresh(outcome, isOther: isOther, leftOut: leftOut, remember: remember)
        } catch {}
    }

    private nonisolated static func recordsOutcome(of table: DataTable, options: ImportOptions, data: BadgeData) -> ImportSheetModel.Outcome {
        var changed = data
        let result = RecordImport.apply(table, options: options, to: &changed)
        return ImportSheetModel.Outcome(data: changed, result: result)
    }

    /// Puts what a refresh made in the badge, as one undo step.
    private func recordsKeepRefresh(_ outcome: ImportSheetModel.Outcome, isOther: Bool, leftOut: [String] = [], remember: ((LinkedSource) throws -> Void)?) {
        var outcome = outcome
        let old = controller.data.source
        if isOther { outcome.data.source?.id = UUID() }
        controller.editData("Refresh Records") { $0 = outcome.data }
        recordsShowTab()
        if let source = outcome.data.source {
            LinkedFiles.note(ImportSummary.outcome(outcome.result), for: source)
            do { try remember?(source) } catch {
                return commandsShowProblem("The records are up to date, but DogTags can’t remember where “\(source.fileName)” is.", detail: error.localizedDescription)
            }
        }
        if isOther, let old { recordsForget(old) }
        recordsTellAfterwards(outcome.result, leftOut: leftOut)
    }

    /// Asks before a refresh deletes the people who have gone from the file or the database.
    private func recordsAskAboutMissing(_ outcome: ImportSheetModel.Outcome, before: BadgeData, fileName: String) async -> NSApplication.ModalResponse {
        guard let window else { return .cancel }
        let alert = Self.recordsMissingQuestion(outcome, before: before, fileName: fileName)
        return await alert.beginSheetModal(for: window)
    }

    static func recordsMissingQuestion(_ outcome: ImportSheetModel.Outcome, before: BadgeData, fileName: String) -> NSAlert {
        let kept = Set(outcome.data.records.map(\.id)), gone = before.records.filter { !kept.contains($0.id) }
        let names = gone.prefix(8).map { before.title(of: $0) }
        let list = gone.count > names.count ? names.joined(separator: ", ") + " and \((gone.count - names.count).formatted()) more" : names.formatted(.list(type: .and))
        let alert = NSAlert()
        alert.messageText = gone.count == 1 ? "1 record isn’t in “\(fileName)” any more. Delete it?" : "\(gone.count.formatted()) records aren’t in “\(fileName)” any more. Delete them?"
        alert.informativeText = "\(list). Their pictures are only in this badge."
        // Return keeps them.
        alert.addButton(withTitle: gone.count == 1 ? "Keep Record" : "Keep Records")
        alert.addButton(withTitle: gone.count == 1 ? "Delete Record" : "Delete Records").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    /// Lets go of the linked file or database. The records stay.
    @objc func dtUnlinkFile(_ sender: Any?) {
        commandsFinishTyping()
        guard let source = controller.data.source else { return NSSound.beep() }
        controller.editData("Unlink Records") { $0.source = nil }
        recordsForget(source)
    }

    /// Forgets the way to what the badge was linked to, unless a copy of the badge that's open still goes there. Undo brings it back.
    func recordsForget(_ source: LinkedSource) {
        guard !Self.all.contains(where: { $0 !== self && $0.controller.data.source?.id == source.id }) else { return }
        if source.database == nil { LinkedFiles.forget(source.id) } else { DatabaseConnections.shared.forget(link: source.id) }
    }

    // MARK: Exporting

    @objc func dtExportRecords(_ sender: Any?) {
        commandsFinishTyping()
        let data = controller.data, selected = state.selectedRecordIDs
        guard let window, window.attachedSheet == nil, !data.records.isEmpty else { return NSSound.beep() }
        let hasPictures = data.records.contains { !$0.pictures.isEmpty }
        let options = ExportRecordsOptionsView(total: data.records.count, selected: selected.count, hasPictures: hasPictures)
        let panel = NSSavePanel()
        options.attach(to: panel)
        panel.nameFieldStringValue = BadgeExport.baseName(of: badgeDocument) + " Records"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            let format = options.format, records = options.isSelectionOnly ? selected : nil
            DispatchQueue.main.async { Task { await self?.recordsExport(data, only: records, to: url, as: format) } }
        }
    }

    /// Writes records to a file.
    func recordsExport(_ data: BadgeData, only records: Set<RecordID>?, to file: URL, as format: TableFormat) async {
        do {
            try await recordsWork("Exporting…") { try RecordsExport.file(data, only: records, format: format).write(to: file, options: .atomic) }
        } catch is CancellationError {
        } catch {
            commandsShowProblem("The records couldn’t be exported.", detail: error.localizedDescription)
        }
    }

    // MARK: Photos for many people

    @objc func dtMatchPhotos(_ sender: Any?) {
        commandsFinishTyping()
        guard let window, window.attachedSheet == nil, !controller.data.records.isEmpty else { return NSSound.beep() }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = RecordPhotoImport.readableTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.message = "Choose a folder of photos, or the photos. Each is matched to a person by its file’s name."
        panel.prompt = "Choose"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            let urls = panel.urls
            DispatchQueue.main.async { self?.recordsMatchPhotos(in: urls) }
        }
    }

    /// Finds the pictures in files and folders and whose they are, then asks before adding them.
    func recordsMatchPhotos(in urls: [URL]) {
        commandsFinishTyping()
        let data = controller.data
        guard !data.records.isEmpty else {
            return commandsShowProblem("There’s nobody to match photos to yet.", detail: "Add or import records first.")
        }
        Task {
            do {
                let (found, matches, titles) = try await recordsWork("Looking through the photos…") {
                    let found = PictureFiles.find(in: urls)
                    return (found, PictureMatching.match(found.pictures.map(\.lastPathComponent), to: data), data.titles())
                }
                // Something was typed while they were looked through.
                guard controller.data == data else { return recordsMatchPhotos(in: urls) }
                guard !found.pictures.isEmpty else {
                    return commandsShowProblem("There are no photos there.", detail: "Choose a folder with JPEG, PNG, HEIC, TIFF, GIF, BMP or WebP pictures in it.")
                }
                recordsAsk(about: MatchPhotosModel(found, matches: matches, design: controller.design, titles: titles))
            } catch {}
        }
    }

    private func recordsAsk(about model: MatchPhotosModel) {
        guard let window, window.attachedSheet == nil else { return }
        #if DEBUG
        recordsMatchModel = model
        #endif
        PhotoSheet.present(on: window, title: "Match Photos", cleanUp: { model.stop() }) { close in
            MatchPhotosSheet(model: model, listHeight: Self.recordsListHeight(in: window, besides: 236), add: { [weak self] in
                model.start { outcome in
                    close()
                    self?.recordsKeepPhotos(outcome, at: model.destination, replaces: model.replaces)
                }
            }, cancel: close)
        }
    }

    private func recordsKeepPhotos(_ outcome: MatchPhotosModel.Outcome, at destination: PictureDestination, replaces: Bool) {
        var outcome = outcome
        // A photo dropped just before the sheet opened can come in while it's up.
        if !replaces, case let .field(field) = destination {
            let filled = Set(controller.data.records.filter { $0.pictures[field] != nil }.map(\.id))
            outcome.failures += outcome.photos.filter { filled.contains($0.record) }.map { ($0.photo.name ?? "Photo", "The person has a photo already.") }
            outcome.photos.removeAll { filled.contains($0.record) }
        }
        if !outcome.photos.isEmpty {
            let controller = controller!
            controller.perform(outcome.photos.count == 1 ? "Add Photo" : "Add Photos", update: [.data, .content]) { design in
                design = MatchPhotosModel.adding(outcome, at: destination, to: design) { controller.addAsset($0.data, fileExtension: $0.fileExtension) }
            }
            recordsShowTab()
        }
        guard !outcome.failures.isEmpty else { return }
        let shown = outcome.failures.prefix(10).map { "“\($0.name)”: \($0.reason)" }
        let more = outcome.failures.count - shown.count
        commandsShowProblem("\(ImportSummary.count(outcome.failures.count, "photo")) couldn’t be used.",
                            detail: (shown + (more > 0 ? ["And \(more.formatted()) more."] : [])).joined(separator: "\n"))
    }

    // MARK: A picture for one person

    /// Puts a picture that was dropped in a record: in `field`, or the likeliest for a photo. False when there's no picture.
    @discardableResult
    func recordsTakeDroppedPicture(from pasteboard: NSPasteboard, for record: RecordID, field: FieldID? = nil) -> Bool {
        let design = controller.design, contents = RecordsDrop.contents(of: pasteboard)
        guard RecordsDrop.isOnePicture(contents), let person = design.data.record(id: record), window?.attachedSheet == nil else { return false }
        let destination = field.map(PictureDestination.field) ?? design.pictureDestinations(for: .photo)[0]
        let choice = PhotoTarget.Choice(destination: destination, title: design.pictureFieldName(of: destination), use: design.pictureUse(of: destination))
        let target = PhotoTarget(record: record, recordTitle: design.data.title(of: person), choices: [choice])
        if case let .pictures(files)? = contents {
            photoRead(.file(files[0]), at: destination, for: target)
            return true
        }
        CanvasDrop.receive(pasteboard) { [weak self] pictures in
            guard let self, let picture = pictures.first else { return NSSound.beep() }
            Task {
                do {
                    let photo = try await PictureWork.run { try RecordPhotoImport.photo(from: picture.data) { FaceFinder.crop(of: $0, for: choice.use) } }
                    self.controller.keepPhoto(photo, at: destination, in: record, actionName: "Choose Photo")
                } catch {
                    self.commandsShowProblem("The picture couldn’t be used.", detail: error.localizedDescription)
                }
            }
        }
        return true
    }
}

#if DEBUG
/// The sheets last shown, for checks and snapshots.
private(set) weak var recordsSheetModel: ImportSheetModel?
private(set) weak var recordsMatchModel: MatchPhotosModel?
#endif
