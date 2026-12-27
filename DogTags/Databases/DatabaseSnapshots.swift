#if DEBUG
import AppKit
import DogTagsKit

/// Pictures of linking a badge to a database, light and dark. See `DatabaseCheck`.
enum DatabaseSnapshots {
    private typealias Check = DatabaseCheck

    private enum Screen: String, CaseIterable {
        case form, warning, refused, connecting, earlier, file, folder, list, rows, query, queryRefused, reading, columns, strip, asked, unreachable, missing
        /// In the smallest window there is.
        case smallForm, smallUntrusted, smallRows, smallColumns
    }

    static func take(_ names: String) async {
        let only = names.components(separatedBy: ",")
        for (name, isDark) in [("light", false), ("dark", true)] {
            NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            for screen in Screen.allCases where names == "all" || only.contains(screen.rawValue) { await picture(screen, "\(screen.rawValue)-\(name)") }
        }
    }

    private static func picture(_ screen: Screen, _ name: String) async {
        let bench = Check.Bench(), window = bench.window.window!
        let database = Check.database {
            $0.tables = ["badge_scans", "contractors", "departments", "doors", "employees", "staff", "vehicles", "visitors"].map { DatabaseTable(schema: "public", name: $0, isView: $0 == "contractors") }
                + ["staff", "visitors"].map { DatabaseTable(schema: "archive", name: $0) }
            $0.rows["staff"] = DatabaseRows("Full Name,Level,ID Number,Department,Start Date\nAna Silva,3,E-001,Front of House,2024-03-11\nBo Chen,1,E-002,Kitchen,2025-09-01\nHana Sato,2,E-009,Garden,2026-01-19\nIvo Marek,2,E-010,Stage,2026-05-04", skipping: ["photo"])
        }
        window.setFrame(NSRect(x: 60, y: 100, width: 1180, height: 760), display: true)
        if screen.rawValue.hasPrefix("small") { window.setFrame(NSRect(origin: window.frame.origin, size: window.minSize), display: true) }
        await bench.ready()
        await take(screen, bench, database)
        try? await Task.sleep(for: .milliseconds(600))
        Check.Support.snapshot(window, name, for: "DTDatabaseSnapshots")
        while let sheet = window.attachedSheet { window.endSheet(sheet) }
        await Check.clear(bench)
    }

    /// Goes as far as what's pictured.
    private static func take(_ screen: Screen, _ bench: Check.Bench, _ database: StandInDatabase) async {
        switch screen {
        case .form, .smallForm: _ = await Check.open(bench)
        case .warning, .refused, .connecting, .smallUntrusted:
            guard let (sheet, model) = await Check.open(bench), await Check.fillIn(sheet) else { return }
            if screen == .warning { return model.security = .none }
            database.change {
                switch screen {
                case .refused: $0.opening = .refuses(.signInRefused("password authentication failed for user \"reader\""))
                case .smallUntrusted: $0.opening = .refuses(.untrusted("The certificate is self-signed."))
                default: $0.opening = .takes(30)
                }
            }
            Check.returnKey(in: sheet)
            await Check.wait(5) { screen == .connecting ? model.working != nil : model.problem != nil }
        case .earlier:
            _ = await Check.shared.remember(.server(Check.address), password: .keep("s3cret"))
            _ = await Check.open(bench)
        case .file, .folder:
            guard let (_, model) = await Check.open(bench) else { return }
            model.kind = .sqlite
            let folder = Check.Support.folder("DTDatabaseSnapshots"), file = folder.appendingPathComponent("People.sqlite")
            try? Data().write(to: file)
            model.choose(file: file)
            guard screen == .folder else { return }
            database.change { $0.opening = .refuses(.changesBesideFile) }
            model.connect()
            await Check.wait(5) { model.asksForFolder }
        case .list: _ = await Check.connect(bench)
        case .rows, .smallRows:
            guard let (_, model) = await Check.connect(bench) else { return }
            model.select(model.shownItems.first { $0.name == "staff" })
            await model.settle()
        case .query, .queryRefused:
            guard let (_, model) = await Check.connect(bench) else { return }
            model.choice = .query
            model.query = "SELECT name AS \"Full Name\", level AS \"Level\", number AS \"ID Number\"\nFROM staff\nWHERE left_on IS NULL"
            if screen == .query { database.change { $0.rows[model.query] = DatabaseRows(Check.people) } }
            try? await Task.sleep(for: .milliseconds(200))
            model.previewQuery()
            await model.settle()
        case .reading:
            guard let (_, model) = await Check.connect(bench) else { return }
            model.select(model.shownItems.first { $0.name == "staff" })
            await model.settle()
            database.change { $0.reading = .takes(30) }
            model.read()
        case .columns, .smallColumns:
            guard let (_, model) = await Check.connect(bench) else { return }
            model.select(model.shownItems.first { $0.name == "staff" })
            await model.settle()
            model.read()
            _ = await Check.importSheet(bench, besides: nil)
        case .strip:
            await Check.link(bench)
            _ = await Check.refresh(bench)
        case .asked, .unreachable, .missing:
            await Check.link(bench, table: "staff") { $0.edit { $0.removesMissing = true } }
            await FieldsCheck.endEvent()
            database.change {
                switch screen {
                case .asked: $0.password = "n3w"
                case .unreachable: $0.opening = .refuses(.cantReach("Connection refused"))
                default: $0.rows["staff"]?.table.rows.removeLast()
                }
            }
            bench.window.dtRefreshLinkedFile(nil)
            await Check.wait(5) { bench.sheet != nil }
        }
    }
}
#endif
