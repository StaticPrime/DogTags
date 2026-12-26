#if DEBUG
import DogTagsKit
import Foundation
import IOKit
import Network

/// `-DTDevicesCheck YES` checks finding card printers and the ways to them: USB over pipes that aren't there, queues that take nothing, and the
/// network on this Mac's own ports. It prints a line for anything wrong, then `DTDevicesCheck: n of m checks, passed`, and exits 1 if any
/// failed. `-DTDevicesOnly usb,list` runs only some.
///
/// The network's part needs `virtual-card-printer --language evolis --trouble all --port 9310` running, two more for whole cards after its
/// ports, and `-DTDevicesPort 9310`: `Tools/check-devices.sh` sees to all of it. Without them it's left out, and the last line but one says so.
///
/// No device is opened, no queue is given anything, nothing is looked for on the network, and nothing past this Mac is connected to.
enum DevicesCheck {
    private typealias Support = DevicesCheckSupport
    private static let counter = SecurityCheckSupport.Counter("DTDevicesCheck")

    static func runIfRequested() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "DTDevicesCheck") else { return }
        guard KeyStores.isDebugLaunch else { return print("DTDevicesCheck: only with a flag") }
        let port = UInt16(exactly: defaults.integer(forKey: "DTDevicesPort")).flatMap { $0 == 0 ? nil : $0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            Task {
                await counter.run([("usb", checkUSB), ("trouble", checkUSBTrouble), ("answers", checkAnswers), ("queue", checkQueue), ("finders", checkFinders), ("list", checkList),
                                   ("added", checkAdded), ("patience", checkPatience), ("opening", checkOpening), ("registry", checkRegistry), ("words", checkWords)]
                                  + (port.map { port in [("network", { await checkNetwork(port) }), ("two", { await checkTwo(port) }), ("cards", { await checkCards(port) })] } ?? [])
                                  + [("notice", { if port == nil { print("DTDevicesCheck: the network was LEFT OUT: use Tools/check-devices.sh") } })],
                                  only: defaults.string(forKey: "DTDevicesOnly"))
                fflush(stdout)
                exit(counter.failed == 0 ? 0 : 1)
            }
        }
    }

    static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") { counter.check(name, condition, detail()) }

    private static func plug(_ pipes: Support.Pipes) async -> WiredConnection { await WiredConnection.over(USBWire(pipes), pace: Support.quick) }

    /// Closes a connection, and says whether the pipes were given back in good order.
    private static func isLetGo(_ connection: WiredConnection, _ pipes: Support.Pipes) async -> Bool {
        let took = await Support.outcome { await connection.close() }.seconds
        return await Support.wait { pipes.isLetGo } && !pipes.wasMistreated && took < 1.5 * Support.slack
    }

    // MARK: USB

    private static func checkUSB() async {
        let pipes = Support.Pipes(), way = await plug(pipes), job = Support.job(1_000_003), told = Locked<[Int]>([])
        let sending = await Support.outcome { try await way.send(job) { count in told.withLock { $0.append(count) } } }
        check("a job goes over USB whole, in order", sending.error == nil && pipes.taken == Support.Taken(job), "\(sending) \(pipes.taken.bytes)")
        check("in small pieces, and says how far it is", pipes.largestPiece == USBWire.piece && told.withLock { $0.last == job.count && $0 == $0.sorted() && $0.count == 63 })
        check("a printer that answers can be heard", way.hearsAnswers)
        check("and it's given back once", await isLetGo(way, pipes))
        check("nothing's sent after that", await Support.outcome { try await way.send(job, sent: nil) }.error as? DirectError == .cutOff && pipes.taken.bytes == job.count)
        await way.close()
        check("closing twice does nothing more", !pipes.wasMistreated)

        let single = Support.Pipes(hasWayBack: false), deaf = await plug(single)
        let heard = try? await deaf.ask(Support.question("Rlr"), within: .seconds(1), until: Support.isWhole)
        check("a printer with no way back isn't asked", !deaf.hearsAnswers && heard == nil && single.taken.bytes == 0)
        check("but takes jobs", await Support.outcome { try await deaf.send(job, sent: nil) }.error == nil && single.taken.bytes == job.count)
        check("and is given back", await isLetGo(deaf, single))

        // Two jobs at once, from two places.
        let shared = Support.Pipes(), both = await plug(shared), first = Support.job(200_000), second = Data(Support.job(150_000).reversed())
        shared.slow(0.002)
        async let one: Void? = try? both.send(first, sent: nil)
        try? await Task.sleep(for: .milliseconds(5))
        async let two: Void? = try? both.send(second, sent: nil)
        _ = await (one, two)
        check("a second job waits for the first", shared.taken == Support.Taken(first, second))
        check("and both leave it in order", await isLetGo(both, shared))

        // Let go of without being closed.
        let forgotten = Support.Pipes()
        _ = await plug(forgotten)
        check("one that nobody closed is given back too", await Support.wait { forgotten.isLetGo } && !forgotten.wasMistreated)
    }

    private static func checkUSBTrouble() async {
        let job = Support.job(300_000)

        // It stops the pipe, and goes on once that's cleared.
        var pipes = Support.Pipes(), way = await plug(pipes)
        pipes.stop(out: 2, back: 1)
        check("a stalled printer is set going again", await Support.outcome { try await way.send(job, sent: nil) }.error == nil && pipes.taken == Support.Taken(job))
        pipes.stop(out: 2)
        check("also at the start of the next job", await Support.outcome { try await way.send(job, sent: nil) }.error == nil && pipes.taken == Support.Taken(job, job))
        pipes.stop(out: 100)
        let stalled = await Support.outcome { try await way.send(job, sent: nil) }
        check("one that keeps stalling is given up on", stalled.error as? DirectError == .cutOff && stalled.seconds < 1 * Support.slack, "\(stalled)")
        check("and given back", await isLetGo(way, pipes))

        // It stops with half of a piece in it. Nobody's told how much it took.
        pipes = Support.Pipes()
        way = await plug(pipes)
        pipes.stopHalfway(after: 100_000)
        let halved = await Support.outcome { try await way.send(job, sent: nil) }
        check("one that stalls partway through a piece isn't given it twice", halved.error as? DirectError == .cutOff && pipes.taken.bytes < 100_000 + 2 * USBWire.piece, "\(halved) \(pipes.taken.bytes)")
        check("and that card isn't called sent", halved.error != nil)
        check("and the printer's given back", await isLetGo(way, pipes))

        // It stops so soon that it's still at the first of a card. None of it is sent again, and whoever sends it knows that some has gone.
        pipes = Support.Pipes()
        way = await plug(pipes)
        pipes.stopPartway(at: 5_000)
        let began = Locked(0), early = await Support.outcome { try await way.send(job) { count in began.withLock { $0 = count } } }
        check("one that stalls just after a card has begun isn't given it twice", early.error as? DirectError == .cutOff && pipes.taken.bytes == 5_000, "\(early) \(pipes.taken.bytes)")
        check("and it's known to have some of that card", began.withLock { $0 } > 0)
        check("and it's given back too", await isLetGo(way, pipes))

        // Out of cards: far longer than a printer that's gone is given.
        pipes = Support.Pipes()
        way = await plug(pipes)
        pipes.turn(.full, after: 100_000)
        let (sender, waiting) = (Task { [way] in await Support.outcome { try await way.send(job, sent: nil) } }, Locked(true))
        Task { _ = await sender.value; waiting.withLock { $0 = false } }
        try? await Task.sleep(for: .seconds(1.2))
        check("a printer that waits for cards is waited for", waiting.withLock { $0 } && pipes.isWaiting)
        pipes.turn(.taking)
        check("and gets the rest once it has some", await sender.value.error == nil && pipes.taken == Support.Taken(job), "\(pipes.taken.bytes)")
        check("and is given back afterward", await isLetGo(way, pipes))

        // It takes nothing, and doesn't answer for its port either.
        pipes = Support.Pipes()
        way = await plug(pipes)
        pipes.turn(.full, after: 100_000)
        pipes.stopListening()
        let dead = await Support.outcome { try await way.send(job, sent: nil) }
        check("one that has crashed isn't waited for", dead.error as? DirectError == .cutOff && dead.seconds < 3 * Support.slack, "\(dead)")
        check("and it's given back as well", await isLetGo(way, pipes))

        // Unplugged partway, and before anything went.
        pipes = Support.Pipes()
        way = await plug(pipes)
        pipes.turn(.unplugged, after: 100_000)
        let cut = await Support.outcome { try await way.send(job, sent: nil) }
        check("a plug that's pulled out partway stops the job at once", cut.error as? DirectError == .cutOff && cut.seconds < 1 * Support.slack, "\(cut)")
        check("and the connection with it", await isLetGo(way, pipes))
        pipes = Support.Pipes()
        way = await plug(pipes)
        pipes.turn(.unplugged)
        check("one that's pulled out before says it isn't there", Support.words(await Support.outcome { try await way.send(job, sent: nil) }.error).contains("printer") && pipes.taken.bytes == 0)
        check("and leaves nothing open", await isLetGo(way, pipes))

        // Cancelled while it waits.
        pipes = Support.Pipes()
        way = await plug(pipes)
        pipes.turn(.full, after: 100_000)
        let cancelled = Task { [way] in await Support.outcome { try await way.send(job, sent: nil) } }
        check("(it's waiting)", await Support.wait { pipes.isWaiting && pipes.taken.bytes >= 100_000 })
        let stop = await Support.outcome {
            cancelled.cancel()
            _ = await cancelled.value
        }
        check("cancelling a job that waits stops it soon", await cancelled.value.error is CancellationError && stop.seconds < 1 * Support.slack, "\(stop.seconds)")
        check("half a job isn't followed by another", await Support.outcome { try await way.send(job, sent: nil) }.error as? DirectError == .cutOff)
        check("and the printer's given back", await isLetGo(way, pipes))

        // Let go of by somebody who has given up, just as it begins to wait for what the printer says.
        pipes = Support.Pipes()
        pipes.hesitate(0.2)
        let wire = USBWire(pipes), listening = Task.detached { try? await wire.read() }
        check("(it's about to wait)", await Support.wait { pipes.isAboutToWait })
        let quitter = Task.detached {
            while !Task.isCancelled { await Task.yield() }
            await wire.letGo()
        }
        quitter.cancel()
        await quitter.value
        check("a wait that had only just begun is ended too", await Support.wait(5) { pipes.isLetGo } && !pipes.wasMistreated)
        if !pipes.isLetGo { pipes.turn(.unplugged) }
        _ = await listening.value

        // Closed while it waits.
        pipes = Support.Pipes()
        way = await plug(pipes)
        pipes.turn(.full)
        let closed = Task { [way] in await Support.outcome { try await way.send(job, sent: nil) } }
        check("(it waits again)", await Support.wait { pipes.isWaiting })
        try? await Task.sleep(for: .milliseconds(50))
        check("closing lets go of a printer that's waiting", await isLetGo(way, pipes))
        check("and ends the job", await closed.value.error != nil)
    }

    // MARK: What it says

    private static func checkAnswers() async {
        // Every piece through the plug, to a printer that understands.
        var pipes = Support.Pipes(printer: VirtualPrinter(.evolis, condition: .noCards)), way = await plug(pipes)
        let answer = try? await way.ask(Support.question("Rlr"), within: .seconds(30), until: Support.isWhole)
        check("a printer's asked over USB and answers", answer == Data("NO CARD\r".utf8), "\(String(describing: answer))")
        check("and lets go", await isLetGo(way, pipes))

        pipes = Support.Pipes()
        way = await plug(pipes)
        pipes.stop(back: 2)
        let slow = Task { [way] in try? await way.ask(Support.question("Rlr"), within: .seconds(30), until: Support.isWhole) }
        try? await Task.sleep(for: .milliseconds(100))
        // Nothing at all, now and then, is no answer and no end.
        for byte in Data("OK\r".utf8) {
            pipes.say([Data(), Data([byte]), Data()])
            try? await Task.sleep(for: .milliseconds(20))
        }
        check("an answer that dribbles in is put together", await slow.value == Data("OK\r".utf8))
        let silent = await Support.outcome { check("(no answer)", try await way.ask(Support.question("Rlr"), within: .milliseconds(300), until: Support.isWhole) == nil) }
        check("one that never answers isn't waited for", silent.error == nil && silent.seconds < 1.5 * Support.slack, "\(silent)")

        // Ten megabytes, by one that has gone wrong.
        pipes.say(Data(repeating: 65, count: 4096), times: 2560)
        let flood = await Support.outcome { check("(nothing whole)", try await way.ask(Support.question("Rlr"), within: .seconds(1), until: Support.isWhole) == nil) }
        let kept = (try? await way.hear(within: .zero).count) ?? 0
        check("ten megabytes of answer are neither kept nor waited for", flood.error == nil && flood.seconds < 2 * Support.slack && kept < 1 << 18, "\(flood) \(kept)")
        check("and it lets go of that one too", await isLetGo(way, pipes))

        // Asked how it is while it has no room for the question.
        pipes = Support.Pipes()
        way = await plug(pipes)
        pipes.turn(.full)
        let busy = await Support.outcome { for _ in 0..<3 { _ = try await way.ask(Support.question("Rlr"), within: .milliseconds(200), until: Support.isWhole) } }
        check("a full printer doesn't hold up a question", busy.error == nil && busy.seconds < 1.5 * Support.slack, "\(busy)")
        pipes.turn(.taking)
        check("and gets only one of them later", await Support.wait { pipes.taken.bytes == Support.question("Rlr").count })
        try? await Task.sleep(for: .milliseconds(100))
        check("not one for each time it was asked", pipes.taken.bytes == Support.question("Rlr").count)
        check("and it's let go", await isLetGo(way, pipes))
    }

    // MARK: Queues

    private static func checkQueue() async {
        struct Given: Sendable { var queue: String, kind: String, data: Data, mode: Int, file: URL }
        let given = Locked<[Given]>([]), folder = SecurityCheckSupport.folder("DTDevicesCheck"), job = Support.job(400_000)
        func files() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: folder.path).count) ?? -1 }
        let way = QueueConnection(queue: "Acme_Roadster", folder: folder) { queue, file, kind in
            let mode = (try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int) ?? 0
            let one = Given(queue: queue, kind: kind, data: try Data(contentsOf: file), mode: mode, file: file)
            given.withLock { $0.append(one) }
        }
        let told = Locked(0)
        let sending = await Support.outcome {
            try await way.send(job) { count in told.withLock { $0 = count } }
            try await way.send(Data("second".utf8), sent: nil)
        }
        let all = given.withLock { $0 }
        check("a queue gets each job as it is, in order", sending.error == nil && all.map(\.data) == [job, Data("second".utf8)] && told.withLock { $0 } == job.count, "\(sending)")
        check("to be sent on untouched", all.allSatisfy { $0.queue == "Acme_Roadster" && $0.kind == "application/vnd.cups-raw" })
        check("in a file only this person can read", all.allSatisfy { $0.mode == 0o600 }, "\(all.map(\.mode))")
        check("that's gone afterward, and says nothing in its name", files() == 0 && all.allSatisfy { $0.file.lastPathComponent.hasPrefix("DogTags-") })
        let answer = try? await way.ask(Support.question("Rlr"), within: .seconds(5), until: Support.isWhole), heard = try? await way.hear(within: .seconds(5))
        check("nothing's heard from it, or asked", !way.hearsAnswers && answer == nil && heard == Data() && given.withLock { $0.count } == 2)

        let late = Task {
            while !Task.isCancelled { await Task.yield() }
            return await Support.outcome { try await way.send(job, sent: nil) }
        }
        late.cancel()
        check("a job that's cancelled isn't handed over", await late.value.error is CancellationError && given.withLock { $0.count } == 2 && files() == 0)
        await way.close()
        check("nor is one after it's closed", await Support.outcome { try await way.send(job, sent: nil) }.error as? DirectError == .cutOff && given.withLock { $0.count } == 2)

        // A batch, to a printer that takes its time.
        let inQueue = Locked(0), most = Locked(0), order = Locked<[UInt8]>([])
        var pace = QueueConnection.Pace()
        (pace.look, pace.card) = (.milliseconds(5), .milliseconds(300))
        let batch = QueueConnection(queue: "Acme_Roadster", folder: folder, pace: pace, submit: { _, file, _ in
            let first = try Data(contentsOf: file)[0], count = inQueue.withLock { $0 += 1; return $0 }
            order.withLock { $0.append(first) }
            most.withLock { $0 = max($0, count) }
        }, waiting: { _, _ in inQueue.withLock { $0 } })
        let printer = Task {
            while (try? await Task.sleep(for: .milliseconds(10))) != nil { inQueue.withLock { $0 = max($0 - 1, 0) } }
        }
        let batched = await Support.outcome { for number in 0..<40 { try await batch.send(Data([UInt8(number)]), sent: nil) } }
        check("a batch isn't all put in the queue at once", batched.error == nil && order.withLock { $0 } == Array(0..<40) && most.withLock { $0 } == 2, "\(batched) \(most.withLock { $0 })")
        printer.cancel()
        await printer.value
        // It's out of cards, and has two in line.
        inQueue.withLock { $0 = 2 }
        let lives = Locked(0), held = Task { await Support.outcome { try await batch.send(Data([99]), sent: { count in lives.withLock { $0 += count == 0 ? 1 : 1000 } }) } }
        check("whoever waits is told that it gets on", await Support.wait { lives.withLock { $0 } > 3 })
        try? await Task.sleep(for: .milliseconds(500))
        let told500 = lives.withLock { $0 }
        try? await Task.sleep(for: .milliseconds(100))
        check("and no longer once nothing has come out for a while", lives.withLock { $0 } == told500 && told500 < 1000)
        held.cancel()
        check("a card that waits its turn can be called off", await held.value.error is CancellationError && order.withLock { $0.count } == 40 && files() == 0)
        let shut = Task { await Support.outcome { try await batch.send(Data([99]), sent: nil) } }
        try? await Task.sleep(for: .milliseconds(30))
        await batch.close()
        check("and isn't handed over after it's closed", await shut.value.error as? DirectError == .cutOff && order.withLock { $0.count } == 40)
        let untold = QueueConnection(queue: "Acme_Roadster", folder: folder, submit: { _, _, _ in inQueue.withLock { $0 += 1 } }, waiting: { _, _ in nil })
        check("a queue that can't be looked at gets each at once", await Support.outcome { for _ in 0..<5 { try await untold.send(Data([1]), sent: nil) } }.error == nil && inQueue.withLock { $0 } == 7)
        check("macOS's printing can be asked in the sandbox, and has no such queue", QueueConnection.jobs(in: nil, since: Date()) != nil && QueueConnection.jobs(in: "DTDevicesCheck-none", since: Date()) == nil)

        let refusing = QueueConnection(queue: "Acme_Roadster", folder: folder) { _, _, _ in throw DirectError.notReached("No.") }
        check("macOS saying no is told, and leaves no file", await Support.outcome { try await refusing.send(job, sent: nil) }.error as? DirectError == .notReached("No.") && files() == 0)
        let nowhere = QueueConnection(queue: "Acme_Roadster", folder: folder.appendingPathComponent("missing")) { _, _, _ in given.withLock { $0 = [] } }
        check("so is having nowhere to write", Support.words(await Support.outcome { try await nowhere.send(job, sent: nil) }.error).contains("room") && given.withLock { $0.count } == 2)
        // The guard in front of the one call that prints. The queue's name is nobody's.
        let real = await Support.outcome { try QueueConnection.print("DTDevicesCheck-none", folder, QueueConnection.kind) }
        check("the real one prints nothing in a check", real.error as? DirectError == DeviceAccess.refusal)
        try? FileManager.default.removeItem(at: folder)

        func refusal(_ report: PrinterReport?) -> String {
            do { try PrinterOpening.check(report, name: "Front Desk"); return "" } catch { return error.localizedDescription }
        }
        let address = "usb://Acme/Roadster"
        check("a paused queue is refused", refusal(Support.queue("Q", "Roadster", address: address, isPaused: true).report).contains("paused"))
        check("and one whose printer is off", refusal(Support.queue("Q", "Roadster", address: address, isConnected: false).report).contains("can’t reach"))
        check("and one that's gone", refusal(nil).contains("any more"))
        check("others are fine", refusal(Support.queue("Q", "Roadster", address: address, isConnected: true).report).isEmpty && refusal(Support.queue("Q", "Roadster", address: address).report).isEmpty)
    }

    // MARK: Finding

    private static func checkFinders() async {
        let catalog = Support.catalog
        let devices = [PluggedDevice(id: 1, vendor: 0x1234, product: 0x10, name: "Roadster", vendorName: "Acme", serial: "SECRET-1234", port: 0x100, kinds: [7]),
                       PluggedDevice(id: 2, vendor: 0x1234, product: 0x20, name: "Desk\u{0}\n Thing", port: 0x200, kinds: [3, 7]),
                       PluggedDevice(id: 3, vendor: 0x9999, product: 0x10, name: "Roadster", vendorName: "Somebody", kinds: [7]),
                       PluggedDevice(id: 4, vendor: 0x1234, product: 0x99, name: "Mouse", vendorName: "Acme", kinds: [7]),
                       PluggedDevice(id: 5, vendor: 0x1234, product: 0x10, name: "Acme Closed", kinds: [7]),
                       // A card reader inside a printer, with its name and number, and one that macOS hasn't looked at yet.
                       PluggedDevice(id: 6, vendor: 0x1234, product: 0x10, name: "Roadster", vendorName: "Acme", kinds: [11]),
                       PluggedDevice(id: 7, vendor: 0x1234, product: 0x10, name: "Roadster", vendorName: "Acme")]
        let plugged = USBFinder.printers(among: devices, catalog: catalog)
        check("plugged-in printers are told from everything else", plugged.map(\.printer.way) == [.usb(1), .usb(2)], "\(plugged.map(\.printer.name))")
        check("by their number, with the name they give, made fit to show", plugged.map(\.printer.name) == ["Acme Roadster", "Desk Thing"], "\(plugged.map(\.printer.name))")
        check("their profiles are DogTags' own", plugged.allSatisfy { $0.printer.profile.match?.driver?.language == .evolis })
        check("a serial number isn't in what's kept", !plugged[0].printer.id.contains("SECRET") && !plugged[0].printer.id.contains("1234:") || plugged[0].printer.id.hasPrefix("usb:4660:16:"), plugged[0].printer.id)
        // The catalog as it is, with no product numbers for Magicard.
        let reader = PluggedDevice(id: 1, vendor: 0x0C1F, product: 0, name: "Magicard Rio Pro", vendorName: "Magicard", kinds: [11])
        var printer = reader, stranger = reader, unnamed = reader
        (printer.kinds, stranger.kinds, unnamed.kinds) = ([7], [7], [7])
        (stranger.vendor, unnamed.name) = (0x05AC, "USB Device")
        check("a Magicard is told by its maker's number and its name, and nothing else is", USBFinder.printers(among: [reader, printer, stranger, unnamed], catalog: .standard).map(\.printer.name) == ["Magicard Rio Pro"])
        printer.name = "Magicard 600"
        check("one with its maker's name in its own isn't given that twice", USBFinder.printers(among: [printer], catalog: .standard).map(\.printer.name) == ["Magicard 600"])
        var moved = devices[0]
        (moved.id, moved.port) = (77, 0x300)
        check("a printer is the same one in another port", USBFinder.printers(among: [moved], catalog: catalog).first?.printer.id == plugged[0].printer.id)
        var twin = devices[0]
        twin.serial = "SECRET-9999"
        check("and another like it isn't", USBFinder.printers(among: [twin], catalog: catalog).first?.printer.id != plugged[0].printer.id)
        // Some makers give all their printers one serial number, or none.
        for serial in ["0000", nil] {
            var (left, right) = (devices[0], devices[0])
            (left.id, left.port, left.serial, right.id, right.port, right.serial) = (8, 0x1410_0000, serial, 9, 0x1420_0000, serial)
            let both = DirectPrinters.listed([USBFinder.printers(among: [left, right], catalog: catalog)])
            check("two that say they're the same one are two", Set(both.map(\.id)).count == 2 && Set(both.map(\.name)).count == 2, "\(both.map(\.name))")
            // The Mac was restarted, and lists them the other way around.
            (left.id, right.id) = (11, 10)
            let again = DirectPrinters.listed([USBFinder.printers(among: [right, left], catalog: catalog)])
            check("and each stays the one it was", again.first { $0.way == .usb(11) }?.id == both.first { $0.way == .usb(8) }?.id && again.first { $0.way == .usb(10) }?.id == both.first { $0.way == .usb(9) }?.id)
        }

        let services = [AnnouncedService(name: "Lobby", details: ["usb_MFG": "Acme", "usb_MDL": "Roadster", "adminurl": "http://lobby.local./"]),
                        AnnouncedService(name: "Lobby", details: ["USB_MFG": "Acme", "ty": "Acme Roadster"]),
                        AnnouncedService(name: "Acme Bird (2)"), AnnouncedService(name: "Office", details: ["ty": "Somebody LaserThing"]), AnnouncedService(name: "")]
        let announced = NetworkFinder.printers(among: services, catalog: catalog)
        check("announced printers are told from others, each once", announced.map(\.printer.name) == ["Lobby", "Acme Bird (2)"], "\(announced.map(\.printer.name))")
        check("and reached by the name they announced", announced.first?.printer.way == .announced(name: "Lobby", type: "_pdl-datastream._tcp", domain: "local."))
        let endless = String(repeating: "x", count: 5000), said = ["ty": String(repeating: "Roadster ", count: 5000)]
        let hostile = (0..<2000).map { AnnouncedService(name: "Acme Roadster \($0) " + endless, details: said) }
        let many = await Support.outcome {
            let printers = NetworkFinder.printers(among: hostile, catalog: catalog)
            check("(so many and no more)", printers.count == NetworkFinder.most && printers.allSatisfy { $0.printer.name.count <= 60 })
        }
        check("announcements by the thousand don't hold it up", many.seconds < 5 * Support.slack, "\(many.seconds)")

        let queues = [Support.queue("Roadster_1", "Roadster", address: "usb://Acme/Roadster?serial=SECRET-1234"), Support.queue("Laser", "LaserThing", address: "ipp://office.local/"),
                      Support.queue("Shut", "Closed", address: "usb://Acme/Closed")]
        let queued = QueueFinder.printers(among: queues, catalog: catalog)
        check("queues for printers DogTags prints to by itself are found", queued.map(\.printer.way) == [.queue("Roadster_1")] && queued.first?.printer.name == "Roadster_1 in macOS", "\(queued.map(\.printer.name))")
        check("a real browse isn't started in a check", { var told = false; let list = BonjourList(); list.browse { services, trouble in told = services.isEmpty && trouble == nil }; return told }())
    }

    // MARK: The list

    private static func checkList() async {
        let roadster = PluggedDevice(id: 1, vendor: 0x1234, product: 0x10, name: "Roadster", vendorName: "Acme", serial: "SECRET-1234", kinds: [7])
        let bird = PluggedDevice(id: 2, vendor: 0x1234, product: 0x20, name: "Bird", vendorName: "Acme", serial: "SECRET-5678", kinds: [7])
        let usb = Support.Plugged([roadster]), network = Support.Announced()
        let queues = Support.Queues([Support.queue("A", "Roadster", address: "usb://Acme/Roadster?serial=SECRET-1234"), Support.queue("B", "Bird", address: "usb://Acme/Bird?serial=SECRET-5678"),
                                     Support.queue("C", "Bird", address: "dnssd://Lobby._pdl-datastream._tcp.local./?bidi")])
        let printers = DirectPrinters(store: nil, catalog: Support.catalog, usb: USBFinder(usb, catalog: Support.catalog), network: NetworkFinder(network, catalog: Support.catalog),
                                      queues: QueueFinder(queues.look, catalog: Support.catalog, every: .seconds(60)))
        func ways() -> Set<DirectPrinter.Way> { Set(printers.printers.map(\.way)) }

        check("nothing's looked for until it's asked", printers.printers.isEmpty && usb.reads == 0 && queues.looks == 0 && !printers.isLooking && !printers.looksOnNetwork)
        printers.look()
        printers.look()
        check("then it looks", printers.isLooking || queues.looks > 0)
        check("a printer that's plugged in and has a queue is there once, plugged in", await Support.wait { ways() == [.usb(1), .queue("B"), .queue("C")] }, "\(ways())")
        check("the network isn't looked at unless somebody wants that", network.browses == 0)
        check("and it's done looking", await Support.wait { !printers.isLooking })

        let looks = queues.looks
        usb.change(to: [roadster, bird])
        check("one that's plugged in shows up, in place of its queue", await Support.wait { ways() == [.usb(1), .usb(2), .queue("C")] }, "\(ways())")
        check("and the queues are looked at again", await Support.wait { queues.looks > looks })
        usb.change(to: [bird])
        check("one that's unplugged goes", await Support.wait { ways() == [.usb(2), .queue("A"), .queue("C")] }, "\(ways())")

        printers.looksOnNetwork = true
        check("the network is looked at once it's wanted", network.browses == 1)
        network.tell?([AnnouncedService(name: "Lobby", details: ["ty": "Acme Bird"])], nil)
        check("a printer that announces itself takes its queue's place", ways() == [.usb(2), .queue("A"), .announced(name: "Lobby", type: "_pdl-datastream._tcp", domain: "local.")], "\(ways())")
        network.tell?([], NetworkTrouble.denied)
        check("macOS not letting DogTags look is told", printers.networkTrouble?.contains("Local Network") == true && ways().contains(.queue("C")))
        let old = network.tell
        printers.looksOnNetwork = false
        check("and nothing more's said once it isn't wanted", network.tell == nil && printers.networkTrouble == nil)
        old?([AnnouncedService(name: "Lobby", details: ["ty": "Acme Bird"])], "late")
        check("not even late", printers.networkTrouble == nil && ways().contains(.queue("C")), "\(ways())")

        printers.stop()
        usb.change(to: [roadster, bird])
        check("one who's still looking keeps it going", ways().contains(.usb(1)) && usb.changed != nil)
        printers.stop()
        printers.stop()
        check("the last to leave stops it, and the list stays", usb.changed == nil && ways().contains(.usb(1)) && !printers.isLooking)
        usb.change(to: [])
        printers.look()
        check("looking again starts over", await Support.wait { ways() == [.queue("A"), .queue("B"), .queue("C")] }, "\(ways())")
        printers.stop()

        var second = roadster
        (second.id, second.serial) = (9, "SECRET-4321")
        let names = DirectPrinters.listed([USBFinder.printers(among: [roadster, second], catalog: Support.catalog)]).map(\.name)
        check("two of the same are told apart", names == ["Acme Roadster (…1234)", "Acme Roadster (…4321)"], "\(names)")

        // Anything on the network can say it's at any address.
        let claiming = AnnouncedService(name: "Desk", details: ["ty": "Acme Roadster", "adminurl": "http://192.168.1.40/"])
        let all = DirectPrinters.listed([[], [], NetworkFinder.printers(among: [claiming], catalog: Support.catalog),
                                         QueueFinder.printers(among: [Support.queue("Desk", "Roadster", address: "socket://192.168.1.40:9100")], catalog: Support.catalog)])
        check("one that says it's at the address of somebody's own printer doesn't take its place", all.contains { $0.way == .queue("Desk") } && all.count == 2, "\(all.map(\.name))")
    }

    private static func checkAdded() async {
        let suite = "DTDevicesCheck", store = UserDefaults(suiteName: suite)
        defer { store?.removePersistentDomain(forName: suite) }
        store?.removePersistentDomain(forName: suite)
        func make() -> DirectPrinters { DirectPrinters(store: store, catalog: Support.catalog, usb: nil, network: nil, queues: nil) }
        let printers = make(), maker = Support.maker
        let added = try? printers.add(address: " Printer.local:9101 ", model: maker.models[0], of: maker)
        check("a printer is added by its address", added?.way == .address("printer.local", port: 9101) && added?.name == "Acme Roadster at printer.local:9101" && printers.printers == [added].compactMap(\.self), "\(String(describing: added?.name))")
        check("and remembered", make().printers == printers.printers && !make().looksOnNetwork)
        _ = try? printers.add(address: "printer.local:9101", model: maker.models[1], of: maker)
        check("added again as another model, it's still one", printers.printers.map(\.name) == ["Acme Bird at printer.local:9101"], "\(printers.printers.map(\.name))")
        func refusal(_ address: String, _ model: PrinterModel) -> String {
            do { _ = try printers.add(address: address, model: model, of: maker); return "" } catch { return error.localizedDescription }
        }
        check("what isn't an address is refused", refusal("not an address", maker.models[0]).contains("address") && refusal("", maker.models[0]).contains("address"))
        check("and so is a model DogTags doesn't print to", refusal("printer.local", maker.models[2]).contains("Acme Closed"))
        check("which changes nothing", printers.printers.count == 1)
        if let magicard = PrinterCatalog.standard.makers.first(where: { $0.id == "magicard" }), let model = magicard.models.first(where: { $0.name == "Magicard 600" }) {
            let name = (try? DirectPrinters(store: nil, usb: nil, network: nil, queues: nil).add(address: "printer.local", model: model, of: magicard))?.name
            check("a model with its maker's name in its own isn't given that twice", name == "Magicard 600 at printer.local", "\(name ?? "")")
        } else { check("(there's a Magicard 600)", false) }
        printers.looksOnNetwork = true
        check("looking on the network is remembered", make().looksOnNetwork)
        if let printer = printers.printers.first { printers.remove(printer) }
        check("a removed one is forgotten", printers.printers.isEmpty && make().printers.isEmpty)
        store?.set(Data("nonsense".utf8), forKey: "DirectPrinterAddresses")
        check("a damaged list is no list", make().printers.isEmpty)

        // The app's own, in a launch like this one.
        let shared = DirectPrinters.shared, before = UserDefaults.standard.object(forKey: "DirectPrinterAddresses") as? Data
        shared.look()
        try? await Task.sleep(for: .milliseconds(300))
        check("the app's own finds nothing real in a check", shared.printers.isEmpty && !shared.isLooking)
        let own = try? shared.add(address: "127.0.0.1:9", model: maker.models[0], of: maker)
        check("nor remembers anything", own != nil && UserDefaults.standard.object(forKey: "DirectPrinterAddresses") as? Data == before)
        if let own { shared.remove(own) }
        shared.stop()

        guard let printer = added else { return }
        let virtual = VirtualWire(VirtualPrinter(.evolis))
        let isTold = Locked(false)
        withObservationTracking { _ = shared.printers } onChange: { isTold.withLock { $0 = true } }
        DirectPrinters.standIn = ([printer], { _ in await WiredConnection.over(virtual) })
        check("whatever shows the printers is told of a stand-in", isTold.withLock { $0 })
        let way = try? await shared.connect(to: printer)
        check("a stand-in takes the place of everything", shared.printers == [printer] && way?.hearsAnswers == true)
        check("and is printed to", (try? await way?.ask(Support.question("Rlr"), within: .seconds(30), until: Support.isWhole)) == Data("OK\r".utf8))
        await way?.close()
        DirectPrinters.standIn = nil
        check("until it's taken away", shared.printers.isEmpty)
    }

    // MARK: Waiting for hours

    private static func checkPatience() async {
        // A printer that's out of cards over a weekend is looked in on five times a second.
        let (gate, open) = AsyncStream<Void>.makeStream()
        let card = Task.detached { for await _ in gate {} }, ending = DirectEnding { await card.value }
        var isOver = false
        for _ in 0..<1000 where await ending.value(within: .zero) != nil { isOver = true }
        let before = CanvasInteractionCheck.footprint()
        for _ in 0..<30_000 where await ending.value(within: .zero) != nil { isOver = true }
        let more = CanvasInteractionCheck.footprint() - before
        check("looking in on a card that waits leaves nothing in memory", more < 8 && !isOver, "\(more) MB")
        let end = Task { await Support.outcome { check("and it's told at once when it's over", await ending.value(within: .seconds(100)) != nil) }.seconds }
        try? await Task.sleep(for: .milliseconds(50))
        open.finish()
        let seconds = await end.value
        check("(at once)", seconds < 5 * Support.slack, "\(seconds)")
    }

    // MARK: Opening

    private static func checkOpening() async {
        func printer(_ way: DirectPrinter.Way) -> DirectPrinter {
            DirectPrinter(id: "x", name: "Front Desk", profile: PrinterProfile.direct(Support.maker.models[0], of: Support.maker)!, way: way)
        }
        func refusal(_ way: DirectPrinter.Way, _ opening: PrinterOpening = PrinterOpening()) async -> (error: (any Error)?, seconds: Double) {
            await Support.outcome { await (try opening.open(printer(way))).close() }
        }
        // The real ways, which a check can't use: nothing is opened, looked up or connected to.
        check("a real plug isn't touched in a check", await refusal(.usb(1)).error as? DirectError == DeviceAccess.refusal)
        for way in [DirectPrinter.Way.address("192.0.2.1", port: 9100), .address("printer.invalid", port: 9100), .address("127.0.0.1.example.invalid", port: 9100), .announced(name: "Lobby", type: "_pdl-datastream._tcp", domain: "local.")] {
            let refused = await refusal(way)
            check("nor is anything past this Mac", refused.error as? DirectError == DeviceAccess.refusal && refused.seconds < 0.5 * Support.slack, "\(way)")
        }

        var opening = PrinterOpening()
        let plugged = Locked<[Support.Pipes]>([])
        opening.plug = { _, _ in
            let pipes = Support.Pipes(printer: VirtualPrinter(.evolis))
            plugged.withLock { $0.append(pipes) }
            return pipes
        }
        let way = try? await opening.open(printer(.usb(1)))
        check("a plugged-in printer is opened", (try? await way?.ask(Support.question("Rlr"), within: .seconds(30), until: Support.isWhole)) == Data("OK\r".utf8))
        // Unplugged between two cards, then plugged in again.
        plugged.withLock { $0[0] }.turn(.unplugged)
        try? await Task.sleep(for: .milliseconds(100))
        check("and again when it went away between two cards", await Support.outcome { try await way?.send(Support.job(50_000), sent: nil) }.error == nil && plugged.withLock { $0.count == 2 && $0[1].taken.bytes == 50_000 })
        await way?.close()
        check("each of them given back", await Support.wait { plugged.withLock { $0.allSatisfy { $0.isLetGo && !$0.wasMistreated } } })

        opening.plug = { _, name in throw USBTrouble.opening(kIOReturnExclusiveAccess, name: name, holder: "usb") }
        check("one that macOS is printing to says so", Support.words(await refusal(.usb(1), opening).error).contains("macOS is printing to Front Desk"))
        opening.plug = { _, _ in
            Thread.sleep(forTimeInterval: 0.3)
            let pipes = Support.Pipes()
            plugged.withLock { $0 = [pipes] }
            return pipes
        }
        let slow = Task { [opening] in await refusal(.usb(1), opening) }
        try? await Task.sleep(for: .milliseconds(50))
        slow.cancel()
        check("one that's opened after somebody gave up is given back", await slow.value.error is CancellationError && plugged.withLock { $0.count == 1 && $0[0].isLetGo && !$0[0].wasMistreated })

        let queues = Support.Queues([Support.queue("Q", "Roadster", address: "usb://Acme/Roadster")]), given = Locked(0)
        opening.queues = queues.look
        opening.submit = { _, _, _ in given.withLock { $0 += 1 } }
        opening.waiting = { _, _ in 0 }
        check("a queue is opened, and given a job", await Support.outcome {
            let way = try await opening.open(printer(.queue("Q")))
            try await way.send(Support.job(10), sent: nil)
            await way.close()
        }.error == nil && given.withLock { $0 } == 1)
        queues.all = [Support.queue("Q", "Roadster", address: "usb://Acme/Roadster", isPaused: true)]
        check("but not while it's paused", Support.words(await refusal(.queue("Q"), opening).error).contains("paused") && given.withLock { $0 } == 1)
    }

    // MARK: macOS's list of devices

    /// What can be proved in the sandbox without touching a device: only how many there are is printed.
    private static func checkRegistry() async {
        let devices = IOKitList.read()
        print("DTDevicesCheck: macOS lists \(devices.count) USB devices")
        check("macOS's list of devices can be read in the sandbox", !devices.isEmpty && Set(devices.map(\.id)).count == devices.count && devices.allSatisfy { $0.id != 0 && $0.vendor > 0 })
        check("and says what Printer Doctor sees", devices.count == PrinterScout.usbDevices().count)
        check("what the parts of each do is in it too", devices.contains { !$0.kinds.isEmpty } && devices.allSatisfy { $0.kinds.contains(7) == (have(7, among: [$0]) == 1) })
        check("a device in it is still there, and an invented one isn't", devices.allSatisfy { IOKitPipes.isPluggedIn($0.id) } && !IOKitPipes.isPluggedIn(1) && !IOKitPipes.isPluggedIn(.max))
        // Reading only: whether each has a part that prints, or any part.
        func have(_ kind: Int?, among some: [PluggedDevice]? = nil) -> Int {
            (some ?? devices).count { device in
                let interface = IOKitPipes.interface(of: device.id, kind: kind)
                defer { if interface != 0 { IOObjectRelease(interface) } }
                return interface != 0
            }
        }
        print("DTDevicesCheck: \(have(7)) of them can print")
        check("the parts of a device are found", have(nil) > 0 && have(7) <= have(nil) && have(999) == 0, "\(have(nil))")
        let list = IOKitList()
        list.watch {}
        check("macOS agrees to tell when one is plugged in", list.isWatching)
        list.stopWatching()
        check("and to stop", !list.isWatching)
        check("DogTags runs in the sandbox", ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil)
        check("the USB library can be loaded in it", library() == true, "\(String(describing: library()))")
    }

    /// Whether the library that opens USB printers loads, found where macOS's list says it is for a part of some device. Nil when nothing's
    /// plugged in to say.
    private static func library() -> Bool? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostInterface"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let kinds = IORegistryEntryCreateCFProperty(service, "IOCFPlugInTypes" as CFString, nil, 0)?.takeRetainedValue() as? [String: String],
                  let path = kinds.first(where: { $0.key.caseInsensitiveCompare(IOKitPipes.interfaceClientID) == .orderedSame })?.value else { continue }
            return Bundle(url: URL(fileURLWithPath: "/System/Library/Extensions").appendingPathComponent(path))?.load() ?? false
        }
        return nil
    }

    // MARK: Words

    private static func checkWords() async {
        func usb(_ result: IOReturn, isPluggedIn: Bool = true, holder: String? = nil) -> String { USBTrouble.opening(result, name: "Front Desk", isPluggedIn: isPluggedIn, holder: holder).localizedDescription }
        check("a printer that's in use says by whom", usb(kIOReturnExclusiveAccess, holder: "usb").contains("macOS is printing") && usb(kIOReturnExclusiveAccess, holder: "Maker Tool").contains("“Maker Tool”")
              && usb(kIOReturnBusy).contains("Something else"))
        check("one that isn't there says so", usb(kIOReturnNoDevice).contains("isn’t plugged in") && usb(kIOReturnExclusiveAccess, isPluggedIn: false).contains("isn’t plugged in"))
        check("macOS not letting it says what to do", usb(kIOReturnNotPermitted).contains("Allow"))
        check("anything else has its number, for whoever helps", usb(kIOReturnNoMemory).contains("0xe00002bd"))
        check("who has a printer open is read out of macOS's list", USBTrouble.holder(from: "pid 123, usb") == "usb" && USBTrouble.holder(from: "pid 9, Maker, Tool") == "Maker, Tool" && USBTrouble.holder(from: "nonsense") == nil
              && USBTrouble.holder(from: "pid 1, ") == nil && USBTrouble.holder(from: nil) == nil)
        func network(_ error: NWError, isDenied: Bool = false) -> String { NetworkTrouble.reaching(error, isDenied: isDenied, name: "Front Desk").localizedDescription }
        check("the local network being off says where to turn it on", network(.dns(-65570)).contains("System Settings ▸ Privacy & Security ▸ Local Network") && network(.posix(.EHOSTUNREACH), isDenied: true) == network(.dns(-65570)))
        check("a printer that's there but refuses says so", network(.posix(.ECONNREFUSED)).contains("isn’t taking prints"))
        check("a name that isn't there says so", network(.dns(-65554)).contains("nothing on the network called Front Desk"))
        check("no network, a firewall and no answer are told apart", Set([network(.posix(.ENETDOWN)), network(.posix(.EPERM)), network(.posix(.ETIMEDOUT))]).count == 3 && network(.posix(.EHOSTUNREACH)) == network(.posix(.ETIMEDOUT)))
        check("a browse that waits for a network says nothing", BonjourList.trouble(.posix(.ENETDOWN)) == nil && BonjourList.trouble(.dns(-65570)) == NetworkTrouble.denied)
    }

    // MARK: The network, on this Mac's own ports

    /// The virtual printers of `--trouble all`, by how far each is from the first.
    private enum Trouble: UInt16 { case none, stall, dribble, hangUp, shortTempered, silent, flood }

    private static func reach(_ port: UInt16, _ trouble: Trouble, again: Bool = false) async throws -> WiredConnection {
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port + trouble.rawValue)!)
        let make: @Sendable () async throws -> any PrinterWire = { try await NetworkWire.open(to: endpoint, name: "Front Desk", patience: .seconds(30)) }
        let wire = try await make()
        return again ? await WiredConnection.over(wire, pace: Support.quick, again: make) : await WiredConnection.over(wire, pace: Support.quick)
    }

    private static func ask(_ way: WiredConnection, _ words: String = "Rlr", _ seconds: Double = 30) async throws -> Data? {
        try await way.ask(Support.question(words), within: .seconds(seconds), until: Support.isWhole)
    }

    private static func checkNetwork(_ port: UInt16) async {
        let ok = Data("OK\r".utf8), job = Support.job(3_000_000)
        do {
            var way = try await reach(port, .none)
            check("a printer on the network is reached from the sandbox, and answers", try await ask(way) == ok)
            let told = Locked(0)
            try await way.send(job) { count in told.withLock { $0 = count } }
            check("it takes a job, and still answers after it", told.withLock { $0 } == job.count, "\(told.withLock { $0 })")
            check("(it answers)", try await ask(way, "Rfv") == Data("1.0\r".utf8))
            check("closing is quick", await Support.outcome { await way.close() }.seconds < 1.5 * Support.slack)
            check("and nothing goes after it", await Support.outcome { try await way.send(job, sent: nil) }.error as? DirectError == .cutOff)

            // It reads a little and no more.
            way = try await reach(port, .stall)
            let big = Support.job(40_000_000), gone = Locked(0), sender = Task { [way] in await Support.outcome { try await way.send(big) { count in gone.withLock { $0 = count } } } }
            try? await Task.sleep(for: .seconds(2))
            let held = gone.withLock { $0 }
            check("a printer that isn't reading holds the job back", held < 12_000_000, "\(held)")
            try? await Task.sleep(for: .seconds(1))
            check("and is waited for, with no more piling up", gone.withLock { $0 } == held, "\(gone.withLock { $0 } - held)")
            let stop = await Support.outcome {
                sender.cancel()
                _ = await sender.value
            }
            check("cancelling stops that job soon", await sender.value.error is CancellationError && stop.seconds < 1 * Support.slack, "\(stop.seconds)")
            check("and closing after it is quick", await Support.outcome { await way.close() }.seconds < 1 * Support.slack)

            // The last of a job is on its way to a printer that has no room for it, and it's let go of, on a Mac that's a moment behind with its news.
            var untrue = 0, turns = 0
            let stall = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port + Trouble.stall.rawValue)!), piece = Support.job(1 << 16)
            for _ in 0..<10 {
                let wire = try await NetworkWire.open(to: stall, name: "Front Desk", patience: .seconds(30))
                var arriving: Task<(error: (any Error)?, seconds: Double), Never>, hasArrived: Locked<Bool>, pieces = 0
                repeat {
                    try await wire.write(piece)
                    let isDone = Locked(false)
                    arriving = Task.detached {
                        let outcome = await Support.outcome { try await wire.drain() }
                        isDone.withLock { $0 = true }
                        return outcome
                    }
                    (hasArrived, pieces) = (isDone, pieces + 1)
                    try? await Task.sleep(for: .milliseconds(80))
                } while hasArrived.withLock { $0 } && pieces < 200
                if pieces < 200 { turns += 1 }
                wire.queue.async { Thread.sleep(forTimeInterval: 0.12) }
                try? await Task.sleep(for: .milliseconds(70))
                await wire.letGo()
                if await arriving.value.error == nil { untrue += 1 }
            }
            check("a job that's stopped while the last of it is on its way isn't taken for sent", turns == 10 && untrue == 0, "\(untrue) of \(turns)")
            way = try await reach(port, .stall)
            let closed = Task { [way] in await Support.outcome { try await way.send(big, sent: nil) } }
            try? await Task.sleep(for: .milliseconds(500))
            check("closing lets go of one that isn't reading", await Support.outcome { await way.close() }.seconds < 1.5 * Support.slack)
            check("and ends its job", await closed.value.error != nil)

            way = try await reach(port, .dribble)
            check("an answer that dribbles in is whole", try await ask(way) == ok)
            await way.close()

            way = try await reach(port, .hangUp)
            let cut = await Support.outcome { try await way.send(big, sent: nil) }
            check("a printer that hangs up partway is told", cut.error as? DirectError == .cutOff && cut.seconds < 5 * Support.slack, "\(cut)")
            await way.close()

            way = try await reach(port, .shortTempered, again: true)
            check("one that hangs up after every answer answers", try await ask(way) == ok)
            check("(it has hung up)", await Support.wait { await way.hasHungUp })
            check("and is reached again for the next", try await ask(way) == ok)
            check("(it has hung up again)", await Support.wait { await way.hasHungUp })
            check("and for a card", await Support.outcome { try await way.send(Support.job(100), sent: nil) }.error == nil)
            await way.close()

            way = try await reach(port, .silent)
            let silent = await Support.outcome { check("(no answer)", try await ask(way, "Rlr", 1) == nil) }
            check("one that never answers isn't waited for", silent.error == nil && silent.seconds < 2 * Support.slack, "\(silent)")
            await way.close()

            way = try await reach(port, .flood)
            let flood = await Support.outcome { check("(nothing whole)", try await ask(way, "Rlr", 2) == nil) }
            let kept = (try? await way.hear(within: .zero).count) ?? 0
            check("ten megabytes of answer are neither kept nor waited for", flood.error == nil && flood.seconds < 3 * Support.slack && kept < 1 << 18, "\(flood) \(kept)")
            check("and closing ends them", await Support.outcome { await way.close() }.seconds < 1.5 * Support.slack)
        } catch {
            check("the virtual printers are there", false, "\(error)")
        }

        // Nobody's there. Port 1 of this Mac isn't used by anything DogTags starts.
        let none = NWEndpoint.hostPort(host: "127.0.0.1", port: 1)
        let refused = await Support.outcome { _ = try await NetworkWire.open(to: none, name: "Front Desk", patience: .seconds(1)) }
        check("a port nobody listens to is told in plain words", Support.words(refused.error).contains("isn’t taking prints") && refused.seconds < 3 * Support.slack, "\(refused)")
        let trying = Task { await Support.outcome { _ = try await NetworkWire.open(to: none, name: "Front Desk", patience: .seconds(30)) } }
        try? await Task.sleep(for: .milliseconds(200))
        trying.cancel()
        let given = await trying.value
        check("and giving up on it is quick", given.error is CancellationError && given.seconds < 1 * Support.slack, "\(given)")
    }

    /// Two printers at once, one of them stuck, over the network and USB.
    private static func checkTwo(_ port: UInt16) async {
        do {
            let printers = DirectPrinters(store: nil, catalog: Support.catalog, usb: nil, network: nil, queues: nil), maker = Support.maker
            let stuck = try await printers.connect(to: try printers.add(address: "127.0.0.1:\(port + Trouble.stall.rawValue)", model: maker.models[0], of: maker))
            let fine = try await printers.connect(to: try printers.add(address: "localhost:\(port)", model: maker.models[1], of: maker))
            let pipes = Support.Pipes(printer: VirtualPrinter(.evolis)), plugged = await plug(pipes)
            let waiting = Task { await Support.outcome { try await stuck.send(Support.job(40_000_000), sent: nil) } }
            let job = Support.job(2_000_000)
            let both = await Support.outcome {
                async let one: Void = fine.send(job, sent: nil)
                async let two: Void = plugged.send(job, sent: nil)
                _ = try await (one, two)
            }
            check("two printers work at once, past one that's stuck", both.error == nil && both.seconds < 5 * Support.slack && pipes.taken.bytes == job.count, "\(both)")
            let answer = try await fine.ask(Support.question("Rlr"), within: .seconds(30), until: Support.isWhole)
            check("each with its own answers", answer == Data("OK\r".utf8) && printers.printers.count == 2)
            waiting.cancel()
            check("and the stuck one is let go", await waiting.value.error is CancellationError)
            await stuck.close()
            await fine.close()
            check("and the plugged-in one", await isLetGo(plugged, pipes))
        } catch {
            check("two printers are reached", false, "\(error)")
        }
    }
}
#endif
