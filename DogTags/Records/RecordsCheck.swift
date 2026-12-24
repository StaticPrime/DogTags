#if DEBUG
import AppKit
import DogTagsKit
import SwiftUI

/// `-DTRecordsCheck YES` checks the records list and inspector, importing, linking, exporting and matching photos, on badges of its
/// own with invented people, in a folder of its own that it deletes. It works the real window: the list's own drag, key and menu
/// methods, typing in the inspector's fields, and the sheets' own buttons. It prints a line for anything wrong, then
/// `DTRecordsCheck: n of m checks, passed`, and exits 1 if any failed. Nothing is chosen in a panel, printed or photographed.
enum RecordsCheck {
    static func runIfRequested() {
        RecordsDemo.runIfRequested()
        guard UserDefaults.standard.bool(forKey: "DTRecordsCheck") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task {
                NSApp.activate()
                await run()
                fflush(stdout)
                exit(failed == 0 ? 0 : 1)
            }
        }
    }

    private static var passed = 0
    private static var failed = 0

    private static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if condition {
            passed += 1
        } else {
            failed += 1
            print("DTRecordsCheck: FAILED \(name) \(detail())")
        }
    }

    private static func run() async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sections: [(String, () async -> Void)] = [
            ("list", checkList), ("commands", checkCommands), ("typing", checkTyping), ("several", checkSeveral), ("search", checkSearch),
            ("pictures", checkPictures), ("import", checkImport), ("import choices", checkImportChoices), ("500 people", checkManyPeople),
            ("export", checkExport), ("link", checkLink), ("link problems", checkLinkProblems), ("match photos", checkMatching), ("5,000 records", checkSpeed),
        ]
        let only = UserDefaults.standard.string(forKey: "DTRecordsCheckOnly")
        for (name, section) in sections where only == nil || only == name {
            let start = Date(), before = failed
            await section()
            print(String(format: "DTRecordsCheck: %@ %@ (%.1f s)", name, failed == before ? "ok" : "FAILED", Date().timeIntervalSince(start)))
            fflush(stdout)
        }
        print("DTRecordsCheck: \(passed) of \(passed + failed) checks, " + (failed == 0 ? "passed" : "FAILED \(failed)"))
    }

    // MARK: A badge to work on

    /// Where the check's files go.
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Records Check \(UUID().uuidString)", isDirectory: true)

    static func write(_ text: String, to name: String) -> URL { write(Data(text.utf8), to: name) }

    static func write(_ data: Data, to name: String) -> URL {
        let file = folder.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file)
        return file
    }

    /// A badge with every kind of field and three people, open in a window with its records showing.
    final class Bench {
        let document: BadgeDocument
        let window: BadgeWindowController
        static let name = DataField(name: "Full Name"), level = DataField(name: "Level", kind: .number), start = DataField(name: "Start Date", kind: .date)
        static let number = DataField(name: "ID Number", kind: .serial, serial: SerialFormat(prefix: "E-", digits: 3, next: 4))
        static let photo = DataField(name: "Photo", kind: .picture)
        static let greeting = DataField(name: "Greeting", kind: .computed, formula: .combined("Hello {Full Name}"))
        static let people = ["Ana Silva", "Bo Chen", "Chidi Okafor"]

        var controller: DesignController { window.controller }
        var state: EditorState { window.state }
        var records: [BadgeRecord] { controller.data.records }
        var names: [String] { records.map { $0[Bench.name.id] } }
        var sheet: NSWindow? { window.window?.attachedSheet }
        var table: RecordsTableView! { find(RecordsTableView.self, in: window.window?.contentView) }
        var list: RecordsTableController! { table?.commands }
        var card: String { controller.shownDesign.front.layers.compactMap { $0.text?.string }.joined(separator: " ") }

        init(isEmpty: Bool = false, records: [BadgeRecord]? = nil) {
            var design = BadgeDesign.blank()
            if !isEmpty {
                design.data = BadgeData(fields: [Bench.name, Bench.level, Bench.start, Bench.number, Bench.photo, Bench.greeting])
                design.data.records = records ?? Bench.people.enumerated().map { index, name in
                    BadgeRecord(values: [Bench.name.id: name, Bench.level.id: "\(index + 1)", Bench.number.id: String(format: "E-%03d", index + 1)])
                }
                design.front.layers = [
                    Layer(name: "Photo", content: .placeholder(PlaceholderContent(kind: .photo, field: Bench.photo.id)), placement: Placement(x: 5, y: 10, width: 24, height: 30)),
                    Layer(name: "Name", content: .text(TextContent(string: "{Full Name}")), placement: Placement(x: 35, y: 10, width: 45, height: 10)),
                ]
            }
            document = BadgeDocument(design: design)
            document.makeWindowControllers()
            window = document.windowControllers[0] as! BadgeWindowController
            window.window?.makeKeyAndOrderFront(nil)
            window.state.sidebarTab = .records
        }

        /// Waits for the list to be on screen.
        func ready() async {
            await wait { self.table != nil && self.list != nil && self.list.rows.count == self.records.count }
        }

        func undo() { document.undoManager?.undo() }
        func redo() { document.undoManager?.redo() }

        /// Closes the window without asking about its changes.
        func end() {
            if let source = controller.data.source { LinkedFiles.forget(source.id) }
            document.updateChangeCount(.changeCleared)
            window.window?.close()
        }
    }

    // MARK: Acting as a person would

    /// Lets the window, its sheets and any work catch up, until a condition holds.
    @discardableResult
    static func wait(_ seconds: Double = 15, until condition: () -> Bool) async -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while !condition() {
            guard Date() < end else { return false }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return true
    }

    /// Ends the event going on, as the next click or key would, so what comes after is an undo step of its own.
    private static func endEvent() async {
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                          subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
        try? await Task.sleep(for: .milliseconds(60))
    }

    static func press(_ characters: String, _ code: UInt16, in window: NSWindow?) {
        guard let window else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: code) else { continue }
            window.sendEvent(event)
        }
    }

    static func find<Wanted: NSView>(_ type: Wanted.Type, in view: NSView?) -> Wanted? { all(type, in: view).first }

    static func all<Wanted: NSView>(_ type: Wanted.Type, in view: NSView?) -> [Wanted] {
        guard let view else { return [] }
        return (view as? Wanted).map { [$0] } ?? view.subviews.flatMap { all(type, in: $0) }
    }

    /// Puts the keyboard in a field of the inspector by the value it shows, and types over it a key at a time.
    private static func type(_ text: String, over shown: String, in bench: Bench) async -> Bool {
        guard await focus(on: shown, in: bench) else { return false }
        return await type(text, in: bench)
    }

    /// Puts the keyboard in the inspector's text field with a value.
    private static func focus(on shown: String, in bench: Bench) async -> Bool {
        let inspector = bench.window.inspectorItem.viewController.view
        func field() -> NSTextField? { all(NSTextField.self, in: inspector).first { $0.isEditable && $0.stringValue == shown } }
        guard await wait(3, until: { field() != nil }), let found = field() else { return false }
        bench.window.window?.makeFirstResponder(found)
        await endEvent()
        return true
    }

    /// Types over what's in the field with the keyboard.
    private static func type(_ text: String, in bench: Bench) async -> Bool {
        guard let editor = bench.window.window?.firstResponder as? NSTextView else { return false }
        editor.selectAll(nil)
        for character in text {
            editor.insertText(String(character), replacementRange: editor.selectedRange())
            try? await Task.sleep(for: .milliseconds(5))
        }
        if text.isEmpty { editor.deleteBackward(nil) }
        await endEvent()
        return true
    }

    private static func item(_ action: Selector, in bench: Bench) -> (isValid: Bool?, title: String) {
        let item = NSMenuItem(title: "Title", action: action, keyEquivalent: "")
        return (bench.window.validateRecordItem(item), item.title)
    }

    /// Picks an item of the list's menu for a row.
    private static func choose(_ title: String, row: Int, in bench: Bench) -> Bool {
        guard let menu = bench.list.menu(forRow: row), let index = menu.items.firstIndex(where: { $0.title == title }), menu.items[index].isEnabled else { return false }
        menu.performActionForItem(at: index)
        return true
    }

    /// The words of an alert over the window, once it's up; then its button with a title is pressed.
    private static func answer(_ button: String, in bench: Bench, seconds: Double = 5) async -> String? {
        func alert() -> NSButton? { all(NSButton.self, in: bench.sheet?.contentView).first { $0.title == button } }
        guard await wait(seconds, until: { alert() != nil }), let pressed = alert(), let sheet = bench.sheet else { return nil }
        let words = all(NSTextField.self, in: sheet.contentView).map(\.stringValue).joined(separator: "\n")
        pressed.performClick(nil)
        await wait { bench.sheet !== sheet }
        return words
    }

    /// Reads a file for a badge as if it had been chosen, and waits for the sheet to say what it will do.
    private static func open(_ file: URL, isLink: Bool = false, in bench: Bench) async -> ImportSheetModel? {
        let before = recordsSheetModel
        bench.window.recordsImport(from: file, isLink: isLink)
        guard await wait(until: { recordsSheetModel != nil && recordsSheetModel !== before && bench.sheet != nil }), let model = recordsSheetModel else { return nil }
        await model.settle()
        return model
    }

    /// Presses the sheet's default button (Return), once there's something to do.
    private static func press(_ model: ImportSheetModel, in bench: Bench) async -> Bool {
        await model.settle()
        guard model.outcome != nil, let sheet = bench.sheet else { return false }
        // The button is enabled in the next drawing.
        try? await Task.sleep(for: .milliseconds(100))
        press("\r", 36, in: sheet)
        let hasClosed = await wait(5) { bench.sheet !== sheet }
        await endEvent()
        return hasClosed
    }

    /// Something being dragged over the window.
    private final class Drag: NSObject, NSDraggingInfo {
        let draggingPasteboard: NSPasteboard
        let draggingLocation: NSPoint
        let draggingSource: Any?
        let draggingSequenceNumber = Int.random(in: 1_000_000...2_000_000_000)
        weak var draggingDestinationWindow: NSWindow?
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1

        init(_ things: [any NSPasteboardWriting], at location: NSPoint = .zero, source: Any? = nil, window: NSWindow?) {
            draggingPasteboard = NSPasteboard(name: .init("DTRecordsCheck \(UUID().uuidString)"))
            draggingPasteboard.clearContents()
            draggingPasteboard.writeObjects(things)
            draggingLocation = location
            draggingSource = source
            draggingDestinationWindow = window
        }

        var draggingSourceOperationMask: NSDragOperation { [.copy, .move] }
        var draggedImageLocation: NSPoint { draggingLocation }
        var draggedImage: NSImage? { nil }
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
                                    searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                    using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        func resetSpringLoading() {}
    }

    /// Drags things over a row of the list, or over none, and drops them. Returns whether the list took them.
    private static func drop(_ things: [any NSPasteboardWriting], onRow row: Int?, in bench: Bench) -> Bool {
        let table = bench.table!
        let point = row.map { CGPoint(x: 40, y: table.rect(ofRow: $0).midY) } ?? CGPoint(x: 40, y: table.bounds.maxY + 400)
        let drag = Drag(things, at: table.convert(point, to: nil), window: table.window)
        let list = bench.list!
        guard list.tableView(table, validateDrop: drag, proposedRow: row ?? bench.records.count, proposedDropOperation: row == nil ? .above : .on) != [] else { return false }
        return list.tableView(table, acceptDrop: drag, row: row ?? -1, dropOperation: .on)
    }

    // MARK: Checks

    private static func checkList() async {
        let bench = Bench()
        await bench.ready()
        let list = bench.list!, ids = bench.records.map(\.id)
        check("the list shows everyone", list.rows.map(\.title) == Bench.people, "\(list.rows.map(\.title))")
        check("nobody is selected at first", bench.state.selectedRecordIDs.isEmpty)
        list.table.selectRowIndexes([1], byExtendingSelection: false)
        check("one selected shows on the card", bench.state.shownRecordID == ids[1] && bench.card.contains("Bo Chen"), bench.card)
        list.table.selectRowIndexes([1, 2], byExtendingSelection: false)
        check("two are selected", bench.state.selectedRecordIDs == [ids[1], ids[2]] && bench.state.shownRecordID == ids[1])
        list.table.selectRowIndexes([0, 2], byExtendingSelection: false)
        check("the card shows one of those selected", bench.state.shownRecordID == ids[0])
        bench.window.dtShowNextRecord(nil)
        check("Show Next Record goes on in the list", await wait(3) { list.table.selectedRowIndexes == [1] }, "\(list.table.selectedRowIndexes)")
        check("a row says its name to type select", list.tableView(list.table, typeSelectStringFor: nil, row: 2) == "Chidi Okafor")

        // Printed marks.
        func cell(_ row: Int) -> RecordCellView? { list.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? RecordCellView }
        check("no printed mark before printing", cell(1)?.showsPrinted == false)
        bench.document.editHistory { $0.jobs.append(PrintJob(printer: "Printer", sides: [.front], records: [PrintedRecord(id: ids[1], name: "Bo Chen")])) }
        check("a printed mark appears", await wait(3) { cell(1)?.showsPrinted == true && cell(0)?.showsPrinted == false })
        check("others can't be marked as not printed", bench.list.menu(forRow: 0)?.item(withTitle: "Mark as Not Printed")?.isEnabled == false)
        check("Mark as Not Printed", choose("Mark as Not Printed", row: 1, in: bench))
        check("the mark goes", await wait(3) { cell(1)?.showsPrinted == false } && bench.document.history.printedRecordIDs.isEmpty)
        check("printing isn't undone", bench.document.undoManager?.canUndo == false)

        // The rows' menu.
        list.table.selectRowIndexes([0], byExtendingSelection: false)
        check("the menu is the clicked row's", choose("Show on Card", row: 2, in: bench) && bench.state.shownRecordID == ids[2])
        await endEvent()
        list.table.selectRowIndexes([0, 1], byExtendingSelection: false)
        check("Duplicate from the menu", choose("Duplicate", row: 1, in: bench) && bench.names == ["Ana Silva", "Ana Silva", "Bo Chen", "Bo Chen", "Chidi Okafor"], "\(bench.names)")
        check("copies have new numbers", bench.records.map { $0[Bench.number.id] } == ["E-001", "E-004", "E-002", "E-005", "E-003"], "\(bench.records.map { $0[Bench.number.id] })")
        check("the copies are selected", bench.state.selectedRecordIDs == [bench.records[1].id, bench.records[3].id])
        check("one undo step", bench.document.undoManager?.undoActionName == "Duplicate Records")
        await endEvent()
        bench.undo()
        check("Undo takes them away", bench.records.map(\.id) == ids)
        check("the list follows", await wait(3) { list.rows.map(\.id) == ids })

        // Reordering.
        let dragged = list.tableView(list.table, pasteboardWriterForRow: 2) as? NSPasteboardItem
        let drag = Drag([dragged].compactMap(\.self), source: list.table, window: list.table.window)
        check("a row can be dragged above another", list.tableView(list.table, validateDrop: drag, proposedRow: 0, proposedDropOperation: .above) == .move
            && list.tableView(list.table, acceptDrop: drag, row: 0, dropOperation: .above))
        check("it moves", bench.names == ["Chidi Okafor", "Ana Silva", "Bo Chen"], "\(bench.names)")
        check("moving is an undo step", bench.document.undoManager?.undoActionName == "Move Record")
        await endEvent()
        bench.undo()
        check("Undo moves it back", bench.records.map(\.id) == ids)

        // The Delete key.
        await wait(3) { list.rows.map(\.id) == ids }
        list.table.selectRowIndexes([1], byExtendingSelection: false)
        bench.window.window?.makeFirstResponder(list.table)
        press("\u{7F}", 51, in: bench.window.window)
        check("the Delete key deletes", bench.names == ["Ana Silva", "Chidi Okafor"], "\(bench.names)")
        check("the next record is selected and shown", bench.state.selectedRecordIDs == [ids[2]] && bench.state.shownRecordID == ids[2])
        await endEvent()
        bench.undo()
        check("Undo brings it back", bench.records.map(\.id) == ids)

        // Deleting a row that isn't selected, from its menu.
        await wait(3) { list.rows.map(\.id) == ids }
        list.table.selectRowIndexes([0], byExtendingSelection: false)
        await endEvent()
        check("a row that isn't selected is deleted", choose("Delete", row: 1, in: bench) && bench.records.map(\.id) == [ids[0], ids[2]])
        check("the one selected stays selected, and on the card", bench.state.selectedRecordIDs == [ids[0]] && bench.controller.commandRecordIDs == [ids[0]] && bench.card.contains("Ana Silva"),
              bench.card)
        bench.end()
    }

    private static func checkCommands() async {
        let bench = Bench()
        await bench.ready()
        let ids = bench.records.map(\.id)
        check("nothing to delete at first", item(#selector(BadgeCommands.dtDeleteRecords(_:)), in: bench) == (false, "Delete Record"))
        bench.controller.selectRecords([ids[0], ids[1]])
        check("Delete Records with several says how many", item(#selector(BadgeCommands.dtDeleteRecords(_:)), in: bench) == (true, "Delete 2 Records"))
        check("Duplicate Records with several does too", item(#selector(BadgeCommands.dtDuplicateRecords(_:)), in: bench) == (true, "Duplicate 2 Records"))
        bench.controller.showRecord(ids[2])
        await wait(3) { bench.state.selectedRecordIDs == [ids[2]] }
        check("Duplicate Record with one", item(#selector(BadgeCommands.dtDuplicateRecords(_:)), in: bench) == (true, "Duplicate Record"))
        check("Refresh needs a link", item(#selector(BadgeCommands.dtRefreshLinkedFile(_:)), in: bench).isValid == false)
        check("Unlink needs a link", item(#selector(BadgeCommands.dtUnlinkFile(_:)), in: bench).isValid == false)
        check("other commands aren't these", item(#selector(BadgeCommands.dtTakePhoto(_:)), in: bench).isValid == nil)

        bench.window.dtDuplicateRecords(nil)
        check("the copy is shown", bench.records.count == 4 && bench.state.shownRecordID == bench.records[3].id && bench.names[3] == "Chidi Okafor")
        await endEvent()
        bench.window.dtDeleteRecords(nil)
        check("Delete Record", bench.records.map(\.id) == ids)
        check("the one before is selected when the last goes", bench.state.selectedRecordIDs == [ids[2]])
        await endEvent()

        // Add, with the panels closed, from the Layers tab and with a layer selected.
        bench.state.sidebarTab = .layers
        bench.window.sidebarItem.isCollapsed = true
        bench.window.inspectorItem.isCollapsed = true
        bench.controller.select([bench.controller.side.layers[0].id])
        await endEvent()
        bench.window.dtAddRecord(nil)
        check("Add Record", bench.records.count == 4 && bench.records[3][Bench.number.id] == "E-005", "\(bench.records.map { $0[Bench.number.id] })")
        check("it opens the records", bench.state.sidebarTab == .records)
        check("the panels open", await wait(3) { !bench.window.sidebarItem.isCollapsed && !bench.window.inspectorItem.isCollapsed })
        check("the keyboard is in its first field", await wait(5) { bench.window.window?.firstResponder is NSTextView })
        await endEvent()
        check("typing goes into it", await type("Dana Lind", in: bench) && bench.names.last == "Dana Lind", "\(bench.names)")
        check("the card shows it at once", bench.card.contains("Dana Lind"), bench.card)
        bench.undo()
        check("Undo takes the name away, then the record", bench.names.last == "" && bench.records.count == 4, "\(bench.names)")
        await endEvent()
        bench.undo()
        check("Undo takes the record away", bench.records.map(\.id) == ids)
        bench.end()

        // Without any fields or records.
        let empty = Bench(isEmpty: true)
        await wait(3) { empty.table != nil }
        check("nothing to export", item(#selector(BadgeCommands.dtExportRecords(_:)), in: empty).isValid == false)
        check("nobody to match", item(#selector(BadgeCommands.dtMatchPhotos(_:)), in: empty).isValid == false)
        empty.window.dtAddRecord(nil)
        check("a record without fields can be added", empty.records.count == 1)
        try? await Task.sleep(for: .milliseconds(200))
        empty.end()
    }

    private static func checkTyping() async {
        let bench = Bench()
        await bench.ready()
        let ids = bench.records.map(\.id)
        bench.list.table.selectRowIndexes([0], byExtendingSelection: false)
        check("typing in a field", await type("Ana Marek", over: "Ana Silva", in: bench) && bench.names[0] == "Ana Marek", "\(bench.names)")
        check("saving has what's typed", saved(bench)?.design.data.records.first?[Bench.name.id] == "Ana Marek")
        check("the list follows", await wait(3) { bench.list.rows[0].title == "Ana Marek" }, bench.list.rows[0].title)
        let problems = RecordInspectorShown(bench.controller).problems
        check("what's wrong with the record is listed", problems == bench.controller.design.problems(for: bench.records[0], assets: bench.controller.assets).map(\.message) && problems.contains { $0.contains("photo") }, "\(problems)")
        // Autosaved in the middle, there's still more to save after the next key.
        bench.document.updateChangeCount(.changeCleared)
        check("typing goes on", await type("Ana Park", in: bench) && bench.names[0] == "Ana Park")
        check("the badge needs saving again", bench.document.hasUnautosavedChanges)
        check("typing is named after the field", bench.document.undoManager?.undoActionName == "Change Full Name", bench.document.undoManager?.undoActionName ?? "")
        check("another field", await type("abc", over: "1", in: bench) && bench.records[0][Bench.level.id] == "abc")
        bench.undo()
        check("a field's typing is one step", bench.records[0][Bench.level.id] == "1" && bench.names[0] == "Ana Park")
        await endEvent()
        bench.undo()
        check("what's typed after a save is its own step, back to what was saved", bench.names[0] == "Ana Marek" && !bench.document.hasUnautosavedChanges, "\(bench.names)")
        await endEvent()
        bench.undo()
        check("and the first field's another", bench.names[0] == "Ana Silva", "\(bench.names)")
        await endEvent()
        check("undoing past a save needs saving", bench.document.hasUnautosavedChanges)
        check("Undo shows in the field", await wait(3) { all(NSTextField.self, in: bench.window.inspectorItem.viewController.view).contains { $0.stringValue == "Ana Silva" } })
        check("nothing more to undo", bench.document.undoManager?.canUndo == false)

        // Going on to the next record while typing.
        check("typing before going on", await type("Ana Sato", over: "Ana Silva", in: bench))
        bench.window.dtShowNextRecord(nil)
        check("what was typed stays with its record", bench.names == ["Ana Sato", "Bo Chen", "Chidi Okafor"], "\(bench.names)")
        check("the keyboard stays in the field", await wait(3) { (bench.window.window?.firstResponder as? NSTextView)?.string == "Bo Chen" },
              (bench.window.window?.firstResponder as? NSTextView)?.string ?? "\(String(describing: bench.window.window?.firstResponder))")
        check("typing goes on in the next", await type("Bo Sato", in: bench) && bench.names == ["Ana Sato", "Bo Sato", "Chidi Okafor"], "\(bench.names)")
        await endEvent()
        bench.undo()
        check("each record's typing is a step", bench.names == ["Ana Sato", "Bo Chen", "Chidi Okafor"], "\(bench.names)")

        // A click in the list leaves the keyboard there, for the arrow keys.
        bench.window.window?.makeFirstResponder(bench.list.table)
        bench.list.table.selectRowIndexes([2], byExtendingSelection: false)
        await endEvent()
        check("the list keeps the keyboard", bench.window.window?.firstResponder === bench.list.table)

        // Kinds.
        check("a word in a number field is kept", await type("ten", over: "3", in: bench) && bench.records[2][Bench.level.id] == "ten")
        check("and it's marked", RecordValues.problem(with: "ten", kind: .number) != nil && RecordValues.problem(with: RecordValues.stored("1200.5", kind: .number), kind: .number) == nil)
        check("a number is kept the same on every Mac, and shown this one's way", RecordValues.stored(1200.5.formatted(), kind: .number) == "1200.5"
              && RecordValues.stored(RecordValues.shown("1200.5", kind: .number), kind: .number) == "1200.5")
        check("a serial number can be typed", await type("X-9", over: "E-003", in: bench) && bench.records[2][Bench.number.id] == "X-9")
        check("a date is kept so it sorts", RecordValues.stored("12/24/2026", kind: .date) == "2026-12-24" || RecordValues.stored("24/12/2026", kind: .date) == "2026-12-24",
              RecordValues.stored("12/24/2026", kind: .date))
        check("a date reads as one", RecordValues.stored(RecordValues.shown("2026-12-24", kind: .date), kind: .date) == "2026-12-24", RecordValues.shown("2026-12-24", kind: .date))
        check("a bad date is kept and marked", RecordValues.stored("soon", kind: .date) == "soon" && RecordValues.problem(with: "soon", kind: .date) != nil)
        check("an empty date isn't a problem", RecordValues.shown("", kind: .date).isEmpty && RecordValues.problem(with: "", kind: .date) == nil)
        check("a day from the calendar", RecordValues.date("2028-02-29").map(RecordValues.day) == "2028-02-29")
        check("the date can be typed", await type("2026-03-04", over: "", in: bench), "no empty field")
        check("it's kept as a day", bench.records[2][Bench.start.id] == "2026-03-04", bench.records[2][Bench.start.id])
        bench.window.window?.makeFirstResponder(nil)
        check("it shows as a date afterwards", await wait(3) { all(NSTextField.self, in: bench.window.inspectorItem.viewController.view).contains { $0.stringValue == RecordValues.shown("2026-03-04", kind: .date) } })
        check("the record is still the third", bench.records.map(\.id) == ids)
        bench.end()
    }

    /// The badge as it would be saved now, read back.
    private static func saved(_ bench: Bench) -> BadgeFileContents? {
        (try? bench.document.data(ofType: bench.document.fileType ?? "com.pugglesoft.dogtags")).flatMap { try? BadgeFile.read($0) }
    }

    private static func checkSeveral() async {
        let bench = Bench()
        await bench.ready()
        bench.list.table.selectAll(nil)
        let shown = RecordInspectorShown(bench.controller)
        check("values that differ", shown.records.count == 3 && shown.shared(Bench.name) == nil)
        check("values they share", shown.shared(Bench.start) == "")
        check("problems aren't listed for several", shown.problems.isEmpty)
        // Three fields are empty on screen: the name and level differ, and the date is empty in all.
        guard await focus(on: "", in: bench), await type("Team", in: bench) else { return check("a field for several", false) }
        check("typing changes them all", bench.names == ["Team", "Team", "Team"], "\(bench.names)")
        bench.undo()
        check("in one step", bench.names == Bench.people, "\(bench.names)")
        check("and no more", bench.document.undoManager?.canUndo == false)
        func fields() -> [String] { all(NSTextField.self, in: bench.window.inspectorItem.viewController.view).filter(\.isEditable).map(\.stringValue) }
        check("the field no longer says what was typed", await wait(3) { !fields().contains("Team") }, "\(fields())")
        bench.window.window?.makeFirstResponder(nil)
        await endEvent()
        check("nor after it's left", !fields().contains("Team"), "\(fields())")
        bench.end()

        // Past a hundred, typing waits for a pause; a command puts it in first.
        let many = Bench(records: (0..<400).map { BadgeRecord(values: [Bench.name.id: "Person \($0)"]) })
        await many.ready()
        many.controller.selectRecords(Set(many.records.map(\.id)))
        let typing = RecordTyping(controller: many.controller)
        typing.type("T", in: Bench.name, of: many.state.selectedRecordIDs)
        typing.type("Te", in: Bench.name, of: many.state.selectedRecordIDs)
        check("many wait for a pause", many.names[0] == "Person 0")
        NotificationCenter.default.post(name: NSMenu.willSendActionNotification, object: NSApp.mainMenu)
        check("a command puts it in", many.names.allSatisfy { $0 == "Te" })
        typing.type("Tea", in: Bench.name, of: many.state.selectedRecordIDs)
        check("a pause puts it in", await wait(3) { many.names.allSatisfy { $0 == "Tea" } })
        typing.finish()
        many.undo()
        check("it's one step", many.names[399] == "Person 399" && many.document.undoManager?.canUndo == false)
        await endEvent()

        // A command's keys, and a click on the close button, right after a key.
        typing.type("Day", in: Bench.name, of: many.state.selectedRecordIDs)
        let menu = NSMenu(), command = NSMenuItem(title: "Add Record", action: #selector(BadgeCommands.dtAddRecord(_:)), keyEquivalent: "k")
        command.target = many.window
        menu.addItem(command)
        if let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: "k",
                                      charactersIgnoringModifiers: "k", isARepeat: false, keyCode: 40) {
            check("a command's keys put it in", menu.performKeyEquivalent(with: key) && many.records.count == 401 && many.names[0] == "Day", "\(many.records.count) \(many.names[0])")
        }
        typing.finish()
        await endEvent()
        let file = folder.appendingPathComponent("Closed.dogtags")
        let error = await withCheckedContinuation { saved in
            many.document.save(to: file, ofType: BadgeFile.typeIdentifier, for: .saveAsOperation) { saved.resume(returning: $0) }
        }
        check("it's saved", error == nil && !many.document.isDocumentEdited, error?.localizedDescription ?? "")
        many.controller.selectRecords(Set(many.records.map(\.id)))
        typing.type("Night", in: Bench.name, of: many.state.selectedRecordIDs)
        if let window = many.window.window, let button = window.standardWindowButton(.closeButton) {
            let place = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseUp, .leftMouseDown] {
                guard let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                     context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else { continue }
                NSApp.postEvent(event, atStart: true)
            }
        }
        check("the window closes", await wait(5) { many.window.window?.isVisible != true })
        let kept = (try? Data(contentsOf: file)).flatMap { try? BadgeFile.read($0) }?.design.data.records.first?[Bench.name.id]
        check("closing it keeps what was just typed", kept == "Night", kept ?? "no file")
        if many.window.window?.isVisible == true { many.end() }
    }

    private static func checkSearch() async {
        let bench = Bench()
        await bench.ready()
        guard let field = find(NSSearchField.self, in: bench.window.window?.contentView) else { return check("a search field", false) }
        func search(_ text: String) {
            field.stringValue = text
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        }
        let ids = bench.records.map(\.id)
        bench.controller.selectRecords([ids[0]])
        search("chen")
        check("search finds by name", await wait(3) { bench.list.rows.map(\.title) == ["Bo Chen"] }, "\(bench.list.rows.map(\.title))")
        check("a hidden record isn't left selected", bench.state.selectedRecordIDs.isEmpty)
        check("rows can't be dragged in a search", bench.list.tableView(bench.list.table, pasteboardWriterForRow: 0) == nil)
        search("e-003")
        check("search finds by any value", await wait(3) { bench.list.rows.map(\.title) == ["Chidi Okafor"] })
        search("hello ana")
        check("search finds worked-out values", await wait(3) { bench.list.rows.map(\.title) == ["Ana Silva"] })
        bench.list.table.selectRowIndexes([0], byExtendingSelection: false)
        bench.controller.setValue("Anna Silva", for: Bench.name.id, in: ids[0])
        try? await Task.sleep(for: .milliseconds(200))
        check("a record edited so it no longer matches stays", bench.list.rows.map(\.title) == ["Anna Silva"], "\(bench.list.rows.map(\.title))")
        search("zzz")
        check("nothing found", await wait(3) { bench.list.rows.isEmpty })
        await endEvent()
        bench.window.dtAddRecord(nil)
        check("a record added in a search shows", await wait(3) { bench.list.rows.count == 1 && bench.list.rows[0].id == bench.records.last?.id }, "\(bench.list.rows)")
        search("")
        check("everyone's back", await wait(3) { bench.list.rows.count == 4 })

        // A search that leaves out the one on the card, and deleting everyone it finds.
        bench.list.table.selectRowIndexes([0], byExtendingSelection: false)
        bench.list.table.selectRowIndexes([0, 1, 2], byExtendingSelection: false)
        await endEvent()
        search("e-00")
        await wait(3) { bench.list.rows.count == 4 }
        search("ch")
        check("two are found", await wait(3) { bench.list.rows.map(\.id) == [ids[1], ids[2]] }, "\(bench.list.rows.map(\.title))")
        check("the card goes on to one of them", await wait(3) { bench.state.selectedRecordIDs == [ids[1], ids[2]] && bench.state.shownRecordID == ids[1] }, bench.card)
        check("commands work on the ones selected", bench.controller.commandRecordIDs == [ids[1], ids[2]])
        bench.list.table.selectRowIndexes([1], byExtendingSelection: false)
        await endEvent()
        bench.window.recordsDelete(bench.state.selectedRecordIDs)
        check("the other one found is next", bench.state.selectedRecordIDs == [ids[1]] && bench.state.shownRecordID == ids[1])
        await endEvent()
        bench.window.recordsDelete(bench.state.selectedRecordIDs)
        check("nobody who can't be seen is next", bench.state.selectedRecordIDs.isEmpty && bench.records.count == 2 && bench.records[0].id == ids[0], "\(bench.names)")
        bench.end()
    }

    private static func checkPictures() async {
        let bench = Bench()
        await bench.ready()
        let face = write(SyntheticPerson.jpeg(SyntheticPerson.picture()), to: "Pictures/anything.jpg") as NSURL
        let ids = bench.records.map(\.id)
        func picture(_ index: Int) -> RecordPicture? { bench.records[index].pictures[Bench.photo.id] }
        check("a picture is dropped on a row", drop([face], onRow: 1, in: bench))
        check("it's that person's", await wait { picture(1) != nil } && picture(0) == nil && picture(2) == nil)
        check("it's cropped to the face", picture(1).map { $0.crop != .unit } == true, "\(String(describing: picture(1)?.crop))")
        check("its name is kept", picture(1)?.originalName == "anything.jpg", picture(1)?.originalName ?? "")
        check("it's one step", bench.document.undoManager?.undoActionName == "Choose Photo", bench.document.undoManager?.undoActionName ?? "")
        func cell(_ row: Int) -> RecordCellView? { bench.list.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? RecordCellView }
        check("the list shows it", await wait(5) { cell(1)?.showsPhoto == true && cell(0)?.showsPhoto == false })
        check("nobody else is selected by it", !bench.state.selectedRecordIDs.contains(ids[0]))

        // On the inspector's picture.
        bench.list.table.selectRowIndexes([0], byExtendingSelection: false)
        func well() -> RecordPictureView? { find(RecordPictureView.self, in: bench.window.inspectorItem.viewController.view) }
        guard await wait(3, until: { well() != nil }), let shown = well() else { return check("a picture in the inspector", false) }
        await endEvent()
        let drag = Drag([face], window: bench.window.window)
        check("it's dropped on the field", shown.draggingEntered(drag) == .copy && shown.performDragOperation(drag))
        check("the field takes it", await wait { picture(0) != nil })
        check("the field shows it", await wait(5) { well()?.showsPicture == true })

        // A picture that isn't a file.
        let image = NSImage(cgImage: SyntheticPerson.picture(width: 400, height: 300), size: NSSize(width: 400, height: 300))
        check("a loose picture is dropped on a row", drop([image], onRow: 2, in: bench))
        check("it's taken", await wait { picture(2) != nil })
        check("a loose picture on no row isn't", !drop([image], onRow: nil, in: bench))
        await endEvent()

        // Everyone's.
        bench.list.table.selectAll(nil)
        bench.controller.removePictures(in: Bench.photo, of: Set(ids))
        check("pictures are taken away together", (0..<3).allSatisfy { picture($0) == nil })
        check("as one step", bench.document.undoManager?.undoActionName == "Remove Pictures")
        await endEvent()
        bench.undo()
        check("Undo brings them back", (0..<3).allSatisfy { picture($0) != nil })

        // The photo commands from the inspector's buttons.
        bench.list.table.selectRowIndexes([1], byExtendingSelection: false)
        await endEvent()
        bench.window.window?.tryToPerform(#selector(BadgeCommands.dtRemovePicture(_:)), with: Bench.photo.id.uuidString as NSString)
        check("Remove Picture works on the field", picture(1) == nil && picture(0) != nil)

        let bad = write("not a picture", to: "Pictures/broken.jpg") as NSURL
        check("a broken picture is dropped", drop([bad], onRow: 1, in: bench))
        let words = await answer("OK", in: bench)
        check("it says it can't be used", words?.contains("couldn’t be used") == true, words ?? "no alert")
        check("and changes nothing", picture(1) == nil)
        bench.end()
    }

    private static let staff = """
        Name,Department,Started,Badge No.
        Ana Silva,Research,2024-03-01,00012
        Bo Chen,Security,2023-11-15,00013

        "Lind, Dana",Front Desk,2026-01-07,00014
        """

    private static func checkImport() async {
        // Into a badge with nothing in it.
        let bench = Bench(isEmpty: true)
        await wait(3) { bench.table != nil }
        guard let model = await open(write(staff, to: "Staff.csv"), in: bench) else { return check("the sheet opens", false) }
        check("four columns", model.plan?.columns.map(\.header) == ["Name", "Department", "Started", "Badge No."], "\(model.plan?.columns.map(\.header) ?? [])")
        check("new fields are suggested", model.plan?.columns.allSatisfy { if case .newField = $0.destination { true } else { false } } == true)
        check("a date is seen as one", model.plan?.columns[2].destination.newKind == .date)
        check("it counts what will happen", model.outcome?.result.added == 3, "\(String(describing: model.outcome?.result))")
        check("nothing has changed yet", bench.records.isEmpty)
        check("Return imports", await press(model, in: bench))
        check("three people", bench.records.count == 3, "\(bench.records.count)")
        let data = bench.controller.data
        check("four fields", data.fields.map(\.name) == ["Name", "Department", "Started", "Badge No."], "\(data.fields.map(\.name))")
        check("zeros in front are kept", data.records.map { $0[data.fields[3].id] } == ["00012", "00013", "00014"])
        check("a quoted comma is one value", data.records.last?[data.fields[0].id] == "Lind, Dana")
        check("the first is shown", bench.state.shownRecordID == data.records.first?.id && bench.state.selectedRecordIDs == [data.records[0].id])
        check("it's one step", bench.document.undoManager?.undoActionName == "Import Records")
        if let words = await answer("OK", in: bench, seconds: 1) { check("the empty line is mentioned if anything is", words.contains("left out"), words) }
        bench.undo()
        check("Undo takes people and fields away", bench.records.isEmpty && bench.controller.data.fields.isEmpty)
        await endEvent()
        bench.redo()
        check("Redo brings them back", bench.controller.data == data)

        // The other kinds of file say the same.
        for format in TableFormat.allCases {
            let other = Bench(isEmpty: true)
            await wait(3) { other.table != nil }
            guard let bytes = try? RecordsExport.file(data, only: nil, format: format) else { check("\(format) is written", false); continue }
            guard let model = await open(write(bytes, to: "Staff \(format.rawValue).\(format.fileExtension)"), in: other) else { check("\(format) opens", false); continue }
            check("\(format) imports", await press(model, in: other))
            let read = other.controller.data
            check("\(format) has the same values", read.records.map { record in read.fields.map { record[$0.id] } } == data.records.map { record in data.fields.map { record[$0.id] } },
                  "\(read.records.map { record in read.fields.map { record[$0.id] } })")
            other.end()
        }

        // A file dropped on the list, and Cancel.
        await endEvent()
        let before = recordsSheetModel
        check("a file is dropped on the list", drop([write(staff, to: "More.csv") as NSURL], onRow: 1, in: bench))
        check("the same sheet opens", await wait { recordsSheetModel != nil && recordsSheetModel !== before && bench.sheet != nil })
        check("its fields are the ones there", recordsSheetModel?.plan == nil || recordsSheetModel?.plan?.columns.first?.destination == .field(data.fields[0].id))
        check("commands wait while it's open", item(#selector(BadgeCommands.dtAddRecord(_:)), in: bench).isValid == false)
        press("\u{1B}", 53, in: bench.sheet)
        check("Escape closes it", await wait(5) { bench.sheet == nil })
        check("and changes nothing", bench.controller.data == data)

        // Something slow, stopped.
        let slow = Task { () -> Bool in
            do { return try await bench.window.recordsWork("Reading…") { Thread.sleep(forTimeInterval: 3) } != () } catch { return error is CancellationError }
        }
        check("slow work says so", await wait(3) { bench.sheet != nil })
        try? await Task.sleep(for: .milliseconds(150))
        press("\u{1B}", 53, in: bench.sheet)
        let start = Date()
        check("Cancel stops the wait at once", await slow.value && Date().timeIntervalSince(start) < 1 && bench.sheet == nil)

        // Files that can't be read.
        for (file, says) in [(write("PK\u{3}\u{4}nonsense", to: "Broken.xlsx"), "couldn’t be read"), (write("%PDF-1.4", to: "List.pdf"), "isn’t a kind"),
                             (folder.appendingPathComponent("Missing.csv"), "couldn’t be read")] {
            bench.window.recordsImport(from: file)
            let words = await answer("OK", in: bench)
            check("\(file.lastPathComponent) is refused in words", words?.contains(says) == true, words ?? "no alert")
        }
        check("nothing changed", bench.controller.data == data)
        bench.end()
    }

    private static func checkImportChoices() async {
        let bench = Bench()
        await bench.ready()
        let ids = bench.records.map(\.id), file = write("""
            Full Name;Level;Extra;ID Number
            Ana Silva;7;x;E-001
            Bo Chen;high;y;E-002
            New Person;2;z;E-050
            """, to: "Update.txt")
        guard let model = await open(file, in: bench), let plan = model.plan else { return check("the sheet opens", false) }
        check("known headings go to their fields", plan.columns.prefix(2).map(\.destination) == [.field(Bench.name.id), .field(Bench.level.id)])
        check("it offers to update", plan.updates && plan.key == Bench.number.id, "\(plan.updates) \(String(describing: plan.key))")
        check("it counts updates and additions", model.outcome.map { ($0.result.added, $0.result.updated) } ?? (0, 0) == (1, 2), "\(String(describing: model.outcome?.result))")
        model.edit { $0.updates = false }
        await model.settle()
        check("adding every row instead", model.outcome?.result.added == 3)
        model.edit { $0.updates = true; $0.key = Bench.name.id; $0.leaveOut(column: 2) }
        await model.settle()
        check("another key", model.outcome.map { ($0.result.added, $0.result.updated) } ?? (0, 0) == (1, 2))
        model.edit { $0.key = nil }
        await model.settle()
        check("no key is a problem in words", model.plan?.problem != nil && model.outcome == nil)
        model.setHasHeader(false)
        await model.settle()
        check("headings can be a row", model.plan?.rowCount == 4 && model.plan?.columns[0].samples.first == "Full Name")
        model.setHasHeader(true)
        await model.settle()
        model.edit { $0.updates = true; $0.key = Bench.number.id; $0.leaveOut(column: 2); $0.removesMissing = true }
        await model.settle()
        check("it says who goes", model.outcome?.result.removed == 1)
        bench.controller.setValue("2026-05-05", for: Bench.start.id, in: ids[0])
        await endEvent()
        check("it imports", await press(model, in: bench))
        let words = await answer("OK", in: bench)
        check("the word in a number column is pointed out", words?.contains("high") == true, words ?? "no alert")
        check("a value changed while the sheet was open is kept", bench.records[2][Bench.name.id] == "New Person" && bench.records[0][Bench.start.id] == "2026-05-05")
        check("records keep who they are", bench.records.map(\.id).prefix(2) == ids.prefix(2) && bench.records.count == 3)
        check("values are updated", bench.records[0][Bench.level.id] == "7" && bench.records[1][Bench.level.id] == "high")
        check("a column left out makes no field", bench.controller.data.fields.count == 6)
        check("a number brought in isn't given again", bench.controller.data.field(id: Bench.number.id)?.serial?.next ?? 0 > 50 || bench.controller.data.field(id: Bench.number.id)?.serial?.next == 4)
        bench.undo()
        check("it's one step", bench.names == Bench.people && bench.document.undoManager?.undoActionName == "Change Start Date")

        // A workbook with more than one sheet.
        func sheet(_ name: String, _ rows: [[String]]) -> DataTable { DataTable(name: name, rows: rows.map { $0.map { TableCell($0) } }) }
        let book = ReadTable(fileName: "Book.xlsx", tables: [sheet("Notes", [["Read me first"]]), sheet("Staff", [["Full Name", "ID Number"], ["Hana Sato", "E-020"], ["Jun Park", "E-021"]])])
        guard let two = bench.window.recordsAsk(about: book, purpose: .linking, finish: { _ in }) else { return check("a workbook opens", false) }
        await two.settle()
        check("the first sheet is first", two.plan?.columns.count == 1)
        two.choose(table: 1)
        await two.settle()
        check("another can be chosen", two.outcome?.result.added == 2, "\(String(describing: two.outcome?.result))")
        check("a link remembers the sheet", two.finished(in: bench.controller.data)?.data.source?.sheetName == "Staff" && book.table(named: "Staff")?.rows.count == 3 && book.table(named: "Gone") == nil)
        press("\u{1B}", 53, in: bench.sheet)
        await wait(5) { bench.sheet == nil }

        // A list from an older app. Its letters are worked out, and can be read another way.
        let older = "Full Name,ID Number\nŁucja Żak,E-030\nMałgorzata Wójcik,E-031\nGrażyna Dąbrowska,E-032\n"
        let list = write(older.data(using: .windowsCP1250) ?? Data(), to: "Older.csv")
        guard let polish = await open(list, isLink: true, in: bench) else { return check("a list from an older app opens", false) }
        check("it asks how the letters are stored", polish.file.asksForEncoding && !polish.file.isEncodingChosen)
        polish.choose(encoding: .westernWindows)
        check("it isn't ready while it's read again", polish.plan == nil && polish.outcome == nil)
        await polish.settle()
        check("read the wrong way the names are wrong", polish.plan?.columns.first?.samples.contains("Łucja Żak") == false)
        polish.choose(encoding: .centralEuropeanWindows)
        await polish.settle()
        check("read the right way they're right", polish.plan?.columns.first?.samples.first == "Łucja Żak", "\(polish.plan?.columns.first?.samples ?? [])")
        polish.edit { $0.updates = true; $0.key = Bench.number.id }
        check("it links", await press(polish, in: bench))
        check("a link remembers how", bench.controller.data.source?.encoding == .centralEuropeanWindows && bench.names.contains("Grażyna Dąbrowska"), "\(bench.names)")
        await endEvent()
        _ = write((older + "Zdzisław Gołąb,E-033\n").data(using: .windowsCP1250) ?? Data(), to: "Older.csv")
        bench.window.dtRefreshLinkedFile(nil)
        check("and refreshes the same way", await wait(5) { bench.names.contains("Zdzisław Gołąb") }, "\(bench.names)")
        // Saved again by another app, as Unicode, with and without the mark that says so.
        for (mark, name) in [("", "Wanda Żuk"), ("\u{FEFF}", "Kazimierz Pióro")] {
            await endEvent()
            _ = write(mark + older + "\(name),E-034\n", to: "Older.csv")
            bench.window.dtRefreshLinkedFile(nil)
            check("it refreshes when the file has become Unicode\(mark.isEmpty ? "" : " with a mark")", await wait(5) { bench.names.contains(name) } && bench.names.contains("Łucja Żak"), "\(bench.names)")
        }

        let unicode = try? ReadTable.read(write("Name\nŁucja Żak\n", to: "New.csv"))
        check("Unicode needs no asking", unicode?.asksForEncoding == false && unicode?.tables.first?.rows.last?.first?.text == "Łucja Żak")
        bench.end()
    }

    /// Rows for a spreadsheet of invented people.
    static func people(_ count: Int, raised: Bool = false) -> String {
        let firsts = ["Ana", "Bo", "Chidi", "Dana", "Emre", "Fatima", "Goran", "Hana", "Ivo", "Jun"], lasts = ["Silva", "Chen", "Okafor", "Lind", "Novak", "Sato", "Marek", "Park"]
        return "Employee ID,First Name,Last Name,Department,Hired\n" + (0..<count).map { index in
            "\(1000 + index),\(firsts[index % 10]),\(lasts[index / 10 % 8]) \(index),\(raised ? "Field Team" : ["Research", "Security"][index % 2]),2025-\(index % 12 + 1)-\(index % 28 + 1)"
        }.joined(separator: "\n")
    }

    private static func checkManyPeople() async {
        let bench = Bench(isEmpty: true)
        await wait(3) { bench.table != nil }
        let start = Date()
        guard let model = await open(write(people(500), to: "500.csv"), in: bench) else { return check("the sheet opens", false) }
        check("it counts 500", model.outcome?.result.added == 500)
        check("it imports", await press(model, in: bench))
        check("500 people", bench.records.count == 500)
        check("they're listed", await wait(3) { bench.list.rows.count == 500 })
        check("in a few seconds", Date().timeIntervalSince(start) < 5, "\(Date().timeIntervalSince(start)) s")
        // The next month's file, with a change for some and a few more.
        await endEvent()
        guard let again = await open(write(people(510, raised: true), to: "510.csv"), in: bench) else { return check("the sheet opens again", false) }
        check("it finds them again", again.outcome.map { ($0.result.added, $0.result.updated) } ?? (0, 0) == (10, 500), "\(String(describing: again.outcome?.result))")
        check("it updates", await press(again, in: bench) && bench.records.count == 510)
        bench.end()
    }

    private static func checkExport() async {
        let bench = Bench()
        await bench.ready()
        let data = bench.controller.data, some = Set([bench.records[0].id, bench.records[2].id])
        let file = folder.appendingPathComponent("Export.xlsx")
        await bench.window.recordsExport(data, only: some, to: file, as: .xlsx)
        let read = try? ReadTable.read(file)
        check("the selected are exported", read?.tables.first?.rows.count == 3, "\(String(describing: read?.tables.first?.rows))")
        check("with worked-out values", read?.tables.first?.rows.last?.contains { $0.text == "Hello Chidi Okafor" } == true)
        await bench.window.recordsExport(data, only: nil, to: file, as: .csv)
        check("a file is replaced", (try? String(contentsOf: file, encoding: .utf8))?.contains("Bo Chen") == true)
        await bench.window.recordsExport(data, only: nil, to: folder.appendingPathComponent("No Folder/Export.csv"), as: .csv)
        let words = await answer("OK", in: bench)
        check("a file that can't be written is mentioned", words?.contains("couldn’t be exported") == true, words ?? "no alert")
        // The panel's options, without the panel.
        let options = ExportRecordsOptionsView(total: 3, selected: 2, hasPictures: true)
        check("a few selected are offered first", options.isSelectionOnly)
        options.choose(.ods)
        check("the format is chosen", options.format == .ods)
        check("pictures are mentioned once", all(NSTextField.self, in: options).count { $0.stringValue.contains("Pictures") } == 1)
        check("with everyone selected there's no choice", !ExportRecordsOptionsView(total: 3, selected: 3, hasPictures: false).isSelectionOnly)
        bench.end()
    }

    private static func checkLink() async {
        let bench = Bench()
        await bench.ready()
        let ids = bench.records.map(\.id)
        let face = write(SyntheticPerson.jpeg(SyntheticPerson.picture()), to: "face.jpg")
        _ = drop([face as NSURL], onRow: 0, in: bench)
        await wait { bench.records[0].pictures[Bench.photo.id] != nil }
        bench.document.editHistory { $0.jobs.append(PrintJob(printer: "Printer", sides: [.front], records: [PrintedRecord(id: ids[0], name: "Ana Silva")])) }
        await endEvent()
        let file = write("Full Name,Level,ID Number\nAna Silva,1,E-001\nBo Chen,5,E-002\nChidi Okafor,3,E-003\n", to: "Linked.csv")
        guard let model = await open(file, isLink: true, in: bench) else { return check("the sheet opens", false) }
        check("rows find their records", model.plan?.updates == true && model.plan?.key != nil)
        check("it links", await press(model, in: bench))
        guard let source = bench.controller.data.source else { return check("the link is kept", false) }
        check("one step makes the link and its records", bench.document.undoManager?.undoActionName == "Link to File" && bench.records[1][Bench.level.id] == "5")
        check("the badge has the file's name and no more", source.fileName == "Linked.csv" && source.refreshed != nil)
        check("where it is stays on this Mac", LinkedFiles.bookmark(for: source.id) != nil)
        let link = (saved(bench)?.design.data.source).flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
        check("the folder isn't in the badge", !link.contains("Records Check") && link.contains("Linked.csv"), link)
        check("Refresh is offered", item(#selector(BadgeCommands.dtRefreshLinkedFile(_:)), in: bench).isValid == true)

        /// Refreshes and waits for it to be done.
        func refresh() async -> Bool {
            let before = bench.controller.data.source?.refreshed
            bench.window.dtRefreshLinkedFile(nil)
            let isDone = await wait(5) { bench.controller.data.source?.refreshed != before }
            await endEvent()
            return isDone
        }

        // The file changes: a value, somebody new, and the columns in another order.
        _ = write("ID Number,Full Name,Level\nE-003,Chidi Okafor,3\nE-001,Ana Silva,8\nE-002,Bo Chen,5\nE-004,Hana Sato,1\n", to: "Linked.csv")
        check("Refresh", await refresh())
        check("a changed value comes in", bench.records.first { $0.id == ids[0] }?[Bench.level.id] == "8")
        check("somebody new comes in", bench.names.contains("Hana Sato") && bench.records.count == 4)
        check("pictures stay", bench.records.first { $0.id == ids[0] }?.pictures[Bench.photo.id] != nil)
        check("what was printed stays", bench.document.history.printedRecordIDs == [ids[0]])
        check("it's one step", bench.document.undoManager?.undoActionName == "Refresh Records")
        check("it says what it did", LinkedFiles.status(of: bench.controller.data.source!).contains("1 added, 1 updated"), LinkedFiles.status(of: bench.controller.data.source!))
        bench.undo()
        check("Undo", bench.records.count == 3 && !LinkedFiles.status(of: bench.controller.data.source!).contains("added"))
        await endEvent()

        // A file that has been moved is still found.
        let moved = folder.appendingPathComponent("Moved.csv")
        try? FileManager.default.moveItem(at: file, to: moved)
        check("a moved file is found", await refresh() && bench.controller.data.source?.fileName == "Moved.csv", bench.controller.data.source?.fileName ?? "")

        // Unlinking.
        let count = bench.records.count
        bench.window.dtUnlinkFile(nil)
        check("Unlink File keeps the records", bench.controller.data.source == nil && bench.records.count == count)
        check("the file is forgotten", (UserDefaults.standard.dictionary(forKey: "LinkedFiles") ?? [:])[source.id.uuidString] == nil)
        await endEvent()
        bench.undo()
        check("Undo links it again", bench.controller.data.source != nil)
        check("and it can be refreshed", await refresh())
        bench.end()
    }

    private static func checkLinkProblems() async {
        let bench = Bench()
        await bench.ready()
        let file = write("Full Name,Level,ID Number\nAna Silva,1,E-001\nBo Chen,2,E-002\nChidi Okafor,3,E-003\n", to: "Problems.csv")
        guard let model = await open(file, isLink: true, in: bench) else { return check("the sheet opens", false) }
        model.edit { $0.removesMissing = true }
        check("it links", await press(model, in: bench))
        let linked = bench.controller.data

        // Somebody has gone from the file.
        _ = write("Full Name,Level,ID Number\nAna Silva,1,E-001\nBo Chen,2,E-002\n", to: "Problems.csv")
        bench.window.dtRefreshLinkedFile(nil)
        var words = await answer("Cancel", in: bench)
        check("it asks before deleting, by name", words?.contains("Chidi Okafor") == true, words ?? "no alert")
        check("Cancel changes nothing", bench.controller.data == linked)
        bench.window.dtRefreshLinkedFile(nil)
        _ = await answer("Keep Record", in: bench)
        check("they can be kept", await wait(5) { bench.controller.data.source != linked.source } && bench.records.count == 3)
        check("it asks again next time", bench.controller.data.source?.options == linked.source?.options)
        await endEvent()
        bench.window.dtRefreshLinkedFile(nil)
        _ = await answer("Delete Record", in: bench)
        check("they can be deleted", await wait(5) { bench.records.count == 2 })
        await endEvent()

        // Emptied by mistake: down to its headings, to empty rows under them, or altogether.
        let before = bench.controller.data
        for text in ["Full Name,Level,ID Number\n", "Full Name,Level,ID Number\n , ,\n", ",,\n,,\n", ""] {
            _ = write(text, to: "Problems.csv")
            bench.window.dtRefreshLinkedFile(nil)
            words = await answer("OK", in: bench)
            check("an emptied file deletes nobody", words?.contains("no records") == true && bench.controller.data == before, "\(text.debugDescription) \(words ?? "no alert")")
            if let sheet = bench.sheet { press("\u{1B}", 53, in: sheet) }
            await wait(3) { bench.sheet == nil }
        }

        // The columns have changed.
        _ = write("Person,Rank,Number\nAna Silva,4,E-001\nBo Chen,2,E-002\n", to: "Problems.csv")
        let old = recordsSheetModel
        bench.window.dtRefreshLinkedFile(nil)
        guard await wait(5, until: { recordsSheetModel !== old && recordsSheetModel != nil && bench.sheet != nil }), let again = recordsSheetModel else {
            return check("changed columns ask again", false)
        }
        await again.settle()
        check("the sheet says why", again.title.contains("changed"))
        again.edit { plan in
            for column in plan.columns {
                switch column.header {
                case "Person": plan.send(column: column.id, to: Bench.name.id)
                case "Rank": plan.send(column: column.id, to: Bench.level.id)
                default: plan.send(column: column.id, to: Bench.number.id)
                }
            }
            plan.updates = true
            plan.key = Bench.number.id
        }
        check("it refreshes with the new columns", await press(again, in: bench) && bench.records[0][Bench.level.id] == "4", "\(bench.records.map(\.values))")
        check("the link is the same one", bench.controller.data.source?.id == linked.source?.id)
        _ = write("Person,Rank,Number\nAna Silva,6,E-001\nBo Chen,2,E-002\n", to: "Problems.csv")
        bench.window.dtRefreshLinkedFile(nil)
        check("and remembers them", await wait(5) { bench.records[0][Bench.level.id] == "6" })
        await endEvent()

        // Gone, and found again somewhere else.
        try? FileManager.default.removeItem(at: file)
        bench.window.dtRefreshLinkedFile(nil)
        words = await answer("Cancel", in: bench)
        check("a missing file is mentioned", words?.contains("can’t be found") == true && words?.contains("another Mac") == false, words ?? "no alert")
        let source = bench.controller.data.source!
        LinkedFiles.forget(source.id)
        let elsewhere = write("Person,Rank,Number\nAna Silva,9,E-001\nBo Chen,2,E-002\n", to: "Elsewhere/New Name.csv")
        await bench.window.recordsRefresh(from: elsewhere, source: source, isLocated: true)
        check("a located file is read", bench.records[0][Bench.level.id] == "9" && bench.controller.data.source?.fileName == "New Name.csv")
        await endEvent()
        _ = write("Person,Rank,Number\nAna Silva,10,E-001\nBo Chen,2,E-002\n", to: "Elsewhere/New Name.csv")
        bench.window.dtRefreshLinkedFile(nil)
        check("and remembered", await wait(5) { bench.records[0][Bench.level.id] == "10" })
        bench.end()

        // Linked on another Mac.
        let other = Bench()
        await other.ready()
        other.controller.editData("Link") { $0.source = LinkedSource(fileName: "Staff.xlsx", options: source.options) }
        await endEvent()
        other.window.dtRefreshLinkedFile(nil)
        words = await answer("Cancel", in: other)
        check("it says so", words?.contains("another Mac") == true, words ?? "no alert")
        other.end()
    }

    private static func checkMatching() async {
        let bench = Bench()
        await bench.ready()
        let jpeg = SyntheticPerson.jpeg(SyntheticPerson.picture())
        for name in ["Ana Silva.jpg", "sub/e-002.JPG", "ana_silva (2).jpg", "Somebody.jpg"] { _ = write(jpeg, to: "Photos/\(name)") }
        _ = write("not a picture", to: "Photos/Chidi Okafor.png")
        _ = write("text", to: "Photos/notes.txt")
        let photos = folder.appendingPathComponent("Photos", isDirectory: true)

        func open() async -> MatchPhotosModel? {
            let before = recordsMatchModel
            bench.window.recordsMatchPhotos(in: [photos])
            guard await wait(5, until: { recordsMatchModel != nil && recordsMatchModel !== before && bench.sheet != nil }) else { return nil }
            return recordsMatchModel
        }
        func owner(_ name: String, in model: MatchPhotosModel) -> String? {
            model.files.first { $0.name == name }.flatMap { model.owners[$0.id] }.map(model.title(of:))
        }
        guard let model = await open() else { return check("the sheet opens", false) }
        check("five pictures are found", model.files.count == 5 && model.found.others == 1, "\(model.files.map(\.name))")
        check("names find people", owner("Ana Silva.jpg", in: model) == "Ana Silva" && owner("Chidi Okafor.png", in: model) == "Chidi Okafor")
        check("so do numbers, in folders inside", owner("e-002.JPG", in: model) == "Bo Chen")
        check("a second photo is left out", owner("ana_silva (2).jpg", in: model) == nil && model.unmatchedFiles.count == 2, "\(model.unmatchedFiles.map(\.name))")
        check("nobody is without", model.peopleWithout.isEmpty)
        let second = model.files.first { $0.name == "ana_silva (2).jpg" }!, first = model.files.first { $0.name == "Ana Silva.jpg" }!
        model.give(second.id, to: bench.records[0].id)
        check("a pair can be changed", owner("ana_silva (2).jpg", in: model) == "Ana Silva" && model.owners[first.id] == nil)
        model.drop(second.id)
        check("a pair can be dropped", model.peopleWithout.map(\.id) == [bench.records[0].id])
        model.give(first.id, to: bench.records[0].id)
        await wait(3) { model.people.find("chid").people.count == 1 }
        check("someone can be found by name", model.people.find("chid").people.map(\.title) == ["Chidi Okafor"])
        try? await Task.sleep(for: .milliseconds(150))
        press("\r", 36, in: bench.sheet)
        check("photos are added", await wait { bench.records[0].pictures[Bench.photo.id] != nil })
        let words = await answer("OK", in: bench)
        check("one that can't be used is mentioned", words?.contains("Chidi Okafor.png") == true, words ?? "no alert")
        check("the others are in", bench.records[1].pictures[Bench.photo.id] != nil && bench.records[2].pictures.isEmpty)
        check("they're cropped", bench.records[0].pictures[Bench.photo.id]?.crop != .unit)
        check("it's one step", bench.document.undoManager?.undoActionName == "Add Photos")

        // Again: the ones there stay unless they're to be replaced.
        await endEvent()
        guard let again = await open() else { return check("the sheet opens again", false) }
        check("those with a photo are left alone", again.alreadyThere == 2 && again.toAdd.count == 1, "\(again.alreadyThere) \(again.toAdd.count)")
        again.replaces = true
        check("or replaced", again.toAdd.count == 3)
        press("\u{1B}", 53, in: bench.sheet)
        check("Escape closes it", await wait(5) { bench.sheet == nil })
        bench.undo()
        check("Undo takes the photos away", bench.records.allSatisfy { $0.pictures.isEmpty })
        check("nothing more", bench.document.undoManager?.canUndo == false)
        await endEvent()

        // Stopped while they're added.
        guard let stopped = await open() else { return check("the sheet opens to stop", false) }
        try? await Task.sleep(for: .milliseconds(150))
        press("\r", 36, in: bench.sheet)
        check("it starts", stopped.isWorking)
        press("\u{1B}", 53, in: bench.sheet)
        check("Escape stops it", await wait(5) { bench.sheet == nil } && !stopped.isWorking)
        try? await Task.sleep(for: .milliseconds(500))
        check("and nothing's added", bench.records.allSatisfy { $0.pictures.isEmpty })

        // A photo that was still coming in when the sheet opened.
        guard let late = await open() else { return check("the sheet opens once more", false) }
        guard let photo = try? RecordPhotoImport.photo(from: SyntheticPerson.jpeg(SyntheticPerson.picture(width: 500, height: 500))) else { return check("a photo", false) }
        bench.controller.keepPhoto(photo, at: .field(Bench.photo.id), in: bench.records[1].id, actionName: "Choose Photo")
        let theirs = bench.records[1].pictures[Bench.photo.id]
        if let file = late.matched.first(where: { late.owners[$0.id] == bench.records[0].id }), let spare = late.files.first(where: { late.spares[$0.id] == bench.records[0].id }) {
            late.drop(file.id)
            check("a second file isn't one once the first is left out", late.spares[spare.id] == nil)
            late.give(file.id, to: bench.records[0].id)
        } else { check("a second file", false) }
        try? await Task.sleep(for: .milliseconds(150))
        press("\r", 36, in: bench.sheet)
        let skipped = await answer("OK", in: bench, seconds: 15)
        check("it isn't replaced unasked", theirs != nil && bench.records[1].pictures[Bench.photo.id] == theirs && bench.records[0].pictures[Bench.photo.id] != nil)
        check("and that's mentioned", skipped?.contains("has a photo already") == true, skipped ?? "no alert")
        await endEvent()

        // A folder dropped on the list, and one without pictures.
        let before = recordsMatchModel
        check("a folder is dropped on the list", drop([photos as NSURL], onRow: nil, in: bench))
        check("the same sheet opens", await wait(5) { recordsMatchModel != nil && recordsMatchModel !== before && bench.sheet != nil })
        press("\u{1B}", 53, in: bench.sheet)
        await wait(5) { bench.sheet == nil }
        let none = folder.appendingPathComponent("Nothing", isDirectory: true)
        try? FileManager.default.createDirectory(at: none, withIntermediateDirectories: true)
        bench.window.recordsMatchPhotos(in: [none])
        let nothing = await answer("OK", in: bench)
        check("a folder without photos is mentioned", nothing?.contains("no photos") == true, nothing ?? "no alert")
        bench.end()
    }

    /// Lets SwiftUI and the window draw what has changed now.
    private static func draw(_ bench: Bench) {
        RunLoop.main.run(mode: .default, before: Date())
        bench.window.window?.displayIfNeeded()
    }

    private static func checkSpeed() async {
        let records = (0..<5000).map { BadgeRecord(values: [Bench.name.id: "Person \($0)", Bench.level.id: "\($0 % 9)", Bench.number.id: String(format: "E-%05d", $0)]) }
        let bench = Bench(records: records)
        await bench.ready()
        bench.window.window?.contentView?.layoutSubtreeIfNeeded()
        var times: [String] = []
        /// How long something and the drawing it causes take, in milliseconds: the best of three.
        func time(_ name: String, limit: Double, _ work: (Int) -> Void) async {
            var best = Double.infinity
            for turn in 0..<3 {
                await endEvent()
                let start = Date()
                work(turn)
                draw(bench)
                best = min(best, Date().timeIntervalSince(start) * 1000)
            }
            times.append(String(format: "%@ %.0f ms", name, best))
            check("\(name) is quick with 5,000 records", best < limit, "\(best) ms")
        }
        bench.list.table.selectRowIndexes([10], byExtendingSelection: false)
        await time("typing", limit: 60) { turn in
            bench.controller.editContinuously("Change", key: "k", update: [.data, .content]) { $0.data.records[10][Bench.name.id] = "Typed \(turn)" }
        }
        await time("going to the next", limit: 60) { _ in bench.window.dtShowNextRecord(nil) }
        await time("scrolling a page", limit: 50) { turn in bench.list.table.scrollRowToVisible(500 + turn * 700) }
        await time("adding", limit: 120) { _ in bench.controller.addRecord() }
        await time("selecting everyone", limit: 250) { turn in if turn % 2 == 0 { bench.list.table.selectAll(nil) } else { bench.list.table.deselectAll(nil) } }
        await time("deleting one", limit: 150) { turn in bench.window.recordsDelete([bench.records[20 + turn].id]) }
        guard let field = find(NSSearchField.self, in: bench.window.window?.contentView) else { return check("a search field", false) }
        let start = Date()
        field.stringValue = "person 4321"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        check("searching finds one", await wait(5) { bench.list.rows.count == 1 }, "\(bench.list.rows.count)")
        times.append(String(format: "searching %.0f ms", Date().timeIntervalSince(start) * 1000))
        print("DTRecordsCheck: with 5,000 records, " + times.joined(separator: ", "))
        bench.end()
    }
}

private extension ImportPlan.Destination {
    /// The kind of field it makes, if it makes one.
    var newKind: FieldKind? { if case let .newField(field) = self { field.kind } else { nil } }
}

/// `-DTRecordsSheet import` (or update, link, remap, match, matching, chooser, missing, export, linked, several, record, focus, calendar) sets the
/// front badge up for a picture with `-DTSnapshot`: the sheet named, on invented files, or the panel in that state.
enum RecordsDemo {
    static func runIfRequested() {
        guard let name = UserDefaults.standard.string(forKey: "DTRecordsSheet") else { return }
        try? FileManager.default.createDirectory(at: RecordsCheck.folder, withIntermediateDirectories: true)
        // After the snapshot options have sized the window, and before the picture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { Task { await show(name) } }
        // The files have been read by then.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { try? FileManager.default.removeItem(at: RecordsCheck.folder) }
    }

    private static func show(_ name: String) async {
        guard let window = NSApp.windows.compactMap({ $0.windowController as? BadgeWindowController }).first else { return }
        window.state.sidebarTab = .records
        let controller = window.controller!, records = controller.data.records
        switch name {
        case "import": window.recordsImport(from: RecordsCheck.write(RecordsCheck.people(500), to: "Staff.csv"))
        case "update":
            let table = "ID Number,First Name,Last Name,Department,Level,Shirt Size\nE-00101,Ana,Silva,Research,3,M\nE-00102,Bo,Chen,Security,high,\nE-09000,Hana,Sato,Research,2,S\n"
            window.recordsImport(from: RecordsCheck.write(table, to: "Staff.csv"))
        case "letters":
            let table = "Imię,Nazwisko,Dział,Numer\nŁucja,Żak,Badania,E-00201\nMałgorzata,Wójcik,Ochrona,E-00202\nGrażyna,Dąbrowska,Recepcja,E-00203\n"
            window.recordsImport(from: RecordsCheck.write(table.data(using: .windowsCP1250) ?? Data(), to: "Pracownicy.csv"))
        case "link", "linked", "remap":
            let file = RecordsCheck.write("ID Number,First Name,Last Name,Department\nE-00101,Ana,Silva,Research\nE-00102,Bo,Chen,Security\n", to: "Staff and Contractors.csv")
            window.recordsImport(from: file, isLink: true)
            guard name != "link" else { return }
            await RecordsCheck.wait(2) { recordsSheetModel?.outcome != nil }
            guard var data = recordsSheetModel?.finished(in: controller.data)?.data, let sheet = window.window?.attachedSheet else { return }
            RecordsCheck.press("\u{1B}", 53, in: sheet)
            let options = data.source!.options
            if name == "linked" {
                data.source?.refreshed = Date()
                LinkedFiles.note("3 added, 12 updated", for: data.source!)
                controller.editData("Link to File") { $0 = data }
            } else {
                await RecordsCheck.wait(1) { window.window?.attachedSheet == nil }
                let changed = ReadTable(fileName: "Staff and Contractors.csv", tables: [DataTable(name: "", rows: [["Number", "Given Name", "Last Name", "Team"], ["E-00101", "Ana", "Silva", "Research"]].map { $0.map { TableCell($0) } })])
                window.recordsAsk(about: changed, purpose: .remapping(LinkedSource(fileName: "Staff and Contractors.csv", options: options))) { _ in }
            }
        case "missing":
            var after = controller.data
            after.records.removeSubrange(3..<min(14, after.records.count))
            let alert = BadgeWindowController.recordsMissingQuestion(.init(data: after, result: ImportResult()), before: controller.data, fileName: "Staff.csv")
            if let sheet = window.window { _ = await alert.beginSheetModal(for: sheet) }
        case "match", "matching", "chooser":
            let jpeg = SyntheticPerson.jpeg(SyntheticPerson.picture()), titles = controller.data.titles()
            for title in titles.prefix(8) { _ = RecordsCheck.write(jpeg, to: "Photos/\(title).jpg") }
            for other in ["IMG_2041.jpg", "IMG_2042.jpg"] { _ = RecordsCheck.write(jpeg, to: "Photos/\(other)") }
            window.recordsMatchPhotos(in: [RecordsCheck.folder.appendingPathComponent("Photos", isDirectory: true)])
            guard name != "match" else { return }
            await RecordsCheck.wait(2) { recordsMatchModel != nil && window.window?.attachedSheet != nil }
            if name == "chooser" {
                recordsMatchModel?.list = .files
                try? await Task.sleep(for: .milliseconds(200))
                recordsMatchModel?.choosing = recordsMatchModel?.unmatchedFiles.first?.id
            } else { recordsMatchModel?.showProgress(3) }
        case "focus":
            controller.selectRecords(Set(records.prefix(2).map(\.id)))
            controller.document?.editHistory { history in
                history.jobs.append(PrintJob(printer: "Printer", sides: [.front], records: records.prefix(3).map { PrintedRecord(id: $0.id, name: "") }))
            }
            window.window?.makeFirstResponder(RecordsCheck.find(RecordsTableView.self, in: window.window?.contentView))
        case "export":
            let sheet = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)
            sheet.contentView = ExportRecordsOptionsView(total: records.count, selected: 3, hasPictures: true)
            sheet.setContentSize(sheet.contentView!.fittingSize)
            _ = await window.window?.beginSheet(sheet)
        case "calendar":
            let popover = NSPopover()
            popover.contentViewController = NSHostingController(rootView: RecordCalendar(value: "2026-12-24") { _ in })
            let inspector = window.inspectorItem.viewController.view
            popover.show(relativeTo: inspector.bounds, of: inspector, preferredEdge: .minX)
        case "several":
            controller.selectRecords(Set(records.prefix(4).map(\.id)))
            controller.showRecord(records.first?.id)
        case "record":
            guard let first = records.first, let photo = controller.data.fields.first(where: { $0.kind == .picture }),
                  let picture = try? RecordPhotoImport.photo(from: SyntheticPerson.jpeg(SyntheticPerson.picture()), crop: { FaceFinder.crop(of: $0, for: controller.design.pictureUse(of: photo.id)) }) else { return }
            controller.keepPhoto(picture, at: .field(photo.id), in: first.id, actionName: "Photo")
            window.document.map { ($0 as? BadgeDocument)?.editHistory { history in
                history.jobs.append(PrintJob(printer: "Printer", sides: [.front], records: records.prefix(3).map { PrintedRecord(id: $0.id, name: "") }))
            } }
            controller.setValue("2026-02-31", for: controller.data.fields.first { $0.kind == .date }?.id ?? FieldID(), in: first.id)
            controller.selectRecords([first.id])
            controller.showRecord(first.id)
        default: break
        }
    }
}
#endif
