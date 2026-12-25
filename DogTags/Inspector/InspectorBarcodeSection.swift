import DogTagsKit
import SwiftUI

/// Barcodes: the kind, what they hold, how much damage they can take, the text under them, their colors and the clear
/// space round them; and whether they can be made and will scan.
struct InspectorBarcodeSection: View {
    let target: InspectorTarget
    let barcodes: [BarcodeContent]
    /// The badge's fields, which a barcode can hold.
    let fields: [DataField]
    let units: LengthUnit

    var body: some View {
        let target = target
        Section("Barcode") {
            InspectorPopUp(title: "Type", value: target.shared { $0.barcode?.symbology }, choices: Symbology.allCases, label: \.title) { symbology in
                InspectorBarcodes.setSymbology(symbology, of: target)
            }
            // In one row, so that with nothing wrong there's no empty one.
            VStack(alignment: .leading, spacing: 0) {
                InspectorTextField(title: "Value", value: target.shared { $0.barcode?.value }, isMultiline: true, fields: fields) { value in
                    target.edit("Change Barcode Value") { $0.barcode?.value = value }
                }
                if target.isSingle, let id = target.ids.first {
                    InspectorBarcodeStatus(controller: target.controller, id: id, units: units)
                }
            }
            if barcodes.contains(where: \.symbology.hasCorrection) {
                InspectorPopUp(title: "Error correction", value: target.shared { layer in layer.barcode.flatMap { $0.symbology.hasCorrection ? $0.correction : nil } },
                               choices: ErrorCorrection.allCases, label: \.title) { correction in
                    target.edit("Change Error Correction") { layer in
                        if layer.barcode?.symbology.hasCorrection == true { layer.barcode?.correction = correction }
                    }
                }
                .help("How much of it can be scratched or covered and still scan. More makes a finer pattern.")
            }
            if barcodes.contains(where: \.symbology.canShowText) {
                InspectorToggle(title: "Value under the bars", values: barcodes.filter(\.symbology.canShowText).map(\.showsText)) { on in
                    target.edit(on ? "Show Barcode Value" : "Hide Barcode Value") { layer in
                        if layer.barcode?.symbology.canShowText == true { layer.barcode?.showsText = on }
                    }
                }
            }
            target.colorWell("Color", actionName: "Change Barcode Color", key: "barcodeColor", read: { $0.barcode?.color },
                             write: { layer, color in layer.barcode?.color = color })
            InspectorToggle(title: "Background", values: barcodes.map { $0.background != nil }) { on in
                target.edit(on ? "Add Barcode Background" : "Remove Barcode Background") { layer in
                    guard var barcode = layer.barcode else { return }
                    barcode.background = on ? barcode.background ?? .white : nil
                    layer.barcode = barcode
                }
            }
            .help("A plain color behind the bars. Without one the card shows through, which can keep them from scanning.")
            if barcodes.contains(where: { $0.background != nil }) {
                target.colorWell("Background color", actionName: "Change Barcode Background", key: "barcodeBackground", read: { $0.barcode?.background },
                                 write: { layer, color in if layer.barcode?.background != nil { layer.barcode?.background = color } })
            }
            InspectorToggle(title: "Quiet zone", values: barcodes.map(\.includesQuietZone)) { on in
                target.edit(on ? "Add Quiet Zone" : "Remove Quiet Zone") { $0.barcode?.includesQuietZone = on }
            }
            .help("Keeps the clear space scanners need round the bars inside the layer. Without it, leave that space on the card.")
        }
    }
}

/// Whether the barcode can be made, and its bars are wide enough to scan: for the person on the card at once, and for everyone
/// a moment after the badge stops changing. It follows the records, which the rest of the inspector doesn't show.
struct InspectorBarcodeStatus: View {
    let controller: DesignController
    let id: LayerID
    let units: LengthUnit

    /// What the check of every record depends on.
    private struct Question: Equatable {
        var barcode: BarcodeContent
        var size: CGSize
        var data: BadgeData
        var keys: Int
    }
    @State private var report: BarcodeReport?
    /// How often the keys that codes are signed with have changed since this came up.
    @State private var keys = 0

    var body: some View {
        let _ = controller.state.revision
        if let layer = controller.side.layer(id: id), let barcode = layer.barcode {
            let question = Question(barcode: barcode, size: layer.placement.frame.size, data: controller.data, keys: keys)
            let notes = InspectorBarcodeNotes.notes(for: barcode, size: question.size, data: question.data, shown: controller.shownRecord, report: report, units: units)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(notes, id: \.self) { FieldNote($0, isProblem: true) }
            }
            .padding(.top, notes.isEmpty ? 0 : 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .task(id: question) { await check(question) }
            .onReceive(NotificationCenter.default.publisher(for: SigningKeyring.didChange).receive(on: RunLoop.main)) { _ in keys += 1 }
        }
    }

