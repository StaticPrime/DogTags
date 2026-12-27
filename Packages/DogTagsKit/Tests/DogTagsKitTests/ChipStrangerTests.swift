import Foundation
import Testing
@testable import DogTagsKit

/// MIFARE DESFire cards that somebody else set up in any way at all, and ones that say anything at any time. What isn't the badge's has to stay
/// as it is, whatever comes of it.
@Suite struct ChipStrangerTests {
    private typealias Card = SimulatedDESFire
    private static let ids = (0..<5).map { _ in UUID() }
    private static let key: @Sendable (UUID) -> Data? = { id in ids.firstIndex(of: id).map(bytes) }
    private static func bytes(_ number: Int) -> Data { Data(repeating: UInt8(0x11 * (number + 1)), count: 16) }
    private static func choice(_ number: Int) -> ChipFile.Key { .kept(ids[number], name: "Doors") }

    private func write(_ recipe: ChipRecipe, to channel: any ChipChannel) async -> ChipError? { await ChipSamples.error { try await ChipSession(channel).write(recipe, key: Self.key) } }

    private final class Turns: @unchecked Sendable {
        private let lock = NSLock()
        private var count = -1
        func next() -> Int { lock.withLock { count += 1; return count } }
    }

    /// Every answer in turn is changed somewhere, cut short, made longer, or another altogether. When it's said to be done it is, and the card can
    /// always be written again.
    @Test func anyAnswerCanBeWrong() async throws {
        let recipe = ChipRecipe(files: [ChipFile(application: 5, file: 1, words: "Ana Silva, 000123, and more", masterKey: Self.choice(0), writeKey: Self.choice(1), readKey: Self.choice(2)),
                                        ChipFile(application: 5, file: 2, words: "x", masterKey: Self.choice(0), writeKey: Self.choice(1))])
        let others = [Data([0x91, 0x00]), Data([0x91, 0xAF]), Data([0x91, 0xAE]), Data([0x91, 0xA0]), Data([0x91, 0x1E]), Data([0x91]), Data()]
        let whole = WatchedChip(SimulatedChip(Card(.ev3, number: ChipSamples.number)))
        #expect(await write(recipe, to: whole) == nil)
        for index in 0..<(await whole.commands.count) {
            for change in 0..<(others.count + 12) {
                let turns = Turns(), watched = WatchedChip(SimulatedChip(Card(.ev3, number: ChipSamples.number))) { _, answer in
                    guard turns.next() == index else { return answer }
                    guard change >= others.count else { return others[change] }
                    var answer = answer
                    switch change - others.count {
                    case 0: return answer.dropLast()
                    case 1: return Data(count: 8) + answer
                    case 2: return answer.dropLast(2) + Data(count: 16) + answer.suffix(2)
                    case let place: answer[(place - 3) * 2 % answer.count] ^= 0x21
                    }
                    return answer
                }
                if await write(recipe, to: watched) == nil {
                    #expect(await watched.card.desfire?.contents(ofFile: 1, in: 5, with: Self.bytes(2)) == Data(recipe.files[0].words.utf8) + Data(count: 5), "\(index) \(change)")
                    #expect(await watched.card.desfire?.contents(ofFile: 2, in: 5) == Data("x".utf8) + Data(count: 31), "\(index) \(change)")
                }
                await watched.card.putBack()
                #expect(await write(recipe, to: watched.card) == nil, "\(index) \(change)")
            }
        }
    }

