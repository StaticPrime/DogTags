import DogTagsKit
import Foundation

/// The printers DogTags drives itself, as its screens use them.
protocol DirectPrinterFinding: AnyObject {
    var printers: [DirectPrinter] { get }
    var isLooking: Bool { get }
    var looksOnNetwork: Bool { get set }
    /// Why the network can't be looked at, in plain words; nil while nothing's wrong with that.
    var networkTrouble: String? { get }
    func look()
    func stop()
    func add(address: String, model: PrinterModel, of maker: PrinterMaker) throws -> DirectPrinter
    func remove(_ printer: DirectPrinter)
    func connect(to printer: DirectPrinter) async throws -> any DirectConnection
}

extension DirectPrinters: DirectPrinterFinding {}

/// What's remembered of printers from one print to the next, even once DogTags has been closed: which ones they are, and nothing of anybody's
/// card.
enum DirectMemory {
    /// A copy of DogTags that runs a check keeps it only until it quits, unless the check has preferences of its own.
    private static var unsaved: [String: Data] = [:]
    private static var isSaved: Bool { !KeyStores.isDebugLaunch || PrinterRegistry.shared.store !== UserDefaults.standard }

    static func read<Value: Decodable>(_ key: String) -> Value? {
        (isSaved ? PrinterRegistry.shared.store.data(forKey: key) : unsaved[key]).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    static func keep(_ value: some Encodable, as key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        if isSaved { PrinterRegistry.shared.store.set(data, forKey: key) } else { unsaved[key] = data }
    }
}

/// What a printer said of itself, or why it said nothing.
enum DirectHearing: Equatable, Sendable {
    case said(DirectStatus)
    /// It can only be sent to: nothing it says comes back this way, or there's nothing its driver could ask it.
    case onlySends
    /// It couldn't be reached, with what to do about it.
    case unreached(String)
}

/// The way to the printers DogTags drives itself: finding them, their drivers, and asking them how they are. Only one thing talks to a
/// printer at a time.
enum DirectReach {
    #if DEBUG
    /// What checks find in place of any real printer, and what they print with.
    static var standIn: (any DirectPrinterFinding)?
    static var driverStandIn: ((PrinterProfile) -> (any DirectDriver)?)?
    static var catalogStandIn: PrinterCatalog?
    #endif

    /// In a copy of DogTags that runs a check (`-DT…`), the shared one finds nothing, and reaches nothing but this Mac's own ports.
    static var finder: any DirectPrinterFinding {
        #if DEBUG
        if let standIn { return standIn }
        #endif
        return DirectPrinters.shared
    }

    static func driver(for profile: PrinterProfile) -> (any DirectDriver)? {
        #if DEBUG
        if let driverStandIn { return driverStandIn(profile) }
        #endif
        return profile.directDriver
    }

    /// The printers DogTags knows, for the ones it drives itself.
    static var catalog: PrinterCatalog {
        #if DEBUG
        if let catalogStandIn { return catalogStandIn }
        #endif
        return .standard
    }

    // MARK: One at a time

    /// The printers being printed to, by id.
    private static var printing: Set<String> = []
    /// The printers being asked how they are, by id.
    private static var asking: [String: Task<DirectHearing, Never>] = [:]

    static func isPrinting(to printer: DirectPrinter) -> Bool { printing.contains(printer.id) }

    /// Keeps a printer for a print, once it's done answering; false when another print has it.
    static func take(_ printer: DirectPrinter) async -> Bool {
        guard printing.insert(printer.id).inserted else { return false }
        if let asked = asking[printer.id] {
            asked.cancel()
            _ = await within(.seconds(10)) { await asked.value }
        }
        return true
    }

    static func giveBack(_ printer: DirectPrinter) {
        printing.remove(printer.id)
        writing[printer.id] = nil
    }

    // MARK: Stripes on a printer that keeps them

    /// The prints under way that write stripes on a printer that keeps an earlier card's tracks, by its id: which printer, and which tracks.
    private static var writing: [String: (printer: DirectPrinter, tracks: Set<StripeTrack>)] = [:]
    /// How many of them there have been.
    private(set) static var stripePrints = 0

    /// Notes that a print that has taken a printer is about to write these tracks on every card. False when another writes others on what may
    /// be the same printer, found another way: their cards would come one after another, and a track of one print's on a card of the other's.
    static func startWriting(_ tracks: Set<StripeTrack>, to printer: DirectPrinter, among printers: [DirectPrinter]) -> Bool {
        guard !tracks.isEmpty else { return true }
        let others = others(than: printer, among: printers)
        guard !writing.values.contains(where: { $0.tracks != tracks && !others.contains($0.printer.id) && model(of: $0.printer) == model(of: printer) }) else { return false }
        writing[printer.id] = (printer, tracks)
        stripePrints += 1
        return true
    }

    // MARK: A card left inside

    /// The printers a print left off in the middle of a card with. A card can still be in one, and the next would print on it, whether or not
    /// DogTags was closed meanwhile.
    private static var left: LeftCards {
        get { DirectMemory.read("CardsLeftInPrinters") ?? LeftCards() }
        set { DirectMemory.keep(newValue, as: "CardsLeftInPrinters") }
    }

    private static func model(of printer: DirectPrinter) -> String { printer.profile.match.map { "\($0.maker.id)/\($0.model?.id ?? "")" } ?? printer.profile.name }

