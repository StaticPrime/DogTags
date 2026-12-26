import DogTagsKit
import SwiftUI

/// The sheet while cards print directly: whose card it is, how far it's come, and what the printer needs.
struct DirectProgressSheet: View {
    let progress: DirectProgress

    static let stalled = "The printer has taken nothing for a while. Check that it has cards and ribbon, and that its cover is closed."

    /// What's said when the printer doesn't tell how it is: not at all, or not this time.
    static func silence(ofOneThatAnswers answers: Bool) -> String {
        "\(answers ? "The printer doesn’t always tell DogTags how it is" : "The printer can’t tell DogTags how it is"), so keep an eye on it for cards and ribbon."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(progress.title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(progress.printer).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(min(progress.sent + progress.passedOver, progress.total)), total: Double(progress.total)).accessibilityLabel(progress.title)
                HStack(alignment: .firstTextBaseline) {
                    Text(activity).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 12)
                    Text("\(place.formatted()) of \(progress.total.formatted())").monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.callout)
            }
            if let trouble { TroubleBox(words: trouble, goesOnByItself: !progress.isAllSent && trouble != [DirectProblem.headTooHot.words]) }
            if progress.isSilent, trouble == nil {
                Text(Self.silence(ofOneThatAnswers: progress.hasAnswered))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if progress.offersToGoOn, !progress.isStopping, !progress.isAllSent {
                    Button("Go On Anyway", action: progress.goOn).help("Send the next card without waiting for the printer to say it’s ready")
                }
                Spacer()
                buttons
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    @ViewBuilder private var buttons: some View {
        if progress.isAllSent {
            Button("Don’t Wait", action: progress.stop).keyboardShortcut(.cancelAction).help("Close this while the last card is still coming out")
        } else if progress.isStopping, progress.isSending {
            Button("Stop Now", action: progress.stopNow).disabled(progress.stopsNow)
                .help("Don’t wait for the card that’s on its way. It may come out unfinished")
        } else {
            Button("Cancel", role: .cancel, action: progress.stop).keyboardShortcut(.cancelAction).disabled(progress.isStopping)
                .help("Stop after the card that’s on its way")
        }
    }

    /// Which card it's at, counting from 1.
    private var place: Int { min(progress.sent + progress.passedOver + (progress.isSending ? 1 : 0), progress.total) }

    private var activity: String {
        let card = progress.name.isEmpty ? "The card" : "\(progress.name)’s card"
        if progress.isStopping { return progress.isSending ? "Stopping after \(progress.name.isEmpty ? "this card" : card)…" : "Stopping…" }
        return switch progress.state {
        case .connecting: "Reaching the printer…"
        case .waiting: "Waiting for the printer to be ready…"
        case .printing: "\(card) is printing"
        case .stopped: "The printer has stopped"
        case .lost: "Trying to reach the printer again…"
        case .finishing: "The last card is coming out…"
        case .takingCard: "Bringing \(progress.name.isEmpty ? "a card" : card) to the reader…"
        case .readingChip: "Reading \(progress.name.isEmpty ? "the chip" : "\(progress.name)’s chip")…"
        case .writingChip: "Writing \(progress.name.isEmpty ? "the chip" : "\(progress.name)’s chip")…"
        case .puttingOut: "Putting the card out…"
        }
    }

    /// What's wrong and what to do, a sentence or two for each thing.
    private var trouble: [String]? {
        guard !progress.isStopping || progress.isSending else { return nil }
        return switch progress.state {
        case let .stopped(words): words
        case let .lost(why): [why]
        case .printing where progress.isStalled: [Self.stalled]
        default: nil
        }
    }

    private struct TroubleBox: View {
        let words: [String]
        let goesOnByItself: Bool

        var body: some View {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(.orange).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(words, id: \.self) { Text($0) }
                    if goesOnByItself { Text("DogTags goes on by itself once it’s put right.").foregroundStyle(.secondary) }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine)
        }
    }
}
