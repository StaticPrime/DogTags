#if DEBUG
import AppKit
import DogTagsKit

// What the part of `DirectCheck` about chips prints on (`DirectCheck+Station.swift`): a virtual Evolis with a feeder of simulated cards and a card
// reader inside, which stands among the Mac's stand-in readers like any other. A card is on it from when the printer is told to take one there
// until it prints or is put out.

extension DirectCheck {
    // MARK: A printer with a reader inside

    /// What came out of the printer: a card, and what was printed on it; nil for one that was only put out.
    struct Came {
        let card: CheckCard
        let job: JobReading?
    }

    /// The printer, its cards and the readers. What it's sent comes from any thread, and what it does happens here, in the same order.
    @Observable
    final class ChipPrinter: DirectPrinterFinding {
        static let inside = "Printer Reader 0", onDesk = "Desk Reader 0"

        let real: RealModel
        var printers: [DirectPrinter]
        let isLooking = false
        var looksOnNetwork = false
        let networkTrouble: String? = nil

        @ObservationIgnored let desk = CheckDesk(ChipPrinter.inside, ChipPrinter.onDesk)
        @ObservationIgnored var feeder: [CheckCard] = []
        @ObservationIgnored private(set) var held: CheckCard?
        @ObservationIgnored private(set) var came: [Came] = []
        /// How many cards were taken to the reader, and how many times it was told to put one out.
        @ObservationIgnored private(set) var taken = 0
        @ObservationIgnored private(set) var timesEmptied = 0
        /// Tracks that were written with an earlier card's text.
        @ObservationIgnored private(set) var keptTracks = 0
        // What a check changes.
        @ObservationIgnored var takesTo = ChipPrinter.inside
        @ObservationIgnored var takesCards = true
        @ObservationIgnored var putsOut = true
        @ObservationIgnored var hears = true
        /// Whether a card that has printed stays on the reader, as it would on one that isn't in the printer.
        @ObservationIgnored var staysOnReader = false
        /// How long it takes over whatever moves a card, with nothing to say meanwhile; nil for one that's done at once.
        @ObservationIgnored var atWork: Duration?
        @ObservationIgnored private var work: Task<Void, Never>?
        @ObservationIgnored private var workCount = 0
        /// Told as each card has come to the reader, counting from 1; as it's told to bring one, before that; and as one has printed.
        @ObservationIgnored var cardTaken: ((Int) -> Void)?
        @ObservationIgnored var cardCalled: (() -> Void)?
        @ObservationIgnored var cardCame: ((Int) -> Void)?
        @ObservationIgnored let gate = Gate()
        @ObservationIgnored private let encoder = VirtualEncoder()
        @ObservationIgnored private var wire: VirtualWire?
        @ObservationIgnored private(set) var connections = 0
        var condition = VirtualPrinter.Condition.ready { didSet { if workCount == 0 { wire?.change(to: condition) } } }

        init(_ real: RealModel) {
            self.real = real
            printers = [real.printer()]
        }

        func look() {}
        func stop() {}
        func add(address: String, model: PrinterModel, of maker: PrinterMaker) throws -> DirectPrinter { throw DirectError.notReached("") }
        func remove(_ printer: DirectPrinter) {}

        func connect(to printer: DirectPrinter) async throws -> any DirectConnection {
            connections += 1
            let takesTime = atWork != nil, worker = Worker()
            let wire = VirtualWire(VirtualPrinter(.evolis, condition: workCount > 0 ? .silent : condition, encoder: encoder), hearsAnswers: hears) { [weak self] event in
                // Before it's asked anything more.
                if takesTime, Self.movesACard(event) { worker.wire?.change(to: .silent) }
                DispatchQueue.main.async { self?.begins(event) }
            }
            worker.wire = wire
            self.wire = wire
            return await WiredConnection.over(GatedWire(wire, gate))
        }

        /// Holds the wire for what's told of it, which can't have it before it's made.
        private nonisolated final class Worker: @unchecked Sendable { weak var wire: VirtualWire? }

        private nonisolated static func movesACard(_ event: VirtualPrinter.Event) -> Bool {
            switch event {
            case .command, .job: true
            case .copies, .question, .dropped, .cutOff: false
            }
        }