    /// The printers that can't be this one, by id. Two that are plugged in at once are two printers. Anything else could be this one, found
    /// another way.
    static func others(than printer: DirectPrinter, among printers: [DirectPrinter]) -> Set<String> {
        func isPluggedIn(_ printer: DirectPrinter) -> Bool { if case .usb = printer.way { true } else { false } }
        return isPluggedIn(printer) ? Set(printers.filter { $0.id != printer.id && isPluggedIn($0) }.map(\.id)) : []
    }

    /// Whether a card may be inside from an earlier print. `printers` are the ones that are there now.
    static func mayHoldCard(_ printer: DirectPrinter, among printers: [DirectPrinter]) -> Bool {
        left.mayBeIn(printer.id, model: model(of: printer), others: others(than: printer, among: printers))
    }

    /// Whether one was left in this very printer, by its id.
    static func isKnownToHoldCard(_ id: String) -> Bool { left.mayBeIn(id, model: "") }

    static func noteCard(in printer: DirectPrinter) { left.note(in: printer.id, model: model(of: printer)) }

    /// It says nothing of the others there are, or of one that's away: a card can be in that one still.
    static func noteEmpty(_ printer: DirectPrinter, among printers: [DirectPrinter]) { left.emptied(printer.id) }

    #if DEBUG
    /// Starts with no card left in any printer, for checks.
    static func forgetCards() { left = LeftCards() }
    #endif

    // MARK: Asking

    /// How long a printer has to say how it is before it's taken not to.
    static var patience = Duration.seconds(10)

    /// Asks a printer how it is. Nil while DogTags is printing to it, or while it's still being asked.
    static func ask(_ printer: DirectPrinter) async -> DirectHearing? {
        guard !isPrinting(to: printer), asking[printer.id] == nil, let driver = driver(for: printer.profile) else { return nil }
        let finder = finder
        let asked = Task { () -> DirectHearing in
            do {
                let connection = try await finder.connect(to: printer)
                // Whatever comes of it, the printer is let go of: others may be waiting for it.
                let answer = await Task.detached { () -> Result<DirectHearing, any Error> in
                    let answer: Result<DirectHearing, any Error>
                    do {
                        answer = .success(connection.hearsAnswers && !driver.questions.isEmpty ? .said(try await connection.status(with: driver)) : .onlySends)
                    } catch {
                        answer = .failure(error)
                    }
                    await connection.close()
                    return answer
                }.value
                return try answer.get()
            } catch {
                return .unreached(words(for: error))
            }
        }
        asking[printer.id] = asked
        // One that takes longer isn't asked again until it's done, and nothing here waits for it.
        Task {
            _ = await asked.value
            asking[printer.id] = nil
        }
        return await within(patience) { await asked.value } ?? .said(DirectStatus())
    }

    /// Why a printer couldn't be reached, for the screen.
    static func words(for error: any Error) -> String {
        let words = (error as? DirectError)?.errorDescription ?? error.localizedDescription
        return words.isEmpty ? "DogTags couldn’t reach the printer. Check that it’s turned on and connected." : words
    }

    /// What `work` gives back, or nil when it takes too long. It's told to stop then, and nobody waits to see that it does.
    static func within<Value: Sendable>(_ time: Duration, _ work: @escaping () async -> Value) async -> Value? {
        let once = Once()
        return await withCheckedContinuation { done in
            let working = Task {
                let value = await work()
                if once.isFirst() { done.resume(returning: value) }
            }
            Task {
                try? await Task.sleep(for: time)
                guard once.isFirst() else { return }
                working.cancel()
                done.resume(returning: nil)
            }
        }
    }

    private final class Once {
        private var isDone = false
        func isFirst() -> Bool {
            defer { isDone = true }
            return !isDone
        }
    }
}

/// What comes of some work that can take hours, for one who looks in on it now and then. `DirectReach.within` would leave something in memory
/// each time, until the work is over.
final class DirectEnding<Value: Sendable> {
    private var value: Value?
    private var rest: Task<Void, Never>?

    init(_ work: @escaping () async -> Value) {
        Task {
            value = await work()
            rest?.cancel()
        }
    }

    /// Nil when it isn't over yet after this long. Only one waits at a time.
    func value(within time: Duration) async -> Value? {
        if value == nil {
            let rest = Task { _ = try? await Task.sleep(for: time) }
            self.rest = rest
            await rest.value
        }
        return value
    }
}

/// How the printer chosen on a screen is, asked again every few seconds while the screen is up.
@Observable
final class DirectWatch {
    /// Nil until it has answered.
    private(set) var hearing: DirectHearing?
    private(set) var printer: DirectPrinter?
    /// How long between questions.
    static var pause = Duration.seconds(3)
    @ObservationIgnored private var watching: Task<Void, Never>?

    func watch(_ printer: DirectPrinter?) {
        guard printer != self.printer || watching == nil else { return }
        stop()
        if printer != self.printer { hearing = nil }
        self.printer = printer
        guard let printer else { return }
        watching = Task { [weak self] in
            while !Task.isCancelled {
                let heard = await DirectReach.ask(printer)
                guard !Task.isCancelled, let self else { return }
                if let heard, heard != hearing { hearing = heard }
                // One that can't answer never will.
                if heard == .onlySends { return }
                try? await Task.sleep(for: Self.pause)
            }
        }
    }

    func stop() {
        watching?.cancel()
        watching = nil
    }
}
