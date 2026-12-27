import AppKit
import DogTagsKit
import SwiftUI

/// Data ▸ Link to Database…: how to reach a database, then what to read from it. The sheet that says where its columns go comes after.
struct DatabaseSheet: View {
    @Bindable var model: DatabaseSheetModel
    /// How tall the lists are, so the sheet stays in a small window.
    let listHeight: Double
    let close: () -> Void

    static let width = 640.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.step {
            case .connection: DatabaseConnectionForm(model: model)
            case .contents: DatabaseContentsChooser(model: model, listHeight: listHeight)
            }
            Divider()
            buttons
        }
        .padding(20)
        .frame(width: Self.width)
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            if model.step == .contents { Button("Back") { model.goBack() }.help("Go back to how the database is reached") }
            if let working = model.working {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text(working).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            // While something's going on it stops that, and what was typed stays.
            Button("Cancel", role: .cancel) { if !model.cancelWork() { close() } }.keyboardShortcut(.cancelAction)
            switch model.step {
            case .connection: Button("Connect") { model.connect() }.keyboardShortcut(.defaultAction).disabled(!model.canConnect)
            case .contents: Button(model.isRefreshing ? "Refresh" : "Continue") { model.read() }.keyboardShortcut(.defaultAction).disabled(!model.canRead)
            }
        }
    }

    /// Shows the sheet on `window`. `finish` is called once it has closed.
    @discardableResult
    static func present(on window: NSWindow, model: DatabaseSheetModel, finish: @escaping (DatabaseAnswer) -> Void) -> PhotoSheet {
        let height = min(max(window.contentLayoutRect.height - 250, 160), 300)
        let sheet = PhotoSheet.present(on: window, title: model.title, cleanUp: { model.stop() }) { close in
            model.finish = { answer in
                close()
                finish(answer)
            }
            return DatabaseSheet(model: model, listHeight: height, close: close)
        }
        sheet.window.isRestorable = false
        return sheet
    }
}

extension DatabaseSheetModel {
    var title: String { if case let .refreshing(source, _) = purpose { "Refresh from “\(DatabaseNames.shown(source.fileName))”" } else { "Link to Database" } }
}

// MARK: - Connecting

