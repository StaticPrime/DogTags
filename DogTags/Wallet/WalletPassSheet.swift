import AppKit
import DogTagsKit
import SwiftUI
import UniformTypeIdentifiers

/// Card ▸ Wallet Pass…: what's on the pass each person can keep in Apple Wallet, with a picture of it for the person on the card.
struct WalletPassSheet: View {
    @Bindable var model: WalletPassSheetModel
    var panels = PassPanels.usual
    let height: CGFloat
    let done: () -> Void
    let remove: () -> Void
    let cancel: () -> Void
    @State private var window: NSWindow?
    @State private var isLogoTarget = false
    @FocusState private var isNaming: Bool

    /// As wide as the smallest window has room for, and as tall, for the sheet to be inside it.
    static let width: CGFloat = 780
    static let heights: ClosedRange<CGFloat> = 424...680
    private static let pictureWidth: CGFloat = 258

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Wallet Pass").font(.headline).accessibilityAddTraits(.isHeader)
                Text("A copy of the badge that people keep in Apple Wallet, to show and to scan. Fields in braces, like {Full Name}, are each person’s own.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 14, trailing: 20))
            Divider()
            HStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        pass
                        colors
                        lines
                        code
                        giving
                    }
                    .padding(EdgeInsets(top: 14, leading: 20, bottom: 16, trailing: 20))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                picture.frame(width: Self.pictureWidth)
            }
            Divider()
            HStack {
                if model.original != nil {
                    Button("Remove", role: .destructive, action: remove).help("Takes the pass out of the badge. Passes people have stay as they are.")
                        .accessibilityLabel("Remove Wallet Pass")
                }
                Button("About Certificates…") { if let window { Task { await PassCertificateSheets.explain(on: window) } } }
                    .help("Passes are signed with a certificate from Apple, which you choose as you export them")
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
            .padding(EdgeInsets(top: 12, leading: 20, bottom: 20, trailing: 20))
        }
        .frame(width: Self.width, height: height)
        .background(WindowReader { window = $0 })
        .onAppear { if model.pass.organization.isBlank { isNaming = true } }
        .task(id: model.checkedFor) { await model.check() }
        .onReceive(NotificationCenter.default.publisher(for: SigningKeyring.didChange).receive(on: RunLoop.main)) { _ in model.keysChanged() }
        .task(id: model.pass.logo) { await model.readLogo(model.pass.logo) }
        .task(id: model.photoKey) { await model.readPhoto(model.photoKey) }
        .task(id: model.artworkKey) { await model.drawArtwork(model.artworkKey) }
    }

    private func heading(_ words: String) -> some View { Text(words).fontWeight(.semibold).accessibilityAddTraits(.isHeader) }

    // MARK: The pass itself

    private var pass: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 8) {
                row("From:") {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("From", text: $model.pass.organization, prompt: Text("Your organization’s name")).labelsHidden().accessibilityLabel("From").focused($isNaming)
                            .help("Who gives the pass out. A phone shows it with the pass, and on its lock screen.")
                        // The card doesn't always say, and nobody would know that it's wanted.
                        if model.pass.organization.isBlank { FieldNote("Type your organization’s name. No pass can be made without it.", isProblem: true) }
                    }
                }
                row("What it is:") {
                    TextField("What it is", text: $model.pass.summary, prompt: Text("Staff badge")).labelsHidden().accessibilityLabel("What it is")
                        .help("In a few words, which a phone reads out to somebody who can’t see it")
                }
                row("Title:") {
                    TextField("Title", text: $model.pass.title, prompt: Text("Beside the logo")).labelsHidden().accessibilityLabel("Title")
                }
                row("Logo:") { logo }
                row("Photo:") {
                    Picker("Photo", selection: $model.pass.photoField) {
                        Text("None").tag(FieldID?.none)
                        if !model.photoFields.isEmpty { Divider() }
                        ForEach(model.photoFields) { Text($0.name).tag(FieldID?.some($0.id)) }
                    }
                    .labelsHidden().fixedSize()
                }
                row("Good until:") {
                    Picker("Good until", selection: $model.pass.expiryField) {
                        Text("It Doesn’t Run Out").tag(FieldID?.none)
                        if !model.dayFields.isEmpty { Divider() }
                        ForEach(model.dayFields) { Text($0.name).tag(FieldID?.some($0.id)) }
                        if let lost = model.lostDayField { Text("A field that’s gone").tag(FieldID?.some(lost)) }
                    }
                    .labelsHidden().fixedSize()
                    .help("The pass is good to the end of that day. Then Wallet marks it as run out.")
                }
            }
            .textFieldStyle(.roundedBorder)
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Show the badge itself on it", isOn: $model.pass.showsCard)
                    .help("Puts a picture of each person’s badge on their pass, the way it prints")
                if model.pass.showsCard {
                    FieldNote("iPhones with iOS 27 or later show the front of the badge. Older ones show the pass without it, with the logo and the photo.")
                    if let tip = model.cardTip { FieldNote(tip) }
                }
            }
            if let problem = model.logoProblem { FieldNote(problem, isProblem: true) }
            if let problem = model.expiryProblem { FieldNote(problem, isProblem: true) }
            if let note = model.expiryNote { FieldNote(note) }
            if let note = model.photoNote { FieldNote(note) }
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        GridRow {
            Text(title).gridColumnAlignment(.trailing).accessibilityHidden(true)
            content()
        }
    }

    private var logo: some View {
        HStack(spacing: 8) {
            if let logo = model.logo {
                Image(decorative: logo.image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(maxWidth: 96, maxHeight: 24)
                    .padding(3)
                    // As it'll be seen: a white logo shows on a dark pass only.
                    .background(model.pass.background.swiftUIColor, in: RoundedRectangle(cornerRadius: 4))
            }
            Menu(model.pass.logo == nil ? "None" : "Change") {
                Button("None") { model.useLogo(nil) }
                if !model.cardPictures.isEmpty {
                    Divider()
                    ForEach(model.cardPictures, id: \.asset) { picture in Button("“\(picture.name)” on the Card") { model.useLogo(picture.asset) } }
                }
                Divider()
                Button("Choose File…") { chooseLogo() }
            }
            .menuStyle(.button).fixedSize()
            .accessibilityLabel("Logo: \(model.pass.logo == nil ? "none" : "chosen")")
        }
        .padding(2)
        .background { if isLogoTarget { RoundedRectangle(cornerRadius: 6).fill(.tint.opacity(0.2)) } }
        .dropDestination(for: URL.self) { files, _ in
            guard let file = files.first(where: \.isFileURL) else { return false }
            model.useLogo(from: file)
            return true
        } isTargeted: { isLogoTarget = $0 }
        .help("At the top left. A wide one, on nothing, looks best. You can drop a picture here.")
    }

    private func chooseLogo() {
        guard let window else { return }
        Task { if let file = await panels.logo(window) { model.useLogo(from: file) } }
    }

    private var colors: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 18) {
                color("Background", $model.pass.background)
                color("Words", $model.pass.ink)
                color("Small letters", $model.pass.labelInk)
            }
            if let problem = model.colorProblem { FieldNote(problem, isProblem: true) }
        }
    }

    private func color(_ title: String, _ color: Binding<RGBAColor>) -> some View {
        HStack(spacing: 6) {
            Text(title).accessibilityHidden(true)
            ColorPicker(title, selection: Binding(get: { color.wrappedValue.swiftUIColor }, set: { if let new = RGBAColor($0) { color.wrappedValue = new.withAlpha(1) } }), supportsOpacity: false)
                .labelsHidden()
        }
    }

    // MARK: What it says

    private var lines: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("What it says")
            ForEach(model.entries) { PassLineRow(model: model, entry: $0) }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Button("Add Line") { model.addEntry() }.disabled(model.pass.entries.count >= WalletPassSheetModel.mostEntries)
                FieldNote("A line that’s empty for somebody is left off theirs. The back has room for as much as you like.")
            }
        }
    }

    // MARK: The code

    private var code: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("A code to scan")
            Picker("Kind of code", selection: $model.codeKind) {
                Text("None").tag(WalletCode.Kind?.none)
                Divider()
                ForEach(WalletCode.Kind.allCases, id: \.self) { Text($0.title).tag(WalletCode.Kind?.some($0)) }
            }
            .labelsHidden().fixedSize()
            if model.pass.code != nil {
                PassWordsField(title: "What the code says", prompt: "{ID Number}", choices: model.codeChoices,
                               words: Binding(get: { model.pass.code?.words ?? "" }, set: { model.pass.code?.words = $0 }))
                Toggle("Write it under the code too", isOn: Binding(get: { model.pass.code?.showsWords ?? false }, set: { model.pass.code?.showsWords = $0 }))
                    .help("For somebody to type, where a scanner can’t read a phone’s screen")
                if model.offersSigning {
                    Toggle(model.signerName.isEmpty ? "Sign it, as the card’s code is" : "Sign it with “\(model.signerName)”, as the card’s code is", isOn: $model.isSigned)
                        .help("Signed, it can be told from a changed or made-up one with File ▸ Verify Badge")
                }
                if model.isWaitingForKey { FieldNote("Getting the key it’s signed with…") }
                ForEach(model.codeProblems, id: \.self) { FieldNote($0, isProblem: true) }
                if let note = model.codeNote { FieldNote(note) }
            }
        }
    }

    // MARK: Giving it out

    /// What a pass is and isn't. It's said here, and nowhere else.
    private var giving: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Giving it out")
            Toggle("Let people send their pass to somebody else", isOn: $model.pass.canBeShared)
                .help("Without this, Wallet doesn’t offer to share it. Somebody can still show a picture of their screen.")
            FieldNote("File ▸ Export Wallet Passes makes a file for each person. You give it to them, by AirDrop or mail, and they open it on their iPhone. DogTags sends nothing.")
            FieldNote("Making somebody’s pass again replaces the one they have, once they open the new file. So does one made from a copy of this badge. With a certificate for another Pass Type ID, or once their record’s been deleted and added again, they get a second pass beside the first. Nothing else changes a pass you’ve given out.")
            FieldNote("It’s a pass to show and to scan. It doesn’t open doors that a card is held up to.")
        }
    }

    // MARK: The picture

    private var sides: some View {
        Picker("Side of the pass", selection: $model.side) {
            Text("Front").tag(PassSide.front)
            Text("Back").tag(PassSide.back)
            if model.pass.showsCard { Text("Front on Older iPhones").tag(PassSide.older) }
        }
        .labelsHidden().fixedSize()
    }

    private var picture: some View {
        VStack(spacing: 10) {
            // Three segments are wider than the picture's column.
            if model.pass.showsCard { sides.pickerStyle(.menu) } else { sides.pickerStyle(.segmented) }
            FittedPassPicture(picture: PassPicture(face: model.face, logo: model.logo?.image, photo: model.pass.photoField == nil ? nil : model.photo?.image, artwork: model.artwork,
                                                 side: model.side))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(model.face.spoken(for: model.personName, side: model.side))
                .accessibilityAddTraits(.isImage)
            VStack(spacing: 4) {
                Text(model.personName.map { "A picture of \($0)’s pass, about as Wallet will show it" } ?? "A picture of a pass, about as Wallet will show it").foregroundStyle(.secondary)
                if let words = model.report?.words {
                    Label(words, systemImage: "exclamationmark.triangle.fill").labelStyle(PassNoteStyle())
                }
            }
            .font(.callout)
            .multilineTextAlignment(.center)
            .lineLimit(5)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
    }
}

