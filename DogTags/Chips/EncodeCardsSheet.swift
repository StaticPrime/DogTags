import AppKit
import DogTagsKit
import SwiftUI

/// File ▸ Encode Smart Cards…: whose cards and on which reader, then each person's in turn, then who's done and who isn't.
struct EncodeCardsSheet: View {
    @Bindable var model: EncodeCardsModel
    /// Goes to what the cards hold instead.
    let editRecipe: () -> Void
    let close: () -> Void

    /// Inside the smallest window, and the same all the way through, so nothing moves while hands are full.
    static let size = CGSize(width: 620, height: 424)

    var body: some View {
        Group {
            switch model.phase {
            case .settingUp: EncodeSetUp(model: model, editRecipe: editRecipe, close: close)
            case .encoding: EncodeTurn(model: model)
            case .finished: EncodeSummary(model: model, close: close)
            }
        }
        .padding(20)
        .frame(width: Self.size.width, height: Self.size.height)
        .task { await model.open() }
        .onChange(of: model.readers.readers) { model.chooseReader() }
    }

    /// Shows the sheet on `window`.
    @discardableResult
    static func present(on window: NSWindow, model: EncodeCardsModel, editRecipe: @escaping () -> Void) -> PhotoSheet {
        let sheet = PhotoSheet.present(on: window, title: "Encode Smart Cards", cleanUp: { model.close() }) { close in
            EncodeCardsSheet(model: model, editRecipe: {
                close()
                editRecipe()
            }, close: close)
        }
        sheet.window.isRestorable = false
        return sheet
    }
}

// MARK: - Before

private struct EncodeSetUp: View {
    @Bindable var model: EncodeCardsModel
    let editRecipe: () -> Void
    let close: () -> Void
    @State private var window: NSWindow?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Encode Smart Cards").font(.headline).accessibilityAddTraits(.isHeader)
                Text("You put the cards on a reader, one after another, and DogTags reads and writes each one’s chip.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 10) {
                GridRow {
                    Text("Cards for:").gridColumnAlignment(.trailing)
                    HStack(alignment: .firstTextBaseline) {
                        Picker("Cards for", selection: $model.choice) {
                            ForEach(model.choices, id: \.self) { choice in
                                Text(model.title(choice)).tag(choice).disabled(!model.isAvailable(choice))
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                        if model.isForNobody, !model.needsRecords {
                            Text("How many:").fixedSize()
                            WholeNumberField(title: "How many", value: $model.copies, range: 1...10_000)
                        }
                    }
                }
                GridRow {
                    Text("Reader:")
                    reader
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Each card").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                    ForEach(EncodeSteps.steps(for: model.recipe, data: model.run.design.data, keys: model.keys), id: \.self) { step in
                        Label(step.words, systemImage: step.symbolName).fixedSize(horizontal: false, vertical: true)
                    }
                    notes
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Smart Card…", action: editRecipe).help("Change what the cards hold")
                if model.isStarting { ProgressView().controlSize(.small).accessibilityLabel("Getting the card keys") }
                Spacer()
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button("Start") { Task { await model.start() } }.keyboardShortcut(.defaultAction).disabled(!model.canStart)
            }
        }
        .background(WindowReader { window = $0 })
    }