/// Where the database is and who signs in, with those used before to choose from.
private struct DatabaseConnectionForm: View {
    @Bindable var model: DatabaseSheetModel
    @FocusState private var focused: DatabaseSheetModel.Place?
    @State private var window: NSWindow?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.title).font(.headline).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                // What went wrong has its place.
                if model.problem == nil { Text("DogTags only reads from it, and connects only when you ask. To be sure, sign in as a user who may only read.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            if let problem = model.problem { FieldNote(problem, isProblem: true).lineLimit(5).help(problem).frame(maxWidth: .infinity, alignment: .leading) }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 8) {
                if !model.connections.connections.isEmpty {
                    row("Connection:") { earlier }
                }
                row("Kind:") {
                    Picker("Kind", selection: $model.kind) { ForEach(DatabaseKind.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
                }
                if model.kind == .sqlite { fileRow } else { serverRows }
            }
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            .disabled(model.working != nil)
        }
        .background(WindowReader { window = $0 })
        .task(id: model.focus?.turn) {
            // A field can't take the keyboard in the drawing that enables it.
            try? await Task.sleep(for: .milliseconds(50))
            focused = model.focus?.place
        }
    }

    /// A label, and what it's for, as wide as the sheet.
    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        GridRow {
            Text(title).gridColumnAlignment(.trailing).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5, content: content).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var earlier: some View {
        let names = DatabaseNames.names(of: model.connections.connections)
        HStack(spacing: 8) {
            Picker("Connection", selection: Binding(get: { model.chosen?.id }, set: { model.choose($0) })) {
                Text("New Connection").tag(UUID?.none)
                Divider()
                ForEach(model.connections.connections) { Text(names[$0.id] ?? "").tag(UUID?.some($0.id)) }
            }
            .labelsHidden()
            if model.chosen != nil { Button("Forget…", action: askToForget).fixedSize().help("Take this connection, and its password, off this Mac") }
            Spacer(minLength: 0)
        }
    }

    /// A field with a name for VoiceOver: what's beside it is only to look at.
    private func field(_ name: String, _ text: Binding<String>, _ place: DatabaseSheetModel.Place, example: String = "") -> some View {
        TextField(name, text: text, prompt: Text(example)).labelsHidden().accessibilityLabel(name).focused($focused, equals: place)
    }

    @ViewBuilder private var serverRows: some View {
        row("Address:") {
            HStack(spacing: 8) {
                field("Address", $model.host, .host, example: model.kind == .sqlServer ? "db.example.com or db.example.com\\HR" : "db.example.com")
                    .help("A whole address can be pasted here, such as postgres://name@db.example.com/hr")
                Text("Port:").accessibilityHidden(true)
                field("Port", $model.port, .port, example: model.kind.usualPort.map(String.init) ?? "").frame(width: 64)
            }
            if let problem = model.portProblem { FieldNote(problem, isProblem: true) }
        }
        row("Database:") { field("Database", $model.database, .database) }
        row("User Name:") { field("User Name", $model.user, .user) }
        row("Password:") {
            HStack(spacing: 10) {
                SecureField("Password", text: $model.password, prompt: Text(model.usesKeptPassword ? "In the Keychain" : "")).labelsHidden().accessibilityLabel("Password").focused($focused, equals: .password)
                Toggle("Remember in the Keychain", isOn: $model.remembersPassword).fixedSize().accessibilityLabel("Remember password in the Keychain")
            }
        }
        row("Privacy:") {
            Picker("Privacy", selection: $model.security) { ForEach(DatabaseSecurity.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
            FieldNote(model.security.explanation, isProblem: model.security != .checked)
        }
    }

    @ViewBuilder private var fileRow: some View {
        row("File:") {
            HStack(spacing: 8) {
                Text(model.file.map { DatabaseNames.shown($0.name) } ?? "None Chosen").foregroundStyle(model.file == nil ? .secondary : .primary).lineLimit(1).truncationMode(.middle)
                    .help(model.file?.path ?? "")
                Button("Choose…", action: chooseFile).fixedSize().accessibilityLabel("Choose a File")
            }
            FieldNote("The file is only read, never changed.")
        }
        if model.asksForFolder {
            row("") {
                Button("Choose Its Folder…", action: chooseFolder)
                FieldNote("In the folder, DogTags can read the changes beside the file too, whether or not another app has it open. It reads nothing else there.")
            }
        }
    }

    private func chooseFolder() {
        guard let window, window.attachedSheet == nil, let folder = model.folder else { return }
        let panel = NSOpenPanel()
        (panel.canChooseFiles, panel.canChooseDirectories) = (false, true)
        panel.directoryURL = folder
        panel.message = "Choose “\(DatabaseNames.shown(folder.lastPathComponent))”, the folder the database is in."
        panel.prompt = "Choose"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let folder = panel.url else { return }
            model.choose(folder: folder)
        }
    }

    private func chooseFile() {
        guard let window, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.message = "Choose a SQLite database."
        panel.prompt = "Choose"
        // They're called .sqlite, .db, or anything else.
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let file = panel.url else { return }
            model.choose(file: file)
        }
    }

    private func askToForget() {
        guard let window, window.attachedSheet == nil, let chosen = model.chosen else { return }
        let alert = NSAlert(), links = model.connections.linkCount(of: chosen.id)
        alert.messageText = "Forget “\(DatabaseNames.name(of: chosen.place))”?"
        let used = links == 0 ? "" : links == 1 ? " One badge is linked through it. It keeps its records, and asks how to connect the next time it’s refreshed."
            : " \(links.formatted()) badges are linked through it. They keep their records, and ask how to connect the next time they’re refreshed."
        alert.informativeText = (chosen.password == .kept ? "Its password is taken out of the Keychain too." : "Nothing changes in the database.") + used
        alert.addButton(withTitle: "Forget").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { model.forgetChosen() } }
    }
}