/// A warning's sign in front of its first line, in few words' room.
private struct PassNoteStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            configuration.icon.foregroundStyle(.orange).accessibilityLabel("Problem")
            configuration.title.multilineTextAlignment(.leading)
        }
    }
}

/// One line of the pass: where it goes, what it's called, and what it says.
private struct PassLineRow: View {
    @Bindable var model: WalletPassSheetModel
    let entry: WalletEntry

    var body: some View {
        let id = entry.id, name = entry.label.isBlank ? "Line" : entry.label
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Picker("Where \(name) goes", selection: Binding(get: { entry.place }, set: { new in model.change(id) { $0.place = new } })) {
                    ForEach(WalletEntry.Place.allCases, id: \.self) { place in
                        Text(place.title).tag(place)
                        if place == .bottom { Divider() }
                    }
                }
                .labelsHidden()
                .frame(width: 116)
                TextField("What \(name) is called", text: Binding(get: { model.entry(id)?.label ?? "" }, set: { new in model.change(id) { $0.label = new } }), prompt: Text("In small letters"))
                    .labelsHidden().accessibilityLabel("What \(name) is called").textFieldStyle(.roundedBorder).frame(minWidth: 80)
                Menu {
                    Button("Move Up") { model.move(id, by: -1) }.disabled(!model.canMove(id, by: -1))
                    Button("Move Down") { model.move(id, by: 1) }.disabled(!model.canMove(id, by: 1))
                    Divider()
                    Button("Remove") { model.removeEntry(id) }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("More for \(name)")
            }
            PassWordsField(title: "What \(name) says", prompt: "{Full Name}", choices: model.wordChoices,
                           words: Binding(get: { model.entry(id)?.words ?? "" }, set: { new in model.change(id) { $0.words = new } }))
            ForEach(model.problems(of: entry), id: \.self) { FieldNote($0, isProblem: true) }
        }
    }
}

