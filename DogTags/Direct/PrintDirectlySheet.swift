import DogTagsKit
import SwiftUI

/// File ▸ Print Directly…: the first card as it will print on the left, and on the right whose badges, which printer and its settings.
/// Printer Doctor's test card uses it too, with nobody's badges to choose.
struct PrintDirectlySheet: View {
    @Bindable var model: PrintDirectlyModel
    let flow: PrintDirectlyFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.isTestCard ? "Print Test Card Directly" : "Print Directly").font(.headline).accessibilityAddTraits(.isHeader)
            if model.printers.isEmpty, model.missing == nil {
                NoDirectPrinter(model: model, flow: flow).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    DirectCardPreview(model: model).frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)
                    options.frame(width: 390)
                }
                // Always in sight, however far the options are scrolled.
                if let untried = model.printer?.profile.untried {
                    Label { Text(untried).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "info.circle").accessibilityHidden(true) }
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack {
                Text(model.summary).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Cancel", role: .cancel, action: flow.cancel).keyboardShortcut(.cancelAction)
                Button("Print", action: flow.print).keyboardShortcut(.defaultAction).disabled(!model.canPrint)
            }
        }
        .padding(20)
        .frame(minWidth: 740, idealWidth: 780, maxWidth: 1200, minHeight: 400, idealHeight: 580, maxHeight: 1000)
    }

    private var options: some View {
        Form {
            badges
            printer
            settings
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .padding(-10)
    }

    // MARK: Badges

    private var badges: some View {
        Section {
            if model.run.hasRecords {
                Picker("Badges", selection: $model.choice) {
                    ForEach(model.run.choices, id: \.self) { choice in
                        Text(model.run.title(choice)).tag(choice).disabled(!model.run.isAvailable(choice))
                    }
                }
            }
            if model.run.design.isDoubleSided {
                Picker("Sides", selection: $model.sides) {
                    ForEach(OutputSides.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            LabeledContent("Copies") {
                WholeNumberField(title: "Copies", value: model.station.isOneEach ? .constant(1) : $model.copies, range: 1...PrintDirectlyModel.mostCopies)
            }
            .disabled(model.station.isOneEach)
            .help(model.station.isOneEach ? "One card prints for each badge, since the number of its chip is kept in the person’s record" : "How many cards print for each badge")
            if let people = model.peopleWithProblems, !people.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    Label(people.count == 1 ? "1 badge has a problem" : "\(people.count.formatted()) badges have problems", systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button("Show…", action: flow.showProblems).help("Show what’s missing or wrong, person by person")
                }
                .font(.callout)
            }
        }
    }

    // MARK: Printer

    private var printer: some View {
        Section("Printer") {
            Picker("Printer", selection: Binding(get: { model.printerID }, set: { model.pick($0) })) {
                if let missing = model.missing { Text("\(missing) (not found)").tag(model.printerID) }
                if model.printerID == nil { Text(model.isWaiting ? "Looking…" : "None").tag(String?.none) }
                ForEach(model.printers) { Text(DirectWords.name(of: $0, among: model.printers)).tag(String?.some($0.id)) }
            }
            if let missing = model.missing {
                warning("“\(missing)” isn’t there any more. Check that it’s turned on and connected, or choose another printer.")
            } else if model.printer != nil {
                DirectStatusRow(watch: model.watch)
                if let note = model.ribbonNote { warning(note) }
                if let refusal = model.refusal { warning(refusal) }
            }
            NetworkLook(model: model)
            HStack {
                NetworkLook.Spinner(model: model)
                Spacer()
                if model.canRemove {
                    Button("Remove", action: model.removePrinter).help("Take this printer out of the list. It was added by its address")
                }
                AddByAddressButton(flow: flow)
            }
        }
    }

    // MARK: Settings

    @ViewBuilder private var settings: some View {
        if model.printer != nil {
            Section("Card") {
                ForEach(model.card.settings) { CardSettingPicker(model: model.card, setting: $0) }
                if model.card.asksAboutTurning { CardTurningToggle(model: model.card) }
                if model.passes.count > 1 { note(CardTurningToggle.backsAfter) }
                if let words = model.whoseBackIsFirst { note(words) }
                if !model.card.stripeTracks.isEmpty {
                    Toggle("Write the magnetic stripe", isOn: $model.writesStripe)
                        .help("Writes each person’s details on their card’s magnetic stripe as it prints, if there’s a stripe encoder in the printer")
                    if model.writesStripe {
                        note(model.card.noStripeReason ?? "Each card’s stripe is written as it prints, if there’s a stripe encoder in the printer.")
                    }
                }
                if model.station.isRelevant { DirectStationRows(model: model) }
                CardPrinterAdvice(model: model.card)
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true) }
            .font(.callout)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Whether printers on the network are looked for, and why they can't be.
private struct NetworkLook: View {
    @Bindable var model: PrintDirectlyModel

    /// Shows that it's looking.
    struct Spinner: View {
        let model: PrintDirectlyModel

        var body: some View {
            if model.looksOnNetwork, model.finder.isLooking { ProgressView().controlSize(.small).accessibilityLabel("Looking for printers") }
        }
    }

    var body: some View {
        Toggle("Look for printers on the network", isOn: $model.looksOnNetwork)
            .help("macOS asks the first time whether DogTags may look at your network")
        if model.looksOnNetwork, let trouble = model.finder.networkTrouble {
            Label { Text(trouble).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true) }
                .font(.callout)
        }
    }
}

private struct AddByAddressButton: View {
    let flow: PrintDirectlyFlow

    var body: some View {
        Button("Add by Address…", action: flow.addPrinter).disabled(DirectReach.catalog.direct.isEmpty)
            .help("Add a printer on your network that you know the address of")
    }
}

/// What's shown when there's no printer DogTags can print to by itself.
private struct NoDirectPrinter: View {
    let model: PrintDirectlyModel
    let flow: PrintDirectlyFlow

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "printer").font(.system(size: 36)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("No Printer Found").font(.title3.weight(.semibold))
            VStack(spacing: 8) {
                Text("Plug a card printer into this Mac and turn it on, or look for one on your network. DogTags prints to it by itself, with nothing to install.")
                let kinds = DirectReach.catalog.direct
                if !kinds.isEmpty { Text("It can print this way to \(DirectWords.list(kinds.map(\.words))).\(kinds.contains(where: \.areMany) ? " Add by Address… lists them all." : "")") }
                Text("For any other printer, use Print Badges with its maker’s driver. Printer Doctor says which one that is.")
            }
            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 6) { NetworkLook(model: model) }.fixedSize(horizontal: false, vertical: true)
            HStack {
                AddByAddressButton(flow: flow)
                Button("Open Printer Doctor", action: flow.openDoctor)
            }
            // Its place is kept, so nothing moves when it starts or stops.
            NetworkLook.Spinner(model: model).frame(height: 16)
        }
        .frame(maxWidth: 480)
    }
}