    @ViewBuilder private var reader: some View {
        let readers = model.readers.readers
        VStack(alignment: .leading, spacing: 5) {
            if readers.isEmpty {
                Text(model.readers.isLooking ? "Looking for card readers…" : "No card reader is plugged in").foregroundStyle(.secondary)
                if !model.readers.isLooking {
                    FieldNote("Plug in a USB reader for contactless smart cards, and it shows here by itself. Most need nothing installed.")
                        .frame(width: 480, alignment: .leading)
                }
            } else {
                Picker("Reader", selection: $model.readerName) {
                    if model.reader == nil { Text("Choose a Reader").tag(String?.none) }
                    ForEach(readers) { Text(ChipWords.name(ofReader: $0.name)).tag(String?.some($0.name)) }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    @ViewBuilder private var notes: some View {
        if model.needsRecords {
            FieldNote("Each card is a person’s own, and the badge has nobody’s record yet. Add records in the sidebar first.", isProblem: true)
        }
        if let key = model.keys.missing(for: model.recipe) {
            HStack(alignment: .firstTextBaseline) {
                FieldNote("The key “\(CodeAnswer.shown(key))” isn’t on this Mac.", isProblem: true)
                if let missing = model.keys.addable(for: model.recipe) {
                    Button("Add It…") { if let window { SectorKeySheets(keys: model.keys).add(missing, on: window) } }.controlSize(.small)
                }
            }
        } else if case let .refused(problem) = model.keys.phase, !SectorKeys.kept(in: model.recipe).isEmpty {
            HStack(alignment: .firstTextBaseline) {
                FieldNote(problem.localizedDescription, isProblem: true)
                Button("Try Again") { Task { await model.keys.load() } }.controlSize(.small)
            }
        }
        if let problem = model.startProblem { FieldNote(problem, isProblem: true) }
        if let name = model.strayNames.first {
            FieldNote("There’s no field called “\(CodeAnswer.shown(name))”, so its name is written on the cards as it’s typed.", isProblem: true)
        }
        if let report = model.report, !model.isForNobody {
            if let first = report.firstFailure {
                FieldNote("\(first.title)’s card can’t be written\(report.failures > 1 ? ", nor \(report.failures == 2 ? "1 other" : "\((report.failures - 1).formatted()) others")" : ""). \(first.trouble.localizedDescription)", isProblem: true)
            }
            if report.blanks > 0 {
                FieldNote("Part of what’s written is empty for \(report.blanks.formatted()) of \(report.count.formatted()) \(report.count == 1 ? "person" : "people").", isProblem: true)
            }
        }
        if model.recipe.messages.contains(where: { !$0.words.isBlank }) {
            FieldNote("A blank \(ChipKind.ultralight.title) card is set up for messages the first time, for good. Everything else on a card can be written over.")
        }
        if model.recipe.writesFiles { FieldNote("\(ChipWords.untriedFiles) \(ChipWords.privately)") }
        if let field = model.numberField, model.alreadyNumbered > 0 {
            let count = model.alreadyNumbered
            FieldNote("\(count.formatted()) of them already \(count == 1 ? "has" : "have") something in “\(field.name)”. The number of the card you put down takes its place.")
        }
    }
}

/// What's done to each card, in words.
nonisolated struct EncodeSteps: Hashable {
    let words: String
    let symbolName: String

    @MainActor static func steps(for recipe: ChipRecipe, data: BadgeData, keys: SectorKeys) -> [EncodeSteps] {
        var steps: [EncodeSteps] = []
        if let field = recipe.numberField.flatMap(data.field(id:)) { steps.append(EncodeSteps(words: "Its number is read, and kept in “\(field.name)”.", symbolName: "number")) }
        for message in recipe.messages where !message.words.isBlank {
            let words = message.words.count > 80 ? message.words.prefix(79) + "…" : message.words
            steps.append(message.kind == .link ? EncodeSteps(words: "A phone held to it opens \(words)", symbolName: "link") : EncodeSteps(words: "A phone held to it can show “\(words)”", symbolName: "text.bubble"))
        }
        for sector in recipe.sectors where !sector.words.isEmpty {
            let key = if case let .kept(id, name) = sector.key { "with the key “\(keys.key(id)?.name ?? CodeAnswer.shown(name))”" } else { "with the factory key" }
            steps.append(EncodeSteps(words: "Sector \(sector.sector) is written, \(key).", symbolName: "key"))
        }
        for file in recipe.files where !file.words.isEmpty {
            let key = if case let .kept(id, name) = file.writeKey { " with \(file.hasOwnKeys ? "the card’s own key, made from" : "the key") “\(keys.key(id)?.name ?? CodeAnswer.shown(name))”" } else { "" }
            steps.append(EncodeSteps(words: "File \(file.file) of application \(ChipFile.hex(file.application)) is written\(key).", symbolName: "key"))
        }
        return steps
    }
}

// MARK: - Each person's turn

private struct EncodeTurn: View {
    @Bindable var model: EncodeCardsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            progress
            HStack(alignment: .center, spacing: 20) {
                EncodeCardPicture(run: model.run, person: model.person).frame(width: 190, height: 190)
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: symbol.name).font(.system(size: 44)).foregroundStyle(symbol.color).frame(height: 52).accessibilityHidden(true)
                    Text(model.title).font(.title2.weight(.semibold)).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits([.isHeader, .updatesFrequently])
                    Text(model.detail).font(.title3).foregroundStyle(.secondary).lineLimit(7).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.updatesFrequently)
                    if model.stage == .noReader, !model.readers.readers.isEmpty {
                        Menu("Choose Another Reader") {
                            ForEach(model.readers.readers) { reader in Button(ChipWords.name(ofReader: reader.name)) { model.readerName = reader.name } }
                        }
                        .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            buttons
        }
        .background {
            // Seen from the corner of an eye, by somebody looking at cards.
            if model.stage == .done { Color.green.opacity(0.12).padding(-20) }
        }
    }

    private var progress: some View {
        let handled = model.people.count { $0.outcome != nil }, count = model.people.count
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text("Card \((model.current + 1).formatted()) of \(count.formatted())\(model.person?.name.map { ": \($0)" } ?? "")").monospacedDigit().lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 20)
                if let next = model.following?.name { Text("Next: \(next)").foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail) }
            }
            .font(.callout)
            ProgressView(value: Double(handled), total: Double(max(count, 1))).accessibilityLabel("Cards done")
        }
    }

    private var symbol: (name: String, color: Color) {
        switch model.stage {
        case .waiting: ("wave.3.right.circle", .accentColor)
        case .working: ("ellipsis.circle", .secondary)
        case .done: ("checkmark.circle.fill", .green)
        case let .problem(problem): problem.isQuiet ? ("questionmark.circle", .accentColor) : ("exclamationmark.triangle.fill", .orange)
        case .noReader: ("exclamationmark.triangle.fill", .orange)
        }
    }

    /// Always in the same places. Esc stops, Return does what there is to do, and the arrows go back and on.
    private var buttons: some View {
        HStack {
            Button(model.isStopping ? "Stopping…" : "Stop", role: .cancel) { model.stop() }
                .keyboardShortcut(.cancelAction)
                .disabled(model.isStopping)
                .help("Stop here. Cards that are done stay done, and one that’s being written is finished first. (Esc)")
            Spacer()
            Button("Do It Again") { model.again() }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(!model.canDoAgain)
                .help("\(model.againName.map { "Do \($0)’s card" } ?? "Do the last card") over again (←)")
                .accessibilityHint(model.againName.map { "Does \($0)’s card over again" } ?? "")
            Button("Skip") { model.skip() }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(model.stage == .working || model.stage == .done)
                .help("Go on without this card (→)")
            if let way = model.way {
                Button(way.title) { model.act() }.keyboardShortcut(.defaultAction)
            } else if model.stage == .done, model.following == nil {
                Button("Finish") { model.stop() }.keyboardShortcut(.defaultAction).disabled(model.isStopping)
            }
        }
    }
}