/// Words with fields in them, and the menu that puts one in.
private struct PassWordsField: View {
    let title: String
    let prompt: String
    let choices: [InsertFieldChoice]
    @Binding var words: String
    @FocusState private var isFocused: Bool
    @State private var typing = FieldTyping()

    var body: some View {
        HStack(spacing: 8) {
            TextField(title, text: $words, prompt: Text(prompt))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                // Straight quotes and hyphens stay as they're typed, for whatever reads the code.
                .autocorrectionDisabled()
                .focused($isFocused)
                .accessibilityLabel(title)
            InsertFieldMenu(choices: choices, offersEditing: false) { token in
                guard !isFocused || !typing.insert(token) else { return }
                words += token
            }
            .accessibilityLabel("Insert Field in \(title)")
        }
        .background(WindowReader { typing.window = $0 })
        .onChange(of: isFocused) { _, focused in typing.setActive(focused) }
        .onDisappear { typing.setActive(false) }
    }
}

extension WalletPassSheet {
    /// Shows the sheet on `window`. `apply` is called once the person is done, after the sheet has gone, with `true` to take the pass out of the
    /// badge instead.
    @discardableResult
    static func present(on window: NSWindow, model: WalletPassSheetModel, panels: PassPanels = .usual, apply: @escaping (_ removes: Bool) -> Void) -> PhotoSheet {
        // As much of the window as there is, without covering its toolbar.
        let height = min(max(window.contentLayoutRect.height, heights.lowerBound), heights.upperBound)
        let sheet = PhotoSheet.present(on: window, title: "Wallet Pass") { close in
            WalletPassSheet(model: model, panels: panels, height: height, done: {
                close()
                apply(false)
            }, remove: {
                close()
                apply(true)
            }, cancel: close)
        }
        // macOS keeps nothing of what's typed here for the next time the app opens.
        sheet.window.isRestorable = false
        return sheet
    }
}

