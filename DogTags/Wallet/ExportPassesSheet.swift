import AppKit
import DogTagsKit
import SwiftUI

/// What's asked before passes are exported: whose, signed with what, and as how many files.
@Observable
final class ExportPassesModel {
    let run: BadgeRun
    let certificates: PassCertificates
    /// The person on the card; nil when it shows the design.
    let shown: PrintedRecord?
    var choice: PassChoice { didSet { if !offersBundle { saving = .files } } }
    var saving = PassSaving.files

    init(run: BadgeRun, shown: RecordID?, certificates: PassCertificates) {
        self.run = run
        self.certificates = certificates
        self.shown = shown.flatMap(run.design.data.record(id:)).flatMap { run.people([$0]).first }
        // As the other exports begin.
        choice = run.standardChoice == .selected ? .selected : .all
    }

    var choices: [PassChoice] { PassChoice.allCases.filter { $0 != .shown || shown != nil } }

    func count(_ choice: PassChoice) -> Int {
        switch choice {
        case .all: run.count(.all)
        case .selected: run.count(.selected)
        case .shown: shown == nil ? 0 : 1
        }
    }

    func title(_ choice: PassChoice) -> String {
        switch choice {
        case .all: run.title(.all)
        case .selected: run.title(.selected)
        case .shown: "Only \(shown?.name ?? "")"
        }
    }

    /// The people whose passes are made, in the badge's order.
    var records: [BadgeRecord] {
        switch choice {
        case .all: run.records(.all)
        case .selected: run.records(.selected)
        case .shown: shown.flatMap { run.design.data.record(id: $0.id) }.map { [$0] } ?? []
        }
    }

    /// Apple's file for several passes holds only so many.
    var offersBundle: Bool { (2...WalletPassBundle.mostPasses).contains(count(choice)) }
    var certificateProblem: String? { certificates.chosen?.trouble() }
    var canExport: Bool { count(choice) > 0 && certificates.chosen != nil && certificateProblem == nil }
}

/// File ▸ Export Wallet Passes….
struct ExportPassesSheet: View {
    @Bindable var model: ExportPassesModel
    let sheets: PassCertificateSheets
    let export: () -> Void
    let cancel: () -> Void
    @State private var window: NSWindow?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export Wallet Passes").font(.headline).accessibilityAddTraits(.isHeader)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 12) {
                GridRow {
                    Text("Passes:").gridColumnAlignment(.trailing).accessibilityHidden(true)
                    Picker("Passes", selection: $model.choice) {
                        ForEach(model.choices, id: \.self) { choice in Text(model.title(choice)).tag(choice).disabled(model.count(choice) == 0) }
                    }
                    .labelsHidden().frame(maxWidth: 280, alignment: .leading)
                }
                GridRow {
                    Text("Signed by:").accessibilityHidden(true)
                    signer
                }
                if model.count(model.choice) > 1 {
                    GridRow {
                        Text("As:").accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            Picker("As", selection: $model.saving) {
                                Text("A file for each person").tag(PassSaving.files)
                                Text("One file with all of them").tag(PassSaving.bundle)
                            }
                            .pickerStyle(.radioGroup).labelsHidden().disabled(!model.offersBundle)
                            FieldNote(model.offersBundle ? "One file is for one phone: whoever opens it gets everybody’s pass." : "Wallet takes at most \(WalletPassBundle.mostPasses) passes in one file, so this makes a folder of files.")
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                FieldNote("Try one on your own iPhone before you give any out. Nobody has yet opened a pass from DogTags on one, so how it looks there is still to be seen.")
                FieldNote("macOS may ask whether DogTags can use the certificate’s key. With Always Allow, it asks once.")
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button("Export…", action: export).keyboardShortcut(.defaultAction).disabled(!model.canExport)
            }
        }
        .padding(20)
        .frame(width: 500)
        .background(WindowReader { window = $0 })
    }

    private var signer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let chosen = model.certificates.chosen { CertificateFacts(certificate: chosen) } else { Text("No certificate chosen").foregroundStyle(.secondary) }
            Button(model.certificates.chosen == nil ? "Choose…" : "Choose Another…") { choose() }
                .accessibilityLabel(model.certificates.chosen == nil ? "Choose a Certificate" : "Choose Another Certificate")
            if let problem = model.certificateProblem { FieldNote(problem, isProblem: true) }
        }
    }

    private func choose() {
        guard let window else { return }
        Task { await sheets.choose(on: window) }
    }

    /// Asks on `window`. True once it's to be exported.
    static func ask(on window: NSWindow, model: ExportPassesModel, sheets: PassCertificateSheets) async -> Bool {
        await withCheckedContinuation { continuation in
            var answer = false
            PhotoSheet.present(on: window, title: "Export Wallet Passes", cleanUp: { continuation.resume(returning: answer) }) { close in
                ExportPassesSheet(model: model, sheets: sheets, export: {
                    answer = true
                    close()
                }, cancel: close)
            }
        }
    }
}

