import AppKit
import DogTagsKit
import SwiftUI

/// Card ▸ Magnetic Stripe…: what's written to each of the stripe's tracks, with the badge's fields in it, and what that comes to
/// for the person on the card.
struct StripeSheet: View {
    @Bindable var model: StripeSheetModel
    /// The printers that can write a stripe, for checks; nil to go by this Mac's.
    var writers: [StripeWriter]?
    let height: CGFloat
    let done: () -> Void
    let remove: () -> Void
    let cancel: () -> Void

    /// As wide as the smallest window has room for, and as tall, for the sheet to be inside it.
    static let width: CGFloat = 640
    static let heights: ClosedRange<CGFloat> = 424...566

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading.padding(EdgeInsets(top: 20, leading: 20, bottom: 14, trailing: 20))
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    let choices = StripeFields.choices(for: model.data, context: model.context)
                    ForEach(StripeTrack.allCases) { StripeTrackRow(model: model, track: $0, choices: choices) }
                    Divider()
                    card
                }
                .padding(EdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                // Always in view: it says whether any of this gets onto a card.
                FieldNote(printerNote)
                buttons
            }
            .padding(EdgeInsets(top: 12, leading: 20, bottom: 20, trailing: 20))
        }
        .frame(width: Self.width, height: height)
        .task(id: model.stripe) { await model.check(model.stripe) }
        .task { if writers == nil { await PrinterRegistry.shared.refresh() } }
    }

    private var heading: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Magnetic Stripe").font(.headline).accessibilityAddTraits(.isHeader)
                Text("What’s written to each card’s stripe, for your own readers. Fields in braces, like {ID Number}, are each person’s own.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Menu("Start With") {
                ForEach(model.samples) { sample in Button(sample.title) { model.start(with: sample) } }
            }
            .menuStyle(.button)
            .fixedSize()
            .disabled(model.samples.isEmpty)
            .accessibilityLabel("Start With")
            .help(model.samples.isEmpty ? "The badge has no field for a name or a number to start with. Add one with Data ▸ Edit Fields…" : "Fills in the tracks from the badge’s own fields")
        }
    }

    /// The cards themselves: how strong their stripes are, and where.
    @ViewBuilder private var card: some View {
        VStack(alignment: .leading, spacing: 5) {
            Picker("Strength:", selection: $model.coercivity) {
                ForEach(MagneticStripe.Coercivity.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .horizontalRadioGroupLayout()
            .fixedSize()
            FieldNote("This is up to the cards you buy: a black stripe is usually high, and a brown one low.")
        }
        if model.zones.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Toggle(model.sides.count > 1 ? "Mark the stripe’s place on the" : "Mark the stripe’s place on the front", isOn: $model.marksPlace)
                    if model.sides.count > 1 {
                        Picker("Side", selection: $model.placeSide) {
                            ForEach([SideKind.back, .front], id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(!model.marksPlace)
                    }
                }
                FieldNote(model.sides.count > 1 ? "The card has no stripe marked. Marking it helps keep artwork clear of it."
                    : "Most cards have theirs on the back, which this badge leaves blank. Mark it if yours is on the front, to help keep artwork clear of it.")
            }
        }
    }

    private var printerNote: String {
        let used = StripeTrack.allCases.filter { model.result?[$0].isEmpty == false }, registry = PrinterRegistry.shared
        return StripeWriter.note(for: used, writers: writers ?? registry.printers.compactMap { StripeWriter(name: $0.name, profile: $0.profile) },
                                 isLooking: writers == nil && registry.isLooking && registry.printers.isEmpty)
    }

    private var buttons: some View {
        HStack {
            if model.original != nil {
                Button("Remove", role: .destructive, action: remove)
                    .help("Takes the stripe’s data out of the badge. Its place on the card stays marked.")
                    .accessibilityLabel("Remove Stripe Data")
            }
            Spacer()
            Button("Cancel", role: .cancel, action: cancel)
                .keyboardShortcut(.cancelAction)
            Button("Done", action: done)
                .keyboardShortcut(.defaultAction)
        }
    }
}

/// One track: what's on it, a menu to put a field there, and what it comes to for the person shown.
private struct StripeTrackRow: View {
    @Bindable var model: StripeSheetModel
    let track: StripeTrack
    let choices: [InsertFieldChoice]
    @FocusState private var isFocused: Bool
    @State private var typing = FieldTyping()

    var body: some View {
        let track = track, text = model[track]
        let status = StripeTrackStatus(track, text: text, data: model.data, person: model.person, name: model.personName, report: model.report, context: model.context)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(track.title).fontWeight(.semibold)
                Text(track.takes).font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("\(status.count) of \(track.capacity)")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(status.count > track.capacity ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .accessibilityLabel("\(status.count) of \(track.capacity) characters used")
            }
            HStack(spacing: 8) {
                TextField(track.title, text: $model[track], prompt: Text("Nothing written"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    // Straight quotes and hyphens stay as they're typed: a track has no others.
                    .autocorrectionDisabled()
                    .focused($isFocused)
                    .accessibilityLabel(track.title)
                InsertFieldMenu(choices: choices, offersEditing: false) { token in
                    guard !isFocused || !typing.insert(token) else { return }
                    // With no space before it, which would be written too.
                    model[track] += token
                }
                .accessibilityLabel("Insert Field on \(track.title)")
            }
            if !text.isEmpty {
                (Text("\(model.personName ?? "For example"): ").foregroundStyle(.secondary)
                    + Text(status.example.isEmpty ? "nothing" : status.example).font(.callout.monospaced()))
                    .font(.callout)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(status.problems, id: \.self) { FieldNote($0, isProblem: true) }
            if track == .three, model.lacksThirdTrack {
                HStack(alignment: .firstTextBaseline) {
                    FieldNote("The card’s stripe is marked as one with two tracks, so there’s nowhere to write this.", isProblem: true)
                    Button("Mark Three Tracks") { model.markThreeTracks() }
                        .controlSize(.small)
                        .help("For cards whose stripe does have three tracks")
                }
            }
            ForEach(status.notes, id: \.self) { FieldNote($0) }
        }
        .background(WindowReader { typing.window = $0 })
        .onChange(of: isFocused) { _, focused in typing.setActive(focused) }
        .onDisappear { typing.setActive(false) }
    }
}

extension StripeSheet {
    /// Shows the sheet on `window`. `apply` is called once the person is done, after the sheet has gone, with `true` to take the
    /// stripe's data away instead.
    @discardableResult
    static func present(on window: NSWindow, model: StripeSheetModel, writers: [StripeWriter]? = nil, apply: @escaping (_ removes: Bool) -> Void) -> PhotoSheet {
        // As much of the window as there is, without covering its toolbar.
        let height = min(max(window.contentLayoutRect.height, heights.lowerBound), heights.upperBound)
        let sheet = PhotoSheet.present(on: window, title: "Magnetic Stripe") { close in
            StripeSheet(model: model, writers: writers, height: height, done: {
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
