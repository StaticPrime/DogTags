#if DEBUG
import AppKit
import DogTagsKit

/// The self-test's steps with a batch: people imported from a file, one added by hand, everyone's badges printed on cards and
/// on sheets, and the prints in the history. Every print goes to a PDF file, with no panel (`PrintRehearsal`).
extension SelfTest {
    static func addBatchSteps(_ run: SelfTestRun) {
        let list = """
        First Name,Last Name,Job Title,Issued
        Goran,Novak,Nurse,2026-07-07
        Hana,Sato,Manager,2026-08-08
        """
        var badge: BadgeDocument?, window: BadgeWindowController?
        var importing: ImportSheetModel?, prints = 0
        var data: BadgeData { badge?.design.data ?? BadgeData() }
        var sheet: NSWindow? { window?.window?.attachedSheet }
        func value(_ field: String, of record: BadgeRecord?) -> String {
            guard let record, let field = data.fields.first(where: { $0.name == field }) else { return "<none>" }
            return record[field.id]
        }
        func name(_ record: BadgeRecord?) -> String { "\(value("First Name", of: record)) \(value("Last Name", of: record))" }
        /// A field of the inspector, by what it says.
        func inspectorField(_ text: String) -> NSTextField? {
            func fields(in view: NSView?) -> [NSTextField] {
                guard let view else { return [] }
                return ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields)
            }
            return fields(in: window?.inspectorItem.viewController.view).first { $0.isEditable && $0.stringValue == text }
        }
        /// Waits for a sheet's button to be there and ready to press.
        func wait(for button: String, upTo timeout: Double = 15) { Self.wait(upTo: timeout) { PrintBench.button(button, in: sheet)?.isEnabled == true } }
        func press(_ button: String) -> Bool { PrintBench.button(button, in: sheet)?.press() ?? false }

        // 19. People from a file, and one typed in.
        step(19) {
            PrintBench.begin()
            PrintRehearsal.countsAsSent = true
            let document = BadgeDocument(design: SampleDesign.makeWithRecords(3))
            NSDocumentController.shared.addDocument(document)
            document.makeWindowControllers()
            document.showWindows()
            run.documents.append(document)
            badge = document
            window = document.windowControllers.first as? BadgeWindowController
            window?.window?.makeKeyAndOrderFront(nil)
            // Read as if it had been chosen in the panel of Data ▸ Import Records….
            let file = run.file("New People.csv")
            do { try Data(list.utf8).write(to: file) } catch { return check(false, "a file to import", "\(error)") }
            let before = recordsSheetModel
            window?.recordsImport(from: file)
            Self.wait(upTo: 15) {
                importing = recordsSheetModel === before ? nil : recordsSheetModel
                return importing?.outcome != nil && sheet != nil
            }
        }
        step(19) {
            check(importing?.outcome?.result.added == 2 && data.records.count == 3, "importing a file says it will add two people, before it does",
                  "\(importing?.outcome?.result.added ?? -1) to add, \(data.records.count) people")
            if let sheet { returnKey(in: sheet) }
            Self.wait(upTo: 10) { sheet == nil }
        }
        step(19) {
            check(data.records.count == 5 && name(data.records.last) == "Hana Sato" && value("Issued", of: data.records.last) == "2026-08-08",
                  "Return imports them, each column in the field of its name", "\(data.records.map(name))")
            check(data.records.map { value("ID Number", of: $0) } == ["E-00101", "E-00102", "E-00103", "E-00104", "E-00105"],
                  "with the next serial numbers", "\(data.records.map { value("ID Number", of: $0) })")
            check(window.map { name($0.controller.shownRecord) } == "Goran Novak", "and the first of them on the card", name(window?.controller.shownRecord))
            if let window = window?.window { undo(in: window) }
        }
        step(19) {
            check(data.records.count == 3, "⌘Z takes them all away", "\(data.records.count) people")
            if let window = window?.window { redo(in: window) }
        }
        step(19) {
            check(data.records.count == 5, "⇧⌘Z brings them back", "\(data.records.count) people")
            choose(["Data", "Add Record"])
            // The keyboard goes to the new person's first field.
            Self.wait(upTo: 5) { data.records.count == 6 && window?.window?.firstResponder is NSTextView }
        }
        step(19) { if let window = window?.window { type("Ivo", in: window) } }
        step(19) { if let window = window?.window { key("\t", code: 48, in: window) } }
        step(19) { if let window = window?.window { type("Marek", in: window) } }
        step(19) {
            check(data.records.count == 6 && name(data.records.last) == "Ivo Marek", "Data ▸ Add Record adds someone, and typing names them, with Tab between",
                  "\(data.records.count) people, the last \(name(data.records.last))")
            check(value("ID Number", of: data.records.last) == "E-00106", "with a serial number of their own", value("ID Number", of: data.records.last))
            if let controller = window?.controller, let name = controller.side.layers.first(where: { $0.name == "Name" }) { controller.select([name.id]) }
            Self.wait(upTo: 5) { inspectorField("33 mm") != nil }
        }
        step(19) { if let window = window?.window { window.makeFirstResponder(inspectorField("33 mm")) } }
        step(19) { if let window = window?.window { key("\t", code: 48, in: window) } }
        step(19) {
            let text = (window?.window?.firstResponder as? NSTextView)?.string
            check(text == "20 mm", "Tab goes from a layer's X to its Y in the inspector", text ?? "not a field")
            window?.controller.select([])
        }