/// Asks for files, and for places to put them. A check answers in its own way, without a panel.
struct PassPanels {
    /// A picture for the logo; nil when it's canceled, as with the rest.
    var logo: @MainActor (_ window: NSWindow) async -> URL?
    /// A certificate's .p12 file.
    var certificate: @MainActor (_ window: NSWindow) async -> URL?
    /// Where one file goes.
    var file: @MainActor (_ name: String, _ type: UTType, _ window: NSWindow) async -> URL?
    /// The folder that this many files go in.
    var folder: @MainActor (_ count: Int, _ window: NSWindow) async -> URL?

    /// What the menu's commands ask with.
    static var usual = system

    static let system = PassPanels(
        logo: { window in
            let panel = NSOpenPanel()
            panel.allowedContentTypes = ImageImport.readableTypes
            panel.message = "Choose a logo for the pass."
            return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
        },
        certificate: { window in
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.pkcs12]
            panel.message = "Choose the certificate’s file: a .p12, exported from Keychain Access with its private key."
            return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
        },
        file: { name, type, window in
            let panel = NSSavePanel()
            panel.allowedContentTypes = [type]
            panel.nameFieldStringValue = name
            return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
        },
        folder: { count, window in
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.prompt = "Export"
            panel.message = "Choose a folder for \(count.formatted()) passes."
            return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
        })
}