    private func check(_ question: Question) async {
        guard question.data.usesFields(in: question.barcode), !question.data.records.isEmpty else {
            report = nil
            return
        }
        // Until a drag or some typing pauses.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let work = Task.detached(priority: .userInitiated) {
            BarcodeReport(question.barcode, size: question.size, data: question.data) { Task.isCancelled }
        }
        let made = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        if !Task.isCancelled { report = made }
    }
}

enum InspectorBarcodes {
    /// Makes barcodes another kind. One that still has the value and the name it started with gets the new kind's: a sample is
    /// only good for its own kind.
    static func setSymbology(_ symbology: Symbology, of target: InspectorTarget) {
        target.edit("Change Barcode Type") { layer in
            guard let old = layer.barcode?.symbology else { return }
            if layer.barcode?.value == BarcodeEncoder.sample(for: old) { layer.barcode?.value = BarcodeEncoder.sample(for: symbology) }
            layer.barcode?.symbology = symbology
            if layer.name == old.title { layer.name = symbology.title }
        }
    }
}

/// What's said about a barcode in the inspector.
enum InspectorBarcodeNotes {
    /// Everything wrong with a barcode, in plain words; empty when nothing is. `report` is about every record, once it's known.
    static func notes(for barcode: BarcodeContent, size: CGSize, data: BadgeData, shown: BadgeRecord?, report: BarcodeReport?, units: LengthUnit) -> [String] {
        var notes: [String] = []
        // Words in braces that name no field are encoded as they stand, which is hardly what's wanted.
        let strangers = FieldTokens.tokens(in: barcode.value).map(\.name).filter { data.field(named: $0) == nil }
        if let name = strangers.first { notes.append("There’s no field called “\(name)”, so the barcode holds its name.") }
        func check(_ barcode: BarcodeContent, _ who: String?) {
            do {
                let fineness = try barcode.fineness(in: size, dotsPerInch: BarcodeFineness.usualResolution)
                if fineness.isTooFine { notes.append(fineNote(fineness.moduleWidth, who: who, is2D: barcode.symbology.isTwoDimensional, units: units)) }
            } catch {
                notes.append(who.map { "\($0): \(error.localizedDescription)" } ?? error.localizedDescription)
            }
        }
        // Without the key, or in a kind with no room for a signature, it's nobody's in particular.
        if let problem = unsignable(barcode) {
            notes.append("It can’t be signed, so it’s left off the badge. \(BarcodeError.cannotSign(problem).localizedDescription) \(problem.remedy)")
            return notes
        }
        guard data.usesFields(in: barcode) else {
            check(barcode, nil)
            return notes
        }
        let before = notes.count
        if let shown { check(data.barcode(barcode, for: shown), data.title(of: shown)) }
        guard let report, let total = Optional(report.count.formatted()) else { return notes }
        if report.failures > 0, let first = report.firstFailure, report.failures > 1 || first.record != shown?.id {
            notes.append("It can’t be made for \(report.failures == report.count ? "any of the" : "\(report.failures.formatted()) of") \(total) records."
                + (notes.count > before ? "" : " \(first.title): \(first.reason)"))
        }
        if report.fine > 0, let finest = report.finest, notes.count == before {
            notes.append(fineNote(finest.module, who: report.fine == 1 ? finest.title : "\(report.fine.formatted()) of \(total) records", is2D: barcode.symbology.isTwoDimensional, units: units))
        }
        return notes
    }

    /// Why nobody's barcode can be signed; nil when it isn't to be, or some can.
    private static func unsignable(_ barcode: BarcodeContent) -> BarcodeError.SigningProblem? {
        guard barcode.signing != nil else { return nil }
        var sample = barcode
        // Whatever it holds, and whenever it expires.
        sample.value = "Sample"
        sample.signing?.expires = nil
        do {
            _ = try sample.encodedValue()
            return nil
        } catch BarcodeError.cannotSign(let problem) {
            return problem
        } catch {
            return nil
        }
    }

    private static func fineNote(_ module: Double, who: String?, is2D: Bool, units: LengthUnit) -> String {
        func length(_ millimeters: Double) -> String {
            "\(InspectorNumbers.format(units.value(fromMillimeters: millimeters), decimals: units == .millimeters ? 2 : 3)) \(units.symbol)"
        }
        let what = is2D ? "Its squares would print" : "Its narrowest bars would print"
        return "\(what) \(length(module)) wide\(who.map { " for \($0)" } ?? ""), too fine to scan from most card printers. "
            + "Make the barcode larger, or its value shorter."
    }
}

extension BadgeData {
    /// Whether text names any of the badge's fields.
    func usesFields(in text: String) -> Bool { FieldTokens.tokens(in: text).contains { field(named: $0.name) != nil } }

    /// Whether a barcode isn't the same for everyone: its value names a field, or it expires on each person's own day.
    func usesFields(in barcode: BarcodeContent) -> Bool { usesFields(in: barcode.value) || barcode.signing?.expires != nil }
}