/// How the printer is, as it said a moment ago.
struct DirectStatusRow: View {
    let watch: DirectWatch

    var body: some View {
        LabeledContent("Status") {
            VStack(alignment: .trailing, spacing: 3) {
                let words = DirectWords.lines(for: watch.hearing, by: watch.printer?.way)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if watch.hearing == nil {
                        ProgressView().controlSize(.small).accessibilityHidden(true)
                    } else {
                        Image(systemName: DirectWords.symbol(for: watch.hearing)).accessibilityHidden(true)
                    }
                    Text(words[0]).multilineTextAlignment(.trailing)
                }
                ForEach(words.dropFirst(), id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What Print Directly says about printers.
enum DirectWords {
    /// What was heard from a printer: how it is, and then what it says of its ribbon.
    static func lines(for hearing: DirectHearing?, by way: DirectPrinter.Way?) -> [String] {
        switch hearing {
        case nil: return ["Asking the printer…"]
        case .onlySends:
            if case .queue = way { return ["DogTags prints to it through the printer macOS has for it, so it can’t say how it is."] }
            return ["DogTags can’t ask this model how it is. Look at its own lights or screen."]
        case let .unreached(why): return [why]
        case let .said(status):
            let state = switch status.state {
            case .ready: ["Ready"]
            case .busy: ["Busy"]
            case let .stopped(problems): problems.isEmpty ? ["It needs attention. Look at the printer."] : problems.map(\.words)
            case .unknown: ["It doesn’t say how it is. Look at its own lights or screen."]
            }
            return state + [ribbon(status)].compactMap(\.self)
        }
    }

    /// The ribbon a printer says it has: "Color ribbon, enough for about 120 cards".
    static func ribbon(_ status: DirectStatus) -> String? {
        let left = status.cardsLeft.map { "enough for about \($0 == 1 ? "1 card" : "\($0.formatted()) cards")" }
        guard let ribbon = status.ribbon, !ribbon.isEmpty else { return left.map { "Ribbon \($0)" } }
        return [ribbon, left].compactMap(\.self).joined(separator: ", ")
    }

    static func symbol(for hearing: DirectHearing?) -> String {
        switch hearing {
        case nil, .onlySends: "questionmark.circle"
        case .unreached: "exclamationmark.triangle"
        case let .said(status):
            switch status.state {
            case .ready: "checkmark.circle"
            case .busy: "hourglass"
            case .stopped: "exclamationmark.triangle"
            case .unknown: "questionmark.circle"
            }
        }
    }

    /// A printer's name, with how it's connected when another has the same one.
    static func name(of printer: DirectPrinter, among all: [DirectPrinter]) -> String {
        guard all.contains(where: { $0.id != printer.id && $0.name == printer.name }) else { return printer.name }
        return "\(printer.name) (\(way(printer.way)))"
    }

    static func way(_ way: DirectPrinter.Way) -> String {
        switch way {
        case .usb: "USB"
        case let .address(address, _): address
        case .announced: "network"
        case .queue: "through macOS"
        }
    }

    static func list(_ parts: [String]) -> String {
        guard parts.count > 1 else { return parts.first ?? "" }
        // A part that names models has commas and an “and” of its own.
        let isPlain = !parts.contains { $0.contains(" and ") }
        return parts.dropLast().joined(separator: isPlain ? ", " : "; ") + (isPlain ? " and " : "; and ") + parts[parts.count - 1]
    }
}
