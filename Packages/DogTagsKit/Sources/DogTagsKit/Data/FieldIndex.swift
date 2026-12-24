import Foundation

/// A badge's fields made ready to look up and work out: found by name and id, which computed fields use which others, and
/// which fields name a person. Made once for a set of fields, not for each record.
final class FieldIndex: Sendable {
    let fields: [DataField]
    private let byName: [String: Int]
    private let byID: [FieldID: Int]
    /// For each field, the ones its formula uses.
    private let uses: [[Int]]
    /// Where each field comes when every field is worked out after the ones it uses.
    private let rank: [Int]
    /// Fields whose formulas use themselves, directly or through others. They have no value.
    private let circular: Set<Int>
    /// The fields that name a record (see `title(of:)`).
    let fullNames: [Int]
    let firstName: Int?
    let lastName: Int?
    /// The typed text fields, in order.
    let texts: [Int]
    let hasUnknownFormulas: Bool

    init(_ fields: [DataField]) {
        self.fields = fields
        let byName = Dictionary(fields.enumerated().map { (BadgeData.key(for: $1.name), $0) }, uniquingKeysWith: { first, _ in first })
        let byID = Dictionary(fields.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.byName = byName
        self.byID = byID
        uses = fields.map { field in
            switch field.formula {
            case nil, .today?: return []
            case let .dateAfter(base, _, _, _)?: return base.flatMap { byID[$0] }.map { [$0] } ?? []
            case let .combined(text)?: return Set(FieldTokens.tokens(in: text).compactMap { byName[BadgeData.key(for: $0.name)] }).sorted()
            }
        }
        (rank, circular) = Self.order(uses)
        let roles = fields.map { $0.kind == .picture ? nil : FieldNames.role(of: $0.name) }
        // "Full Name" before "Name", which some lists use for the first name alone.
        fullNames = [FieldNames.Role.fullName, .name].flatMap { role in roles.indices.filter { roles[$0] == role } }
        firstName = roles.firstIndex(of: .firstName)
        lastName = roles.firstIndex(of: .lastName)
        texts = fields.indices.filter { fields[$0].kind == .text }
        hasUnknownFormulas = fields.contains(where: \.hasUnknownFormula)
    }

    func index(named name: String) -> Int? { byName[BadgeData.key(for: name)] }
    func index(of id: FieldID) -> Int? { byID[id] }
    func isCircular(_ index: Int) -> Bool { circular.contains(index) }
    /// The fields a computed field's formula uses.
    func uses(of index: Int) -> [Int] { uses[index] }

    /// The computed fields to work out for one of them: the ones it uses, however far down, before itself.
    func steps(for index: Int) -> [Int] {
        if uses[index].isEmpty { return [index] }
        return reached(from: [index]).filter { fields[$0].kind == .computed }.sorted { rank[$0] < rank[$1] }
    }

    /// Fields, and every field theirs use.
    func reached(from starts: [Int]) -> Set<Int> {
        var reached = Set(starts), waiting = Array(reached)
        while let next = waiting.popLast() {
            for used in uses[next] where reached.insert(used).inserted { waiting.append(used) }
        }
        return reached
    }

    /// Each field's place in an order that has every field after the ones it uses, and the fields that use themselves
    /// (Tarjan's strongly connected components). It keeps its own stack: a damaged file can chain any number of fields.
    private static func order(_ uses: [[Int]]) -> (rank: [Int], circular: Set<Int>) {
        var rank = [Int](repeating: 0, count: uses.count), circular = Set<Int>(), placed = 0
        var found = [Int](repeating: -1, count: uses.count), lowest = found, isOpen = [Bool](repeating: false, count: uses.count)
        var open: [Int] = [], count = 0
        for start in uses.indices where found[start] < 0 {
            var path = [(field: start, next: 0)]
            while let (field, next) = path.last {
                if next == 0 {
                    found[field] = count
                    lowest[field] = count
                    count += 1
                    open.append(field)
                    isOpen[field] = true
                }
                if next < uses[field].count {
                    path[path.count - 1].next += 1
                    let used = uses[field][next]
                    if found[used] < 0 {
                        path.append((used, 0))
                    } else if isOpen[used] {
                        lowest[field] = min(lowest[field], found[used])
                    }
                    if used == field { circular.insert(field) }
                    continue
                }
                path.removeLast()
                if let parent = path.last?.field { lowest[parent] = min(lowest[parent], lowest[field]) }
                guard lowest[field] == found[field] else { continue }
                var loop: [Int] = []
                repeat {
                    let member = open.removeLast()
                    isOpen[member] = false
                    rank[member] = placed
                    placed += 1
                    loop.append(member)
                } while loop.last != field
                if loop.count > 1 { circular.formUnion(loop) }
            }
        }
        return (rank, circular)
    }

    // MARK: One for each set of fields

    private static let recent = Recent()

    private final class Recent: @unchecked Sendable {
        let lock = NSLock()
        var indexes: [FieldIndex] = []
    }

    /// The index for `fields`: one made lately, when it was for the same ones.
    static func index(for fields: [DataField]) -> FieldIndex {
        recent.lock.lock()
        defer { recent.lock.unlock() }
        // Arrays that share their storage are equal without a look inside, as a badge's fields are from call to call.
        if let place = recent.indexes.lastIndex(where: { $0.fields == fields }) { return recent.indexes[place] }
        let index = FieldIndex(fields)
        if recent.indexes.count >= 8 { recent.indexes.removeFirst() }
        recent.indexes.append(index)
        return index
    }
}