// MARK: - Passes with problems

/// What's done about people whose pass has something wrong.
enum PassProblemAnswer: Equatable {
    /// Everybody who can have a pass gets one.
    case exportAnyway
    /// Only those with nothing wrong do.
    case leaveOut
    case show(PersonProblems)
    case cancel
}

/// The people whose pass can't be made, or isn't as it was meant, before anything's written.
struct PassProblemsSheet: View {
    let report: PassReport
    private let groups: [(title: String, people: [PersonProblems])]
    let answer: (PassProblemAnswer) -> Void
    @State private var selection: RecordID?

    init(_ people: [PersonProblems], of total: Int, answer: @escaping (PassProblemAnswer) -> Void) {
        report = PassReport(people, of: total)
        let impossible = people.filter(\.keepsPassFromBeingMade), others = people.filter { !$0.keepsPassFromBeingMade }
        groups = [("No pass can be made", impossible), ("There’s something wrong with the pass", others)].filter { !$0.people.isEmpty }
        self.answer = answer
        _selection = State(initialValue: groups.first?.people.first?.id)
    }

    /// How many are left when those with something wrong are left out, and when only those with no pass are.
    private var fine: Int { report.count - report.troubled }
    private var possible: Int { report.count - report.impossible }

    private var advice: String {
        if possible == 0 { return "Show a record to put it right." }
        if report.impossible == report.troubled { return "Show a record to put it right, or export the others’ passes." }
        if report.impossible == 0 { return "Show a record to put it right, or export \(report.count == 1 ? "the pass as it is" : "the passes as they are")." }
        return "Show a record to put it right. Whoever can’t have a pass is left out either way."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(report.heading ?? "").font(.headline).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(advice).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            List(selection: $selection) {
                // With one kind of trouble, the heading above has said which.
                if groups.count > 1 {
                    ForEach(groups, id: \.title) { group in Section(group.title) { rows(group.people) } }
                } else {
                    rows(groups.first?.people ?? [])
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .contextMenu(forSelectionType: RecordID.self) { chosen in
                Button("Show Record") { show(chosen.first) }.disabled(chosen.isEmpty)
            } primaryAction: { show($0.first) }
            .frame(minHeight: 130, idealHeight: report.troubled > 5 ? 240 : 150, maxHeight: 400)
            HStack {
                Button("Show Record") { show(selection) }.disabled(selection == nil).help("Show this person’s badge and their details")
                Spacer()
                Button("Cancel", role: .cancel) { answer(.cancel) }.keyboardShortcut(.cancelAction)
                if fine > 0 { Button("Leave \(report.troubled == 1 ? "It" : "Them") Out") { answer(.leaveOut) }.help("Exports \(passes(fine)) with nothing wrong") }
                if possible > fine { Button("Export Anyway") { answer(.exportAnyway) }.help("Exports \(passes(possible)), as they are") }
            }
        }
        .padding(20)
        .frame(width: 500)
    }

    private func rows(_ people: [PersonProblems]) -> some View {
        ForEach(people) { person in
            VStack(alignment: .leading, spacing: 2) {
                ForEach(person.messages, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
        }
    }

    private func passes(_ count: Int) -> String { count == 1 ? "the 1 pass" : "the \(count.formatted()) passes" }

    private func show(_ id: RecordID?) {
        if let person = groups.lazy.flatMap(\.people).first(where: { $0.id == id }) { answer(.show(person)) }
    }

    /// Asks on `window`, and answers once the sheet has gone.
    static func ask(on window: NSWindow, people: [PersonProblems], total: Int) async -> PassProblemAnswer {
        await withCheckedContinuation { continuation in
            var answer = PassProblemAnswer.cancel
            // However the sheet closes, it answers once.
            PhotoSheet.present(on: window, title: "Problems", cleanUp: { continuation.resume(returning: answer) }) { close in
                PassProblemsSheet(people, of: total) {
                    answer = $0
                    close()
                }
            }
        }
    }
}
