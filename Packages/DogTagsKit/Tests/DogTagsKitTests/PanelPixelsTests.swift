import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite struct PanelPixelsTests {
    /// A bitmap of the given dots, 0xRRGGBB each, in one row.
    private func bitmap(_ dots: [UInt32], width: Int? = nil) throws -> (CGContext, DotBuffer) {
        let width = width ?? dots.count
        let context = try #require(CGContext(data: nil, width: width, height: dots.count / width, bitsPerComponent: 8, bytesPerRow: 0, space: RenderPaint.sRGB,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        let buffer = try #require(DotBuffer(context))
        for (index, dot) in dots.enumerated() { buffer.row(index / width)[index % width] = 0xFF00_0000 | dot }
        return (context, buffer)
    }

    @Test(arguments: [0, 1, 20, 40, 55, 90, 128, 200, 246, 253, 254]) func nothingLiftedIsTakenForResin(_ threshold: Int) {
        let rule = ResinRule(threshold: threshold), lifts = PanelPixels.lifts(for: rule)
        var last = -1
        for value in 0...255 {
            let lifted = value + Int(lifts[value])
            #expect(lifted >= rule.lift && lifted <= 255)
            // A lighter shade stays at least as light as a darker one, with no steps.
            #expect(lifted >= last && (last < 0 || lifted - last <= 2))
            last = lifted
        }
        #expect(last == 255 && lifts[0] == UInt8(rule.lift))
    }

    @Test func liftingKeepsTheHueAndLeavesLightColors() throws {
        let dots: [UInt32] = [0x000000, 0x30_1008, 0x0A_1432, 0x37_3737, 0xFF_0000, 0x90_A0B0, 0x00_00A1]
        let (context, buffer) = try bitmap(dots)
        PanelPixels.lift(buffer, by: ResinRule(threshold: 55))
        for (index, dot) in dots.enumerated() {
            let lifted = buffer.row(0)[index] & 0xFF_FFFF
            let by = (lifted & 0xFF) - (dot & 0xFF)
            #expect((lifted >> 16) - (dot >> 16) == by && (lifted >> 8 & 0xFF) - (dot >> 8 & 0xFF) == by)
            #expect(CardProbe.brightest(lifted) >= 64)
            #expect(CardProbe.brightest(dot) < 160 || lifted == dot)
        }
        withExtendedLifetime(context) {}
    }

    @Test func ditheringKeepsSolidsCleanAndShadesTrue() {
        let width = 120
        for shade in [30, 64, 128, 200, 240] {
            // A band of the shade between solid black and white ones.
            var grays = [UInt8](repeating: 0, count: width * 20) + [UInt8](repeating: UInt8(shade), count: width * 60) + [UInt8](repeating: 255, count: width * 20)
            PanelPixels.dither(&grays, width: width)
            #expect(Set(grays).isSubset(of: [0, 255]))
            #expect(grays.prefix(width * 20).allSatisfy { $0 == 0 } && grays.suffix(width * 20).allSatisfy { $0 == 255 })
            let white = Double(grays[width * 20..<width * 80].count { $0 == 255 }) / Double(width * 60)
            #expect(abs(white - Double(shade) / 255) < 0.03, "\(shade)")
        }
        var none: [UInt8] = []
        PanelPixels.dither(&none, width: 0)
        #expect(none.isEmpty)
    }

    @Test func nearlyBlackAndWhiteCountAsBoth() {
        var grays: [UInt8] = [0, 3, 4, 251, 254, 255]
        PanelPixels.dither(&grays, width: 6)
        #expect(grays == [0, 0, 0, 255, 255, 255])
    }

    @Test func dotsAreCopiedAndPutBack() throws {
        let (context, buffer) = try bitmap((0..<48).map { UInt32($0) }, width: 8)
        let frame = CGRect(x: 2, y: 1, width: 3, height: 4), copy = PanelPixels.copy(frame, of: buffer)
        #expect(copy.count == 12 && copy[0] & 0xFF == 10 && copy[11] & 0xFF == 36)
        PanelPixels.clear(buffer)
        PanelPixels.paste(copy, in: frame, of: buffer)
        #expect(buffer.row(1)[2] & 0xFF_FFFF == 10 && buffer.row(4)[4] & 0xFF_FFFF == 36 && buffer.row(1)[5] == .max && buffer.row(0)[2] == .max)
        withExtendedLifetime(context) {}
    }

    @Test func softeningSpreadsADotAndKeepsItsWeight() throws {
        var dots = [UInt32](repeating: 0xFF_FFFF, count: 49)
        dots[24] = 0
        let (context, buffer) = try bitmap(dots, width: 7)
        PanelPixels.soften(buffer)
        #expect([buffer.row(3)[3], buffer.row(3)[2], buffer.row(2)[2]].map { $0 & 0xFF } == [192, 223, 239])
        #expect(buffer.row(3)[1] & 0xFF_FFFF == 0xFF_FFFF)
        withExtendedLifetime(context) {}
    }
}