        /// Does what it's told, one thing after another, in the time it takes.
        private func begins(_ event: VirtualPrinter.Event) {
            guard Self.movesACard(event) else { return happened(event) }
            if event == .command("Pmi;B Sic") { cardCalled?() }
            guard let atWork else { return happened(event) }
            workCount += 1
            work = Task { [work] in
                await work?.value
                try? await Task.sleep(for: atWork)
                happened(event)
                workCount -= 1
                if workCount == 0 { wire?.change(to: condition) }
            }
        }

        private func happened(_ event: VirtualPrinter.Event) {
            switch event {
            case .command("Pmi;B Sic"):
                guard takesCards else { return }
                // It only feeds one when there's none inside.
                if held == nil {
                    guard !feeder.isEmpty else { return condition = .noCards }
                    held = feeder.removeFirst()
                }
                guard let held else { return }
                desk.put(held, on: takesTo)
                taken += 1
                cardTaken?(taken)
            case .command("Se"):
                timesEmptied += 1
                guard putsOut else { return }
                if let held { came.append(Came(card: held, job: nil)) }
                letGo()
            case let .job(job, _, kept):
                keptTracks += kept.count
                // One that prints with no card at its reader takes the next, whose chip nobody has written.
                guard let card = held ?? (feeder.isEmpty ? nil : feeder.removeFirst()) else { return }
                came.append(Came(card: card, job: job))
                letGo()
                cardCame?(came.count)
            case .command, .copies, .question, .dropped, .cutOff: break
            }
        }

        private func letGo() {
            held = nil
            if !staysOnReader { desk.takeAway(from: takesTo) }
        }

        /// The card that's inside comes out by itself.
        func loseCard() {
            if let held { came.append(Came(card: held, job: nil)) }
            letGo()
        }

        func forget() { (came, taken, timesEmptied, connections) = ([], 0, 0, 0) }
    }

    /// Holds up a card's print, or cuts it off, partway.
    nonisolated final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0, held: Int?, cut: Int?, isWaiting = false, refusing: (@Sendable () async -> Void)?

        /// The print of the card with this number, counting from 1, waits until `open()`, or is cut off.
        func hold(_ card: Int) { lock.withLock { (count, held) = (0, card) } }
        func cutOff(_ card: Int) { lock.withLock { (count, cut) = (0, card) } }
        func open() { lock.withLock { (held, cut, isWaiting) = (nil, nil, false) } }
        /// The next print is cut off before any of it has gone, once `lost` is done.
        func refuse(_ lost: @escaping @Sendable () async -> Void) { lock.withLock { refusing = lost } }
        fileprivate func takesRefusal() -> (@Sendable () async -> Void)? { lock.withLock { defer { refusing = nil }; return refusing } }
        /// Whether a card's print is partway there.
        var isHolding: Bool { lock.withLock { isWaiting } }

