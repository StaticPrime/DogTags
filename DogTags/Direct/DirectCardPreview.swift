import CoreGraphics
import DogTagsKit
import SwiftUI

/// The first card of the print as it will come out, each side, from the very dots the printer is sent. It's made off the main thread, and
/// the last picture stays until the next is ready.
struct DirectCardPreview: View {
    let model: PrintDirectlyModel
    @State private var pictures: [SideKind: CGImage] = [:]
    @State private var shown: Subject?

    /// What the pictures are of.
    private struct Subject: Equatable {
        var printer: String?
        var profile: PrinterProfile?
        var choices: PrinterChoices
        var record: RecordID?
        var passes: [[SideKind]]
        /// A test card says what it's printed with, so it's another card then.
        var design: BadgeDesign?
    }

    private var record: BadgeRecord? { model.run.records(model.choice).first }

    private var subject: Subject {
        Subject(printer: model.printerID, profile: model.printer?.profile, choices: model.card.choices, record: record?.id, passes: model.passes,
                design: model.isTestCard ? model.run.design : nil)
    }

    var body: some View {
        let sides = model.card.sides, subject = subject
        VStack(spacing: 14) {
            if model.maker == nil {
                ContentUnavailableView("No Preview", systemImage: "rectangle.on.rectangle.slash",
                                       description: Text(model.refusal ?? "Choose a printer to see how the first card will print."))
            } else {
                ForEach(sides, id: \.self) { side in
                    VStack(spacing: 5) {
                        picture(of: side)
                        if sides.count > 1 { Text(side.title).font(.callout).foregroundStyle(.secondary).accessibilityHidden(true) }
                    }
                }
                Text(caption).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: subject) { await draw(subject) }
    }

    /// Whose card it is, and what to make of the colors.
    private var caption: String {
        let name = record.flatMap { model.run.people([$0]).first?.name } ?? ""
        let whose = name.isEmpty ? "" : "The first card is \(name)’s. "
        let mark = model.printer?.profile.watermark(in: model.card.choices, sides: model.card.sides).map { " The printer’s own watermark (\($0.title)) isn’t shown." } ?? ""
        return whose + "Colors are a guide: each ribbon prints them its own way." + mark
    }

    private func picture(of side: SideKind) -> some View {
        let size = model.run.design.size
        return ZStack {
            if let picture = pictures[side] {
                Image(decorative: picture, scale: 1).resizable().interpolation(.high)
            } else {
                Color(nsColor: .quaternaryLabelColor).clipShape(RoundedRectangle(cornerRadius: 6)).overlay { ProgressView().controlSize(.small) }
            }
        }
        .aspectRatio(size.width / max(size.height, 1), contentMode: .fit)
        .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
        .accessibilityElement()
        .accessibilityLabel("\(side.title) of the first card, as it will print")
        .accessibilityAddTraits(.isImage)
    }

    private func draw(_ subject: Subject) async {
        guard let maker = model.maker else { return }
        // Another printer's pictures say nothing of this one, though another person's or ribbon's can stay a moment.
        if shown?.printer != subject.printer { pictures = [:] }
        shown = subject
        // Several choices can follow each other quickly.
        try? await Task.sleep(for: .milliseconds(30))
        guard !Task.isCancelled else { return }
        let record = record
        var made: [SideKind: CGImage] = [:]
        for side in model.card.sides {
            // A back with nothing on it isn't printed at all, but it's still the back of the card.
            let pass = subject.passes.first { $0.contains(side) } ?? [side]
            guard let picture = await maker.picture(of: side, for: record, printedWith: pass), !Task.isCancelled else { continue }
            made[side] = picture
        }
        guard !Task.isCancelled else { return }
        pictures = made
    }
}
