import DogTagsKit
import Observation
import SwiftUI

/// A printer on the network somebody knows the address of.
@Observable
final class AddPrinterModel {
    /// A model with its maker, for the menu.
    struct Kind: Identifiable, Hashable {
        let maker: PrinterMaker
        let model: PrinterModel
        var id: String { "\(maker.id)/\(model.id)" }
    }

    let kinds: [PrinterCatalog.DirectModels]
    var address = "" {
        didSet { if address != oldValue { problem = nil } }
    }
    var kindID: String?
    private(set) var problem: String?

    init(catalog: PrinterCatalog) { kinds = catalog.direct }

    private var kind: Kind? {
        kinds.lazy.flatMap { group in group.models.map { Kind(maker: group.maker, model: $0) } }.first { $0.id == kindID }
    }

    var canAdd: Bool { !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && kind != nil }

    /// Adds it, or says what's wrong with the address.
    func add(to finder: any DirectPrinterFinding) -> DirectPrinter? {
        guard canAdd, let kind else { return nil }
        do {
            return try finder.add(address: address.trimmingCharacters(in: .whitespacesAndNewlines), model: kind.model, of: kind.maker)
        } catch {
            let words = (error as? DirectError)?.errorDescription ?? error.localizedDescription
            let said = words.isEmpty ? "That isn’t an address DogTags can use. Type one like 192.168.1.40, or the printer’s name on the network." : words
            problem = said
            // The keyboard stays on Add, so nothing else would say it.
            DirectPrinting.announce(said)
            return nil
        }
    }
}

/// Add by Address…: where the printer is on the network, and which model it is, since a printer can't be asked that before it's known.
struct AddPrinterSheet: View {
    @Bindable var model: AddPrinterModel
    let add: () -> Void
    let cancel: () -> Void
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add a Printer by Its Address").font(.headline).accessibilityAddTraits(.isHeader)
                Text("The address is on the printer’s own screen, or whoever looks after your network knows it.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Form {
                TextField("Address:", text: $model.address, prompt: Text("192.168.1.40")).focused($isTyping).autocorrectionDisabled()
                Picker("Model:", selection: $model.kindID) {
                    Text("Choose a Model").tag(String?.none)
                    ForEach(model.kinds) { group in
                        let own = group.models.filter { $0.brand == nil }, branded = group.models.filter { $0.brand != nil }
                        if !own.isEmpty { Section(group.maker.name) { choices(own, of: group.maker) } }
                        // The same printers with another name on them.
                        if !branded.isEmpty { Section("\(group.maker.name) Under Other Names") { choices(branded, of: group.maker) } }
                    }
                }
            }
            .formStyle(.columns)
            if let problem = model.problem {
                Label { Text(problem).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true) }
                    .font(.callout)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button("Add", action: add).keyboardShortcut(.defaultAction).disabled(!model.canAdd)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { isTyping = true }
    }

    private func choices(_ models: [PrinterModel], of maker: PrinterMaker) -> some View {
        ForEach(models) { Text($0.name).tag(String?.some(AddPrinterModel.Kind(maker: maker, model: $0).id)) }
    }
}
