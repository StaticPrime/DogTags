#if DEBUG
import AppKit
import DogTagsKit

// What Undo, a second refresh and a window closed at an awkward moment leave behind.

extension DatabaseCheck {
    static func checkUndoing() async {
        // A link that's undone.
        let again = Bench()
        _ = database()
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
}
#endif
