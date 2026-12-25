import AppKit
import DogTagsKit
import SwiftUI

/// What someone does about badges that would print wrong.
enum ProblemAnswer: Equatable {
    case goOn, show(PersonProblems), cancel
}

/// The badges that would print wrong, by person, shown before any card is used; or that an export would leave a code out of.
struct ProblemsSheet: View {
    /// What the badges were going to be used for.
    enum Use {
        case printing, exporting

        /// The button that goes on as things are.
        var goOn: String { self == .printing ? "Print Anyway" : "Export Anyway" }
    }

    let people: [PersonProblems]
    /// How many badges were going to print.
    let total: Int
    let use: Use
    let answer: (ProblemAnswer) -> Void
    @State private var selection: RecordID?

    init(people: [PersonProblems], total: Int, for use: Use = .printing, answer: @escaping (ProblemAnswer) -> Void) {
        self.people = people
        self.total = total
        self.use = use
        self.answer = answer
        _selection = State(initialValue: people.first?.id)
    }

    static func heading(_ count: Int, of total: Int, for use: Use = .printing) -> String {
        if use == .exporting {
            if total == 1 { return "This badge has a signed code that can’t be made." }
            return count == 1 ? "1 of these \(total.formatted()) badges has a signed code that can’t be made."
                : "\(count.formatted()) of these \(total.formatted()) badges have a signed code that can’t be made."
        }
        if total == 1 { return "This badge has something missing or won’t print right." }
        return count == 1 ? "1 of these \(total.formatted()) badges has something missing or won’t print right."
            : "\(count.formatted()) of these \(total.formatted()) badges have something missing or won’t print right."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.heading(people.count, of: total, for: use)).font(.headline).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(use == .printing ? "Show a record to put it right, or print them all as they are."
                    : "Its place is left empty. Show a record to put it right, or export them all as they are.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            List(people, selection: $selection) { person in
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(person.messages, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .contextMenu(forSelectionType: RecordID.self) { chosen in
                Button("Show Record") { show(chosen.first) }.disabled(chosen.isEmpty)
            } primaryAction: { show($0.first) }
            .frame(minHeight: 130, idealHeight: people.count > 5 ? 240 : 150, maxHeight: 400)
            HStack {
                Button("Show Record") { show(selection) }.disabled(selection == nil)
                    .help("Show this person’s badge and their details")
                Spacer()
                Button("Cancel", role: .cancel) { answer(.cancel) }.keyboardShortcut(.cancelAction)
                Button(use.goOn) { answer(.goOn) }
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func show(_ id: RecordID?) {
        if let person = people.first(where: { $0.id == id }) { answer(.show(person)) }
    }

    /// Asks on `window`, and answers once the sheet has gone.
    static func ask(on window: NSWindow, people: [PersonProblems], total: Int, for use: Use = .printing) async -> ProblemAnswer {
        await withCheckedContinuation { continuation in
            var answer = ProblemAnswer.cancel
            // However the sheet closes, it answers once.
            PhotoSheet.present(on: window, title: "Problems", cleanUp: { continuation.resume(returning: answer) }) { close in
                ProblemsSheet(people: people, total: total, for: use) {
                    answer = $0
                    close()
                }
            }
        }
    }
}
