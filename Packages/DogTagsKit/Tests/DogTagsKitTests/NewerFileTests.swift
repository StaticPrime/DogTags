import Foundation
import Testing
@testable import DogTagsKit

/// Badges from a newer version of DogTags, with formulas and rules this one doesn't know.
struct NewerFileTests {
    private static let name = DataField(name: "Name"), team = DataField(name: "Team")
    private static let ana = BadgeRecord(values: [name.id: "Ana Silva", team.id: "Security"])

    /// A design with some JSON changed, as a newer version would write it.
    private func reading(_ design: BadgeDesign, changing changes: [(String, String)]) throws -> BadgeDesign {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var json = String(decoding: try encoder.encode(design), as: UTF8.self)
        for (old, new) in changes {
            #expect(json.contains(old), "\(old) isn’t in \(json)")
            json = json.replacingOccurrences(of: old, with: new)
        }
        return try JSONDecoder().decode(BadgeDesign.self, from: Data(json.utf8))
    }

    private func json(_ value: some Encodable) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: try JSONEncoder().encode(value))
    }

    // MARK: Formulas

    private func design(showing text: String, formula: String) throws -> BadgeDesign {
        let expires = DataField(name: "Expires", kind: .computed)
        let note = DataField(name: "Note", kind: .computed, formula: .combined("Until {Expires}"))
        let renewal = DataField(name: "Renewal", kind: .computed, formula: .dateAfter(field: expires.id, years: 1, months: 0, days: 0))
        var design = BadgeDesign.blank()
        design.data = BadgeData(fields: [Self.name, Self.team, expires, note, renewal], records: [Self.ana])
        design.front.layers = [Layer(name: "Text", content: .text(TextContent(string: text)), placement: Placement(x: 5, y: 5, width: 70, height: 10))]
        return try reading(design, changing: [(#"{"type":"today"}"#, formula)])
    }

    @Test(arguments: [
        #"{"type":"endOfYear"}"#, #"{"type":"today","roundedTo":"month"}"#, #"{"type":"dateAfter","field":"Issued","years":1}"#,
        #"{"type":"dateAfter","years":"one"}"#, #"{"type":"combined","text":["a","b"]}"#, #"{"days":3}"#, "7", #""today""#, "[1,2.5,true,null]"
    ])
    func anUnknownFormulaIsBlankAndKept(_ formula: String) throws {
        let design = try design(showing: "{Name} {Expires}", formula: formula)
        let expires = try #require(design.data.field(named: "Expires"))
        #expect(expires.hasUnknownFormula)
        #expect(expires.formula == nil)
        #expect(design.data.value(of: expires, in: Self.ana) == "")
        #expect(design.merged(with: Self.ana).front.layers[0].text?.string == "Ana Silva ")
        let problems = design.problems(for: Self.ana)
        #expect(problems.map(\.kind) == [.unknownFormula(expires.id)])
        #expect(problems.first?.message == "Ana Silva’s Expires is blank: this version of DogTags can’t work it out.")

        // Saving keeps it as it was.
        let kept = try JSONDecoder().decode(JSONValue.self, from: Data(formula.utf8))
        guard case let .object(field) = try json(expires) else { throw CancellationError() }
        #expect(field["formula"] == kept)
        #expect(try JSONDecoder().decode(DataField.self, from: try JSONEncoder().encode(expires)) == expires)
    }

    @Test func settingAFormulaReplacesAnUnknownOne() throws {
        var expires = try #require(try design(showing: "", formula: #"{"type":"endOfYear"}"#).data.field(named: "Expires"))
        expires.formula = .combined("{Name}")
        #expect(!expires.hasUnknownFormula)
        #expect(try JSONDecoder().decode(DataField.self, from: try JSONEncoder().encode(expires)).formula == .combined("{Name}"))
    }

    @Test func fieldsThatUseAnUnknownFormulaSayWhichItIs() throws {
        for text in ["{Note}", "{Renewal}", "{Note} {Renewal} {Expires}"] {
            let design = try design(showing: text, formula: #"{"type":"endOfYear"}"#)
            let expires = try #require(design.data.field(named: "Expires"))
            #expect(design.problems(for: Self.ana).map(\.kind) == [.unknownFormula(expires.id)], "\(text)")
        }
        // One that isn't on the card is no trouble.
        #expect(try design(showing: "{Name}", formula: "0").problems(for: Self.ana).isEmpty)
    }

    @Test func aComputedFieldWithNoFormulaIsntTheDayItsPrinted() throws {
        let field = try JSONDecoder().decode(DataField.self, from: Data(#"{"id":"\#(UUID().uuidString)","name":"Expires","kind":"computed"}"#.utf8))
        #expect(field.hasUnknownFormula)
        #expect(try JSONDecoder().decode(DataField.self, from: try JSONEncoder().encode(field)) == field)
        // Made here, it's the day it's printed, as ever.
        #expect(DataField(name: "Printed", kind: .computed).formula == .today)
    }

    // MARK: Rules

    private static let isSecurity = RuleCondition(field: team.id, test: .equals, value: "Security")
    private static let isSales = RuleCondition(field: team.id, test: .equals, value: "Sales")
    /// Changed to a test this version doesn't know.
    private static let isNewer = RuleCondition(field: name.id, test: .endsWith, value: "Silva")
    private static let newerTest = [(#""test":"endsWith""#, #""test":"soundsLike""#)]

    private func design(_ rule: VisibilityRule, changing changes: [(String, String)] = newerTest) throws -> BadgeDesign {
        var design = BadgeDesign.blank()
        design.data = BadgeData(fields: [Self.name, Self.team], records: [Self.ana])
        design.front.layers = [Layer(name: "Seal", content: .shape(ShapeContent(kind: .ellipse)), placement: Placement(x: 5, y: 5, width: 10, height: 10),
                                     rule: rule)]
        return try reading(design, changing: changes)
    }

    @Test(arguments: [
        // A condition that's known decides where it can.
        (VisibilityRule(match: .all, conditions: [isNewer]), nil),
        (VisibilityRule(match: .any, conditions: [isNewer]), nil),
        (VisibilityRule(match: .all, conditions: [isSecurity, isNewer]), nil),
        (VisibilityRule(match: .all, conditions: [isSales, isNewer]), false),
        (VisibilityRule(match: .any, conditions: [isNewer, isSecurity]), true),
        (VisibilityRule(match: .any, conditions: [isNewer, isSales]), nil)
    ] as [(VisibilityRule, Bool?)])
    func anUnknownTestNeverShowsALayer(_ rule: VisibilityRule, shows: Bool?) throws {
        let design = try design(rule)
        let read = try #require(design.front.layers[0].rule)
        #expect(read.hasUnknownParts)
        #expect(read.conditions == rule.conditions.filter { $0 != Self.isNewer })
        #expect(read.isMet(by: Self.ana, in: design.data) == (shows ?? false))
        #expect(design.merged(with: Self.ana).front.layers[0].isHidden == !(shows ?? false))
        let problems = design.problems(for: Self.ana)
        #expect(problems.map(\.kind) == (shows == nil ? [.unknownRule] : []))
        if shows == nil {
            #expect(problems[0].message == "“Seal” is left off Ana Silva’s badge: this version of DogTags doesn’t know when it shows.")
        }
        // Saving keeps the condition.
        #expect(try reading(design, changing: []) == design)
        #expect(String(decoding: try JSONEncoder().encode(design), as: UTF8.self).contains("soundsLike"))
    }

    @Test(arguments: [
        (#""match":"all""#, #""match":"none""#), (#""match":"all""#, #""match":{"atLeast":2}"#), (#""match":"all""#, #""match":"all","unless":true"#),
        (#""value":"Security""#, #""value":["Security","Sales"]"#), (#""value":"Security""#, #""value":"Security","caseMatters":true"#),
        (#""conditions":["#, #""conditions":{"first":1},"others":["#), (#""rule":{"#, #""rule":"Security only","old":{"#)
    ])
    func anUnknownPartOfARuleHidesTheLayer(_ old: String, new: String) throws {
        let design = try design(VisibilityRule(conditions: [Self.isSecurity]), changing: [(old, new)])
        #expect(design.front.layers[0].rule?.hasUnknownParts == true)
        #expect(design.merged(with: Self.ana).front.layers[0].isHidden)
        #expect(design.problems(for: Self.ana).map(\.kind) == [.unknownRule])
        #expect(try reading(design, changing: []) == design)
    }

    @Test func aRuleOnAnUnknownFormulaIsUnknownToo() throws {
        var design = try design(showing: "", formula: #"{"type":"endOfYear"}"#)
        for name in ["Expires", "Note", "Renewal"] {
            let field = try #require(design.data.field(named: name))
            for test in [RuleTest.isEmpty, .isNotEmpty, .doesNotEqual] {
                design.front.layers[0].rule = VisibilityRule(conditions: [RuleCondition(field: field.id, test: test, value: "x")])
                #expect(design.merged(with: Self.ana).front.layers[0].isHidden)
                #expect(design.problems(for: Self.ana).map(\.kind) == [.unknownRule])
            }
        }
    }

    @Test func choosingAnotherRuleLetsGoOfTheUnknownParts() throws {
        var rule = try #require(try design(VisibilityRule(conditions: [Self.isSecurity]), changing: [(#""match":"all""#, #""match":"none""#)]).front.layers[0].rule)
        rule.match = .any
        #expect(rule == VisibilityRule(match: .any, conditions: [Self.isSecurity]))
    }

    @Test func removingItsFieldLetsGoOfAnUnknownCondition() throws {
        let both = try design(VisibilityRule(conditions: [Self.isSecurity, Self.isNewer]))
        #expect(Set(both.usedFields.map(\.id)) == [Self.name.id, Self.team.id])
        let withoutTeam = both.removingField(Self.team.id)
        #expect(withoutTeam.front.layers[0].rule?.hasUnknownParts == true)
        #expect(withoutTeam.merged(with: Self.ana).front.layers[0].isHidden)
        #expect(withoutTeam.removingField(Self.name.id).front.layers[0].rule == nil)
        // And one whose field went some other way is passed over, as any condition is.
        var design = both
        design.data.fields.removeAll { $0.id == Self.name.id }
        #expect(!design.merged(with: Self.ana).front.layers[0].isHidden)
        #expect(design.problems(for: Self.ana).isEmpty)
    }

    // MARK: Panels

    /// Artwork for a panel this version doesn't know is left out, as it would be there without one, unless it's to print in color then.
    @Test(arguments: [(ChannelFallback.leaveOut, PrintChannel.previewOnly), (.printInColor, .color)])
    func layersForAnUnknownPanel(_ fallback: ChannelFallback, _ channel: PrintChannel) throws {
        var design = BadgeDesign.blank()
        design.front.layers = [Layer(name: "Seal", content: .shape(ShapeContent(kind: .ellipse)), placement: Placement(x: 5, y: 5, width: 10, height: 10),
                                     channel: .uv, fallback: fallback)]
        #expect(try reading(design, changing: [(#""channel":"uv""#, #""channel":"infrared""#)]).front.layers.map(\.channel) == [channel])
        // Damage says nothing about a panel.
        #expect(try reading(design, changing: [(#""channel":"uv""#, #""channel":7"#)]).front.layers.map(\.channel) == [.color])
    }

    // MARK: The file

    @Test func newerFilesSaySo() throws {
        func contents(_ version: String) throws -> BadgeFileContents {
            try BadgeFile.read(try FormatTestFile.archive([("badge.json", Data("{\"formatVersion\": \(version), \"orientation\": \"portrait\"}".utf8))]))
        }
        for version in ["\(BadgeDesign.formatVersion + 1)", "99", "\(BadgeDesign.formatVersion).5", "1e300"] {
            #expect(try contents(version).isFromNewerVersion, "\(version)")
            #expect(try contents(version).design == .blank(orientation: .portrait))
        }
        for version in ["\(BadgeDesign.formatVersion)", "1", "0", "-3"] { #expect(!(try contents(version).isFromNewerVersion), "\(version)") }
        // Saved here, it's this version's.
        let saved = try BadgeFile.write(try contents("99").design, assets: AssetStore(), includesPreview: false)
        #expect(!(try BadgeFile.read(saved).isFromNewerVersion))
    }
}
