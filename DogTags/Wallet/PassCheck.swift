#if DEBUG
import AppKit
import DogTagsKit
import Security

/// `-DTPassCheck YES` checks Wallet passes from end to end: certificates (in memory, and in a Keychain that's only a list), the picture of a pass, the
/// Wallet Pass sheet with keys and clicks, and Export Wallet Passes with every way it can end, into the app's temporary folder. It prints a line for
/// anything wrong, then `DTPassCheck: n of m checks, passed`, and exits 1 if any failed. `-DTPassOnly sheet,export` runs only some.
///
/// `-DTPassSnapshots all` pictures every state instead, light and dark, each PNG as base64 after `DTPassSnapshotsData name.png: `.
///
/// Passes are signed by a signer that's made up here, so no phone would take them. The Keychain is asked for nothing, and no panel opens.
enum PassCheck {
    typealias Support = SecurityCheckSupport
    private static let counter = Support.Counter("DTPassCheck")

    static func runIfRequested() {
        let defaults = UserDefaults.standard, checks = defaults.bool(forKey: "DTPassCheck"), pictures = defaults.string(forKey: "DTPassSnapshots")
        guard checks || pictures != nil else { return }
        // Asked for some other way than by a flag, it would be using the Keychain.
        guard KeyStores.isDebugLaunch else { return print("DTPassCheck: only with a flag") }
        _ = remembered
        // Nothing here may open a panel over somebody's work, whatever goes wrong.
        PassPanels.usual = PassPanels(logo: { _ in unasked() }, certificate: { _ in unasked() }, file: { _, _, _ in unasked() }, folder: { _, _ in unasked() })
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Task {
                if checks {
                    await counter.run([("certificates", checkCertificates), ("files", checkFiles), ("keychain", checkKeychain), ("people", checkPeople), ("face", checkFace), ("recipe", checkRecipe),
                                       ("signing", checkSigning), ("sheet", checkSheet), ("small", checkSmallWindow), ("choosing", checkChoosing), ("adding", checkAdding), ("asking", checkAsking),
                                       ("export", checkExport), ("problems", checkProblems), ("refusals", checkRefusals), ("stopping", checkStopping), ("many", checkMany), ("untouched", checkUntouched)],
                                      only: defaults.string(forKey: "DTPassOnly"))
                }
                if let pictures { await PassSnapshots.take(pictures) }
                fflush(stdout)
                exit(counter.failed == 0 ? 0 : 1)
            }
        }
    }

    /// The certificate somebody chose for themselves, before any of this.
    private static let remembered = UserDefaults.standard.dictionary(forKey: "WalletPassCertificate") as NSDictionary?
    private static var strayPanels = 0
    private static func unasked() -> URL? {
        strayPanels += 1
        return nil
    }

    private static func checkUntouched() async {
        check("the certificate that's remembered is as it was", UserDefaults.standard.dictionary(forKey: "WalletPassCertificate") as NSDictionary? == remembered)
        check("the real Keychain was never asked for anything", KeychainCalls.stoppedCount == 0, "\(KeychainCalls.stoppedCount) times")
        check("no panel was asked for that wasn't expected", strayPanels == 0, "\(strayPanels)")
    }

    static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") { counter.check(name, condition, detail()) }
    static func wait(_ seconds: Double = 30, until condition: () -> Bool) async -> Bool { await FieldsCheck.wait(seconds, until: condition) }
    static func caught(_ work: () async throws -> Void) async -> (any Error)? { await ChipsCheck.caught(work) }
    static func fields(in sheet: NSWindow?) -> [NSTextField] { ChipsCheck.fields(in: sheet) }
    /// Everything that's read out in a sheet. A list gives its rows by themselves.
    static func words(in sheet: NSWindow?) -> String {
        let rows = Support.views(NSTableView.self, in: sheet?.contentView).flatMap { list in (0..<list.numberOfRows).compactMap { list.rowView(atRow: $0, makeIfNecessary: false) } }
        return ([sheet?.contentView] + rows.flatMap(\.subviews)).map { ControlDriver.words(in: $0) }.joined(separator: "\n")
    }
    /// The same, once it's the same twice: a list's rows come a moment after it.
    static func settledWords(in sheet: NSWindow?) async -> String {
        var before = ""
        for _ in 0..<50 {
            let words = words(in: sheet)
            if words == before, !words.isEmpty { break }
            before = words
            try? await Task.sleep(for: .milliseconds(150))
        }
        return before
    }
    /// Chooses from the menu with this name, as `ControlDriver` does. Just after a change, a menu takes a moment to open again.
    static func choose(_ path: [String], from menu: String, in sheet: NSWindow?) async -> [String]? {
        for _ in 0..<10 {
            if let control = ControlDriver.control(menu, in: sheet?.contentView), let offered = await ControlDriver.choose(path, from: control) { return offered }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }
    static func has(_ control: String, in sheet: NSWindow?) -> Bool { ControlDriver.control(control, in: sheet?.contentView) != nil }
    @discardableResult static func press(_ name: String, in window: NSWindow?) async -> Bool { await ChipsCheck.press(name, in: window) }
    @discardableResult static func type(_ text: String, in sheet: NSWindow, field: Int) async -> Bool { await ChipsCheck.type(text, in: sheet, field: field) }

    // MARK: Made up

    /// Signs with nothing: whatever it's given comes back as a few words.
    nonisolated final class Signer: WalletSigning, @unchecked Sendable {
        let issuer: WalletIssuer
        private let state = Locked((count: 0, failure: (any Error)?.none, failsAfter: Int.max))

        init(_ issuer: WalletIssuer) { self.issuer = issuer }

        var count: Int { state.withLock { $0.count } }
        /// Has it fail from now on, or once it's signed this many more.
        func fail(_ error: (any Error)?, after count: Int = 0) { state.withLock { ($0.failure, $0.failsAfter) = (error, $0.count + count) } }

        func signature(for manifest: Data, on date: Date) throws -> Data {
            try state.withLock { state in
                if let failure = state.failure, state.count >= state.failsAfter { throw failure }
                state.count += 1
                return Data("made up".utf8)
            }
        }
    }

    static func certificate(_ type: String = "pass.org.example.badge", from: Double = -30, until: Double = 300, organization: String = "Riverside Community Center") -> PassCertificate {
        PassCertificate(id: UUID().uuidString, issuer: WalletIssuer(passType: type, team: "ABCDE12345"), organization: organization,
                        goodFrom: Date(timeIntervalSinceNow: from * 86_400), goodUntil: Date(timeIntervalSinceNow: until * 86_400))
    }

    /// Certificates in memory, the first of them chosen.
    static func certificates(_ all: [PassCertificate], chosen: Int? = 0, isTemporary: Bool = true) -> (certificates: PassCertificates, store: MemoryPassCertificateStore, signers: [Signer]) {
        let store = MemoryPassCertificateStore(isTemporary: isTemporary), signers = all.map { Signer($0.issuer) }
        for (certificate, signer) in zip(all, signers) { store.put(certificate, signer) }
        return (PassCertificates(store: store, chosen: chosen.map { all[$0] }, remember: { _ in }), store, signers)
    }

    static let people = [["Ana Silva", "Front Desk", "E-001", "2028-06-30"], ["Bo Chen", "Kitchen", "E-002", "2028-06-30"], ["Ana Silva", "Garden", "E-003", "2028-01-31"]]

    /// A badge with these people, a photo of the first, and a pass.
    static func design(_ people: [[String]] = people, _ change: (inout WalletPass, BadgeData) -> Void = { _, _ in }) -> BadgeDesign {
        var design = BadgeDesign.blank()
        let name = DataField(name: "Full Name"), team = DataField(name: "Department"), id = DataField(name: "ID Number"), until = DataField(name: "Expires", kind: .date), photo = DataField(name: "Photo", kind: .picture)
        design.data = BadgeData(fields: [name, team, id, until, photo], records: people.map { BadgeRecord(values: Dictionary(uniqueKeysWithValues: zip([name.id, team.id, id.id, until.id], $0))) })
        if !people.isEmpty { design.data.records[0].pictures[photo.id] = RecordPicture(asset: Self.photo.id, pixelWidth: 600, pixelHeight: 800) }
        design.front.background = .solid(RGBAColor(hex: "#1F6F78") ?? .white)
        design.front.layers = [Layer(name: "Organization", content: .text(TextContent(string: "Riverside Community Center", font: .bold.withSize(9), color: .white)), placement: Placement(x: 6, y: 4, width: 72, height: 5)),
                               Layer(name: "Name", content: .text(TextContent(string: "{Full Name}", font: .bold.withSize(16), color: .white)), placement: Placement(x: 6, y: 12, width: 60, height: 9)),
                               Layer(name: "Department", content: .text(TextContent(string: "{Department}", font: .bold.withSize(11), color: .white)), placement: Placement(x: 6, y: 24, width: 60, height: 7)),
                               Layer(name: "Code", content: .barcode(BarcodeContent(symbology: .qr, value: "{ID Number}")), placement: Placement(x: 62, y: 32, width: 18, height: 18))]
        var pass = WalletPass(organization: "Riverside Community Center", summary: "Staff badge", title: "Riverside", photoField: photo.id,
                              entries: [WalletEntry(place: .main, label: "Name", words: "{Full Name}"), WalletEntry(place: .below, label: "Department", words: "{Department}"),
                                        WalletEntry(place: .bottom, label: "Number", words: "{ID Number}"), WalletEntry(place: .bottom, label: "Good until", words: "{Expires}"),
                                        WalletEntry(place: .back, label: "Found this phone?", words: "Please hand it in at the front desk.")],
                              code: WalletCode(kind: .qr, words: "{ID Number}", showsWords: true), background: RGBAColor(hex: "#1F6F78") ?? .black, ink: .white, labelInk: RGBAColor(white: 0.85),
                              expiryField: until.id)
        change(&pass, design.data)
        design.pass = pass
        return design
    }

    static let photo: (id: AssetID, data: Data) = {
        let data = SyntheticPerson.jpeg(SyntheticPerson.picture(width: 600, height: 800))
        return (AssetStore.id(for: data, fileExtension: "jpg"), data)
    }()

    static func assets() -> AssetStore {
        var assets = AssetStore()
        _ = assets.add(photo.data, fileExtension: "jpg")
        return assets
    }

    /// The same in a window.
    static func bench(_ design: BadgeDesign = design()) -> FieldsCheck.Bench {
        let bench = FieldsCheck.Bench(design)
        _ = bench.controller.addAsset(photo.data, fileExtension: "jpg")
        bench.undo.removeAllActions()
        return bench
    }

    /// Everybody but the first has no photo, which is a problem of its own.
    static func withoutPhotos(_ people: [[String]] = people, _ change: (inout WalletPass, BadgeData) -> Void = { _, _ in }) -> BadgeDesign {
        design(people) { pass, data in
            pass.photoField = nil
            change(&pass, data)
        }
    }

    // MARK: Certificates

    private static func checkCertificates() async {
        let good = certificate(), old = certificate("pass.org.example.old", until: -2), new = certificate("pass.org.example.new", from: 5), long = certificate("pass.org.example.long", until: 900)
        check("a good one says how long it's good", good.trouble() == nil && good.validity().hasPrefix("Good until ") && good.owner == "Riverside Community Center, team ABCDE12345", good.owner)
        check("one that has run out says when", old.trouble()?.contains("It ran out on") == true && old.validity().hasPrefix("Ran out on "))
        check("so does one that isn't good yet", new.trouble()?.contains("clock") == true && new.validity().hasPrefix("Not good until "))
        check("one from nobody in particular still has its team", certificate(organization: "").owner == "Team ABCDE12345")
        check("a name with tricks in it is shown without them", !certificate("pass.org\u{202E}.example").passType.contains("\u{202E}"))
        let (certificates, store, signers) = certificates([old, new, good, long], chosen: 2)
        check("nobody looks for certificates until they're asked for", certificates.phase == .notAsked && store.readCount == 0 && certificates.chosen == good && certificates.certificates.isEmpty)
        let first = await certificates.load()
        check("the good ones come first, the longest at the top", first && certificates.certificates.map(\.id) == [long, good, new, old].map(\.id), "\(certificates.certificates.map(\.issuer.passType))")
        store.take(long.id)
        await certificates.load()
        check("they're looked at anew each time", certificates.certificates.count == 3 && store.readCount == 2)
        let signer = try? await certificates.signer(for: good)
        check("signing is tried out before it's needed", signer?.issuer == good.issuer && signers[2].count == 1)
        signers[2].fail(WalletPassError.refused)
        check("so a refusal comes then", await caught { _ = try await certificates.signer(for: good) } as? WalletPassError == .refused)
        check("one that's gone says so", await caught { _ = try await certificates.signer(for: long) } as? PassCertificateError == .gone)
        store.refuse(.keychain(.locked))
        let refused = await certificates.load()
        check("a Keychain that's locked is said to be", !refused && certificates.phase == .refused(.keychain(.locked)))
        store.refuse(nil)
        check("and can be tried again", await certificates.load() && certificates.phase == .ready)
        let kept = PassCertificateChoice.certificate(from: PassCertificateChoice.preference(of: good))
        check("what's remembered is what's public in it", kept == good && PassCertificateChoice.preference(of: good).count == 6)
        check("a preference that makes no sense is none", PassCertificateChoice.certificate(from: ["id": 5]) == nil && PassCertificateChoice.certificate(from: [:]) == nil)
        PassCertificateChoice.certificate = good
        check("a check chooses nothing for anybody", PassCertificateChoice.certificate == nil)
        for error: PassCertificateError in [.keychain(.locked), .keychain(.denied), .keychain(.damaged), .keychain(.other(-50)), .wrongPassword, .unreadable, .tooLarge, .noPrivateKey, .notForPasses("x"), .notForPasses(""), .gone] {
            check("\(error) is put in words", error.localizedDescription.hasSuffix(".") || error.localizedDescription.hasSuffix(")"), error.localizedDescription)
        }
    }

    /// `.p12` files, which are only looked at.
    private static func checkFiles() async {
        typealias Fixtures = PassCheckFixtures
        /// Why a file can't be used; nil when it can.
        func trouble(_ file: Data, _ password: String) -> PassCertificateError? {
            switch Result(catching: { try PassCertificateFile.look(in: file, password: password) }) {
            case .success: nil
            case let .failure(error): error as? PassCertificateError
            }
        }
        let found = try? PassCertificateFile.look(in: Fixtures.pass, password: Fixtures.password)
        check("a file with a certificate for passes is read", found?.issuer == WalletIssuer(passType: "pass.org.example.fixture", team: "FIXTURE123") && found?.organization == "Riverside Community Center" && found?.trouble() == nil,
              "\(String(describing: found)) \(String(describing: trouble(Fixtures.pass, Fixtures.password)))")
        check("the wrong password is said to be", trouble(Fixtures.pass, "no") == .wrongPassword && trouble(Fixtures.pass, "") == .wrongPassword, "\(String(describing: trouble(Fixtures.pass, "no")))")
        let other = trouble(Fixtures.other, Fixtures.password)
        check("a certificate for something else is named", { if case let .notForPasses(name) = other { name.contains("Fixture Developer") } else { false } }(), "\(String(describing: other))")
        check("one without its key is no use", trouble(Fixtures.withoutKey, Fixtures.password) == .noPrivateKey, "\(String(describing: trouble(Fixtures.withoutKey, Fixtures.password)))")
        check("something else isn't a certificate", trouble(Data("hello".utf8), "x") == .unreadable && trouble(Data(), "x") == .unreadable, "\(String(describing: trouble(Data("hello".utf8), "x")))")
        let two = try? PassCertificateFile.look(in: Fixtures.two, password: Fixtures.password)
        check("of two in one file, it takes the one that hasn't run out", two?.id == found?.id && two?.trouble() == nil, "\(String(describing: two))")
        // Every way a file can be cut short or damaged.
        var isCaught = true
        for length in stride(from: 1, to: Fixtures.pass.count, by: 61) { if trouble(Fixtures.pass.prefix(length), Fixtures.password) == nil { isCaught = false } }
        for place in stride(from: 0, to: Fixtures.pass.count, by: 37) {
            var file = Fixtures.pass
            file[file.startIndex + place] ^= 0xFF
            _ = trouble(file, Fixtures.password)
        }
        check("a damaged one is never taken, and stops nothing", isCaught)
        let folder = Support.folder("DTPassCheckFiles"), file = folder.appendingPathComponent("Fixture that opens nothing.p12"), large = folder.appendingPathComponent("Large.p12"), empty = folder.appendingPathComponent("Empty.p12")
        try? Fixtures.pass.write(to: file)
        try? Data(count: PassCertificateFile.largest + 1).write(to: large)
        try? Data().write(to: empty)
        check("a file's read from disk", (try? PassCertificateFile.read(file)) == Fixtures.pass)
        check("not one that's far too large", await caught { _ = try PassCertificateFile.read(large) } as? PassCertificateError == .tooLarge)
        for url in [empty, folder, folder.appendingPathComponent("No.p12")] {
            check("nor an empty one, a folder or one that isn't there", await caught { _ = try PassCertificateFile.read(url) } as? PassCertificateError == .unreadable, url.lastPathComponent)
        }
        try? FileManager.default.removeItem(at: folder)
    }

    /// The Keychain's store, with a Keychain that's only a list.
    private static func checkKeychain() async {
        nonisolated final class Invented: @unchecked Sendable {
            let state = Locked((queries: [[String: Any]](), items: [Any](), status: errSecSuccess, added: 0, addStatus: errSecSuccess))
            var calls: PassKeychainCalls {
                PassKeychainCalls(copy: { query, result in
                    self.state.withLock { state in
                        state.queries.append(query as! [String: Any])
                        guard state.status == errSecSuccess else { return state.status }
                        guard !state.items.isEmpty else { return errSecItemNotFound }
                        result = state.items as CFArray
                        return errSecSuccess
                    }
                }, add: { _, _ in
                    self.state.withLock { state in
                        state.added += 1
                        return state.addStatus
                    }
                })
            }
        }
        let keychain = Invented(), store = KeychainPassCertificateStore(calls: keychain.calls)
        check("an empty Keychain has no certificates", (try? store.certificates())?.isEmpty == true && !store.isTemporary)
        let query = keychain.state.withLock { $0.queries.first } ?? [:]
        check("it's asked for certificates with keys, and nothing else", query[kSecClass as String] as? String == kSecClassIdentity as String && query[kSecReturnData as String] == nil && query.count == 3, "\(query.keys)")
        for (status, error) in [(errSecInteractionNotAllowed, PassCertificateError.keychain(.locked)), (errSecNotAvailable, .keychain(KeyStoreError(errSecNotAvailable)))] {
            keychain.state.withLock { $0.status = status }
            check("a Keychain that answers \(status) isn't an empty one", await caught { _ = try store.certificates() } as? PassCertificateError == error)
        }
        keychain.state.withLock { ($0.status, $0.items) = (errSecSuccess, ["not a certificate" as NSString, 5 as NSNumber]) }
        check("what isn't a certificate is passed over", (try? store.certificates())?.isEmpty == true)
        check("one that isn't there signs nothing", { do { return try store.signer(for: "x") == nil } catch { return false } }())
        let file = PassCheckFixtures.pass, password = PassCheckFixtures.password
        let before = keychain.state.withLock { $0.queries.count }
        check("looking into a file asks the Keychain nothing", (try? store.look(in: file, password: password)) != nil && keychain.state.withLock { $0.queries.count } == before && keychain.state.withLock { $0.added } == 0)
        check("a wrong password never gets there", await caught { _ = try store.keep(file, password: "no") } as? PassCertificateError == .wrongPassword && keychain.state.withLock { $0.added } == 0)
        check("nor a certificate for something else", await caught { _ = try store.keep(PassCheckFixtures.other, password: password) } != nil && keychain.state.withLock { $0.added } == 0)
        check("one that's added and can't be found again says so", await caught { _ = try store.keep(file, password: password) } as? PassCertificateError == .gone && keychain.state.withLock { $0.added } == 1)
        if #available(macOS 15.0, *) {
            let identities = (try? PassCertificateFile.identities(in: file, password: password)) ?? [], others = (try? PassCertificateFile.identities(in: PassCheckFixtures.other, password: password)) ?? []
            keychain.state.withLock { $0.items = identities + others + identities }
            let found = try? store.certificates()
            check("only certificates for passes are listed, each once", found?.map(\.issuer.passType) == ["pass.org.example.fixture"], "\(String(describing: found))")
            check("one that's added is found there", (try? store.keep(file, password: password))?.id == found?.first?.id)
            keychain.state.withLock { $0.addStatus = errSecDuplicateItem }
            check("one that's there already is no trouble", (try? store.keep(file, password: password)) != nil)
            keychain.state.withLock { $0.addStatus = errSecUserCanceled }
            check("a no from the person is one", { do { _ = try store.keep(file, password: password); return false } catch { return error is PassCertificateError } }())
        }
    }

    // MARK: People

    private static func checkPeople() async {
        let design = design([["Ana Silva", "Front Desk", "E-001", "2028-06-30"], ["Bo Chen", "", "E-002", "2028-06-30"], ["Cy Diaz", "Garden", "", "2028-06-30"], ["Di Evans", "Garden", "E-004", ""]])
        let run = BadgeRun(design: design, assets: assets()), people = PassPeople(run), records = design.data.records
        let ana = people.pass(for: records[0])
        check("a pass has the person's own details", ana.entries.map(\.words).prefix(3) == ["Ana Silva", "Front Desk", "E-001"] && ana.code?.words == "E-001", "\(ana.entries.map(\.words))")
        check("somebody with everything has no problem", people.trouble(for: records[0]) == nil, "\(String(describing: people.trouble(for: records[0])?.messages))")
        check("a line that's empty for somebody is left off", people.pass(for: records[1]).layout[.below].isEmpty)
        check("no photo is a problem, but not a pass that can't be made", people.trouble(for: records[1])?.keepsPassFromBeingMade == false)
        check("an empty code is one that can't", people.trouble(for: records[2])?.keepsPassFromBeingMade == true)
        check("so is no date to run out on", people.trouble(for: records[3])?.keepsPassFromBeingMade == true)
        let progress = WorkProgress(total: 4), all = (try? await people.troubles(of: records, progress: progress)) ?? []
        check("everybody's looked at, in order", all.map(\.id) == records.dropFirst().map(\.id) && progress.done == 4)
        check("the report starts with the worst", PassReport(all, of: 4).words?.hasPrefix("2 of these 4 passes can’t be made. Cy Diaz") == true, PassReport(all, of: 4).words ?? "nil")
        check("it's silent when all is well", PassReport([], of: 4).words == nil)
        check("one is one", PassReport([all[0]], of: 4).heading == "1 of these 4 passes isn’t as it was meant." && PassReport([all[0]], of: 1).heading == "This pass isn’t as it was meant." && PassReport([all[1]], of: 1).heading == "This pass can’t be made.",
              PassReport([all[0]], of: 4).heading ?? "")
        let work = Task { try await people.troubles(of: Array(repeating: records[0], count: 200_000), progress: WorkProgress(total: 200_000)) }
        work.cancel()
        check("it stops when it's told to", await caught { _ = try await work.value } is CancellationError)
        // The names of the files.
        let exporter = PassExporter(run: BadgeRun(design: Self.design(), assets: assets()), records: Self.design().data.records, signer: PassSigner(Signer(certificate().issuer)))
        check("files are named after people, no two the same", exporter.files == ["Ana Silva.pkpass", "Bo Chen.pkpass", "Ana Silva 2.pkpass"] || exporter.files.isEmpty, "\(exporter.files)")
        let own = BadgeRun(design: Self.design(), assets: assets()), named = PassExporter(run: own, records: own.records(.all), signer: PassSigner(Signer(certificate().issuer)))
        check("even two with one name", named.files == ["Ana Silva.pkpass", "Bo Chen.pkpass", "Ana Silva 2.pkpass"], "\(named.files)")
    }

    // MARK: The picture

    private static func checkFace() async {
        let design = design(), people = PassPeople(BadgeRun(design: design, assets: assets())), face = PassFace(people.pass(for: design.data.records[0]))
        check("the picture has what the pass has", face.lines[.main]?.map(\.words) == ["Ana Silva"] && face.lines[.bottom]?.count == 2 && face.symbol != nil && face.title == "Riverside")
        let front = face.spoken(for: "Ana Silva", showsBack: false), back = face.spoken(for: "Ana Silva", showsBack: true)
        check("and is read out", front.hasPrefix("Picture of the front of Ana Silva’s pass. Riverside. Name: Ana Silva. Department: Front Desk") && front.hasSuffix("QR Code with E-001 under it"), front)
        check("its back too", back == "Picture of the back of Ana Silva’s pass. Found this phone?: Please hand it in at the front desk.", back)
        check("or that there's nothing there", PassFace(WalletPass()).spoken(for: nil, showsBack: true) == "Picture of the back of an example of the pass. Nothing on the back")
        var pass = design.pass!
        pass.code = WalletCode(kind: .code128, words: "日本")
        check("a code that can't be made has no picture", PassFace(pass).symbol == nil && PassFace(pass).spoken(for: nil, showsBack: false).contains("can’t be made"))
        for kind in WalletCode.Kind.allCases {
            pass.code = WalletCode(kind: kind, words: "E-001")
            check("a \(kind.title) is drawn", PassFace(pass).symbol.map { $0.columns > 0 && $0.rows > 0 } == true)
        }
        pass.entries = (0..<300).map { WalletEntry(place: WalletEntry.Place.allCases[$0 % 5], label: String(repeating: "L", count: 5_000), words: String(repeating: "W", count: 50_000)) }
        let crowded = PassFace(pass)
        check("a crowd of long lines is cut to what's any use to draw", crowded.lines[.corner]?.count == 3 && crowded.lines[.main]?.count == 1 && (crowded.lines[.back] ?? []).allSatisfy { $0.words.count <= 1_000 && $0.label.count <= 200 })
    }

    // MARK: The sheet's model

    private static func checkRecipe() async {
        var plain = design()
        plain.pass = nil
        let new = WalletPassSheetModel(design: plain, shown: nil, assets: assets())
        check("a badge with no pass starts from what's on the card", new.original == nil && new.pass.organization == "Riverside Community Center" && new.entries.first?.words == "{Full Name}" && new.pass.code?.words == "{ID Number}", "\(new.pass)")
        check("for the first person, by name", new.personName == "Ana Silva" && new.shownPass.entries.first?.words == "Ana Silva" && new.actionName == "Set Up Wallet Pass")
        let design = design(), model = WalletPassSheetModel(design: design, shown: design.data.records[1], assets: assets())
        check("one that has a pass keeps it", model.pass == model.original && model.result == model.original && model.actionName == "Change Wallet Pass")
        let bo = WalletPassSheetModel(design: design, shown: design.data.records[1], assets: assets())
        check("the person on the card is who it's for", bo.personName == "Bo Chen" && bo.face.lines[.main]?.first?.words == "Bo Chen" && bo.photoKey == nil && bo.photoNote?.contains("has no photo") == true, bo.photoNote ?? "nil")

        model.pass.organization = String(repeating: "a", count: 100_000)
        check("a book pasted in is cut short", model.pass.organization.count == WalletPassSheetModel.longest.short)
        let first = model.entries[0].id
        model.change(first) { $0.words = String(repeating: "b", count: 100_000) }
        check("so is one in a line", model.entry(first)?.words.count == WalletPassSheetModel.longest.line)
        model.change(first) { $0.words = "{Badge}" }
        check("a field that isn't there is named", model.problems(of: model.entry(first)!) == ["There’s no field called “Badge”."])
        model.change(first) { $0.words = "{Photo}" }
        check("a picture isn't words", model.problems(of: model.entry(first)!).first?.contains("is a picture") == true)
        model.change(first) { $0.words = "{Full Name}" }
        check("and what's right has no problem", model.problems(of: model.entry(first)!).isEmpty)

        // A card that says what somebody is, and not whose badge it is.
        var nameless = plain
        nameless.front.layers[0].content = .text(TextContent(string: "CONTRACTOR", font: .bold.withSize(9), color: .white))
        let unsaid = WalletPassSheetModel(design: nameless, shown: nil, assets: assets())
        await unsaid.check()
        check("a badge that doesn't say whose it is asks for the name", unsaid.pass.organization.isEmpty && unsaid.report?.impossible == 3 && unsaid.report?.words?.contains("doesn’t say who gives it out") == true, unsaid.report?.words ?? "nil")

        // Lines.
        let bottom = model.entries.filter { $0.place == .bottom }
        check("lines move among those in their place", !model.canMove(bottom[0].id, by: -1) && model.canMove(bottom[0].id, by: 1))
        model.move(bottom[0].id, by: 1)
        check("and no further", model.entries.filter { $0.place == .bottom }.map(\.id) == [bottom[1].id, bottom[0].id] && !model.canMove(bottom[0].id, by: 1))
        let count = model.pass.entries.count
        for number in 0..<3 {
            model.addEntry()
            model.change(model.pass.entries.last!.id) { $0.words = "Line \(number)" }
        }
        check("new lines go where there's room, and then on the back", model.pass.entries.dropFirst(count).map(\.place) == [.below, .back, .back], "\(model.pass.entries.dropFirst(count).map(\.place))")
        let extra = model.pass.entries.last!.id
        model.change(extra) { $0.place = .main }
        check("one there's no room for says so", model.problems(of: model.entry(extra)!).first?.contains("no room") == true)
        model.removeEntry(extra)
        check("a line can go", model.entry(extra) == nil)
        for _ in 0..<100 { model.addEntry() }
        check("there's an end to them", model.pass.entries.count == WalletPassSheetModel.mostEntries)
        check("empty ones aren't kept", model.result.entries.count == count + 2)

        // A line that's empty for one person leaves its room to another, and theirs has none for it.
        let roomy = WalletPassSheetModel(design: withoutPhotos([["Ana Silva", "", "E-001", "2028-06-30"], ["Bo Chen", "Kitchen", "E-002", "2028-06-30"]]) { pass, _ in
            pass.entries += [WalletEntry(place: .bottom, label: "Site", words: "North"), WalletEntry(place: .bottom, label: "Floor", words: "Second")]
        }, shown: nil, assets: assets())
        await roomy.check()
        let floor = roomy.pass.entries.last!
        check("a line that others have no room for says so", roomy.shownPass.layout.left.isEmpty && roomy.problems(of: floor).first?.contains("no room for this on Bo Chen’s pass") == true, "\(roomy.problems(of: floor))")
        roomy.change(floor.id) { $0.place = .back }
        check("until it's put where there's room", roomy.problems(of: roomy.entry(floor.id)!).isEmpty)

        // The code.
        model.codeKind = nil
        check("the code can go", model.pass.code == nil && model.codeProblems.isEmpty && !model.offersSigning)
        model.codeKind = .aztec
        check("and come back as it was, of another kind", model.pass.code == WalletCode(kind: .aztec, words: "{ID Number}", showsWords: true))
        model.pass.code?.words = "  "
        check("an empty one is no code", model.result.code == nil && model.codeProblems == ["There’s nothing in the code yet."])
        model.pass.code = WalletCode(kind: .code128, words: "日本")
        check("one that can't hold its words says why", model.codeProblems.first?.hasPrefix("Bo Chen") == true || model.codeProblems.first?.hasPrefix("Ana Silva") == true, "\(model.codeProblems)")
        model.pass.code = WalletCode(words: "{Badge}")
        check("a field that isn't there is named in it too", model.codeProblems == ["There’s no field called “Badge”."])

        // The day it runs out, and colors.
        var undated = design
        undated.data.records[0].values[undated.pass!.expiryField!] = nil
        check("no date is said to keep the pass from being made", WalletPassSheetModel(design: undated, shown: nil, assets: assets()).expiryProblem?.contains("can’t be made") == true)
        undated.data.records[0].values[undated.pass!.expiryField!] = "2020-01-01"
        check("a day that's past is noticed", WalletPassSheetModel(design: undated, shown: nil, assets: assets()).expiryProblem?.contains("ran out") == true)
        undated.pass!.expiryField = UUID()
        let lost = WalletPassSheetModel(design: undated, shown: nil, assets: assets())
        check("a date field that's gone isn't let go of without a word", lost.lostDayField != nil && lost.expiryProblem?.contains("isn’t a field") == true && lost.result.expiryField == undated.pass!.expiryField)
        await lost.check()
        check("and nobody's pass can be made then", lost.report?.impossible == 3 && lost.expiryProblem?.contains("No pass can be made") == true && lost.expiryNote == nil, lost.report?.words ?? "nil")
        lost.pass.expiryField = nil
        await lost.check()
        check("until it's said that it doesn't run out, which is forever", lost.expiryProblem == nil && lost.expiryNote?.contains("good forever") == true && lost.report?.impossible == 0, "\(lost.expiryNote ?? "nil"), \(lost.report?.words ?? "nil")")
        let removed = design.removingField(design.pass!.expiryField!)
        check("the same when its field is taken out of the badge", WalletPassSheetModel(design: removed, shown: nil, assets: assets()).lostDayField == design.pass!.expiryField)
        var pictured = design
        if let index = pictured.data.fields.firstIndex(where: { $0.id == design.pass!.expiryField }) { pictured.data.fields[index].kind = .picture }
        check("and when it's for pictures now", WalletPassSheetModel(design: pictured, shown: nil, assets: assets()).expiryProblem?.contains("isn’t for dates any more. No pass can be made") == true)

        // Letters that not every scanner takes for what they are.
        let polish = WalletPassSheetModel(design: Self.design([["José Ruiz", "Garden", "E-1", "2028-06-30"], ["Bo Łódzki", "Garden", "E-2", "2028-06-30"]]) { pass, _ in pass.code = WalletCode(kind: .pdf417, words: "{Full Name}") }, shown: nil, assets: assets())
        await polish.check()
        check("a code that scanners may misread is noticed, and is no problem", polish.codeNote == "Bo Łódzki’s code has letters that some scanners misread in this kind. A QR Code is safer." && polish.codeProblems.isEmpty && polish.report?.impossible == 0, "\(polish.codeNote ?? "nil"), \(polish.codeProblems)")
        polish.codeKind = .qr
        check("a QR code isn't one", polish.codeNote == nil)
        polish.codeKind = .aztec
        polish.pass.code?.words = "{ID Number} é"
        await polish.check()
        check("nor are the letters of Western Europe", polish.codeNote == nil)
        check("words on several lines are on one in the picture", PassFace.oneLine("North Hall\r\n Second Floor\u{0B}") == "North Hall Second Floor")
        model.pass.background = .white
        check("white on white is noticed", model.colorProblem?.contains("hard to read") == true)
        (model.pass.ink, model.pass.labelInk) = (.black, .black)
        check("and black on white isn't", model.colorProblem == nil)

        // The logo.
        let folder = Support.folder("DTPassCheckLogo"), picture = folder.appendingPathComponent("Logo.png"), text = folder.appendingPathComponent("Logo.txt")
        let image = NSBitmapImageRep(cgImage: SyntheticPerson.picture(width: 3000, height: 1000)).representation(using: .png, properties: [:]) ?? Data()
        try? image.write(to: picture)
        try? Data("hello".utf8).write(to: text)
        model.useLogo(from: text)
        check("something else can't be the logo", model.logoProblem != nil && model.pass.logo == nil)
        model.useLogo(from: picture)
        check("a picture can, and no larger than there's use for", model.logoProblem == nil && model.pass.logo != nil && model.newLogo.flatMap { NSBitmapImageRep(data: $0) }?.pixelsWide == LogoPicture.longEdge, model.logoProblem ?? "")
        await model.readLogo(model.pass.logo)
        check("and it's shown", model.logo?.image.width == LogoPicture.longEdge)
        model.useLogo(nil)
        check("it can go, and isn't kept then", model.pass.logo == nil && model.newLogo == nil)
        let page = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 200, height: 50)
        if let pdf = CGContext(consumer: CGDataConsumer(data: page)!, mediaBox: &box, nil) {
            pdf.beginPDFPage(nil)
            pdf.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            pdf.fill(box)
            pdf.endPDFPage()
            pdf.closePDF()
        }
        let drawn = LogoPicture(page as Data, fileExtension: "pdf").flatMap { NSBitmapImageRep(data: $0.png) }
        check("a page of a PDF is made a picture", drawn?.pixelsWide == LogoPicture.longEdge && drawn?.pixelsHigh == LogoPicture.longEdge / 4 && (drawn?.colorAt(x: 480, y: 120)?.redComponent ?? 0) > 0.9, "\(String(describing: drawn))")
        try? FileManager.default.removeItem(at: folder)
        await model.check()
        check("everybody's looked at", model.report?.count == 3)
        let empty = WalletPassSheetModel(design: Self.design([]), shown: nil, assets: AssetStore())
        await empty.check()
        check("with nobody in the badge there's an example", empty.personName == nil && empty.report == nil && empty.face.lines[.main]?.isEmpty == false && empty.photoNote == nil)
    }

    /// A pass whose code is signed as the card's is.
    private static func checkSigning() async {
        let keys = SigningKeys.shared
        await keys.load()
        guard keys.isTemporary, let key = try? await keys.makeKey(named: "Front Desk") else { return check("a key can be made in memory", false) }
        var design = design()
        design.front.layers[3].barcode?.signing = CodeSigning(key: key.id, keyName: key.name)
        let model = WalletPassSheetModel(design: design, shown: nil, assets: assets())
        check("a pass can have its code signed as the card's is", model.offersSigning && !model.isSigned && model.signerName == "Front Desk")
        let plain = model.face.symbol
        model.isSigned = true
        check("which makes another code", model.isSigned && model.codeProblems.isEmpty && model.face.symbol != nil && model.face.symbol?.columns != plain?.columns, "\(model.codeProblems)")
        design.pass = model.result
        let people = PassPeople(BadgeRun(design: design, assets: assets()))
        check("nobody's pass has a problem with it", people.trouble(for: design.data.records[0]) == nil)
        model.codeKind = .code128
        check("a kind with no room for a signature says so", model.offersSigning && model.codeProblems.first?.contains("can’t be signed") == true, "\(model.codeProblems)")
        model.isSigned = false
        check("and can still be set not to be signed", model.codeProblems.isEmpty && !model.offersSigning)
        try? await keys.delete(key.id)
        check("without the key, no pass can be made", await wait(5) { people.trouble(for: design.data.records[0])?.keepsPassFromBeingMade == true })
        check("which the sheet says", WalletPassSheetModel(design: design, shown: nil, assets: assets()).codeProblems.first?.contains("no pass can be made") == true)
        check("a badge with no signed code offers none", !WalletPassSheetModel(design: Self.design(), shown: nil, assets: assets()).offersSigning)
    }
}
#endif
