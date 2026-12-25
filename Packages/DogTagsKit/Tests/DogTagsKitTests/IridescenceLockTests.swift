import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

/// Hologram fills are the same forever.
///
/// Someone who prints a badge today and a new colleague's in three years expects the two to match. A test here that fails means they won't: undo the
/// change, or make the new look a texture or a palette of its own. Don't change the numbers.
struct IridescenceLockTests {
    private typealias I = IridescenceProbe

    @Test(arguments: [
        (IridescencePalette.rainbow, UInt64(0x2512_06FC_9F8F_E562)), (.pastel, 0x4B0D_0DDF_C17E_EA85), (.silver, 0x25D4_77B3_0B3D_9704),
        (.gold, 0x1365_7A5E_AB9D_AD25), (.ice, 0x1B71_699E_1786_18FB),
    ])
    func colorsStayAsTheyAre(_ palette: IridescencePalette, _ sum: UInt64) {
        #expect(I.checksum(IridescenceColors.table(palette, spread: 0)) == sum)
    }

    /// Where every line, speck and mirror is, and how it's turned.
    @Test(arguments: [
        (0, UInt64(0x8C51_739E_EDBA_EA07), UInt64(0x45C4_7427_B22E_5612), UInt64(0x05EC_100A_5699_74F5)),
        (1, 0xCC3B_2512_E86D_5BC9, 0xFE6B_A1AF_D9E4_AD8E, 0x11B2_60D7_329E_2682),
        (-5, 0x4970_1688_E49A_C753, 0x6506_8984_5720_E096, 0x2248_00BC_6A63_94C1),
        (Int.max, 0x440A_4FAE_EBB4_4C73, 0x7D73_80F3_37C5_F843, 0x77F7_B186_1954_33EE),
    ])
    func texturesStayWhereTheyAre(_ seed: Int, _ brushed: UInt64, _ specks: UInt64, _ facets: UInt64) {
        let lines = IridescenceMarks.Brush.lines(seed: seed)
        #expect(I.checksum(lines.still + lines.turned) == brushed)
        // Rounded, so a last digit that another version of macOS works out differently is no matter.
        let start = IridescenceMarks.start(seed, .sparkle)
        let found = (0..<400).flatMap { index -> [Int] in
            let speck = IridescenceMarks.Specks.speck(start, index % 20 - 5, index / 20 - 5, strength: 0.5, tilt: .zero)
            return [speck.x, speck.y, speck.radius, speck.cover, speck.glint, speck.turn].map { Int(($0 * 1e4).rounded()) }
        }
        #expect(I.checksum(found) == specks)
        let mirrors = IridescenceMarks.Facets.seen(seed: seed, strength: 0.5, tilt: .zero).flatMap {
            [Int($0.turn >> 16), Int(Int32(bitPattern: $0.across) >> 8), Int(Int32(bitPattern: $0.down) >> 8), Int($0.light & 0x1FF)]
        }
        #expect(I.checksum(mirrors) == facets)
    }

    /// Whole cards, by the average colors of six by four parts of each.
    @Test(arguments: [
        (IridescencePalette.rainbow, IridescenceTexture.smooth, "f3c293e9f2d9c2efee86beeacaa7e6fec9c5f4eed3cbf2e47ac9dfa4b0f1f7c6e1f7e2c2d7f1d77fd3d184bbede3c9f5fedacdd6dea490d9c075c8e2c8cffdfcd6dfecd1989bca96"),
        (.rainbow, .sparkle, "f0c398e5eed6c0eceb8cc0e8caaae4f9c9c5f0ead0c8eee080cadea7b2eef2c6def3dec2d4eed586d3d18abdebe0c8f1f9d8cbd5dca696d9c17dc9e1c8cef8f8d4ddead09da0cb9b"),
        (.pastel, .brushed, "d7e6dad7eae7dbebecdeecefd6e5edd8e1efdcddede3d7e6ead3daebd2cee8d7c7dddfcbd5dbc7c9dfd3c8e3e2cbdfe8d6e0eededfeddfe0ede6dee9eadae3ecd5d6ebd7ccdcd4c1"),
        (.pastel, .facets, "d9e2d7dae4e1d9eaebdce9ecd8e4e9d5dee7dcdce8dbd0dde1d1d8dcc9cae1d5cad5d7c9d0d7c7c8d8ccc5d9dacbdee2d5dce8dbdde6dddde7e5dee6e1d6dde0cfd0dacbc3d8d0c1"),
        (.silver, .sparkle, "e0dee3adb0b3d6d8dacecbd1cacccfd2d4d7ced1d2d3cfd5b5b7badadcdebbb8bfe3e3e6bcbdc2dadcdeb4b2b8cfcfd4ced1d3bdbcc1d0ced4c6c5cad5d8d9adabb1e0e0e4bdc1c2"),
        (.gold, .brushed, "ccb586e1cba0dfcba1ccb582e3d0a9d5bc8dd5bf92d5bb89e5d2abcbb481e0cda3d9c59fdfcca3d2b682dbc69ed4c092d3bd8ee4d4b2dfcba0d8c194cfb786e2d0a7cfb683e1ceaa"),
        (.gold, .facets, "c0a979d8c297d7c49bc3ad7ae0cea7cfb88bd3c098cfb686dfcca6c1a976dac69cd9c7a3e2d0aacbb17ed6c29acfbd93cab07ee5d5b5e1cea7d3bc91c3ab7bdecca4c7b07fe0cfac"),
        (.ice, .smooth, "d6e8f2c3dce5cbdeedd3e8f2cde3f1cce5edcae1ead4e8f3c7e0ecd4e6f3cfe1eec3dce8cce3f1d2e6f0c9e1eac2d9e7d0e5f0d3e4f2c8dcebc4dde8d2e6f1cce4eccee1efd7e9f2"),
    ])
    func cardsStayAsTheyAre(_ palette: IridescencePalette, _ texture: IridescenceTexture, _ expected: String) throws {
        let order = try #require(IridescencePalette.allCases.firstIndex(of: palette))
        let shine = Iridescence(palette: palette, texture: texture, angle: 30 + Double(order) * 50, bands: 1.5 + Double(order), strength: 0.7, seed: order * 1000 - 7)
        let blocks = I.blocks(try #require(I.image(I.card(shine)))), wanted = I.blocks(expected)
        try #require(blocks.count == wanted.count)
        #expect(zip(blocks, wanted).allSatisfy { abs($0 - $1) <= 1 }, "\(I.text(blocks))")
    }

    @Test func everySeedIsItsOwn() throws {
        for texture in IridescenceTexture.allCases {
            let cards = try [1, 2, 3, -1].map { try #require(I.image(I.card(Iridescence(texture: texture, seed: $0)), dpi: 150)) }
            for one in cards.indices {
                for other in cards.indices where other > one {
                    let away = I.difference(cards[one], cards[other]).mean
                    #expect(texture == .smooth ? away == 0 : away > 1.5, "\(texture) \(one) \(other): \(away)")
                }
            }
        }
    }
}
