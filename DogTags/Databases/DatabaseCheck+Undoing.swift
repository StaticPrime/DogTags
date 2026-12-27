#if DEBUG
import AppKit
import DogTagsKit

// What Undo, a second refresh and a window closed at an awkward moment leave behind.

extension DatabaseCheck {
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
