import Foundation
import Testing
@testable import DogTagsKit

/// The connection above a wire: sending in pieces and in turn, stopping, hearing, asking and letting go.
struct WiredConnectionTests {
    private static let brisk: WiredConnection.Pace = {
        var pace = WiredConnection.Pace()
        pace.lookEvery = .milliseconds(20)
        pace.looksMissed = 3
        pace.rest = .milliseconds(5)
        pace.quiet = .milliseconds(20)
        return pace
    }()

    private final class Marks: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [Int] = []
        func add(_ mark: Int) { lock.withLock { kept.append(mark) } }
        var all: [Int] { lock.withLock { kept } }
    }

    private func connection(_ wire: FakeWire, again: (@Sendable () async throws -> any PrinterWire)? = nil) async -> WiredConnection {
        await .over(wire, pace: Self.brisk, again: again)
    }

    private func job(_ count: Int, _ seed: UInt8 = 0) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 7) &+ seed }) }

    private func error(_ work: () async throws -> Void) async -> (any Error)? {
        do { try await work(); return nil } catch { return error }
    }

    // MARK: Sending

    @Test func sendsAJobInPiecesAndCountsThem() async throws {
        let wire = FakeWire(), way = await connection(wire), marks = Marks(), data = job(2500)
        // A slice of something larger, whose bytes don't start at 0.
        let slice = (Data([1, 2, 3]) + data).dropFirst(3)
        try await way.send(slice) { marks.add($0) }
        #expect(wire.taken == data)
        #expect(wire.pieceCounts == [1000, 1000, 500])
        #expect(marks.all == [1000, 2000, 2500])
        try await way.send(Data(), sent: nil)
        #expect(wire.pieceCounts.count == 3)
        await way.close()
    }

    @Test func aSecondJobWaitsForTheFirst() async throws {
        let wire = FakeWire(), way = await connection(wire), marks = Marks()
        wire.fill()
        let first = Task { try await way.send(job(1500, 1), sent: nil); marks.add(1) }
        #expect(await eventually { wire.isWaiting })
        let rest = (2...6).map { number in
            Task { try await way.send(job(10, UInt8(number)), sent: nil); marks.add(number) }
        }
        try await Task.sleep(for: .milliseconds(30))
        #expect(wire.pieceCounts == [1000] && marks.all.isEmpty)
        wire.empty()
        try await first.value
        for task in rest { try await task.value }
        #expect(marks.all.first == 1 && Set(marks.all) == Set(1...6))
        #expect(wire.taken.prefix(1500) == job(1500, 1) && wire.taken.count == 1550 && wire.clashes == 0)
        await way.close()
    }

    @Test func aFullPrinterIsWaitedForAsLongAsItsThere() async throws {
        let wire = FakeWire(), way = await connection(wire)
        wire.fill()
        let sending = Task { try await way.send(job(3000), sent: nil) }
        // Many times longer than one that's gone is given.
        #expect(await eventually { wire.looks > 20 })
        #expect(wire.timesLetGo == 0)
        wire.empty()
        try await sending.value
        #expect(wire.taken == job(3000))
        await way.close()
    }

    @Test func onesThatAreGoneArentWaitedForLong() async throws {
        let wire = FakeWire(), way = await connection(wire)
        wire.fill()
        wire.goQuiet()
        let error = await error { try await way.send(job(3000), sent: nil) }
        #expect(error as? DirectError == .cutOff)
        #expect(wire.timesLetGo > 0)
        await way.close()
    }

    @Test func itIsntSentUntilItHasArrived() async throws {
        let wire = FakeWire(), way = await connection(wire), marks = Marks()
        wire.holdsBack = true
        let sending = Task { try await way.send(job(100), sent: nil); marks.add(1) }
        #expect(await eventually { wire.isWaiting })
        #expect(marks.all.isEmpty)
        wire.empty()
        try await sending.value
        #expect(marks.all == [1])
        // The printer goes while the last of it is on its way.
        wire.holdsBack = true
        let second = Task { try await way.send(job(100), sent: nil) }
        #expect(await eventually { wire.isWaiting })
        wire.fail()
        #expect(await error { try await second.value } as? DirectError == .cutOff)
        await way.close()
    }

    @Test func aPrinterThatGoesPartwayCutsTheJobOff() async throws {
        let wire = FakeWire(), way = await connection(wire)
        wire.fill()
        let sending = Task { try await way.send(job(5000), sent: nil) }
        #expect(await eventually { wire.isWaiting })
        wire.fail(DirectError.notReached("Unplugged."))
        #expect(await error { try await sending.value } as? DirectError == .notReached("Unplugged."), "nothing had gone yet, so the wire's own words say it best")

        let other = FakeWire(), second = await connection(other), marks = Marks()
        let sending2 = Task {
            try await second.send(job(5000)) { count in
                marks.add(count)
                if count == 2000 { other.fill() }
            }
        }
        #expect(await eventually { other.isWaiting })
        other.fail(DirectError.notReached("Unplugged."))
        #expect(await error { try await sending2.value } as? DirectError == .cutOff)
        #expect(marks.all == [1000, 2000])
        // What's half sent spoils whatever comes after it.
        #expect(await error { try await second.send(job(10), sent: nil) } as? DirectError == .cutOff)
        await way.close()
        await second.close()
    }

    // MARK: Stopping

    @Test func cancelStopsAJobThatsWaiting() async throws {
        let wire = FakeWire(), way = await connection(wire)
        wire.fill()
        let sending = Task { try await way.send(job(5000), sent: nil) }
        #expect(await eventually { wire.isWaiting })
        sending.cancel()
        #expect(await error { try await sending.value } is CancellationError)
        #expect(wire.timesLetGo > 0, "the printer has half a job, so it's let go of")
        #expect(await error { try await way.send(job(10), sent: nil) } as? DirectError == .cutOff)
        await way.close()
    }

    @Test func cancellingOneInLineLeavesTheOthers() async throws {
        let wire = FakeWire(), way = await connection(wire)
        wire.fill()
        let first = Task { try await way.send(job(100, 1), sent: nil) }
        #expect(await eventually { wire.isWaiting })
        let second = Task { try await way.send(job(100, 2), sent: nil) }, third = Task { try await way.send(job(100, 3), sent: nil) }
        try await Task.sleep(for: .milliseconds(20))
        second.cancel()
        #expect(await error { try await second.value } is CancellationError)
        #expect(wire.timesLetGo == 0)
        wire.empty()
        try await first.value
        try await third.value
        #expect(wire.taken == job(100, 1) + job(100, 3))
        // One that's cancelled before it starts sends nothing, and spoils nothing.
        let never = Task { try? await Task.sleep(for: .seconds(5)); try await way.send(job(100, 4), sent: nil) }
        never.cancel()
        #expect(await error { try await never.value } is CancellationError)
        try await way.send(job(100, 5), sent: nil)
        #expect(wire.taken == job(100, 1) + job(100, 3) + job(100, 5))
        await way.close()
    }

    @Test func closingLetsGoWhateverIsGoingOn() async throws {
        let wire = FakeWire(), way = await connection(wire)
        wire.fill()
        let sending = Task { try await way.send(job(5000), sent: nil) }
        #expect(await eventually { wire.isWaiting })
        let inLine = Task { try await way.send(job(10), sent: nil) }
        let hearing = Task { try await way.hear(within: .ages) }
        let asking = Task { try await way.ask(Data("How are you?".utf8), within: .ages) { !$0.isEmpty } }
        try await Task.sleep(for: .milliseconds(30))
        await way.close()
        #expect(await error { try await sending.value } as? DirectError == .cutOff)
        #expect(await error { try await inLine.value } as? DirectError == .cutOff)
        #expect(try await hearing.value.isEmpty)
        _ = try? await asking.value
        #expect(await error { try await way.send(job(10), sent: nil) } as? DirectError == .cutOff)
        #expect(try await way.hear(within: .milliseconds(1)).isEmpty)
        let count = wire.timesLetGo
        await way.close()
        #expect(wire.timesLetGo == count, "closing it again does nothing")
    }

    @Test func oneThatsForgottenIsLetGoOf() async throws {
        let wire = FakeWire()
        var way: WiredConnection? = await connection(wire)
        try await way?.send(job(10), sent: nil)
        way = nil
        #expect(await eventually { wire.timesLetGo > 0 })
    }

    // MARK: Between jobs

    @Test func aPrinterThatHangsUpBetweenJobsIsReachedAgain() async throws {
        let first = FakeWire(), second = FakeWire(), marks = Marks()
        let way = await connection(first) { marks.add(1); return second }
        try await way.send(job(100), sent: nil)
        first.say("left over")
        #expect(await eventually { await !way.unheard.isEmpty })
        first.hangUp()
        #expect(await eventually { await way.hasHungUp })
        try await way.send(job(200), sent: nil)
        #expect(second.taken == job(200) && first.taken == job(100) && marks.all == [1])
        #expect(first.timesLetGo > 0 && second.timesLetGo == 0)
        #expect(try await way.hear(within: .zero).isEmpty, "what the old one said is gone")
        second.say("hello")
        #expect(try await way.hear(within: .ages) == Data("hello".utf8))
        await way.close()
        #expect(second.timesLetGo > 0)
    }

    @Test func oneThatCantBeReachedAgainSaysSoAndCanBeTriedLater() async throws {
        let first = FakeWire(), second = FakeWire(), marks = Marks()
        let way = await connection(first) {
            marks.add(1)
            if marks.all.count == 1 { throw DirectError.notReached("It’s off.") }
            return second
        }
        first.hangUp()
        #expect(await eventually { await way.hasHungUp })
        #expect(await error { try await way.send(job(10), sent: nil) } as? DirectError == .notReached("It’s off."))
        try await way.send(job(10), sent: nil)
        #expect(second.taken == job(10))
        await way.close()

        let only = FakeWire(), once = await connection(only)
        only.hangUp()
        #expect(await eventually { await once.hasHungUp })
        guard case .notReached = await error({ try await once.send(job(10), sent: nil) }) as? DirectError else { return #expect(Bool(false)) }
        await once.close()
    }

    // MARK: Hearing

    @Test func hearsWhatComesAndWaitsNoLongerThanItsTold() async throws {
        let wire = FakeWire(), way = await connection(wire)
        let start = ContinuousClock.now
        #expect(try await way.hear(within: .milliseconds(50)).isEmpty)
        #expect(ContinuousClock.now - start >= .milliseconds(50))
        let hearing = Task { try await way.hear(within: .ages) }
        try await Task.sleep(for: .milliseconds(20))
        wire.say("one")
        #expect(try await hearing.value == Data("one".utf8))
        wire.say("two")
        wire.say("three")
        #expect(await eventually { await way.unheard.count == 8 })
        #expect(try await way.hear(within: .zero) == Data("twothree".utf8))
        let cancelled = Task { try await way.hear(within: .ages) }
        try await Task.sleep(for: .milliseconds(10))
        cancelled.cancel()
        #expect(await error { _ = try await cancelled.value } is CancellationError)
        await way.close()
    }

    @Test func oneThatNeverStopsTalkingIsntKeptWhole() async throws {
        let wire = FakeWire(), way = await connection(wire)
        for _ in 0..<160 { wire.say(Data(repeating: 1, count: 1 << 16)) }
        #expect(await eventually { await way.unheard.count >= 1 << 16 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(await way.unheard.count <= 1 << 17, "ten megabytes aren't kept")
        // It can still be sent to, and asked.
        try await way.send(job(10), sent: nil)
        #expect(try await way.ask(Data("?".utf8), within: .milliseconds(300)) { _ in false } == nil)
        await way.close()
    }

    @Test func oneThatTalksWhileItPrintsIsAlwaysListenedTo() async throws {
        // It says something for each piece it takes, and takes no more until that's been heard, as over a cable.
        let wire = FakeWire(), way = await connection(wire)
        wire.reply = { _ in Data(repeating: 65, count: 100) }
        wire.mostUnread = 20
        for _ in 0..<200 { try await way.send(job(10_000), sent: nil) }
        #expect(wire.taken.count == 2_000_000)
        #expect(await way.unheard.count <= 1 << 17)
        await way.close()
    }

    @Test func onesThatOnlySendNeverHear() async throws {
        let wire = FakeWire(hearsAnswers: false), way = await connection(wire)
        wire.say("something")
        #expect(!way.hearsAnswers)
        #expect(try await way.hear(within: .ages).isEmpty)
        #expect(try await way.ask(Data("?".utf8), within: .ages) { _ in true } == nil)
        #expect(wire.taken.isEmpty, "there's no use in asking")
        await way.close()
    }

    // MARK: Asking

    @Test func asksAndPutsAnAnswerTogether() async throws {
        let wire = FakeWire(), way = await connection(wire)
        wire.say("left from before")
        #expect(await eventually { await !way.unheard.isEmpty })
        wire.reply = { _ in
            for piece in ["it's ", "all ", "right."] { wire.say(piece) }
            return nil
        }
        let answer = try await way.ask(Data("How are you?".utf8), within: .ages) { $0.last == UInt8(ascii: ".") }
        #expect(answer == Data("it's all right.".utf8))
        #expect(wire.taken == Data("How are you?".utf8))
        await way.close()
    }

    @Test func oneThatDoesntAnswerIsntWaitedForForever() async throws {
        let wire = FakeWire(), way = await connection(wire)
        #expect(try await way.ask(Data("?".utf8), within: .milliseconds(60)) { _ in true } == nil)
        await way.close()
        // One that hangs up instead isn't waited for at all. (Another one, since the first question can still be on its way on a busy Mac.)
        let other = FakeWire(), second = await connection(other)
        other.reply = { _ in other.hangUp(); return nil }
        #expect(try await second.ask(Data("?".utf8), within: .ages) { _ in true } == nil)
        await second.close()
    }

    @Test func aLateAnswerIsntTakenForTheNextOnes() async throws {
        let wire = FakeWire(), way = await connection(wire)
        #expect(try await way.ask(Data("first".utf8), within: .milliseconds(20)) { _ in true } == nil)
        wire.reply = { $0 == Data("second".utf8) ? Data("the second".utf8) : nil }
        wire.say("the first")
        #expect(await eventually { await !way.unheard.isEmpty })
        #expect(try await way.ask(Data("second".utf8), within: .ages) { !$0.isEmpty } == Data("the second".utf8))
        await way.close()
    }

    @Test func whatWasSaidOfSomethingElseIsntAnAnswer() async throws {
        // A printer keeps what nobody took over USB, and gives it to whoever opens it next. It can also have something to say of a job.
        enum Before: CaseIterable { case another, anotherAndHungUp, job }
        var pace = Self.brisk
        pace.quiet = .ages
        for before in Before.allCases {
            let first = FakeWire(), second = FakeWire(), way = await WiredConnection.over(first, pace: pace) { second }
            if before == .anotherAndHungUp {
                first.hangUp()
                #expect(await eventually { await way.hasHungUp })
            }
            if before != .another { try await way.send(job(10), sent: nil) }
            let wire = before == .anotherAndHungUp ? second : first, taken = wire.taken
            let asking = Task { try await way.ask(Data("?".utf8), within: .ages) { !$0.isEmpty } }
            try await Task.sleep(for: .milliseconds(30))
            wire.say("of something else")
            #expect(await eventually { wire.isAllHeard })
            try await Task.sleep(for: .milliseconds(30))
            #expect(wire.taken == taken, "nothing's asked until the printer has been quiet for a while")
            asking.cancel()
            #expect(await error { _ = try await asking.value } is CancellationError)
            await way.close()
        }
    }

    /// A printer that lets go while the Mac sleeps isn't heard to, and the next card would go nowhere.
    @Test func oneThatWasLeftWhileTheMacSleptIsReachedAgain() async throws {
        let wires = [FakeWire(), FakeWire(), FakeWire()], asleep = Marks(), reached = Marks()
        var pace = Self.brisk
        pace.asleep = { .seconds(asleep.all.reduce(0, +)) }
        let way = await WiredConnection.over(wires[0], pace: pace) {
            reached.add(1)
            return wires[reached.all.count]
        }
        try await way.send(job(10, 1), sent: nil)
        try await way.send(job(10, 2), sent: nil)
        #expect(reached.all.isEmpty && wires[0].taken.count == 20)
        asleep.add(60)
        try await way.send(job(10, 3), sent: nil)
        try #require(wires[0].taken.count == 20 && wires[0].timesLetGo > 0 && wires[1].taken == job(10, 3), "it went to one that had let go")
        try await way.send(job(10, 4), sent: nil)
        #expect(reached.all.count == 1 && wires[1].taken.count == 20, "once is enough")

        // It sleeps in the middle of a card, which the printer waits for. That it took the rest says that it's there.
        wires[1].fill()
        let sending = Task { try await way.send(job(1500, 5), sent: nil) }
        #expect(await eventually { wires[1].isWaiting })
        asleep.add(60)
        wires[1].empty()
        try await sending.value
        try await way.send(job(10, 6), sent: nil)
        #expect(reached.all.count == 1 && wires[1].taken.count == 1530)

        // A question is no different.
        wires[2].reply = { _ in Data("OK".utf8) }
        asleep.add(60)
        #expect(try await way.ask(Data("?".utf8), within: .seconds(600)) { _ in true } == Data("OK".utf8))
        #expect(reached.all.count == 2 && wires[2].taken == Data("?".utf8))
        await way.close()

        // With no way to reach it again, the one there is has to do.
        let only = FakeWire(), last = await WiredConnection.over(only, pace: pace)
        asleep.add(60)
        try await last.send(job(10), sent: nil)
        #expect(only.taken == job(10))
        await last.close()
    }

    @Test func whatOneThatHungUpSaysLastIsntHeardFromTheNext() async throws {
        let first = FakeWire(), second = FakeWire(), way = await connection(first) { second }
        // It's let go of after a question that couldn't be put, and only then gives what it was still saying.
        first.lastWords = Data("old".utf8)
        first.fail()
        _ = await error { _ = try await way.ask(Data("?".utf8), within: .ages) { _ in true } }
        try await way.send(job(10), sent: nil)
        #expect(second.taken == job(10))
        #expect(await eventually { first.hasSaidLast })
        try await Task.sleep(for: .milliseconds(30))
        #expect(await way.unheard.isEmpty)
        await way.close()
    }

    @Test func aBusyPrinterIsAskedOnceAndNotHeldUpFor() async throws {
        let wire = FakeWire(), way = await connection(wire)
        wire.reply = { $0 == Data("?".utf8) ? Data("!".utf8) : nil }
        wire.fill()
        let sending = Task { try await way.send(job(3000), sent: nil) }
        #expect(await eventually { wire.isWaiting })
        for _ in 0..<5 { #expect(try await way.ask(Data("?".utf8), within: .milliseconds(20)) { _ in true } == nil) }
        wire.empty()
        try await sending.value
        #expect(try await way.ask(Data("?".utf8), within: .ages) { _ in true } == Data("!".utf8))
        #expect(wire.taken.dropFirst(3000) == Data("??".utf8), "the one that waited its turn, and the last")
        #expect(wire.taken.prefix(3000) == job(3000) && wire.clashes == 0)
        await way.close()
    }

    @Test func givingUpOnAnAnswerLeavesTheConnection() async throws {
        let wire = FakeWire(), way = await connection(wire)
        wire.fill()
        let asking = Task { try await way.ask(Data("?".utf8), within: .ages) { _ in true } }
        #expect(await eventually { wire.isWaiting })
        asking.cancel()
        #expect(await error { _ = try await asking.value } is CancellationError)
        #expect(wire.timesLetGo == 0)
        wire.empty()
        try await way.send(job(10), sent: nil)
        #expect(wire.taken == Data("?".utf8) + job(10))
        await way.close()
    }

    @Test func aPrinterThatsGoneWhenItsAskedSaysSoWithoutSpeakingOfACard() async throws {
        let wire = FakeWire(), way = await connection(wire)
        wire.fail()
        guard case let .notReached(words) = await error({ _ = try await way.ask(Data("?".utf8), within: .ages) { _ in true } }) as? DirectError else { return #expect(Bool(false)) }
        #expect(!words.contains("partway"))
        await way.close()
    }

    @Test func manyAskingAtOnceEachGetTheirOwnAnswer() async throws {
        let wire = FakeWire(), way = await connection(wire)
        wire.reply = { Data("re: ".utf8) + $0 + Data(".".utf8) }
        try await withThrowingTaskGroup(of: Bool.self) { group in
            for number in 0..<20 {
                group.addTask {
                    try await way.ask(Data("\(number)".utf8), within: .ages) { $0.last == UInt8(ascii: ".") } == Data("re: \(number).".utf8)
                }
            }
            for try await isRight in group { #expect(isRight) }
        }
        #expect(wire.clashes == 0)
        await way.close()
    }

    // MARK: All at once

    /// Jobs, questions and cancels at random, over wires that fill up, hang up and fail: nothing hangs, traps or overlaps.
    @Test func nothingHangsWhateverHappens() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for seed in 0..<40 {
                group.addTask {
                    var numbers = Numbers(seed: UInt64(seed) + 1)
                    let wires = (0..<3).map { _ in FakeWire(pieceSize: 50) }, used = Marks()
                    wires.forEach { $0.reply = { _ in Data("ok".utf8) } }
                    let way = await connection(wires[0]) {
                        used.add(1)
                        guard used.all.count < 3 else { throw DirectError.notReached("Off.") }
                        return wires[used.all.count]
                    }
                    var tasks: [Task<Void, any Error>] = []
                    for _ in 0..<30 {
                        let wire = wires[min(used.all.count, 2)]
                        switch numbers.next(9) {
                        case 0: wire.fill()
                        case 1: wire.empty()
                        case 2: if numbers.next(4) == 0 { wire.hangUp() }
                        case 3: if numbers.next(8) == 0 { wire.fail() }
                        case 4: tasks.randomElement(using: &numbers)?.cancel()
                        case 5: tasks.append(Task { _ = try await way.ask(Data("?".utf8), within: .milliseconds(5)) { _ in true } })
                        case 6: tasks.append(Task { _ = try await way.hear(within: .milliseconds(5)) })
                        default:
                            let count = numbers.next(300)
                            tasks.append(Task { try await way.send(Data(count: count), sent: nil) })
                        }
                        if numbers.next(3) == 0 { try await Task.sleep(for: .milliseconds(1)) }
                    }
                    await way.close()
                    for task in tasks { _ = await task.result }
                    #expect(wires.allSatisfy { $0.clashes == 0 })
                }
            }
            try await group.waitForAll()
        }
    }
}

/// Numbers that look random and are the same every time.
struct Numbers: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func next(_ limit: Int) -> Int { Int(next() % UInt64(limit)) }
}
