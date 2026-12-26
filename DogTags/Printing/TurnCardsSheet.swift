import AppKit
import DogTagsKit
import Observation
import SwiftUI

/// What's asked between the fronts and the backs of a print, on a printer that doesn't turn cards over.
@Observable
final class TurnCardsModel {
    /// How many cards are waiting for their backs.
    let count: Int
    /// Whose fronts printed first and last; nil for a card that's nobody's.
    let first: String?, last: String?
    /// Whose back prints first: the last card's, on a printer that takes the bottom card of the stack first.
    var lastCardFirst: Bool
    /// Whose cards aren't to be in the stack, as their fronts may not have come out. Each card after one of them would get the wrong back.
    var leftOut: (whose: [String], cards: Int) = ([], 0)
    /// Whether a front may be missing without anybody knowing, as the printer doesn't say how it is: then the cards are to be counted.
    var needsCount = false
    /// Whether every card in the stack is the same badge, so it doesn't matter which goes first.
    private let isOneBadge: Bool

    init(count: Int, first: String?, last: String?, isOneBadge: Bool = false, lastCardFirst: Bool = true) {
        self.count = count
        self.first = first
        self.last = last
        self.isOneBadge = isOneBadge
        self.lastCardFirst = lastCardFirst
    }

    var hasOrder: Bool { count > 1 && first != nil && last != nil && !isOneBadge }

    /// What to count, when nothing else would tell that a card is missing.
    var countCheck: String? {
        guard needsCount, count > 1 else { return nil }
        return "Count the cards first: there have to be \(count.formatted()). If one is missing, cancel, as each back after it would be on the wrong card."
    }

    /// The first card to come out, and whose it has to be.
    var check: String {
        if count == 1 { return "Check that the back is the same way up as the front." }
        guard hasOrder, let name = lastCardFirst ? last : first else { return "Check that its back is the same way up as its front." }
        // Visitors' badges, say, can all have one name.
        if first == last { return "The first card to come out should be one badge, front and back. Look at more than the name, since others are “\(name)” too. If it’s two, stop the printer: it takes the cards in the other order." }
        return "The first card to come out should have \(name) on both sides. If it doesn’t, stop the printer: it takes the cards in the other order."
    }

    var steps: [String] {
        if leftOut.cards > 0 { return stepsWithoutSome }
        if count == 1 {
            return ["Wait until the front has printed, and take the card out.", "Turn it over like the page of a book, so its top edge stays at the top.",
                    "Put it back in the printer, by itself. Take out any other cards first."]
        }
        return ["Wait until all \(count.formatted()) fronts have printed, and take the cards out in one stack, in the order they came out.",
                "Turn the whole stack over at once, like the page of a book, so every card’s top edge stays at the top.",
                "Put the stack back in the printer, by itself. Take out any other cards first."]
    }

    private var stepsWithoutSome: [String] {
        let isOne = leftOut.cards == 1, whose = leftOut.whose.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        return ["Wait until all the fronts have printed, and take the cards out in one stack, in the order they came out.",
                "Take out \(whose), if \(isOne ? "it’s" : "they’re") there: \(isOne ? "that front" : "those fronts") may not have come out right, so \(isOne ? "it gets no back" : "they get no backs"). "
                    + "That has to leave \(count == 1 ? "1 card" : "\(count.formatted()) cards").",
                count == 1 ? "Turn that card over like the page of a book, so its top edge stays at the top."
                    : "Turn the whole stack over at once, like the page of a book, so every card’s top edge stays at the top.",
                "Put \(count == 1 ? "it" : "the stack") back in the printer, by itself. Take out any other cards first."]
    }
}

/// Tells how to put the printed cards back in for their backs, and what to look at on the first one.
struct TurnCardsSheet: View {
    @Bindable var model: TurnCardsModel
    /// Called with whether the backs are to print.
    let finish: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(model.count == 1 ? "Turn the Card Over" : "Turn the Cards Over").font(.headline).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(model.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\((index + 1).formatted()).").monospacedDigit().foregroundStyle(.secondary)
                        Text(step).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if model.hasOrder, let first = model.first, let last = model.last {
                Picker("First back:", selection: $model.lastCardFirst) {
                    Text("\(last), the last card printed").tag(true)
                    Text("\(first), the first card printed").tag(false)
                }
                .pickerStyle(.radioGroup)
                .help("Most printers take the bottom card of the stack first, which is the last one printed once the stack is turned over")
            }
            if let count = model.countCheck { Label(count, systemImage: "number").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            Label(model.check, systemImage: "eye").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { finish(false) }.keyboardShortcut(.cancelAction).help("Leave the cards with only their fronts")
                Button(model.count == 1 ? "Print Back" : "Print Backs") { finish(true) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    /// Asks on `window`, and answers once the sheet has gone: whether the backs are to print.
    static func ask(_ model: TurnCardsModel, on window: NSWindow) async -> Bool {
        let isGoingOn: Bool = await withCheckedContinuation { done in
            var answer = false
            PhotoSheet.present(on: window, title: "Turn the Cards Over", cleanUp: { done.resume(returning: answer) }) { close in
                TurnCardsSheet(model: model) {
                    answer = $0
                    close()
                }
            }
        }
        await window.waitForSheets()
        return isGoingOn
    }
}

extension NSWindow {
    /// Waits for a sheet that's closing to go, so the next one can be shown.
    func waitForSheets() async {
        for _ in 0..<200 where attachedSheet != nil { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// Waits until a sheet can be seen on it; false when it's been closed. One that's in the Dock is brought back, and while DogTags is
    /// hidden it waits: whoever is printing has cards waiting too.
    func isReadyForSheet() async -> Bool {
        if NSApp.isHidden { NSApp.requestUserAttention(.informationalRequest) }
        while NSApp.isHidden { try? await Task.sleep(for: .milliseconds(100)) }
        await waitForSheets()
        if isMiniaturized {
            deminiaturize(nil)
            for _ in 0..<200 where !isVisible { try? await Task.sleep(for: .milliseconds(10)) }
        }
        return isVisible
    }
}
