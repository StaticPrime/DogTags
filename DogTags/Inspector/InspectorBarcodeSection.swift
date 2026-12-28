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
        let target = target, isContact = barcodes.allSatisfy { $0.contact != nil }
        Section("Barcode") {
            InspectorPopUp(title: "Type", value: target.shared { $0.barcode?.symbology }, choices: Symbology.allCases, label: \.title) { symbology in
                InspectorBarcodes.setSymbology(symbology, of: target)
            }
            if !isContact, barcodes.contains(where: \.symbology.isTwoDimensional) { holding }
            // In one row, so that with nothing wrong there's no empty one.
            VStack(alignment: .leading, spacing: 0) {
                if isContact {
                    holding
                } else {
                    InspectorTextField(title: "Value", value: target.shared { $0.barcode?.value }, isMultiline: true, fields: fields) { value in
                        target.edit("Change Barcode Value") { $0.barcode?.value = value }
                    }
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
        if isContact { InspectorContactSection(target: target, fields: fields, units: units) }
        // Only the square kinds have room for a signature. One that was changed to another kind can still be set not to be signed. Phones can't read
        // a signed contact card.
        if barcodes.contains(where: { ($0.symbology.canBeSigned && $0.contact == nil) || $0.signing != nil }) {
            InspectorSigningSection(target: target, fields: fields, units: units)
        }
    }

    private var holding: some View {
        let target = target
        return InspectorPopUp(title: "Holds", value: target.shared { layer in layer.barcode.flatMap { $0.symbology.isTwoDimensional ? BarcodeHolding($0) : nil } },
                              choices: BarcodeHolding.allCases, label: \.title) { InspectorBarcodes.setHolding($0, of: target) }
            .help("A phone that scans a contact card offers to save the person’s name, phone number and whatever else is on it.")
    }
}

/// Signed codes: the key, the day they expire, how large they have to print, and what a signature is worth.
struct InspectorSigningSection: View {
    let target: InspectorTarget
    let fields: [DataField]
    let units: LengthUnit

    private enum KeyChoice: Hashable { case mixed, none, key(SigningKeyID), find, new }
    private enum ExpiryChoice: Hashable { case mixed, never, field(FieldID) }

    /// The barcodes this is about.
    private var barcodes: [BarcodeContent] { target.current.compactMap(\.barcode).filter { $0.symbology.canBeSigned || $0.signing != nil } }

    var body: some View {
        let barcodes = barcodes, isSigned = barcodes.contains { $0.signing != nil }
        Section("Signature") {
            keyPicker(barcodes)
            if isSigned {
                expiryPicker(barcodes)
                if target.isSingle, let size = sizeNote { FieldNote(size) }
                FieldNote("A signature proves that the code says what was signed. A copy of the whole badge has the same code, so compare what it says with the badge and the person.")
            }
        }
    }

    // MARK: The key

    private func keyPicker(_ barcodes: [BarcodeContent]) -> some View {
        let keys = SigningKeys.shared, signers = keys.signers, used = Set(barcodes.map { $0.signing?.key })
        let choice: KeyChoice = used.count > 1 ? .mixed : used.first.flatMap { $0 }.map { .key($0) } ?? .none
        return Picker("Signed with", selection: Binding(get: { choice }, set: { if $0 != choice { choose($0) } })) {
            if choice == .mixed { Text("Mixed").tag(KeyChoice.mixed) }
            Text("None").tag(KeyChoice.none)
            ForEach(signers) { key in
                let isAlone = signers.filter { $0.name == key.name }.count == 1
                Text(isAlone ? key.name : "\(key.name) (\(key.id.description))").tag(KeyChoice.key(key.id))
            }
            if case let .key(id) = choice, !signers.contains(where: { $0.id == id }) {
                Text(missingName(id, in: barcodes)).tag(choice)
            }
            Divider()
            // Nobody has the Keychain read for them until they ask for a key.
            if keys.isReady { Text("New Key…").tag(KeyChoice.new) } else { Text("Choose a Key…").tag(KeyChoice.find) }
        }
        .help("The key that signs the code, so it can be told from a changed or made-up one. File ▸ Signing Keys has them all.")
    }

    private func missingName(_ id: SigningKeyID, in barcodes: [BarcodeContent]) -> String {
        let keys = SigningKeys.shared, name = barcodes.lazy.compactMap(\.signing).first { $0.key == id }?.keyName ?? ""
        let shown = name.isEmpty ? id.description : name
        guard keys.isReady, keys.trouble(id) == nil else { return shown }
        return keys.key(id) == nil ? "\(shown) (not on this Mac)" : "\(shown) (only checks)"
    }

    private func choose(_ choice: KeyChoice) {
        switch choice {
        case .none: target.edit("Remove Signature") { $0.barcode?.signing = nil }
        case let .key(id): if let key = SigningKeys.shared.key(id) { InspectorBarcodes.sign(with: key, target) }
        case .new, .find:
            guard let window = target.controller.document?.windowControllers.lazy.compactMap({ $0 as? BadgeWindowController }).first else { return }
            window.chooseSigningKey(isNew: choice == .new, button: "Sign") { InspectorBarcodes.sign(with: $0, target) }
        case .mixed: break
        }
    }

    // MARK: The day

    private func expiryPicker(_ barcodes: [BarcodeContent]) -> some View {
        let target = target, dates = fields.filter(\.isDate), used = Set(barcodes.compactMap(\.signing).map(\.expires))
        let choice: ExpiryChoice = used.count > 1 ? .mixed : used.first.flatMap { $0 }.map { .field($0) } ?? .never
        let isLost = if case let .field(id) = choice { !dates.contains { $0.id == id } } else { false }
        return VStack(alignment: .leading, spacing: 6) {
            Picker("Expires", selection: Binding(get: { choice }, set: { new in
                guard new != choice, new != .mixed else { return }
                target.edit("Change Code Expiry") { if case let .field(id) = new { $0.barcode?.signing?.expires = id } else { $0.barcode?.signing?.expires = nil } }
            })) {
                if choice == .mixed { Text("Mixed").tag(ExpiryChoice.mixed) }
                Text("Never").tag(ExpiryChoice.never)
                ForEach(dates) { Text($0.name).tag(ExpiryChoice.field($0.id)) }
                if isLost { Text("A field that’s gone").tag(choice) }
            }
            .help("The date field with the last day the code is good for. Whoever checks it later sees that it has expired.")
            if isLost { FieldNote("The date it expires on isn’t a field of this badge any more. Choose another, or Never.", isProblem: true) }
        }
    }

    // MARK: The size

    /// How large the code has to print to scan, for the person on the card, or the first.
    private var sizeNote: String? {
        let controller = target.controller, data = controller.data
        guard let barcode = target.current.first?.barcode, barcode.signing != nil else { return nil }
        let person = controller.shownRecord ?? data.records.first ?? data.exampleRecord()
        return InspectorBarcodeNotes.leastSize(of: data.barcode(barcode, for: person), units: units)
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
        let _ = controller.state.revision, signingKeys = SigningKeys.shared
        if let layer = controller.side.layer(id: id), let barcode = layer.barcode {
            let question = Question(barcode: barcode, size: layer.placement.frame.size, data: controller.data, keys: keys)
            // It isn't called a code that can't be signed while its key is still being read.
            let isWaiting = barcode.signing != nil && signingKeys.isWaiting, unread = barcode.signing.flatMap { InspectorBarcodeNotes.unread($0, in: signingKeys) }
            let notes = isWaiting ? [] : unread.map { [$0] }
                ?? InspectorBarcodeNotes.notes(for: barcode, size: question.size, data: question.data, shown: controller.shownRecord, report: report, units: units)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 6) {
                    if isWaiting { FieldNote("Getting the key it’s signed with…") }
                    ForEach(notes, id: \.self) { FieldNote($0, isProblem: true) }
                }
                .accessibilityElement(children: .combine)
                if unread != nil { Button("Try Again") { Task { await signingKeys.tryAgain() } } }
            }
            .padding(.top, notes.isEmpty && !isWaiting ? 0 : 8)
            .frame(maxWidth: .infinity, alignment: .leading)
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
    /// Makes barcodes hold a contact card, with what the badge knows of people in it, or a number again. The kinds that can't hold a card stay as they are.
    static func setHolding(_ holding: BarcodeHolding, of target: InspectorTarget) {
        let design = target.controller.design, card = ContactCard.suggestion(for: design)
        target.edit(holding == .contact ? "Hold a Contact Card" : "Hold Text") { layer in
            guard var barcode = layer.barcode, barcode.symbology.isTwoDimensional, BarcodeHolding(barcode) != holding else { return }
            switch holding {
            case .contact:
                barcode.contact = card
                barcode.signing = nil
                if layer.name == barcode.symbology.title { layer.name = holding.title }
            case .text:
                barcode.value = design.data.usualBarcodeValue(for: barcode.symbology)
                if layer.name == BarcodeHolding.contact.title { layer.name = barcode.symbology.title }
            }
            layer.barcode = barcode
        }
    }

    /// Signs the barcodes that have room for it. Ones that weren't signed yet expire on the badge's own expiry date, if it has one.
    static func sign(with key: SigningKey, _ target: InspectorTarget) {
        let expires = target.controller.data.usualExpiryField
        target.edit("Sign Barcode") { layer in
            guard let barcode = layer.barcode, barcode.symbology.canBeSigned else { return }
            layer.barcode?.signing = CodeSigning(key: key.id, keyName: key.name, expires: barcode.signing.map(\.expires) ?? expires)
        }
    }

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

/// What a square barcode is for: some text, for whatever scans it, or a person's contact details, for a phone.
nonisolated enum BarcodeHolding: CaseIterable, Sendable {
    case text, contact

    init(_ barcode: BarcodeContent) { self = barcode.contact == nil ? .text : .contact }

    var title: String { self == .text ? "Text or a Number" : "Contact Card" }
}

/// What's said about a barcode in the inspector.
enum InspectorBarcodeNotes {
    /// Everything wrong with a barcode, in plain words; empty when nothing is. `report` is about every record, once it's known.
    static func notes(for barcode: BarcodeContent, size: CGSize, data: BadgeData, shown: BadgeRecord?, report: BarcodeReport?, units: LengthUnit) -> [String] {
        var notes: [String] = []
        // Words in braces that name no field are encoded as they stand, which is hardly what's wanted.
        let strangers = FieldTokens.tokens(in: barcode.value).map(\.name).filter { data.field(named: $0) == nil }
        if let name = strangers.first { notes.append("There’s no field called “\(name)”, so the barcode holds its name.") }
        let contact = barcode.contact
        if let contact {
            if barcode.signing != nil { notes.append("Phones can’t read a contact card that’s signed. Under Signature, choose None.") }
            if contact[.name].isEmpty, contact[.company].isEmpty { notes.append("Fill in a name or a company, or phones may not offer to save it.") }
        }
        func check(_ barcode: BarcodeContent, _ who: String?) {
            do {
                let fineness = try barcode.fineness(in: size, dotsPerInch: BarcodeFineness.usualResolution)
                if fineness.isTooFine { notes.append(fineNote(fineness.moduleWidth, who: who, of: barcode, units: units)) }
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
            notes.append(fineNote(finest.module, who: report.fine == 1 ? finest.title : "\(report.fine.formatted()) of \(total) records", of: barcode, units: units))
        }
        return notes
    }

    /// Why the key a code is signed with couldn't be read; nil when it was, or isn't on this Mac at all.
    static func unread(_ signing: CodeSigning, in keys: SigningKeys) -> String? {
        if case let .refused(error) = keys.phase { return "It can’t be signed, so it’s left off the badge. \(error.localizedDescription)" }
        return keys.trouble(signing.key).map { "It can’t be signed, so it’s left off the badge. \($0.error.localizedDescription)" }
    }

    /// How large a signed code or a contact card has to print for scanners to read it; nil when it can't be made. The code is one person's.
    static func leastSize(of barcode: BarcodeContent, units: LengthUnit) -> String? {
        let room = 1000.0
        guard let module = try? barcode.moduleWidth(for: barcode.value, in: CGSize(width: room, height: room)), module > 0 else { return nil }
        // Up to the next half millimeter.
        let side = (room * BarcodeContent.finestModule / module * 2).rounded(.up) / 2
        let shown = InspectorNumbers.format(units.value(fromMillimeters: side), decimals: units == .millimeters ? 1 : 2)
        return "\(barcode.signing == nil ? "It" : "Signed, it") has to print at least \(shown) \(units.symbol) \(barcode.symbology == .pdf417 ? "wide" : "across") to scan well."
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

    private static func fineNote(_ module: Double, who: String?, of barcode: BarcodeContent, units: LengthUnit) -> String {
        func length(_ millimeters: Double) -> String {
            "\(InspectorNumbers.format(units.value(fromMillimeters: millimeters), decimals: units == .millimeters ? 2 : 3)) \(units.symbol)"
        }
        let what = barcode.symbology.isTwoDimensional ? "Its squares would print" : "Its narrowest bars would print"
        return "\(what) \(length(module)) wide\(who.map { " for \($0)" } ?? ""), too fine to scan from most card printers. "
            + "Make the barcode larger, or \(barcode.contact == nil ? "its value shorter" : "leave something out of the contact card")."
    }
}

extension BadgeData {
    /// Whether text names any of the badge's fields.
    func usesFields(in text: String) -> Bool { FieldTokens.tokens(in: text).contains { field(named: $0.name) != nil } }

    /// Whether a barcode isn't the same for everyone: its value names a field, or it expires on each person's own day.
    func usesFields(in barcode: BarcodeContent) -> Bool { usesFields(in: barcode.value) || barcode.signing?.expires != nil }
}
