import Foundation
import Testing
@testable import DogTagsKit

/// Changes to the list of records, serial numbers that count on, and searching.
@Suite struct RecordEditingTests {
    private let context = RecordSamples.context()

    // MARK: The list

    @Test func copiesFollowTheirOriginalsWithNumbersOfTheirOwn() {
        let name = DataField(name: "Name"), number = DataField(name: "Number", kind: .serial, serial: SerialFormat(prefix: "E-", digits: 3, next: 3))
        let photo = DataField(name: "Photo", kind: .picture)
        var data = RecordSamples.data([name, number, photo], [["Ana", "E-001"], ["Bo", "E-002"], ["Cy", "E-004"]])
        data.records[0].pictures[photo.id] = RecordSamples.picture()
        let originals = data.records
        let copies = data.duplicateRecords([originals[0].id, originals[2].id, UUID()])
        #expect(data.records.map { $0[name.id] } == ["Ana", "Ana", "Bo", "Cy", "Cy"])
        // E-004 is somebody's already.
        #expect(data.records.map { $0[number.id] } == ["E-001", "E-003", "E-002", "E-004", "E-005"] && data.fields[1].serial?.next == 6)
        #expect(copies == [data.records[1].id, data.records[4].id] && Set(data.records.map(\.id)).count == 5)
        #expect(data.records[1].pictures == originals[0].pictures && data.records.filter { !copies.contains($0.id) } == originals)
        let before = data
        #expect(data.duplicateRecords([]).isEmpty && data.duplicateRecords([UUID()]).isEmpty && data == before)
    }

    @Test func recordsMoveTogether() {
        let before = RecordSamples.data(["Name"], ["A", "B", "C", "D", "E"].map { [$0] })
        func moving(_ places: [Int], to place: Int) -> String {
            var data = before
            data.moveRecords(Set(places.map { before.records[$0].id }), to: place)
            return data.records.map { $0[before.fields[0].id] }.joined()
        }
        #expect(moving([0], to: 3) == "BCADE" && moving([4], to: 0) == "EABCD" && moving([1, 3], to: 5) == "ACEBD")
        #expect(moving([1, 3], to: 2) == "ABDCE" && moving([2], to: 2) == "ABCDE" && moving([2], to: 3) == "ABCDE")
        #expect(moving([0], to: 99) == "BCDEA" && moving([4], to: -3) == "EABCD" && moving([], to: 2) == "ABCDE")
    }

    @Test func numbersAreToldFromOtherText() {
        #expect(["12", "1,250.5", "-3", " 7 "].allSatisfy { BadgeData.isNumber($0, context: context) })
        #expect(!["", "12a", "555-0100", "1.2.3"].contains { BadgeData.isNumber($0, context: context) })
        #expect(BadgeData.isNumber("1.250,5", context: RecordSamples.context("de_DE")))
    }

    // MARK: Counting on

    @Test func serialNumbersCountOn() {
        func next(_ values: [String]) -> String? { SerialFormat(continuing: values).map { $0.text(for: $0.next) } }
        #expect(next(["E-00101", "E-00130", "E-00102"]) == "E-00131" && next(["1001", "1002"]) == "1003")
        #expect(next(["998", "1001"]) == "1002" && next(["007", "012"]) == "013" && next(["ID7/A", "ID12/A"]) == "ID13/A")
        #expect(next(["2026-0001", "2026-0002"]) == "2026-0003" && next(["", " 5 ", ""]) == "6")
        // Most of them say how they're written.
        #expect(next(["E-1", "E-2", "E-3", "visitor"]) == "E-4" && next(["A1", "B2", "C3"]) == nil)
        #expect(next([]) == nil && next(["", "Ana"]) == nil && next(["99999999999999999999999"]) == nil)
        #expect(SerialFormat(continuing: ["\(Int.max)"])?.next == .max)
    }

    // MARK: Searching

    @Test func recordsAreFoundByAnythingInThem() {
        let name = DataField(name: "Name"), day = DataField(name: "Issued", kind: .date), photo = DataField(name: "Photo", kind: .picture)
        let label = DataField(name: "Label", kind: .computed, formula: .combined("Badge of {Name}"))
        let data = RecordSamples.data([name, day, photo, label], [["Ana Silva", "2026-12-24"], ["Elif Yılmaz", "2027-01-02"], ["Søren Østergård", "soon"]])
        var search = RecordSearch()
        search.update(to: data, context: context)
        func found(_ typed: String) -> [Int]? { search.matches(typed).map { ids in ids.compactMap { data.index(ofRecord: $0) } } }
        #expect(found("ana") == [0] && found("SILVA ana") == [0] && found("an sil") == [0] && found("nobody") == [])
        #expect(found("yilmaz") == [1] && found("Yılmaz") == [1] && found("soren ostergard") == [2] && found("SØREN") == [2])
        #expect(found("2026-12") == [0] && found("dec 24") == [0] && found("soon") == [2] && found("badge of") == [0, 1, 2])
        #expect(found("") == nil && found("  \n") == nil && found("ana\nsilva") == [0])
        // Nothing runs from one value into the next.
        #expect(found("silva2026") == [])
    }

    @Test func searchingKeepsUpWithChanges() {
        var data = RecordSamples.data(["Name", "Job"], [["Ana", "Nurse"], ["Bo", "Guard"], ["Cy", "Nurse"]])
        var search = RecordSearch()
        search.update(to: data, context: context)
        data.records[1][data.fields[1].id] = "Nurse"
        data.records.swapAt(0, 2)
        data.records.append(BadgeRecord(values: [data.fields[0].id: "Di"]))
        search.update(to: data, context: context)
        #expect(search.matches("nurse") == data.records.prefix(3).map(\.id) && search.matches("guard") == [] && search.matches("di") == [data.records[3].id])
        data.records.removeFirst()
        search.update(to: data, context: context)
        #expect(search.matches("cy") == [] && search.matches("nurse")?.count == 2)
        data.fields.append(DataField(name: "Label", kind: .computed, formula: .combined("Works as {Job}")))
        search.update(to: data, context: context)
        #expect(search.matches("works nurse")?.count == 2)
    }
}
