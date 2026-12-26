#if DEBUG
import DogTagsKit
import Foundation

/// A virtual printer for checks that DogTags reaches over a real connection, on a port of this Mac's own. The app may not open a port, so
/// `Tools/printer-relay.swift` has two: whoever connects to the first is joined with whoever connects to the second, which is this.
///
/// It's the same printer whoever connects, for as long as it's on: an Evolis keeps the tracks it was sent. It takes one connection at a time.
nonisolated final class RelayedPrinter: @unchecked Sendable {
    /// Where it goes wrong: so many bytes into a card, counting whole ones from 1.
    struct Place {
        var card: Int, bytes = 40_000
    }

    private let lock = NSLock()
    private let port: UInt16
    private var language: DirectLanguage, condition = VirtualPrinter.Condition.ready, encoder = VirtualEncoder()
    private var events: [VirtualPrinter.Event] = [], jobCount = 0, connected = 0
    private var hangsUpAt: Place?, stopsAt: Place?, turnsAt: (card: Int, condition: VirtualPrinter.Condition)?
    private var hangsUpAfterCards = false, isStopped = false, isOver = false
    private var holdsCard = false, emptied = 0, onAnother = 0
    /// Goes up when it's turned off, which hangs up on whoever is connected.
    private var starts = 0

    init(_ language: DirectLanguage, port: UInt16) {
        (self.language, self.port) = (language, port)
        Thread.detachNewThread { [weak self] in
            while let self, !lock.withLock({ self.isOver }) {
                guard let line = connect() else {
                    usleep(100_000)
                    continue
                }
                serve(line)
                close(line)
            }
        }
    }

    // MARK: What a check does to it

    /// Another printer in its place, or the same one turned off and on: what it had in it is gone.
    func turnOff(on language: DirectLanguage? = nil) {
        lock.withLock {
            self.language = language ?? self.language
            encoder = VirtualEncoder()
            condition = .ready
            holdsCard = false
            starts += 1
        }
    }
    func say(_ condition: VirtualPrinter.Condition) { lock.withLock { self.condition = condition } }
    /// How it is once so many whole cards have come: from the middle of the last of them, since it's asked right after.
    func say(_ condition: VirtualPrinter.Condition, afterCard card: Int) { lock.withLock { turnsAt = (card, condition) } }
    func hangUp(at place: Place) { lock.withLock { hangsUpAt = place } }
    func hangUpAfterCards(_ does: Bool) { lock.withLock { hangsUpAfterCards = does } }
    /// Takes no more from there on, as one that's out of cards does, until `goOn()`.
    func stop(at place: Place) { lock.withLock { stopsAt = place } }
    func goOn() { lock.withLock { (stopsAt, isStopped) = (nil, false) } }
    func forget() { lock.withLock { (events, jobCount, connected, emptied, onAnother) = ([], 0, 0, 0, 0) } }
    func end() { lock.withLock { isOver = true } }

    // MARK: What it saw

    var cards: [(job: JobReading, kept: Set<StripeTrack>)] { lock.withLock { events }.compactMap { if case let .job(job, _, kept) = $0 { (job, kept) } else { nil } } }
    var jobs: [JobReading] { cards.map(\.job) }
    /// Cards that were cut off, and anything that was nothing it knows.
    var cutOff: Int { lock.withLock { events }.count { if case .cutOff = $0 { true } else { false } } }
    var dropped: Int { lock.withLock { events }.count { if case .dropped = $0 { true } else { false } } }
    var questions: Int { lock.withLock { events }.count { if case .question = $0 { true } else { false } } }
    var connections: Int { lock.withLock { connected } }
    /// How many times it was told to put out a card, and how many cards printed on one that was cut off before and still inside.
    var timesEmptied: Int { lock.withLock { emptied } }
    var cardsOnOthers: Int { lock.withLock { onAnother } }
    /// Whether it has stopped where it was told to.
    var hasStopped: Bool { lock.withLock { isStopped } }
    /// The tracks it has text for.
    var held: Set<StripeTrack> { lock.withLock { encoder }.held }

    // MARK: At the printer's end of the line

    private func connect() -> Int32? {
        let line = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1, room: Int32 = 1 << 15, address = sockaddr_in()
        setsockopt(line, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(line, SOL_SOCKET, SO_RCVBUF, &room, socklen_t(MemoryLayout<Int32>.size))
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        let isOpen = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(line, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
        if isOpen { return line }
        close(line)
        return nil
    }

    private func serve(_ line: Int32) {
        var printer: VirtualPrinter?, bytes = [UInt8](repeating: 0, count: 1 << 14), ofThisCard = 0
        let start = lock.withLock { starts }
        while lock.withLock({ !isOver && starts == start }) {
            if lock.withLock({ isStopped }) {
                usleep(10_000)
                continue
            }
            // Nothing for a moment is when a printer looks whether it has a whole card.
            var waiting = pollfd(fd: line, events: Int16(POLLIN), revents: 0)
            let isQuiet = poll(&waiting, 1, 30) == 0, count = isQuiet ? 0 : recv(line, &bytes, bytes.count, 0)
            guard isQuiet || count > 0 else { break }
            // What it is can have changed while nobody was connected, or since the last piece.
            let (language, condition, encoder) = lock.withLock { (self.language, self.condition, self.encoder) }
            if printer == nil {
                printer = VirtualPrinter(language, encoder: encoder)
                lock.withLock { connected += 1 }
            }
            printer?.condition = condition
            guard let made = isQuiet ? printer?.pause() : printer?.take(Data(bytes[..<count])) else { break }
            let hasCard = made.events.contains { if case .job = $0 { true } else { false } }
            ofThisCard = hasCard || (isQuiet && ofThisCard < 200) ? 0 : ofThisCard + count
            let hangsUp = lock.withLock { () -> Bool in
                note(made.events)
                if hasCard {
                    jobCount += 1
                    if hangsUpAfterCards { return true }
                }
                if let turn = turnsAt, turn.card == jobCount + 1, ofThisCard >= Place(card: 0).bytes { (self.condition, turnsAt) = (turn.condition, nil) }
                if let place = stopsAt, place.card == jobCount + 1, ofThisCard >= place.bytes { (isStopped, stopsAt) = (true, nil) }
                guard let place = hangsUpAt, place.card == jobCount + 1, ofThisCard >= place.bytes else { return false }
                hangsUpAt = nil
                return true
            }
            if !made.answer.isEmpty { _ = made.answer.withUnsafeBytes { send(line, $0.baseAddress, $0.count, 0) } }
            if hangsUp { break }
        }
        let last = printer?.end() ?? []
        lock.withLock { note(last) }
    }

    /// Keeps what happened, and which cards that left inside. The lock is held already.
    private func note(_ more: [VirtualPrinter.Event]) {
        events += more
        for event in more {
            switch event {
            // It had taken a card in before the first of its picture came.
            case let .cutOff(bytes) where bytes > 200: holdsCard = true
            case .job: (onAnother, holdsCard) = (onAnother + (holdsCard ? 1 : 0), false)
            case let .command(words) where words == "Se" || words.hasPrefix("EJT"): (emptied, holdsCard) = (emptied + 1, false)
            default: break
            }
        }
    }
}
#endif
