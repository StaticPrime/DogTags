#if DEBUG
import AppKit
import DogTagsKit

// What Undo, a second refresh and a window closed at an awkward moment leave behind.

extension DatabaseCheck {
    /// Refreshes from a table that has gone, and goes on from another one.
    private static func goOn(from name: String, in bench: Bench) async -> Bool {
        let before = databaseSheetModel, last = bench.controller.data.source?.refreshed
        bench.window.dtRefreshLinkedFile(nil)
        guard await answer("Connection…", in: bench) != nil, await wait(5, until: { databaseSheetModel !== before && isOnScreen("Connect", in: bench.sheet) }), let model = databaseSheetModel, let sheet = bench.sheet else { return false }
        try? await Task.sleep(for: .milliseconds(150))
        returnKey(in: sheet)
        guard await wait(5, until: { model.step == .contents && model.working == nil }) else { return false }
        model.select(model.shownItems.first { $0.name == name })
        returnKey(in: sheet)
        let isDone = await wait(8) { bench.controller.data.source?.refreshed != last && bench.sheet == nil }
        await FieldsCheck.endEvent()
        return isDone
    }

    static func checkUndoing() async {
        // Another table instead of one that has gone, which was a mistake.
        let bench = Bench(), database = database(), staff = DatabaseContent.table(DatabaseTable(schema: "public", name: "staff"))
        guard let source = await link(bench) else {
            check("it links", false)
            return await clear(bench)
        }
        await FieldsCheck.endEvent()
        let rows = database.contents.rows["staff"]
        database.change {
            $0.rows["staff"] = nil
            $0.rows["former"] = DatabaseRows("Full Name,Level,ID Number\nIvo Marek,7,E-001")
            $0.tables.append(DatabaseTable(schema: "public", name: "former"))
        }
        check("another table can be gone on from", await goOn(from: "former", in: bench) && bench.controller.data.source?.fileName == "former in hr" && bench.names.contains("Ivo Marek"), bench.controller.data.source?.fileName ?? "")
        bench.undo()
        await FieldsCheck.endEvent()
        check("Undo goes back to the one before", bench.controller.data.source == source && bench.names.contains("Ana Silva"), bench.controller.data.source?.fileName ?? "")
        database.change { $0.rows["staff"] = rows }
        check("and that's what is read again, and not the other", await refresh(bench) && database.log.asked.last == staff && bench.controller.data.source?.fileName == "staff in hr" && !bench.names.contains("Ivo Marek"),
              "\(String(describing: database.log.asked.last)) \(bench.controller.data.source?.fileName ?? "")")
        check("through the one connection", shared.connections.count == 1 && memory.count == 1 && shared.linkCount(of: shared.connections[0].id) == 1, "\(shared.connections.count) \(memory.count) \(shared.connections.first.map { shared.linkCount(of: $0.id) } ?? 0)")
        await clear(bench)

        // A link that's undone.
        let again = Bench()
        _ = self.database()
        guard await link(again) != nil else {
            check("it links", false)
            return await clear(again)
        }
        await FieldsCheck.endEvent()
        again.undo()
        await FieldsCheck.endEvent()
        check("a link that's undone isn't one", again.controller.data.source == nil && shared.connections.first.map { shared.linkCount(of: $0.id) } ?? 0 == 0, "\(shared.connections.first.map { shared.linkCount(of: $0.id) } ?? 0)")
        check("how it was connected to is there to choose still", shared.connections.count == 1 && memory.count == 1)
        again.redo()
        await FieldsCheck.endEvent()
        check("Redo links it again", again.controller.data.source.flatMap { shared.link($0.id) } != nil && shared.connections.first.map { shared.linkCount(of: $0.id) } == 1)
        check("and it refreshes", await refresh(again) && again.sheet == nil)
        again.undo()
        await FieldsCheck.endEvent()
        again.undo()
        await FieldsCheck.endEvent()
        guard await link(again) != nil else {
            check("it links again", false)
            return await clear(again)
        }
        await FieldsCheck.endEvent()
        again.window.dtUnlinkFile(nil)
        await shared.settle()
        check("then Unlink leaves nothing here", shared.connections.isEmpty && memory.count == 0, "\(shared.connections.count) \(memory.count)")
        await FieldsCheck.endEvent()
        again.undo()
        await FieldsCheck.endEvent()
        await shared.settle()
        check("Undo brings the link back, and the password", again.controller.data.source != nil && shared.connections.count == 1 && memory.count == 1)
        again.redo()
        await FieldsCheck.endEvent()
        await shared.settle()
        check("and Redo lets go of both again", again.controller.data.source == nil && shared.connections.isEmpty && memory.count == 0, "\(shared.connections.count) \(memory.count)")

        // The link goes with the field its rows are matched by.
        again.undo()
        await FieldsCheck.endEvent()
        var fields = FieldDraft(again.controller.design)
        fields.remove(Bench.number.id)
        again.window.applyFields(fields)
        await shared.settle()
        check("so does deleting the field its rows are matched by", again.controller.data.field(id: Bench.number.id) == nil && again.controller.data.source == nil && shared.connections.isEmpty && memory.count == 0,
              "\(again.controller.data.source?.fileName ?? "") \(shared.connections.count) \(memory.count)")
        await FieldsCheck.endEvent()
        again.undo()
        await FieldsCheck.endEvent()
        await shared.settle()
        check("which Undo brings back too", again.controller.data.source.flatMap { shared.link($0.id) } != nil && memory.count == 1)
        await clear(again)
    }