    /// Nothing of another's is taken away or loses its rights, no key is changed but the one everybody knows, and what's wrong is found first.
    @Test func whatsAnothersStays() async throws {
        var random = SeededRandom(77), done = 0
        for round in 0..<3_000 {
            func pick<T>(_ from: [T]) -> T { from.randomElement(using: &random)! }
            let recipe = ChipRecipe(files: (0..<pick([1, 1, 2, 3])).map { index in
                ChipFile(application: pick([5, 5, 5, 6]), file: index + 1, words: String(repeating: "7", count: pick([1, 10, 32, 33, 40, 100])), masterKey: Self.choice(0), writeKey: Self.choice(pick([0, 1, 1, 3])),
                         readKey: pick([nil, Self.choice(1), Self.choice(2), Self.choice(2), Self.choice(2)]))
            })
            var before = Card(pick([.ev1, .ev2, .ev3]), number: ChipSamples.number, room: pick([20, 64, 100, 4_000, 4_000, 4_000]))
            before.settings = pick([0x0F, 0x0F, 0x0F, 0x0B, 0x08, 0x0D])
            before.applicationSize = pick([0, 32, 64])
            before.fileSettingsSize = pick([0, 0, 32])
            for application in 5...7 where Int.random(in: 0...3, using: &random) > 0 {
                let isRight = Bool.random(using: &random), isNew = Bool.random(using: &random)
                let keys = (0..<pick([1, 2, 3, 3, 3, 4, 5])).map { number in isNew && Bool.random(using: &random) ? Card.Key.new : .init(Self.bytes(isRight ? number : pick([0, 1, 2, 3, 4])), version: pick([0, 1, 1, 9])) }
                let contents = [Data(count: 32), Data("Ana".utf8) + Data(count: 29), Data("Ana".utf8) + Data([0, 0, 0xEE]) + Data(count: 26), Data("Zoë Silva".utf8) + Data(count: 54), Data(repeating: 0xFE, count: 16)]
                var files: [Int: Card.File] = [:]
                for file in 1...4 where Bool.random(using: &random) {
                    let rights: [UInt8] = [0, 1, 2, 3, 14, 15]
                    files[file] = pick([true, true, false]) ? .init(read: pick([1, 2, 2, 14]), write: pick([0, 1, 1]), readAndWrite: pick([15, 15, 0]), change: pick([0, 0, 1]), bytes: pick(contents))
                        : .init(type: pick([0, 0, 0, 1]), communication: pick([3, 3, 3, 0, 1]), read: pick(rights), write: pick(rights), readAndWrite: pick(rights), change: pick(rights), bytes: pick(contents))
                }
                before.applications[application] = .init(settings: pick([0x0B, 0x0B, 0x0B, 0x0F, 0x09, 0x1B, 0xEB, 0x00, 0x02]), cipher: pick([0x80, 0x80, 0x80, 0x80, 0xA0, 0x00]), keys: keys, files: files)
            }
            let chip = SimulatedChip(before), commands = pick([nil, nil, Int.random(in: 0...60, using: &random)])
            if let commands { await chip.takeAway(after: commands) }
            var error = await write(recipe, to: chip)
            if commands != nil, error == .cardGone {
                await chip.putBack()
                error = await write(recipe, to: chip)
            }
            let after = try #require(await chip.desfire), badges = Set(recipe.applications.map(\.number))
            #expect(!after.isBroken && after.settings == before.settings && after.ownKey == nil, "\(round)")
            #expect(after.applications.keys.allSatisfy { before.applications[$0] != nil || badges.contains($0) }, "\(round)")
            for (number, was) in before.applications {
                let now = try #require(after.applications[number], "\(round)")
                guard badges.contains(number) else {
                    #expect(now == was, "\(round)")
                    continue
                }
                #expect(now.settings == was.settings && now.cipher == was.cipher && now.keys.count == was.keys.count, "\(round)")
                #expect(zip(was.keys, now.keys).allSatisfy { $0 == $1 || ($0.bytes == Card.Key.new.bytes && $1.version == 1) }, "\(round)")
                for (file, old) in was.files {
                    let new = try #require(now.files[file], "\(round)")
                    var same = old
                    same.bytes = new.bytes
                    #expect(new == same && (new == old || recipe.files.contains { $0.application == number && $0.file == file }), "\(round)")
                    if new.bytes.count != old.bytes.count { #expect(was.settings == 0x0B && was.cipher == 0x80 && old.readAndWrite == 15 && old.change == 0 && new.bytes.count > old.bytes.count, "\(round)") }
                }
            }
            // A key that isn't right is given once, and the one new ones have once more at the most.
            #expect(after.refusedKeys <= (commands == nil ? 2 : 4), "\(round)")
            switch error {
            case nil:
                done += 1
                for file in recipe.files { #expect(after.applications[file.application]?.files[file.file]?.bytes.starts(with: Data(file.words.utf8)) == true, "\(round)") }
            case .isFull, .wrongFileKey: break
            default: if commands == nil { #expect(after.image == before.image, "\(round)") }
            }
        }
        #expect(done > 100)
    }
}