        fileprivate func startsCard() { lock.withLock { count += 1 } }
        fileprivate var isShut: Bool {
            lock.withLock {
                if held == count { isWaiting = true }
                return held == count
            }
        }
        fileprivate var isCut: Bool { lock.withLock { cut == count } }
    }

    /// The way to the printer, with a gate in it. A card's print is the only thing that takes more than one piece.
    private nonisolated final class GatedWire: PrinterWire, @unchecked Sendable {
        private let wire: VirtualWire, gate: Gate
        private var pieces = 0

        init(_ wire: VirtualWire, _ gate: Gate) { (self.wire, self.gate) = (wire, gate) }

        var hearsAnswers: Bool { wire.hearsAnswers }
        var pieceSize: Int { wire.pieceSize }
        func write(_ piece: Data) async throws {
            pieces += 1
            if pieces == 1, piece.count == pieceSize, let refusal = gate.takesRefusal() {
                await refusal()
                throw DirectError.cutOff
            }
            if pieces == 2 { gate.startsCard() }
            if pieces == 3 {
                if gate.isCut { throw DirectError.cutOff }
                while gate.isShut { try await Task.sleep(for: .milliseconds(5)) }
            }
            try await wire.write(piece)
        }
        func drain() async throws {
            pieces = 0
            try await wire.drain()
        }
        func read() async throws -> Data? { try await wire.read() }
        func isThere() async -> Bool { await wire.isThere() }
        func letGo() async { await wire.letGo() }
    }

    // MARK: The badge and the desk

    /// A badge whose cards have a chip: somebody's number is on it, and the chip's own goes in their record. Where it prints is up to a check.
    static func chipBadge(people: Int, on places: Set<StripeTrack> = [.three], front: Bool = true, back: Bool = false, format: ChipNumberFormat = .decimal, keeps: Bool = true) -> BadgeDesign {
        var design = DirectSamples.badge(people: people)
        let field = DataField(name: "Chip")
        design.data.fields.append(field)
        design.chip = ChipRecipe(numberField: keeps ? field.id : nil, numberFormat: format, messages: [ChipMessage(kind: .text, words: "Card {Number}")])
        for track in places { design.stripe?[track] = track == .three ? "{Chip}" : "{Number}{Chip}" }
        let words = Layer(name: "Chip", content: .text(TextContent(string: "{Chip}", font: .bold.withSize(14), color: .black)), placement: Placement(x: 12, y: 20, width: 60, height: 8))
        if front { design.front.layers.append(words) }
        if back { design.back?.layers.append(words) }
        return design
    }

    /// The number of each card's chip, which a card says to nobody but a reader.
    private static var chips: [ObjectIdentifier: String] = [:]

    /// New cards for the feeder, with numbers of their own. The ones at `spoiled` are in another condition.
    static func deal(_ count: Int, from first: Int = 0, spoiled: [Int: CheckCard.Condition] = [:], pace: Duration = .milliseconds(1)) -> [CheckCard] {
        (first..<first + count).map { index in
            let number = String(format: "04%02X5566778899", index + 1), card = CheckCard(.ntag215, number, spoiled[index] ?? .new, pace: pace)
            chips[ObjectIdentifier(card)] = number
            return card
        }
    }

    /// A chip's number as a badge writes it.
    static func number(of card: CheckCard, _ format: ChipNumberFormat = .decimal) -> String {
        guard let digits = chips[ObjectIdentifier(card)] else { return "" }
        return format.text(for: Data(stride(from: 0, to: digits.count, by: 2).compactMap { UInt8(digits.dropFirst($0).prefix(2), radix: 16) }))
    }

    final class ChipBench: Desk {
        let printer: ChipPrinter
        var field: FieldID { document.design.data.field(named: "Chip")!.id }
        /// The numbers in everybody's records.
        var numbers: [String] { document.design.data.records.map { $0[field] } }

        init(_ design: BadgeDesign, cards: [CheckCard], model: String = "quantum") {
            printer = ChipPrinter(DirectCheck.realModel("evolis", model)!)
            printer.feeder = cards
            DirectReach.standIn = printer
            DirectReach.forgetCards()
            DirectStripes.forget()
            super.init(design, finding: printer)
        }

        /// File ▸ Print Directly…, with the chips turned on and the reader picked.
        func start(turnsCards: Bool = true, reader: String? = ChipPrinter.inside, _ choose: (PrintDirectlyModel) -> Void = { _ in }) async -> Bool {
            guard await open(), let model = flow?.model else { return false }
            model.card.turnsCards = turnsCards
            // It's remembered by printer when a check leaves the stripe alone.
            model.writesStripe = true
            model.station.isWanted = true
            model.station.readerName = reader
            choose(model)
            return true
        }

        override func close() {
            super.close()
            printer.gate.open()
            printer.desk.putAway()
        }
    }

    /// Whether each card that came with a print is one person's in all three places, and nobody's twice. Gives back whose they are.
    static func people(_ name: String, _ bench: ChipBench, sides: [SideKind] = SideKind.allCases, compares: Bool = false, format: ChipNumberFormat = .decimal) async -> [Int] {
        var found: [Int] = [], jobs: [JobReading] = []
        for came in bench.printer.came {
            guard let job = came.job else { continue }
            let place = job.tracks[.two].flatMap { Int($0.prefix(4)) }.map { $0 - 1 } ?? -1
            found.append(place)
            jobs.append(job)
            guard bench.document.design.data.records.indices.contains(place) else {
                check("\(name): a card is somebody's", false)
                continue
            }
            let mine = DirectCheck.number(of: came.card, format), number = String(format: "%04d", place + 1)
            check("\(name): the chip of \(place + 1) is theirs", came.card.written == ["Card \(number)"], "\(came.card.written.count)")
            check("\(name): the number of \(place + 1)'s chip is in their record", bench.document.design.chip?.numberField == nil || bench.numbers[place] == mine)
            if let text = job.tracks[.three] { check("\(name): and on their stripe", text == mine) }
        }
        check("\(name): every card came once", Set(bench.printer.came.map { ObjectIdentifier($0.card) }).count == bench.printer.came.count)
        check("\(name): no stripe has an earlier card's track", bench.printer.keptTracks == 0)
        if compares {
            let records = found.compactMap { bench.document.design.data.records.indices.contains($0) ? bench.document.design.data.records[$0] : nil }
            await compare(name, bench.printer.real, jobs, of: bench, records, sides, PrinterChoices(turnsCards: sides.count > 1))
        }
        return found
    }

    // MARK: Pictures

    /// Pictures a state of the sheets with chips, for `-DTDirectDemo` (`DirectDemo`).
    static func showChips(_ screen: String, size: NSSize, name: String) async {
        var design = SampleDesign.makeWithRecords(34)
        let field = DataField(name: "Card No."), person = design.data.fields[0].name
        design.data.fields.append(field)
        design.chip = ChipRecipe(numberField: field.id, numberFormat: .hex, messages: [ChipMessage(kind: .link, words: "https://example.com/{\(person)}")])
        for index in 0..<12 where screen == "chipsChosen" { design.data.records[index][field.id] = "04AA00\(10 + index)" }
        if screen == "chipsHeldBack" {
            design.chip?.messages = [ChipMessage(kind: .text, words: "{\(person)}")]
            for index in [3, 7] { design.data.records[index][design.data.fields[0].id] = "" }
        }
        let spoiled: [Int: CheckCard.Condition] = screen == "chipsRefused" || screen == "chipsTurning" ? [2: .locked, 5: .locked, 9: .mute] : [:]
        let bench = ChipBench(design, cards: deal(34, spoiled: spoiled, pace: screen == "chipWriting" ? .milliseconds(400) : .milliseconds(1)), model: screen == "chipsElsewhere" ? "tattoo" : "quantum")
        defer { bench.close() }
        let window = bench.window.window!, printer = bench.printer
        window.setFrame(NSRect(x: 60, y: 60, width: size.width, height: size.height), display: true)
        let pace = DirectStation.pace
        defer { DirectStation.pace = pace }
        if ["chipComing", "chipsNoCard"].contains(screen) { printer.takesCards = false }
        if screen == "chipComing" { DirectStation.pace.coming = .seconds(60) }
        switch screen {
        case "chipsElsewhere": _ = await bench.open()
        case "chips": _ = await bench.start(reader: nil)
        case "chipsWrong":
            printer.desk.put(CheckCard("04AA0000000004"), on: ChipPrinter.onDesk)
            _ = await bench.start(reader: ChipPrinter.onDesk)
        default:
            if !spoiled.isEmpty { bench.window.controller.selectRecords(Set(design.data.records.prefix(10).map(\.id))) }
            _ = await bench.start(turnsCards: screen != "chipsTurning")
        }
        if ["chipsHeldBack", "chipComing", "chipWriting", "chipsRefused", "chipsNoCard", "chipsTurning"].contains(screen) {
            _ = await bench.press("Print")
            // The usual sample's people have no photos.
            _ = await bench.press("Print Anyway")
            let words = ["chipsHeldBack": "Print the Other", "chipComing": "to the reader", "chipWriting": "Writing", "chipsRefused": "weren’t printed.", "chipsNoCard": "No card came", "chipsTurning": "Take out the cards"][screen] ?? ""
            _ = await wait(90) { bench.words.contains(words) }
        }
        try? await Task.sleep(for: .milliseconds(1_300))
        // The rows are further down than there's room for.
        if let form = RecordsCheck.all(NSScrollView.self, in: bench.sheet?.contentView).first, let content = form.documentView, bench.flow?.progress == nil {
            content.scroll(NSPoint(x: 0, y: content.isFlipped ? content.bounds.height : 0))
            try? await Task.sleep(for: .milliseconds(500))
        }
        PrintSnapshots.picture(window, name)
        // Behind a locked screen macOS has no picture of a window, so what's on top is drawn by itself too.
        if let view = (window.attachedSheet ?? window).contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) { print("DTPrintSnapshotData \(name)-drawn.png: " + png.base64EncodedString()) }
        }
        bench.flow?.progress?.stopNow()
        if let alert = window.attachedSheet, bench.flow?.sheet?.window !== alert { window.endSheet(alert) }
        try? await Task.sleep(for: .milliseconds(300))
    }
}
#endif