        // 20. Everyone's badges on cards. Nobody has a photo, so it asks first.
        step(20) {
            prints = PrintRehearsal.count
            choose(["File", "Print Badges…"])
            wait(for: "Print Anyway")
        }
        step(20) {
            let words = PrintBench.words(in: sheet)
            check(PrintRehearsal.count == prints && words.contains("6 of these 6 badges"), "File ▸ Print Badges… says first whose badges have something missing",
                  words.isEmpty ? "no sheet" : words)
            check(press("Print Anyway"), "Print Anyway can be pressed", "no button")
            Self.wait(upTo: 20) { PrintRehearsal.count > prints && badge?.history.jobs.count == 1 && NSPrintOperation.current == nil }
        }
        step(20) {
            let pdf = PrintedPDF(), sides = badge?.design.sides.count ?? 0
            check(pdf?.count == 6 * sides, "everyone's badge prints, a page a side", "\(pdf?.count ?? 0) pages")
            check(pdf?.text(1).contains("Ana Silva") == true && pdf?.text(5 * sides + 1).contains("Ivo Marek") == true, "in the list's order",
                  "\(pdf?.text(1) ?? ""), \(pdf?.text(5 * sides + 1) ?? "")")
            let job = badge?.history.jobs.last
            check(job?.records.map(\.id) == data.records.map(\.id), "and the print is noted, with everyone in it", "\(job?.records.map(\.name) ?? [])")
        }

        // 21. The same badges on sheets, and the history.
        step(21) {
            prints = PrintRehearsal.count
            try? FileManager.default.removeItem(at: PrintBench.file)
            choose(["File", "Print on Sheets…"])
            Self.wait(upTo: 10) { sheet != nil && SheetPrintFlow.latest?.sheet?.window === sheet }
        }
        step(21) {
            guard let model = SheetPrintFlow.latest?.model, sheet != nil else { return check(false, "File ▸ Print on Sheets… opens", "no sheet") }
            check(model.badgeCount == 6 && model.canPrint, "File ▸ Print on Sheets… lays out everyone's badges", model.summary)
            model.sheetID = "letter-badge-4x3"
            guard model.printer != nil else { return print("SELFTEST: this Mac has no printer set up, so sheets weren't printed") }
            wait(for: "Print…")
        }
        step(21) {
            guard SheetPrintFlow.latest?.model.printer != nil else { return }
            check(press("Print…"), "Print… can be pressed", "no button")
            wait(for: "Print Anyway")
        }
        step(21) {
            guard SheetPrintFlow.latest?.model.printer != nil else { return }
            check(press("Print Anyway"), "it asks about what's missing too", "no button")
            Self.wait(upTo: 20) { PrintRehearsal.count > prints && badge?.history.jobs.count == 2 && NSPrintOperation.current == nil }
        }
        step(21) {
            guard badge?.history.jobs.count == 2 || prints != PrintRehearsal.count else { return }
            // Six to a sheet, the backs on its other side.
            let pdf = PrintedPDF(), paper = CGSize(width: 215.9, height: 279.4)
            check(pdf?.count == badge?.design.sides.count && pdf.map { near($0.size(1), paper, 0.2) } == true, "six badges fill one sheet of Letter paper, both sides",
                  "\(pdf?.count ?? 0) pages, \(describe(pdf?.size(1) ?? .zero)) mm")
            let words = pdf?.text(1) ?? ""
            check(data.records.allSatisfy { words.contains(name($0)) }, "with everyone on it", words)
        }
        step(21) {
            choose(["File", "Print History"])
            wait(for: "Done", upTo: 5)
        }
        step(21) {
            let words = PrintBench.words(in: sheet)
            check(words.contains("Print History") && words.contains("Ivo Marek"), "File ▸ Print History lists who's been printed", words.isEmpty ? "no sheet" : words)
            if let sheet { escape(in: sheet) }
            Self.wait(upTo: 5) { sheet == nil }
        }
        step(21) {
            check(sheet == nil, "Escape closes it", "still open")
            window = nil
            importing = nil
        }
    }
}
#endif
