import DogTagsKit
import Foundation
import Observation

/// Data ▸ Match Photos: which file is whose, to be checked and changed before any goes into the badge.
@Observable
final class MatchPhotosModel {
    struct File: Identifiable, Hashable, Sendable {
        let id: Int
        let url: URL
        var name: String { url.lastPathComponent }
    }

    /// The lists the sheet switches between.
    enum List: CaseIterable {
        case matched, files, people
    }

    let files: [File]
    let found: PictureFiles
    let design: BadgeDesign
    let choices: [PhotoTarget.Choice]
    private let titles: [RecordID: String]
    private let places: [RecordID: Int]

    /// Whose picture each file is.
    private(set) var owners: [File.ID: RecordID] = [:]
    /// Files left out because another of the same person's is used, and whose they'd be.
    private(set) var spares: [File.ID: RecordID] = [:]
    /// The field they go in.
    var destination: PictureDestination { didSet { arrange() } }
    /// Whether people who have a picture get the new one.
    var replaces = false { didSet { arrange() } }
    var list = List.matched
    /// The file a person is being chosen for.
    var choosing: File.ID?

    /// How many have been read, while they're being added.
    private(set) var progress: Int?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored let people = RecordChooserModel()

    /// What reading the files gave.
    struct Outcome: Sendable {
        var photos: [(record: RecordID, photo: ImportedPhoto)] = []
        /// Files that couldn't be used, and why.
        var failures: [(name: String, reason: String)] = []
    }

