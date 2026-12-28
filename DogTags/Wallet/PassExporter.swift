import DogTagsKit
import Foundation

/// Whose passes an export makes.
nonisolated enum PassChoice: Hashable, CaseIterable, Sendable {
    case all, selected
    /// The person on the card.
    case shown
}

/// How an export of several passes is saved.
nonisolated enum PassSaving: Hashable, Sendable {
    /// A file for each person, in a folder.
    case files
    /// One file with all of them, for one phone.
    case bundle
}

/// Signs one pass at a time, so macOS never has two questions about the key up at once. Once it's failed, nothing more is asked: somebody who said no
/// isn't asked again for everyone else.
nonisolated final class PassSigner: WalletSigning, @unchecked Sendable {
    let issuer: WalletIssuer
    private let signer: any WalletSigning
    private let lock = NSLock()
    private var failure: (any Error)?

    init(_ signer: any WalletSigning) {
        self.signer = signer
        issuer = signer.issuer
    }

    func signature(for manifest: Data, on date: Date) throws -> Data {
        try lock.withLock {
            if let failure { throw failure }
            do { return try signer.signature(for: manifest, on: date) } catch {
                failure = error
                throw error
            }
        }
    }

    /// Whether it's signing that failed, which is nobody's pass in particular.
    var hasFailed: Bool { lock.withLock { failure != nil } }

    /// Signs something that's no pass.
    func tryOut(on date: Date) throws { _ = try signature(for: Data("{}".utf8), on: date) }
}

/// Why somebody's pass couldn't be made, with whose it is.
nonisolated struct PassFailure: Error, LocalizedError {
    let name: String
    let reason: any Error

    var errorDescription: String? { "\(name): \(reason.localizedDescription)" }
}

/// Makes a person's pass. A check has its own.
typealias PassMaking = @Sendable (_ record: BadgeRecord, _ design: BadgeDesign, _ assets: AssetStore, _ signer: any WalletSigning, _ context: ValueContext) throws -> Data

/// An export of people's passes: a file each, named after them, or one with a few people's.
nonisolated struct PassExporter: Sendable {
    let run: BadgeRun
    let records: [BadgeRecord]
    /// The files when there's one each, in the same order. No two have the same name.
    let files: [String]
    private let names: [String]
    private let design: BadgeDesign
    private let signer: PassSigner
    private let make: PassMaking

    /// `records` are in the badge's order.
    init(run: BadgeRun, records: [BadgeRecord], signer: PassSigner, make: @escaping PassMaking = PassExporter.usual) {
        self.run = run
        self.records = records
        self.signer = signer
        self.make = make
        names = run.people(records).map(\.name)
        files = ExportFileNames.unique(names).map { "\($0).\(WalletPassFile.fileExtension)" }
        design = run.design.withOnlyItsPass
    }

    static let usual: PassMaking = { record, design, assets, signer, context in
        try WalletPassFile.data(for: record, in: design, assets: assets, signer: signer, date: context.date, context: context)
    }

    private func pass(_ index: Int) throws -> Data {
        do { return try make(records[index], design, run.assets, signer, run.context) } catch {
            throw signer.hasFailed || error is CancellationError ? error : PassFailure(name: names[index], reason: error)
        }
    }

    /// Writes the only person's pass where a save panel said.
    @concurrent func writeOne(to url: URL, progress: WorkProgress) async throws {
        let data = try await PictureWork.run { try pass(0) }
        try Task.checkCancellation()
        try Self.save(data, to: url)
        progress.add()
    }

    /// Writes a file for each person into a folder, a few at a time, and keeps none of them in memory. The files written before it's canceled, or
    /// before one fails, stay, each of them whole; `progress` counts them.
    @concurrent func writeFiles(to folder: URL, progress: WorkProgress) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            var next = 0
            func addNext() {
                guard next < records.count else { return }
                let index = next
                next += 1
                group.addTask {
                    try await PictureWork.run {
                        let data = try pass(index)
                        try Task.checkCancellation()
                        try Self.save(data, to: folder.appendingPathComponent(files[index]))
                        progress.add()
                    }
                }
            }
            for _ in 0..<PictureWork.parallelism * 2 { addNext() }
            while try await group.next() != nil { addNext() }
        }
    }

    /// Writes one file with everybody's pass in it. There are few enough to hold.
    @concurrent func writeBundle(to url: URL, progress: WorkProgress) async throws {
        var passes: [(name: String, pass: Data)] = []
        for index in records.indices {
            passes.append((files[index], try await PictureWork.run { try pass(index) }))
            progress.add()
        }
        let bundle = try WalletPassBundle.data(of: passes)
        try Task.checkCancellation()
        try Self.save(bundle, to: url)
    }

    /// Saves a file whole, or leaves none. Some disks can't take a working copy first, and there one that fails part of the way is taken away again.
    private static func save(_ data: Data, to url: URL) throws {
        let wasThere = FileManager.default.fileExists(atPath: url.path)
        do { try FinishedFile.save(data, to: url) } catch {
            if !wasThere { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    /// The files that would be written over in a folder.
    func existing(in folder: URL) -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            // A drop box takes files and doesn't list them, but each can be asked for by its name.
            return files.filter { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
        }
        let there = Set(names.map(Self.key))
        return files.filter { there.contains(Self.key($0)) }
    }

    /// What names are compared by on most Macs' disks.
    private static func key(_ name: String) -> String { name.folding(options: .caseInsensitive, locale: nil).precomposedStringWithCanonicalMapping }
}

nonisolated extension BadgeDesign {
    /// The badge with its fields and its pass, and nobody in it: quick to fill in for each of thousands. There's nothing on its card, unless the pass
    /// shows that: then it has its front.
    var withOnlyItsPass: BadgeDesign {
        var design = BadgeDesign.blank()
        if pass?.showsCard == true {
            design = .blank(stock: stock, orientation: orientation)
            design.front = front
        }
        design.data = BadgeData(fields: data.fields)
        design.pass = pass
        return design
    }

    /// Whether making the pass takes the keys that codes are signed with: for its own code, or for one on the card it shows.
    var passNeedsKeys: Bool { pass?.code?.signing != nil || withOnlyItsPass.hasSignedCodes }
}
