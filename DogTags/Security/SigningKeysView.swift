import DogTagsKit
import SwiftUI

/// What the Signing Keys window shows, and what's chosen in it.
@Observable
final class SigningKeysModel {
    let keys: SigningKeys
    var selection: SigningKeyID?
    /// Whether key files are being dragged over the window.
    var isTarget = false
    /// What the buttons do. The window sets it.
    @ObservationIgnored var perform: (SigningKeysAction, SigningKeyID?) -> Void = { _, _ in }

    init(keys: SigningKeys) { self.keys = keys }

    /// The key chosen, when it's one that could be read.
    var chosen: SigningKey? { selection.flatMap(keys.key) }

    func can(_ action: SigningKeysAction, _ id: SigningKeyID?) -> Bool {
        let key = id.flatMap(keys.key)
        return switch action {
        case .make, .add: keys.isReady
        case .tryAgain: true
        case .rename, .exportPublicKey, .copyNumber: key != nil
        case .backUp: key?.canSign == true
        case .delete: key != nil || id.flatMap(keys.trouble) != nil
        }
    }
}

enum SigningKeysAction {
    case make, add, tryAgain, rename, exportPublicKey, backUp, copyNumber, delete
}

struct SigningKeysView: View {
    @Bindable var model: SigningKeysModel

    var body: some View {
        VStack(spacing: 0) {
            Text("A signing key puts a signature in the codes on your badges, so a changed or made-up one can be told from yours. "
                + "Give the key’s public half to whoever checks badges; the half that signs stays \(model.keys.isTemporary ? "here" : "on this Mac, in its Keychain").")
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .overlay {
            if model.isTarget {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 3).padding(3).allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.keys.phase {
        case .notAsked, .loading:
            ProgressView("Getting your keys…")
        case let .refused(error):
            ContentUnavailableView {
                Label("The Keys Couldn’t Be Read", systemImage: "lock")
            } description: {
                Text(error.localizedDescription)
            } actions: {
                Button("Try Again") { model.perform(.tryAgain, nil) }
            }
        case .ready:
            if model.keys.keys.isEmpty, model.keys.troubles.isEmpty {
                ContentUnavailableView {
                    Label("No Signing Keys", systemImage: "key")
                } description: {
                    Text("Make one to sign the codes on your badges. To check somebody else’s, add the key they sent you.")
                } actions: {
                    Button("New Key…") { model.perform(.make, nil) }
                    Button("Add Key…") { model.perform(.add, nil) }
                }
            } else {
                list
            }
        }
    }

    private var list: some View {
        List(selection: $model.selection) {
            ForEach(model.keys.keys) { KeyRow(key: $0).tag($0.id) }
            ForEach(model.keys.troubles) { trouble in
                KeyTroubleRow(trouble: trouble) { model.perform(.tryAgain, nil) }.tag(trouble.id)
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .contextMenu(forSelectionType: SigningKeyID.self) { ids in
            if let id = ids.first {
                item("Rename…", .rename, id)
                item("Export Public Key…", .exportPublicKey, id)
                item("Back Up…", .backUp, id)
                item("Copy Number", .copyNumber, id)
                Divider()
                item("Delete…", .delete, id)
            }
        }
    }

    private func item(_ title: String, _ action: SigningKeysAction, _ id: SigningKeyID) -> some View {
        Button(title) { model.perform(action, id) }.disabled(!model.can(action, id))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                button("Rename…", .rename, help: "Change what the key is called on this Mac")
                button("Export Public Key…", .exportPublicKey, help: "Save the half that checks codes, for whoever checks your badges")
                button("Back Up…", .backUp, help: "Save the whole key, locked with a password")
                Spacer()
                button("Delete…", .delete, help: "Delete the key from this Mac")
            }
            if model.keys.isTemporary {
                Text("These keys are kept only until DogTags quits.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func button(_ title: String, _ action: SigningKeysAction, help: String) -> some View {
        Button(title) { model.perform(action, model.selection) }.disabled(!model.can(action, model.selection)).help(help)
    }
}

private struct KeyRow: View {
    let key: SigningKey

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: key.canSign ? "signature" : "checkmark.seal").font(.title3).foregroundStyle(.secondary).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(key.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(key.id.description).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(key.canSign ? "Signs and checks" : "Only checks")
                Text("Made \(key.created.formatted(date: .abbreviated, time: .omitted))").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}

/// A key that's kept but couldn't be read.
private struct KeyTroubleRow: View {
    let trouble: KeyTrouble
    let tryAgain: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.title3).foregroundStyle(.orange).frame(width: 28).accessibilityLabel("Problem")
            VStack(alignment: .leading, spacing: 2) {
                Text(trouble.name.isEmpty ? "A key with no name" : trouble.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(trouble.id.description).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                Text(trouble.error.localizedDescription).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Try Again", action: tryAgain)
        }
        .padding(.vertical, 5)
    }
}
