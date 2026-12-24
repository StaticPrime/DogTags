import Foundation
import Testing
@testable import DogTagsKit

/// When layers show, by what's in a record.
@Suite struct RecordRuleTests {
    private func isMet(_ value: String, _ test: RuleTest, _ wanted: String = "", kind: FieldKind = .text, locale: String = "en_US") -> Bool {
        let field = DataField(name: "Field", kind: kind), data = RecordSamples.data([field], [[value]])
        return VisibilityRule(conditions: [RuleCondition(field: field.id, test: test, value: wanted)])
            .isMet(by: data.records[0], in: data, context: RecordSamples.context(locale))
    }

    @Test func textIsComparedWithoutCaseOrSpaces() {
        #expect(isMet("Security ", .equals, " SECURITY") && !isMet("Security", .equals, "Secur") && isMet("Security", .doesNotEqual, "Sales"))
        #expect(isMet("Cafe\u{301}", .equals, "CAFÉ") && !isMet("Cafe", .equals, "Café"))
        #expect(isMet("Head of Security", .contains, "SECUR") && !isMet("Sales", .contains, "x") && isMet("Sales", .doesNotContain, "x"))
        #expect(isMet("Security", .beginsWith, "sec") && !isMet("Security", .beginsWith, "ity") && isMet("Security", .endsWith, "ITY"))
        #expect(isMet("", .equals, "") && isMet("", .doesNotEqual, "x"))
    }

    @Test func emptyIsNothingButSpaces() {
        #expect(isMet("", .isEmpty) && isMet(" \n", .isEmpty) && !isMet("x", .isEmpty) && isMet("x", .isNotEmpty) && !isMet(" ", .isNotEmpty))
    }

    @Test func aPictureFieldIsEmptyWithoutAPicture() {
        let photo = DataField(name: "Photo", kind: .picture)
        var data = RecordSamples.data([photo], [[]])
        func met(_ test: RuleTest) -> Bool { VisibilityRule(conditions: [RuleCondition(field: photo.id, test: test)]).isMet(by: data.records[0], in: data) }
        #expect(met(.isEmpty) && !met(.isNotEmpty))
        data.records[0].pictures[photo.id] = RecordSamples.picture()
        #expect(!met(.isEmpty) && met(.isNotEmpty))
    }

    @Test func numbersAreComparedByValue() {
        #expect(isMet("9", .isLessThan, "10") && isMet("10", .isGreaterThan, "9.5") && !isMet("10", .isLessThan, "10") && isMet("-5", .isLessThan, "1"))
        #expect(isMet("7", .equals, "7.0") && isMet("1,000", .equals, "1000") && isMet("007", .equals, "7") && !isMet("7", .doesNotEqual, "7.0"))
        #expect(isMet("1.000", .equals, "1000", locale: "de_DE") && isMet("2,5", .isLessThan, "2,6", locale: "de_DE"))
        #expect(isMet("12345678901234567891", .isGreaterThan, "12345678901234567890"))
    }

    @Test func datesAreComparedByValue() {
        #expect(isMet("2026-12-24", .isLessThan, "2027-01-01", kind: .date) && isMet("2026-12-24", .isGreaterThan, "12/1/2026", kind: .date))
        #expect(isMet("2026-12-24", .equals, "Dec 24, 2026", kind: .date) && isMet("12/24/2026", .equals, "2026-12-24"))
        #expect(isMet("2026-12-24", .equals, "24.12.2026", kind: .date, locale: "de_DE"))
        // As it's kept, or as it's shown.
        #expect(isMet("2026-12-24", .contains, "2026-12", kind: .date) && isMet("2026-12-24", .beginsWith, "dec", kind: .date))
        #expect(!isMet("2026-12-24", .doesNotContain, "Dec", kind: .date) && isMet("2026-12-24", .doesNotContain, "Jan", kind: .date))
    }

    @Test func otherValuesAreInAPersonsOrder() {
        #expect(isMet("A9", .isLessThan, "a10") && isMet("Level 10", .isGreaterThan, "level 9") && isMet("apple", .isLessThan, "Banana"))
        #expect(!isMet("E-07", .equals, "E-7") && isMet("E-07", .doesNotEqual, "E-7"))
        // Nothing is more or less than a missing value.
        #expect(!isMet("", .isLessThan, "5") && !isMet("", .isGreaterThan, "5") && !isMet("5", .isGreaterThan, "") && !isMet("5", .isLessThan, ""))
    }

    @Test func allOrAnyConditionsCount() {
        let first = DataField(name: "A"), second = DataField(name: "B"), data = RecordSamples.data([first, second], [["1", "2"]])
        let yes = RuleCondition(field: first.id, test: .equals, value: "1"), no = RuleCondition(field: second.id, test: .equals, value: "1")
        let gone = RuleCondition(field: UUID(), test: .equals, value: "1")
        func met(_ match: VisibilityRule.Match, _ conditions: [RuleCondition]) -> Bool {
            VisibilityRule(match: match, conditions: conditions).isMet(by: data.records[0], in: data)
        }
        #expect(met(.all, [yes]) && !met(.all, [yes, no]) && met(.any, [yes, no]) && !met(.any, [no]))
        #expect(met(.all, []) && met(.any, []) && met(.all, [gone]) && met(.any, [gone]))
        #expect(met(.all, [gone, yes]) && !met(.any, [gone, no]))
    }

    @Test func computedFieldsCanBeTested() {
        let issued = DataField(name: "Issued", kind: .date)
        let expires = DataField(name: "Expires", kind: .computed, formula: .dateAfter(field: issued.id, years: 1, months: 0, days: 0))
        let data = RecordSamples.data([issued, expires], [["2026-01-31"]])
        let rule = VisibilityRule(conditions: [RuleCondition(field: expires.id, test: .isGreaterThan, value: "2027-01-30")])
        #expect(rule.isMet(by: data.records[0], in: data, context: RecordSamples.context()))
    }
}
