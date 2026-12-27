import AppKit
import DogTagsKit
import SwiftUI

/// What's asked about certificates for passes, in sheets over whichever window needs one. Each returns once it's over.
struct PassCertificateSheets {
    let certificates: PassCertificates
    var panels = PassPanels.usual

    /// Shows the certificates in the Keychain, which is looked through now and not before, and has one chosen. Nil when it's canceled.
    @discardableResult
    func choose(on window: NSWindow) async -> PassCertificate? {
        let model = ChooseCertificateModel(certificates: certificates)
        await Self.sheet(on: window, title: "Choose a Certificate") { close in ChooseCertificateSheet(model: model, sheets: self, close: close) }
        return model.used
    }

    /// Adds one from a .p12 file, once its password is right and the person has said yes to keeping it. Nil when it's canceled.
    func add(on window: NSWindow) async -> PassCertificate? {
        guard let url = await panels.certificate(window) else { return nil }
        let file: Data
        do {
            // The file can be on a disk that's slow to answer.
            file = try await Task.detached { try PassCertificateFile.read(url) }.value
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "“\(url.lastPathComponent)” couldn’t be added."
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            await alert.beginSheetModal(for: window)
            return nil
        }
        let model = AddCertificateModel(certificates: certificates, file: file, name: url.lastPathComponent)
        await Self.sheet(on: window, title: "Add a Certificate") { close in AddCertificateSheet(model: model, close: close) }
        return model.added
    }

    /// How an organization gets a certificate from Apple.
    static func explain(on window: NSWindow) async {
        // As much of the window as there is, or the sheet's own height.
        let room = max(window.contentLayoutRect.height - 20, 380)
        await sheet(on: window, title: "Certificates for Wallet Passes") { close in CertificateHelpSheet(height: min(room, 600), close: close) }
    }

    private static func sheet<Content: View>(on window: NSWindow, title: String, @ViewBuilder content: (_ close: @escaping () -> Void) -> Content) async {
        await withCheckedContinuation { continuation in
            let sheet = PhotoSheet.present(on: window, title: title, cleanUp: { continuation.resume() }, content: content)
            // Nothing of a certificate or its password is kept for the next time the app opens.
            sheet.window.isRestorable = false
        }
    }
}

/// Who a certificate is for and how long it's good.
struct CertificateFacts: View {
    let certificate: PassCertificate

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(certificate.passType).lineLimit(1).truncationMode(.middle)
            Text(certificate.owner).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            HStack(spacing: 4) {
                if certificate.trouble() != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Problem") }
                Text(certificate.validity()).foregroundStyle(certificate.trouble() == nil ? .secondary : .primary)
            }
            .font(.callout)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Choosing one

@Observable
final class ChooseCertificateModel {
    let certificates: PassCertificates
    var selection: PassCertificate.ID?
    private(set) var used: PassCertificate?

    init(certificates: PassCertificates) { self.certificates = certificates }

    var selected: PassCertificate? { selection.flatMap(certificates.certificate) }
    var canUse: Bool { selected.map { $0.trouble() == nil } ?? false }

    func load() async {
        guard await certificates.load() else { return }
        // The one used last, or else the only one there's any use in.
        let good = certificates.certificates.filter { $0.trouble() == nil }
        if selected == nil { selection = certificates.chosen.flatMap { certificates.certificate($0.id) }?.id ?? (good.count == 1 ? good[0].id : nil) }
    }

    func use() {
        guard let selected, canUse else { return }
        certificates.choose(selected)
        used = selected
    }
}

struct ChooseCertificateSheet: View {
    @Bindable var model: ChooseCertificateModel
    let sheets: PassCertificateSheets
    let close: () -> Void
    @State private var window: NSWindow?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Choose a Certificate").font(.headline).accessibilityAddTraits(.isHeader)
                Text("Passes are signed with your organization’s own certificate from Apple, of the kind called a Pass Type ID certificate. This Mac remembers which; the badge doesn’t.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            list.frame(height: 168)
            if let trouble = model.selected?.trouble() { FieldNote(trouble, isProblem: true) }
            HStack {
                Button("Add from File…") { add() }.help("Adds a certificate from a .p12 file, with its password").disabled(model.certificates.phase != .ready)
                Button("How to Get One…") { if let window { Task { await PassCertificateSheets.explain(on: window) } } }
                Spacer()
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button("Use", action: use).keyboardShortcut(.defaultAction).disabled(!model.canUse)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 520)
        .background(WindowReader { window = $0 })
        .task { await model.load() }
    }

