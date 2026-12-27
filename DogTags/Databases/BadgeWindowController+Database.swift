import AppKit
import DogTagsKit

// Data ▸ Link to Database…, and Refresh Records for a badge that's linked to one. What's done with the rows is the same as for a file, and is
// in `+Records`. Nothing here connects to anything unless somebody has just chosen a command that does.

extension BadgeWindowController {
    /// Every badge that's open, its window put away or not.
    static var all: [BadgeWindowController] { NSApp.windows.compactMap { $0.windowController as? BadgeWindowController }.filter { $0.document != nil } }

    /// Brings records in from a database, and remembers it to refresh from if that's wanted.
    @objc func dtLinkDatabase(_ sender: Any?) {
        commandsFinishTyping()
        guard window?.attachedSheet == nil else { return NSSound.beep() }
        // A badge that's linked to one already starts with that.
        let link = controller.data.source.flatMap { $0.database == nil ? nil : DatabaseConnections.shared.link($0.id) }
        databaseAsk(DatabaseSheetModel(purpose: .linking, connections: .shared, known: link?.content, connection: link?.connection)) { [weak self] in self?.databaseBringIn($0) }
    }

    private func databaseAsk(_ model: DatabaseSheetModel, finish: @escaping (DatabaseAnswer) -> Void) {
        guard let window, window.attachedSheet == nil else { return }
        #if DEBUG
        databaseSheetModel = model
        #endif
        DatabaseSheet.present(on: window, model: model, finish: finish)
    }

    /// Asks where the columns of what was read go, then puts the rows in the badge.
    private func databaseBringIn(_ answer: DatabaseAnswer) {
        recordsAsk(about: ReadTable(answer), purpose: answer.staysLinked ? .linking : .importing) { [weak self] outcome in
            self?.recordsKeep(outcome, actionName: answer.staysLinked ? "Link to Database" : "Import Records") { source in
                DatabaseConnections.shared.remember(answer.link, for: source.id)
            }
        }
    }

    // MARK: Refreshing

    /// Reads the database again and brings the records up to date with it. What's missing (the way there on another Mac, or the password) is
    /// asked for first.
    func databaseRefresh(_ source: LinkedSource) {
        let connections = DatabaseConnections.shared, name = DatabaseNames.shown(source.fileName)
        guard let link = connections.link(source.id) else {
            return databaseAskAgain(source, why: "This badge was linked on another Mac, or its connection has been forgotten. Connect to the database here to go on refreshing from it.")
        }
        guard let connection = connections.connection(link.connection) else {
            return databaseAskAgain(source, link: link, why: "The connection to “\(name)” has been forgotten on this Mac. Type it again to go on.")
        }
        guard connection.password != .asked else {
            return databaseAskAgain(source, link: link, why: "The password isn’t kept on this Mac. Type it to go on.", at: .password)
        }
        Task {
            do {
                let password = try await connections.password(for: connection)
                let (rows, place) = try await recordsWork("Reading “\(name)”…") {
                    let (reader, place) = try await DatabaseReader.open(connection.place, password: password)
                    defer { reader.close() }
                    return (try await reader.rows(of: link.content), place)
                }
                connections.wasUsed(connection.id, at: place)
                await databaseRefresh(source, with: DatabaseAnswer(connection: connection.id, content: link.content, kind: place.kind, name: DatabaseNames.name(of: link.content, in: place), rows: rows, staysLinked: true))
            } catch is CancellationError {
            } catch {
                databaseCantRefresh(source, link: link, at: connection.place, error)
            }
        }
    }

    private func databaseRefresh(_ source: LinkedSource, with answer: DatabaseAnswer) async {
        // It can be unlinked, or closed, while it's read. (Asking for a link that was let go of would bring it back.)
        guard document != nil, controller.data.source?.id == source.id else { return }
        let known = DatabaseConnections.shared.link(source.id)
        // Another table or query than before, or, where nothing's known of before or it's reached another way, than what the badge calls it.
        let isOther = known.map { $0.content != answer.content } == true || (known?.connection != answer.connection && source.fileName != answer.name)
        // What's left out is said once, and again only when there's more of it.
        await recordsRefresh(with: ReadTable(answer), source: source, isOther: isOther, leftOut: answer.rows.skippedColumns.filter { known?.skippedColumns.contains($0) != true }) {
            DatabaseConnections.shared.remember(answer.link, for: $0.id)
        }
    }

    /// Shows how the database is reached, to put it right and go on.
    private func databaseAskAgain(_ source: LinkedSource, link: KeptDatabaseLink? = nil, why: String, at place: DatabaseSheetModel.Place? = nil, asksForFolder: Bool = false) {
        let model = DatabaseSheetModel(purpose: .refreshing(source, why: why), connections: .shared, known: link?.content, connection: link?.connection, at: place, asksForFolder: asksForFolder)
        databaseAsk(model) { [weak self] answer in
            Task { await self?.databaseRefresh(source, with: answer) }
        }
    }

    private func databaseCantRefresh(_ source: LinkedSource, link: KeptDatabaseLink, at place: DatabasePlace, _ error: any Error) {
        // It can be unlinked, or its window closed, while it's read.
        guard let window, document != nil, window.attachedSheet == nil, controller.data.source?.id == source.id else { return }
        let why = DatabaseNames.words(for: error, at: place)
        // What's missing is asked for at once.
        if error as? DatabaseError == .changesBesideFile, case let .file(file) = place, !file.isByFolder { return databaseAskAgain(source, link: link, why: why, asksForFolder: true) }
        switch error {
        case is DatabasePasswordProblem, DatabaseError.signInRefused: return databaseAskAgain(source, link: link, why: why, at: .password)
        case is DatabaseDoor.Gone: return databaseAskAgain(source, link: link, why: why)
        default: break
        }
        let alert = NSAlert()
        alert.messageText = "“\(DatabaseNames.shown(source.fileName))” couldn’t be read."
        alert.informativeText = "\(why)\n\nThe records stay as they are."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Connection…")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertSecondButtonReturn else { return }
            // Once the alert has gone, so the window can take the next sheet.
            DispatchQueue.main.async { self?.databaseAskAgain(source, link: link, why: why) }
        }
    }
}

extension DatabaseAnswer {
    /// What this Mac keeps of it, for a badge that stays linked.
    var link: KeptDatabaseLink { KeptDatabaseLink(connection: connection, content: content, skippedColumns: rows.skippedColumns) }
}

#if DEBUG
/// The sheet last shown, for checks and snapshots.
private(set) weak var databaseSheetModel: DatabaseSheetModel?
#endif
