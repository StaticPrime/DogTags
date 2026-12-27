import Foundation

/// The files of a recipe that go in one application of a MIFARE DESFire card, and the numbers its keys have there, which the doors have to know.
public struct ChipApplication: Hashable, Sendable {
    public var number: Int
    public var files: [ChipFile]
    /// The keys by their numbers. The application's own is 0. After it come the ones each file is written and read with, in the order the badge
    /// has the files. A key that's used twice has one number.
    public var keys: [ChipFile.Key]

    /// Nil for a key that isn't one of its.
    public func number(of key: ChipFile.Key) -> Int? { keys.firstIndex { $0.isSame(as: key) } }
}

extension ChipFile {
    /// What a key is for.
    public enum Use: Hashable, Sendable, CaseIterable {
        case master, write, read
    }

    /// The numbers a card has for them.
    public static let applications = 1...0xFF_FFFF
    public static let files = 0...31
    /// The most bytes in one, which is more than most cards have room for.
    public static let mostBytes = 8_160

    /// An application's number the way door systems have it, six hexadecimal digits.
    public static func hex(_ application: Int) -> String {
        guard application >= 0 else { return "\(application)" }
        let digits = String(application, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(6 - digits.count, 0)) + digits
    }

    /// Files are made in steps of this many bytes, which is how cards give out their room.
    static let step = 32
    /// How many bytes a file is made with for words of so many bytes. There are zeros after the words.
    public static func size(for count: Int) -> Int { max((count + step - 1) / step, 1) * step }

    /// Whether it has all the keys it needs.
    var isKeyed: Bool { masterKey != .factory && writeKey != .factory && readKey != .factory }
}

extension ChipSector.Key {
    /// Whether it's the same key, whatever name it had when it was chosen.
    func isSame(as other: Self) -> Bool {
        switch (self, other) {
        case (.factory, .factory): true
        case let (.kept(id, _), .kept(otherID, _)): id == otherID
        default: false
        }
    }
}

extension ChipRecipe {
    /// The files by the application they go in. One with nothing in it for this person counts too once it has its keys, so that everybody's card
    /// has the same numbers for them.
    public var applications: [ChipApplication] {
        var applications: [ChipApplication] = []
        for file in files where file.isKeyed || !file.words.isEmpty {
            let index = applications.firstIndex { $0.number == file.application } ?? applications.count
            if index == applications.count { applications.append(ChipApplication(number: file.application, files: [], keys: [file.masterKey])) }
            applications[index].files.append(file)
            for key in [file.writeKey, file.readKey].compactMap({ $0 }) where applications[index].number(of: key) == nil { applications[index].keys.append(key) }
        }
        return applications
    }

    /// The most keys an application has.
    private static let mostKeys = 14

    /// What's wrong with its files that can be told without a card.
    var fileProblems: [ChipError] {
        guard files.contains(where: { !$0.words.isEmpty }) else { return [] }
        var problems: [ChipError] = []
        for application in applications {
            let written = application.files.filter { !$0.words.isEmpty }
            guard !written.isEmpty else { continue }
            var seen = Set<Int>()
            for file in written {
                guard ChipFile.applications.contains(file.application), ChipFile.files.contains(file.file) else {
                    problems.append(.badFile(application: file.application, file: file.file))
                    continue
                }
                let count = file.words.utf8.count
                if count > ChipFile.mostBytes { problems.append(.fileTooLong(file: file.file, count: count, most: ChipFile.mostBytes)) }
                if !seen.insert(file.file).inserted { problems.append(.filesOverlap(application: file.application, file: file.file)) }
            }
            if written.contains(where: { !$0.isKeyed }) {
                problems.append(.needsKey(application: application.number))
            } else if application.files.contains(where: { !$0.masterKey.isSame(as: application.keys[0]) || $0.hasOwnKeys != application.files[0].hasOwnKeys }) {
                problems.append(.keysDiffer(application: application.number))
            }
            if application.keys.count > Self.mostKeys { problems.append(.tooManyKeys(application: application.number)) }
        }
        return problems
    }
}

/// What goes in one application of a person's card, with the keys themselves.
struct ChipFilePlan: Sendable {
    struct Entry: Sendable {
        /// The recipe's file it's from.
        var id: UUID
        var file: Int
        var bytes: [UInt8]
        /// The number of the key it's written with, and of the one it's read with; nil when anybody may read it.
        var writer: Int
        var reader: Int?
    }

    /// The key every new application has in every place.
    static let factoryKey = [UInt8](repeating: 0, count: 16)

    var application: Int
    /// By their numbers.
    var keys: [[UInt8]]
    var hasOwnKeys: Bool
    var entries: [Entry]

    init(_ application: ChipApplication, key: (UUID) -> Data?) throws {
        self.application = application.number
        hasOwnKeys = application.files.first?.hasOwnKeys ?? false
        keys = try application.keys.map { choice in
            guard case let .kept(id, name) = choice else { throw ChipError.needsKey(application: application.number) }
            guard let kept = key(id), kept.count == Self.factoryKey.count else { throw ChipError.missingKey(name) }
            guard !kept.elementsEqual(Self.factoryKey) else { throw ChipError.needsKey(application: application.number) }
            return [UInt8](kept)
        }
        entries = application.files.filter { !$0.words.isEmpty }.map { file in
            Entry(id: file.id, file: file.file, bytes: Array(file.words.utf8), writer: application.number(of: file.writeKey) ?? 0, reader: file.readKey.flatMap(application.number(of:)))
        }
    }

    /// The same, with the keys a card with this number has.
    func forCard(_ number: [UInt8]) throws -> ChipFilePlan {
        guard hasOwnKeys else { return self }
        var plan = self
        plan.keys = try keys.map { try ChipCipher.ownKey(from: $0, for: ChipCipher.ownBytes(number: number, application: application)) }
        return plan
    }
}