    static func checkHurrying() async {
        // Closed before there's anything to see.
        let bench = Bench(), database = database()
        guard await link(bench) != nil else {
            check("it links", false)
            return await clear(bench)
        }
        await FieldsCheck.endEvent()
        database.change { $0.reading = .takes(20) }
        bench.window.dtRefreshLinkedFile(nil)
        try? await Task.sleep(for: .milliseconds(200))
        let window = bench.window.window
        bench.end()
        try? await Task.sleep(for: .milliseconds(1_200))
        check("a window that's closed at once stays closed", window?.isVisible == false && window?.attachedSheet == nil && !NSApp.windows.contains { $0.isVisible && $0.title.hasPrefix("Reading") }, "\(window?.isVisible ?? false) \(window?.attachedSheet?.title ?? "")")
        check("and the server hears of it", await wait(5) { database.openCount == 0 }, "\(database.openCount)")
        if let sheet = window?.attachedSheet { window?.endSheet(sheet) }
        await clear(bench)

        // Closed while there's a question to ask about what was read.
        let asking = Bench()
        database.standIn()
        database.change { ($0.reading, $0.password) = (.answers, nil) }
        guard await link(asking, { $0.edit { $0.removesMissing = true } }) != nil else {
            check("it links", false)
            return await clear(asking)
        }
        await FieldsCheck.endEvent()
        database.change {
            $0.reading = .takes(0.4)
            $0.rows["staff"]?.table.rows.removeLast()
        }
        asking.window.dtRefreshLinkedFile(nil)
        try? await Task.sleep(for: .milliseconds(150))
        let closed = asking.window.window
        asking.end()
        try? await Task.sleep(for: .milliseconds(1_000))
        check("nor is anything asked over it", closed?.isVisible == false && closed?.attachedSheet == nil)
        if let sheet = closed?.attachedSheet { closed?.endSheet(sheet) }
        await clear(asking)
    }

    /// The keyboard alone, in a query.
    static func checkTyping() async {
        let bench = Bench(), text = "SELECT 1", database = database { $0.rows[text] = DatabaseRows(people) }
        guard let (sheet, model) = await connect(bench) else {
            check("it connects", false)
            return await clear(bench)
        }
        model.choice = .query
        guard await wait(5, until: { queryView(in: sheet) != nil }), let view = queryView(in: sheet) else {
            check("a query can be typed", false)
            return await clear(bench)
        }
        sheet.makeFirstResponder(view)
        for character in text { FieldsCheck.post(String(character), 0, in: sheet) }
        await wait(3) { model.query == text }
        try? await Task.sleep(for: .milliseconds(200))
        // (As the app hands it to its front window, which there's none of while the screen's locked.)
        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) { _ = sheet.performKeyEquivalent(with: event) }
        check("⌘↩ shows the rows", await wait(5) { firstRows(in: sheet)?.numberOfRows == 3 } && model.query == text && database.log.limits == [DatabaseSheetModel.previewRows], "\(model.query.debugDescription) \(database.log.limits)")
        sheet.makeFirstResponder(view)
        escape(in: sheet)
        check("Escape in the query closes the sheet, as anywhere in it", await wait(3) { bench.sheet == nil }, "\(String(describing: sheet.firstResponder)) \(model.query)")
        if let sheet = bench.sheet { bench.window.window?.endSheet(sheet) }
        await clear(bench)
    }
}
#endif