    init(_ found: PictureFiles, matches: [PictureMatching.Match], design: BadgeDesign, titles: [String]) {
        self.found = found
        self.design = design
        files = found.pictures.enumerated().map { File(id: $0, url: $1) }
        let records = design.data.records
        self.titles = Dictionary(zip(records.map(\.id), titles), uniquingKeysWith: { first, _ in first })
        places = Dictionary(records.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        choices = design.pictureDestinations(for: .photo).map { destination in
            let name = design.pictureFieldName(of: destination), isNew = if case .newField = destination { true } else { false }
            return PhotoTarget.Choice(destination: destination, title: isNew ? "New Field “\(name)”" : name, use: design.pictureUse(of: destination))
        }
        destination = choices[0].destination
        // Of several files for one person, the first by name is used.
        var taken = Set<RecordID>()
        for match in matches where files.indices.contains(match.file) {
            guard let record = match.record else { continue }
            if taken.insert(record).inserted { owners[match.file] = record } else { spares[match.file] = record }
        }
        people.load(design.data, titles: titles)
        arrange()
        if owners.isEmpty { list = .files }
    }

    func title(of record: RecordID) -> String { titles[record] ?? "Record" }

    // MARK: The lists

    /// The files with a person, in the order the people are listed.
    private(set) var matched: [File] = []
    private(set) var unmatchedFiles: [File] = []
    /// The people with neither a file nor a picture.
    private(set) var peopleWithout: [BadgeRecord] = []
    /// How many of the people matched have a picture already.
    private(set) var alreadyThere = 0
    /// The files that would be added now.
    private(set) var toAdd: [File] = []

    /// Makes the lists again after a change.
    private func arrange() {
        let used = Set(owners.values)
        // Nobody's second file once their first is left out, or given to somebody else.
        spares = spares.filter { used.contains($0.value) }
        func place(_ file: File) -> Int { owners[file.id].flatMap { places[$0] } ?? 0 }
        matched = files.filter { owners[$0.id] != nil }.sorted { (place($0), $0.id) < (place($1), $1.id) }
        unmatchedFiles = files.filter { owners[$0.id] == nil }
        peopleWithout = design.data.records.filter { !used.contains($0.id) && !hasPicture($0.id) }
        alreadyThere = used.count(where: hasPicture)
        toAdd = matched.filter { file in owners[file.id].map { replaces || !hasPicture($0) } ?? false }
    }

    /// Whether a person has a picture in the field chosen already.
    func hasPicture(_ record: RecordID) -> Bool {
        guard case let .field(field) = destination, let place = places[record] else { return false }
        return design.data.records[place].pictures[field] != nil
    }

    // MARK: Changing them

    /// Gives a file to a person, taking the one they had from them.
    func give(_ file: File.ID, to record: RecordID) {
        for (other, owner) in owners where owner == record && other != file {
            owners[other] = nil
            spares[other] = record
        }
        owners[file] = record
        spares[file] = nil
        arrange()
    }

    /// Leaves a file out.
    func drop(_ file: File.ID) {
        owners[file] = nil
        spares[file] = nil
        arrange()
    }

    // MARK: Adding

    var isWorking: Bool { progress != nil }

    /// Reads the files, a few at a time, then hands over what they gave. Nothing is handed over after `stop`.
    func start(done: @escaping (Outcome) -> Void) {
        let files = toAdd, records = files.compactMap { owners[$0.id] }
        guard !isWorking, !files.isEmpty else { return }
        let use = (choices.first { $0.destination == destination } ?? choices[0]).use
        progress = 0
        work = Task { [weak self] in
            var photos: [Int: ImportedPhoto] = [:], outcome = Outcome()
            for await (index, result) in RecordPhotoImport.photos(from: files.map(\.url), for: use) {
                guard !Task.isCancelled, let self else { return }
                switch result {
                case let .success(photo): photos[index] = photo
                case let .failure(error): outcome.failures.append((files[index].name, error.localizedDescription))
                }
                self.progress = photos.count + outcome.failures.count
            }
            guard !Task.isCancelled, let self else { return }
            outcome.photos = photos.sorted { $0.key < $1.key }.map { (records[$0.key], $0.value) }
            outcome.failures.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            self.progress = nil
            done(outcome)
        }
    }

    /// Stops reading; nothing has changed.
    func stop() {
        work?.cancel()
        work = nil
        progress = nil
    }

    #if DEBUG
    /// Looks as if it were partway through, for a picture of it.
    func showProgress(_ count: Int) { progress = count }
    #endif

    /// The design with the photos in it. `keep` keeps a photo's bytes.
    static func adding(_ outcome: Outcome, at destination: PictureDestination, to design: BadgeDesign, keep: (ImportedPhoto) -> AssetID) -> BadgeDesign {
        var design = design
        let places = Dictionary(design.data.records.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var field: FieldID?
        for (record, photo) in outcome.photos {
            guard let place = places[record] else { continue }
            let picture = photo.picture(asset: keep(photo))
            // The first makes the field, if it's a new one.
            if let field { design.data.records[place].pictures[field] = picture } else { field = design.setPicture(picture, at: destination, in: record) }
        }
        return design
    }
}

/// Finding one person among thousands, to give a file to.
@Observable
final class RecordChooserModel {
    struct Person: Identifiable, Hashable, Sendable {
        let id: RecordID
        let title: String
    }

    /// Everyone, in the list's order.
    @ObservationIgnored private var people: [Person] = []
    @ObservationIgnored private var titles: [RecordID: String] = [:]
    @ObservationIgnored private var index = RecordSearch()
    private var isReady = false

    /// The most people listed at once.
    static let limit = 200

    func load(_ data: BadgeData, titles: [String]) {
        people = zip(data.records, titles).map { Person(id: $0.id, title: $1) }
        self.titles = Dictionary(people.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        Task { [weak self] in
            let index = await Task.detached(priority: .userInitiated) {
                var index = RecordSearch()
                index.update(to: data)
                return index
            }.value
            self?.index = index
            self?.isReady = true
        }
    }

    /// The first people who have what's typed, and whether there are more.
    func find(_ typed: String) -> (people: [Person], hasMore: Bool) {
        // Until the index is ready, everyone's listed.
        let found = isReady ? index.matches(typed)?.map { Person(id: $0, title: titles[$0] ?? "Record") } ?? people : people
        return (Array(found.prefix(Self.limit)), found.count > Self.limit)
    }
}