/// The front of the card whose turn it is, to find it among cards that are printed already.
private struct EncodeCardPicture: View {
    let run: BadgeRun
    let person: EncodeCardsModel.Person?
    @State private var picture: (person: Int, image: CGImage)?

    var body: some View {
        let size = run.design.size
        ZStack {
            if let picture, picture.person == person?.id {
                Image(decorative: picture.image, scale: 1).resizable().interpolation(.high)
            } else {
                Color(nsColor: .quaternaryLabelColor)
            }
        }
        .aspectRatio(size.width > 0 && size.height > 0 ? size.width / size.height : 1, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
        .accessibilityHidden(true)
        .task(id: person?.id) {
            guard let person, let image = await Self.picture(of: person.record, in: run), !Task.isCancelled else { return }
            picture = (person.id, image)
        }
    }

    @concurrent private nonisolated static func picture(of record: BadgeRecord?, in run: BadgeRun) async -> CGImage? {
        let longest = max(run.design.size.width, run.design.size.height, 1)
        return CardRenderer.image(of: .front, in: run.badge(for: record), assets: run.assets, dpi: 400 / longest * Units.millimetersPerInch)
    }
}

// MARK: - After

private struct EncodeSummary: View {
    let model: EncodeCardsModel
    let close: () -> Void

    var body: some View {
        let undone = model.undone
        VStack(alignment: .leading, spacing: 12) {
            // Without a list there's nothing but this, so it's in the middle.
            if undone.isEmpty { Spacer() }
            HStack(spacing: 12) {
                Image(systemName: undone.isEmpty ? "checkmark.circle.fill" : "circle.lefthalf.filled").font(.system(size: 32)).foregroundStyle(undone.isEmpty ? .green : .secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.summary).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text(undone.isEmpty ? "Try one on your own readers before you hand them out." : "These aren’t done:").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: undone.isEmpty ? .infinity : nil)
            if undone.isEmpty {
                Spacer()
            } else {
                List(undone) { person in
                    HStack {
                        Text(person.name ?? "Card \((person.id + 1).formatted())").lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 12)
                        Text(EncodeCardsModel.words(for: person.outcome)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .border(.separator)
            }
            if let problem = model.startProblem { FieldNote(problem, isProblem: true) }
            HStack {
                Spacer()
                if !undone.isEmpty {
                    Button("Do the Rest") { Task { await model.doTheRest() } }.help("Go on with the cards in the list")
                }
                Button("Done", action: close).keyboardShortcut(.defaultAction)
                    // Esc closes it too, as it does every sheet.
                    .background { Button("Done", action: close).keyboardShortcut(.cancelAction).focusable(false).opacity(0).accessibilityHidden(true) }
            }
        }
    }
}