    @ViewBuilder private var list: some View {
        switch model.certificates.phase {
        case .notAsked, .loading:
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking in the Keychain…").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .refused(error):
            VStack(spacing: 10) {
                PhotoProblemText(message: error.localizedDescription)
                Button("Try Again") { Task { await model.load() } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready:
            if model.certificates.certificates.isEmpty {
                VStack(spacing: 6) {
                    Text("No certificates for passes").font(.headline)
                    Text("This Mac’s Keychain has none with its private key. Add one from its file, or see how to get one.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.certificates.certificates, selection: $model.selection) { CertificateFacts(certificate: $0).padding(.vertical, 3) }
                    .listStyle(.bordered(alternatesRowBackgrounds: true))
                    .contextMenu(forSelectionType: PassCertificate.ID.self) { _ in } primaryAction: { _ in use() }
            }
        }
    }

    private func use() {
        model.use()
        if model.used != nil { close() }
    }

    private func add() {
        guard let window else { return }
        Task { if let added = await sheets.add(on: window) { model.selection = added.id } }
    }
}

// MARK: - Adding one from a file

/// The certificate in a .p12 file, from its password to its place in the Keychain. The password is forgotten as soon as there's no more use for it.
@Observable
final class AddCertificateModel {
    let certificates: PassCertificates
    let name: String
    var password = ""
    /// What's in the file, once the password is right.
    private(set) var found: PassCertificate?
    private(set) var added: PassCertificate?
    private(set) var isBusy = false
    private(set) var problem: String?
    @ObservationIgnored private var file: Data

    init(certificates: PassCertificates, file: Data, name: String) {
        self.certificates = certificates
        self.file = file
        self.name = name
    }

    /// Whether it's in the Keychain already.
    var isHere: Bool { found.flatMap { certificates.certificate($0.id) } != nil }
    var canGoOn: Bool { !isBusy && (found.map { $0.trouble() == nil || isHere } ?? true) }

    /// Looks into the file, which keeps nothing of it.
    func look() async {
        await work {
            // Some files have no password at all, which is an empty one.
            self.found = try await self.certificates.look(in: self.file, password: self.password)
        }
    }

    /// Keeps it in the Keychain, now that somebody's said so.
    func keep() async {
        guard let found else { return }
        if isHere { return finish(with: found) }
        await work { self.finish(with: try await self.certificates.keep(self.file, password: self.password)) }
    }

    private func finish(with certificate: PassCertificate) {
        added = certificate
        forget()
    }

    func forget() {
        password = ""
        file = Data()
    }

    private func work(_ work: @escaping () async throws -> Void) async {
        guard !isBusy, added == nil else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            problem = nil
            try await work()
        } catch {
            problem = PassCertificates.problem(error).localizedDescription
        }
    }
}

struct AddCertificateSheet: View {
    @Bindable var model: AddCertificateModel
    let close: () -> Void
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add “\(model.name)”").font(.headline).lineLimit(2).truncationMode(.middle).accessibilityAddTraits(.isHeader)
            if let found = model.found {
                CertificateFacts(certificate: found)
                if model.isHere {
                    Text("This certificate is in the Keychain already.").fixedSize(horizontal: false, vertical: true)
                } else if let trouble = found.trouble() {
                    PhotoProblemText(message: trouble)
                } else {
                    Text(model.certificates.isTemporary ? "It’s kept until DogTags quits, with its private key."
                         : "Adding it puts everything in the file in your login Keychain: this certificate with its private key, and any others there are. They stay there until you take them out with Keychain Access. DogTags never deletes them, and never puts them in a badge.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Type the password that was given to the file when it was saved.").fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline) {
                    Text("Password:").accessibilityHidden(true)
                    SecureField("Password", text: $model.password).labelsHidden().accessibilityLabel("Password").textFieldStyle(.roundedBorder).focused($isTyping).disabled(model.isBusy)
                }
            }
            if let problem = model.problem { PhotoProblemText(message: problem) }
            HStack {
                if model.isBusy {
                    ProgressView().controlSize(.small)
                    Text(model.found == nil ? "Opening the file…" : "Adding it…").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction).disabled(model.isBusy)
                Button(model.found == nil ? "Open" : model.isHere ? "OK" : model.certificates.isTemporary ? "Add" : "Add to Keychain") { goOn() }
                    .keyboardShortcut(.defaultAction).disabled(!model.canGoOn)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 460)
        .onAppear { isTyping = true }
        .onDisappear { model.forget() }
    }

    private func goOn() {
        Task {
            if model.found == nil { await model.look() } else { await model.keep() }
            if let added = model.added {
                AccessibilityNotification.Announcement("\(added.passType) added").post()
                close()
            }
        }
    }
}

// MARK: - Getting one

/// The way to a certificate, in Apple's order. Nothing here opens by itself.
struct CertificateHelpSheet: View {
    let height: CGFloat
    let close: () -> Void

    private static let steps = [
        "Join the Apple Developer Program, as your organization. Apple charges for it every year.",
        "On Apple’s developer site, under Certificates, Identifiers & Profiles, add a Pass Type ID: a name for this kind of pass, like pass.org.example.badge.",
        "On this Mac, open Keychain Access. Choose Keychain Access ▸ Certificate Assistant ▸ Request a Certificate From a Certificate Authority, and save the request to disk. That makes the private key, which stays in this Mac’s Keychain.",
        "Back on the site, choose the Pass Type ID, create a certificate for it, and upload the request.",
        "Download the certificate and open it, so that Keychain Access keeps it beside its key.",
        "In DogTags, choose File ▸ Export Wallet Passes, and choose the certificate there.",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Certificates for Wallet Passes").font(.headline).accessibilityAddTraits(.isHeader).padding(EdgeInsets(top: 20, leading: 20, bottom: 12, trailing: 20))
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    paragraph("Apple Wallet takes only passes that are signed with a certificate Apple gave your organization. DogTags can’t give you one. This is how to get it:")
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(Self.steps.enumerated()), id: \.offset) { number, step in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("\(number + 1).").monospacedDigit().foregroundStyle(.secondary).frame(width: 18, alignment: .trailing)
                                paragraph(step)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    if let site = URL(string: "https://developer.apple.com/account") {
                        Link("developer.apple.com/account", destination: site).help("Opens Apple’s developer site in your browser")
                    }
                    paragraph(" In Keychain Access, select the certificate and its key, and export both as a .p12 file with a password. Add that file there. Whoever has it and the password can make passes in your name.", start: "On another Mac.")
                    paragraph(" A certificate is usually good for a year. Passes people have stay in their Wallets after that, but making more takes a new one. Get it for the same Pass Type ID: a pass with another doesn’t replace the one somebody has.", start: "When it runs out.")
                    paragraph(" Passes signed with a certificate that’s been revoked no longer work properly, including the ones people have already. DogTags can’t tell that one has been, because it asks nobody. Apple’s developer site can.", start: "When it’s revoked.")
                    paragraph("Apple may have changed its pages since this was written.").foregroundStyle(.secondary)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Spacer()
                Button("OK", action: close).keyboardShortcut(.defaultAction)
                    // Escape closes it too.
                    .background { Button("OK", action: close).keyboardShortcut(.cancelAction).focusable(false).opacity(0).accessibilityHidden(true) }
            }
            .padding(EdgeInsets(top: 12, leading: 20, bottom: 20, trailing: 20))
        }
        .frame(width: 520, height: height)
    }

    /// `start` is what it's about, in bold.
    private func paragraph(_ words: String, start: String = "") -> some View {
        (Text(verbatim: start).bold() + Text(verbatim: words)).fixedSize(horizontal: false, vertical: true)
    }
}
