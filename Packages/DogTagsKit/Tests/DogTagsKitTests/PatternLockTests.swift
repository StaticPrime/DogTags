import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// What every kind of pattern has been since it was first drawn, held to a hundredth of a millimeter.
///
/// **If one of these fails, put the pattern back, not the number.** People have printed badges with these patterns, and a badge that's
/// replaced in three years, or one more made for someone new, has to match the ones already on people's lanyards. A guard who has learned
/// what a real one looks like would take the new one for a fake. A pattern that looks better is a new `PatternKind`.
@Suite struct PatternLockTests {
    private typealias P = PatternProbe

    struct Locked: CustomStringConvertible, Sendable {
        var name: String
        var pattern: PatternContent
        var size = PatternProbe.card
        var sum: UInt64
        var description: String { name }
    }

    private static func pattern(_ kind: PatternKind, _ change: (inout PatternContent) -> Void = { _ in }) -> PatternContent { PatternProbe.pattern(kind, change) }

    static let all: [Locked] = [
        Locked(name: "fine lines", pattern: pattern(.fineLines), sum: 0x97FB_A0F3_FE56_6F94),
        Locked(name: "fine lines turned", pattern: pattern(.fineLines) { $0.angle = 30; $0.depth = 0.9; $0.repeats = 7; $0.seed = 2; $0.spacing = 0.5 },
               sum: 0x3B99_E13A_9685_2C70),
        Locked(name: "fine lines upright", pattern: pattern(.fineLines) { $0.seed = -41; $0.repeats = 1; $0.depth = 0 },
               size: CGSize(width: 54, height: 86), sum: 0x0791_D6D4_035E_D6AD),
        Locked(name: "a rosette", pattern: pattern(.rosette), size: CGSize(width: 30, height: 30), sum: 0xA888_C714_4BD9_E49C),
        Locked(name: "an oval rosette", pattern: pattern(.rosette) { $0.repeats = 9; $0.seed = 5; $0.depth = 0.8; $0.angle = 12; $0.spacing = 1.1 },
               size: CGSize(width: 60, height: 35), sum: 0x76AF_67F6_4942_E102),
        Locked(name: "a rosette of one petal", pattern: pattern(.rosette) { $0.repeats = 1; $0.seed = 77; $0.depth = 0.2 },
               size: CGSize(width: 20, height: 20), sum: 0xDD46_0A99_AA93_B3D4),
        Locked(name: "a ribbon", pattern: pattern(.ribbon), size: CGSize(width: 80, height: 12), sum: 0x07A9_A23D_C515_C4E9),
        Locked(name: "an upright ribbon", pattern: pattern(.ribbon) { $0.repeats = 5; $0.seed = 8; $0.depth = 1; $0.spacing = 0.6 },
               size: CGSize(width: 10, height: 70), sum: 0x0623_669F_50A0_E380),
        Locked(name: "a border", pattern: pattern(.frame), sum: 0xAF67_2E09_F431_6748),
        Locked(name: "a border with an odd loop", pattern: pattern(.frame) { $0.repeats = 23; $0.seed = 3; $0.depth = 0.9; $0.spacing = 1.2 },
               size: CGSize(width: 54, height: 86), sum: 0xF2CA_794E_EF5A_066C),
        Locked(name: "rays", pattern: pattern(.rays), sum: 0x5B86_4797_1BC2_198F),
        Locked(name: "rays much bent", pattern: pattern(.rays) { $0.repeats = 4; $0.seed = 6; $0.depth = 0.9; $0.angle = 45; $0.spacing = 0.6 },
               size: CGSize(width: 40, height: 60), sum: 0xD338_10BB_3C2B_BE17),
        Locked(name: "words", pattern: pattern(.words), sum: 0x4A1B_B0ED_4AF7_D1A0),
        Locked(name: "words across", pattern: pattern(.words) { $0.angle = 0; $0.spacing = 2.5 },
               size: CGSize(width: 40, height: 20), sum: 0xF5AF_F84B_157C_7110),
        Locked(name: "a copy mark", pattern: pattern(.copyMark), sum: 0x28CB_F734_38DB_527B),
        Locked(name: "a turned copy mark", pattern: pattern(.copyMark) { $0.angle = -20; $0.spacing = 0.7; $0.lineWidth = 0.8 },
               size: CGSize(width: 50, height: 30), sum: 0xEF65_786E_B38A_1D91),
    ]

    @Test(arguments: all) func aPatternIsWhatItAlwaysWas(_ locked: Locked) throws {
        let sum = PatternProbe.checksum(try PatternProbe.numbers(locked.pattern, size: locked.size))
        #expect(sum == locked.sum, "\(locked.name) is 0x\(String(sum, radix: 16, uppercase: true))")
    }

    /// A copy mark in step with a printer's dots.
    @Test(arguments: [(300.0, 0xCD3D_6CA0_E383_19C6 as UInt64), (600.0, 0xE952_7431_7765_09E1)]) func aPrintersCopyMarkIsWhatItAlwaysWas(dpi: Double, expected: UInt64) throws {
        let scale = dpi / Units.millimetersPerInch
        let dots = try #require(RenderDots(perMillimeter: scale, transform: CGAffineTransform(scaleX: scale, y: scale), size: P.card))
        let sum = P.checksum(try P.numbers(P.pattern(.copyMark), dots: dots))
        #expect(sum == expected, "\(dpi) is 0x\(String(sum, radix: 16, uppercase: true))")
    }

    /// The numbers behind every pattern's variations. They're SplitMix64's, so they can be checked against anyone else's.
    @Test func theDiceAreWhatTheyAlwaysWere() {
        var dice = PatternDice(seed: 0, stream: 0)
        // The generator's published first five numbers from zero; the first two are passed over.
        #expect((0..<3).map { _ in dice.next() } == [0x06C4_5D18_8009_454F, 0xF88B_B8A8_724C_81EC, 0x1B39_896A_51A8_749B])
        var other = PatternDice(seed: UInt64(bitPattern: -7), stream: 3)
        #expect((0..<1000).allSatisfy { _ in (0..<1).contains(other.unit()) && (3...7).contains(other.whole(3...7)) && abs(other.sign()) == 1 })
    }
}