nonisolated extension DatabaseSecurity {
    var title: String {
        switch self {
        case .checked: "Encrypted, and check that it’s the right server"
        case .unchecked: "Encrypted, whichever server answers"
        case .none: "Not encrypted"
        }
    }

    var explanation: String {
        switch self {
        case .checked: "Nobody in between can read what’s sent, and the server has to prove who it is."
        case .unchecked: "Somebody in between could answer instead of the server, and get the password and everybody’s records. It’s for servers with a certificate they made themselves."
        case .none: "Anybody on the network between can read the password and everybody’s records. Choose this only for a server on this Mac, or on a network nobody else uses."
        }
    }
}

// MARK: - What to read

/// The tables and views to choose from, or a query, with the first rows of what's chosen.
private struct DatabaseContentsChooser: View {
    @Bindable var model: DatabaseSheetModel
    let listHeight: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(heading).font(.headline).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Picker("Read", selection: $model.choice) {
                    Text("Table or View").tag(DatabaseSheetModel.Choice.table)
                    Text("Query").tag(DatabaseSheetModel.Choice.query)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel("What to Read")
            }
            if let problem = model.problem { FieldNote(problem, isProblem: true).lineLimit(3).help(problem) }
            if let notice = model.notice { FieldNote(notice, isProblem: true).lineLimit(3).help(notice) }
            Group {
                switch model.choice {
                case .table:
                    HStack(alignment: .top, spacing: 12) {
                        tables.frame(width: 212)
                        firstRows
                    }
                case .query:
                    VStack(alignment: .leading, spacing: 8) {
                        query.frame(height: max(listHeight * 0.36, 58))
                        firstRows
                    }
                }
            }
            .frame(height: listHeight)
            .disabled(model.working != nil)
            if !model.isRefreshing {
                VStack(alignment: .leading, spacing: 3) {
                    Toggle("Keep the badge linked", isOn: $model.staysLinked).disabled(model.working != nil)
                    FieldNote(model.staysLinked ? "Refresh Records reads the database again, whenever you choose it." : "The records are brought in once.").padding(.leading, 20)
                }
            }
        }
    }

    private var heading: String { model.chosen.map { "Choose what to read from “\(DatabaseNames.name(of: $0.place))”" } ?? "Choose what to read" }

    private var tables: some View {
        VStack(alignment: .leading, spacing: 6) {
            RecordSearchField(text: $model.search, label: "Search Tables and Views", turn: model.focus.map { $0.place == .search ? $0.turn : 0 } ?? 0)
            DatabaseTableList(items: model.shownItems, selected: model.selected) { model.select($0) }
                .framedList()
                .overlay {
                    if model.shownItems.isEmpty {
                        Text(model.tableCount == 0 ? "There’s nothing here this user can read." : "No Results").foregroundStyle(.secondary).multilineTextAlignment(.center).padding(12)
                    }
                }
            if model.tableCount > DatabaseSheetModel.mostTables { FieldNote("Only the first \(DatabaseSheetModel.mostTables.formatted()) are listed. Use a query for another.") }
        }
    }

    private var query: some View {
        HStack(alignment: .top, spacing: 8) {
            QueryEditor(text: $model.query, turn: model.focus.map { $0.place == .query ? $0.turn : 0 } ?? 0).framedList()
            Button("Show Rows") { model.previewQuery() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(model.content == nil)
                .help("Show the first rows the query gives (⌘↩)")
        }
    }

    @ViewBuilder private var firstRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch model.preview {
            case .nothing: placeholder(model.choice == .table ? "Choose a table or a view to see its first rows." : "Type one SELECT, then choose Show Rows to see what it gives.")
            case .outOfDate: placeholder("The query has changed. Choose Show Rows to see what it gives now.")
            case .reading:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity).framedList().accessibilityLabel("Reading the first rows")
            case let .failed(words):
                ScrollView { FieldNote(words, isProblem: true).padding(10).frame(maxWidth: .infinity, alignment: .leading) }.framedList()
            case let .shown(preview):
                RowsPreview(preview: preview).framedList()
                if !preview.note.isEmpty { FieldNote(preview.note).lineLimit(3).help(preview.note) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func placeholder(_ words: String) -> some View {
        Text(words).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).framedList()
    }
}

private extension View {
    /// The look of a list in a sheet, as the import sheet has.
    func framedList() -> some View {
        background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color(nsColor: .separatorColor)))
    }
}
