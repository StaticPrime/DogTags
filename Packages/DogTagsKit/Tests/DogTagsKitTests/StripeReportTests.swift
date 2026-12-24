import Foundation
import Testing
@testable import DogTagsKit

/// How a magnetic stripe comes out for everyone.
@Suite struct StripeReportTests {
    private let context = RecordSamples.context()

    private func data(_ rows: [[String]]) -> BadgeData {
        RecordSamples.data([DataField(name: "Full Name"), DataField(name: "ID Number"), DataField(name: "Expires", kind: .date)], rows)
    }

    @Test func eachTrackIsCountedByItself() throws {
        let data = data([["Ana Silva", "000123", "2028-12-31"], ["José Costa", "E-7", "2028-12-31"], ["Zoë Lind", "", "2027-01-31"], ["Bo Chen", "42", ""]])
        let stripe = MagneticStripe(track1: "{Full Name}", track2: "{ID Number}={Expires|yyyyMMdd}")
        let report = try #require(StripeReport(stripe, data: data, context: context))
        #expect(report.count == 4)
        #expect(report[.one].failures == 2 && report[.one].blanks == 0)
        #expect(report[.one].firstFailure == StripeReport.Failure(record: data.records[1].id, title: "José Costa", error: .characterNotAllowed("é", .one)))
        #expect(report[.two].failures == 1 && report[.two].blanks == 2)
        #expect(report[.two].firstFailure?.error == .characterNotAllowed("E", .two))
        #expect(report[.three] == StripeReport.Track())
    }

    /// It finds what the check before printing finds, for each person.
    @Test func itAgreesWithTheProblemsBeforePrinting() throws {
        let rows = (0..<60).map { ["Ana \($0.isMultiple(of: 7) ? "Júlia" : "Silva")", $0.isMultiple(of: 5) ? "" : String(repeating: "7", count: $0), "2028-12-31"] }
        let data = data(rows), stripe = MagneticStripe(track1: "{Full Name}^{ID Number}", track2: "{ID Number}", track3: "{ID Number}{Expires}")
        let design = BadgeDesign(data: data, stripe: stripe), report = try #require(StripeReport(stripe, data: data, context: context))
        for track in StripeTrack.allCases {
            let failures = data.records.filter { record in
                design.problems(for: record, context: context).contains { problem in
                    switch problem.kind {
                    case let .stripe(.characterNotAllowed(_, of)), let .stripe(.tooLong(of, _, _)): of == track
                    default: false
                    }
                }
            }
            #expect(report[track].failures == failures.count && report[track].firstFailure?.record == failures.first?.id, "\(track.title)")
        }
        #expect(report[.two].blanks == 12)
    }

    @Test func onePersonsProblemsAreAboutTheirTrack() {
        let data = data([["José Costa", "", "2028-12-31"]]), jose = data.records[0]
        #expect(data.stripeProblems("{Full Name}", on: .one, for: jose, context: context) == [.stripe(.characterNotAllowed("é", .one))])
        #expect(data.stripeProblems("{ID Number}", on: .two, for: jose, context: context) == [.emptyField(data.fields[1].id)])
        #expect(data.stripeProblems("{Nmae}", on: .one, for: jose, context: context).first == .unknownField("Nmae"))
        #expect(data.stripeProblems("{Expires|yyMM}", on: .three, for: jose, context: context).isEmpty)
        #expect(data.stripeProblems("", on: .one, for: jose, context: context).isEmpty)
    }

    @Test func itStopsWhenAsked() {
        var looks = 0
        #expect(StripeReport(MagneticStripe(track1: "{Full Name}"), data: data([["Ana", "1", ""], ["Bo", "2", ""], ["Cy", "3", ""]]), context: context) {
            looks += 1
            return looks > 1
        } == nil)
        #expect(looks == 2)
        #expect(StripeReport(MagneticStripe(), data: BadgeData(), context: context)?.count == 0)
    }

    @Test func thousandsAreQuick() {
        let data = data((0..<5_000).map { ["Person \($0)", "\($0)", "2028-12-31"] })
        let stripe = MagneticStripe(track1: "{Full Name}^{ID Number}", track2: "{ID Number}={Expires|yyyyMMdd}")
        var report: StripeReport?
        let seconds = WorkTimer.seconds { report = StripeReport(stripe, data: data, context: context) }
        #expect(report?.count == 5_000 && report?[.one].failures == 0 && report?[.two].failures == 0)
        #expect(seconds < 3, "\(seconds) s")
    }
}
