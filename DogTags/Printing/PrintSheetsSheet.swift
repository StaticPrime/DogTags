import DogTagsKit
import SwiftUI

/// File ▸ Print on Sheets…: the sheet as it will print on the left, and on the right whose badges, which sheet and which printer.
struct PrintSheetsSheet: View {
    @Bindable var model: PrintSheetsModel
    let flow: SheetPrintFlow
    @State private var isAskingToDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Print on Sheets").font(.headline).accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 16) {
                SheetPreview(model: model).frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)
                options.frame(width: 390)
            }
            HStack {
                Text(model.summary).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Cancel", role: .cancel, action: flow.cancel).keyboardShortcut(.cancelAction)
                Button("Save as PDF…", action: flow.savePDF).disabled(!model.canPrint)
                    .help("Save the sheets as a PDF at their real size")
                Button("Print…", action: flow.print).keyboardShortcut(.defaultAction).disabled(!model.canPrint || model.printer == nil)
            }
        }
        .padding(20)
        .frame(minWidth: 740, idealWidth: 780, maxWidth: 1200, minHeight: 400, idealHeight: 560, maxHeight: 1000)
        .confirmationDialog("Delete “\(model.sheet.name)”?", isPresented: $isAskingToDelete) {
            Button("Delete", role: .destructive, action: model.deleteSheet)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its measurements are deleted from DogTags. You can’t undo this.")
        }
    }

    private var options: some View {
        Form {
            badges
            sheet
            printing
            printer
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .padding(-10)
    }

    // MARK: Badges

    private var badges: some View {
        Section {
            Picker("Badges", selection: $model.choice) {
                ForEach(model.run.choices, id: \.self) { choice in
                    Text(model.run.title(choice)).tag(choice).disabled(!model.run.isAvailable(choice))
                }
            }
            if model.choice == .design {
                Toggle("Fill the sheet", isOn: $model.fillsSheet)
                if !model.fillsSheet {
                    LabeledContent("Copies") { WholeNumberField(title: "Copies", value: $model.copies, range: 1...PrintSheetsModel.mostCopies) }
                }
            }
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

    // MARK: Sheet

    private var sheet: some View {
        // The names are long, and end in the numbers people look for, so the menu has the row to itself.
        Section("Sheet") {
            Picker("Sheet", selection: $model.sheetID) {
                ForEach(model.library.groups) { group in
                    Section(group.title) {
                        ForEach(group.sheets) { Text(SheetLibrary.title($0)).tag($0.id) }
                    }
                }
            }
            .labelsHidden()
            .help("The number in parentheses is the one on the box")
            HStack {
                Spacer()
                if model.isCustomSheet {
                    Button("Delete…") { isAskingToDelete = true }
                    Button("Edit…") { flow.editSheet(isNew: false) }
                }
                Button("New Sheet…") { flow.editSheet(isNew: true) }.help("Type in the measurements of another sheet, starting from this one")
            }
            LabeledContent("Start at place") {
                HStack(spacing: 6) {
                    WholeNumberField(title: "Start at place", value: Binding(get: { model.start + 1 }, set: { model.startCell = $0 - 1 }),
                                     range: 1...max(model.sheet.capacity, 1), width: 44)
                    Text("of \(model.sheet.capacity.formatted())").foregroundStyle(.secondary)
                }
            }
            .help("For a sheet that’s been started. You can also click the place in the preview")
            if let fit = model.fitNote { note(fit) }
        }
    }

    // MARK: Printing

    private var printing: some View {
        Section {
            Picker("Sides", selection: $model.sides) {
                ForEach(OutputSides.allCases, id: \.self) { sides in
                    Text(sides.title).tag(sides).disabled(!sides.isAvailable(in: model.run.design))
                }
            }
            if model.sides != .front {
                Picker("Paper turns over", selection: $model.flip) {
                    Text("On its long edge").tag(SheetFlip.longEdge)
                    Text("On its short edge").tag(SheetFlip.shortEdge)
                }
                .help("How the paper is turned for the other side, by the printer or by you, so backs land behind their fronts")
                note("Choose the same edge for two-sided printing in the print panel, or turn the paper over that way yourself.")
            }
            Toggle("Include bleed", isOn: $model.includesBleed)
                .help("Runs the artwork \(LengthUnit.millimeters.format(model.run.design.margins.bleed)) past the cards’ edges where there’s room")
            Toggle("Crop marks", isOn: $model.showsCropMarks).help("Short lines to cut along, where there’s room between badges")
        }
    }

    // MARK: Printer

    private var printer: some View {
        Section {
            Picker("Printer", selection: $model.printer) {
                if model.printers.isEmpty { Text("No Printers").tag(String?.none) } else if model.printer == nil { Text("None").tag(String?.none) }
                ForEach(model.printers, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            if let note = model.cardPrinterNote {
                Label(note, systemImage: "exclamationmark.triangle").font(.callout).fixedSize(horizontal: false, vertical: true)
            } else if model.printer != nil, !model.printerHasPaper {
                Label("This printer doesn’t list \(SheetPaper.name(of: model.sheet.paperSize)) paper.", systemImage: "exclamationmark.triangle").font(.callout)
            }
            if let margins = model.marginNote {
                Label(margins, systemImage: "exclamationmark.triangle").font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            LabeledContent {
                Button("Align…", action: flow.align).disabled(model.printer == nil)
                    .help("Correct a printer that prints a little to one side")
            } label: {
                Text("Alignment")
                Text(model.alignmentNote)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
