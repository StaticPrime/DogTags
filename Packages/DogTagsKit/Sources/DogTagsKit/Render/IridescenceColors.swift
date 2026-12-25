import CoreGraphics
import Foundation

/// The colors of a hologram fill, and the light that lies over them, each as a table that comes round again.
///
/// Changing any number here changes badges people have already printed: cards made today have to match the ones from years ago.
enum IridescenceColors {
    /// How many colors the table of a palette has: one round of it.
    static let count = 1024
    /// How many steps the light has over one round, which is `streaksInRound` streaks.
    static let lightCount = 4096
    static let streaksInRound = 4.0

    // MARK: Colors

    /// A palette's colors at even steps, coming back to the first. Bright enough that no printer takes any for black.
    static func stops(_ palette: IridescencePalette) -> [UInt32] {
        switch palette {
        case .rainbow:
            [0xFFA6BD, 0xFFAC98, 0xFFB97C, 0xEDC774, 0xD4D581, 0xBBE099, 0xA5E6B1, 0x90E7C6, 0x7EE2D5, 0x71D9E1, 0x6DCFEC, 0x78C4F7, 0x91BAFF, 0xB3B1FF, 0xD7AAF9, 0xF6A6E0]
        case .pastel:
            [0xFFCBCA, 0xFFD1BE, 0xFAD9BA, 0xF0E1BC, 0xE5E7C2, 0xD7EBC9, 0xC7EED3, 0xB8EFE1, 0xAFECEF, 0xB1E5F8, 0xBCDEFC, 0xC8D7F9, 0xD4D1F4, 0xE1CCEE, 0xEEC9E5, 0xF9C8D8]
        case .silver:
            [0xEAE0E9, 0xDFD6DF, 0xC8C3CC, 0xB1B1BA, 0xA5AAB1, 0xAAB1B5, 0xBCC3C4, 0xD0D6D5, 0xDAE0DF, 0xD6DCDB, 0xC7CECF, 0xB8BFC3, 0xB4B9C0, 0xBEBFC8, 0xD2CED7, 0xE5DCE5]
        case .gold:
            [0xEBDBA3, 0xE5D196, 0xDABC79, 0xD1A75D, 0xCD9D51, 0xD2A45C, 0xDCB777, 0xE7CA92, 0xEDD49F, 0xEAD097, 0xE2C17F, 0xD9B166, 0xD4AC5B, 0xD7B467, 0xDFC681, 0xE8D69B]
        case .ice:
            [0xE3EBFF, 0xDAE4FC, 0xC7D8F3, 0xB0CEEA, 0xA2CBE2, 0xA4D2DF, 0xB6DDE2, 0xC9E9E9, 0xD2EFEE, 0xCCECED, 0xBCE4E9, 0xADDAE7, 0xABD5EB, 0xB8D6F2, 0xCDDFFA, 0xDEE8FF]
        }
    }

    private static let tables = Dictionary(uniqueKeysWithValues: IridescencePalette.allCases.map { ($0, made($0, spread: 0)) })

    /// One round of a palette, each color the average of `spread` rounds around it: what a pixel that wide sees.
    static func table(_ palette: IridescencePalette, spread: Double) -> [UInt32] {
        reach(of: spread, count: count) == 0 ? tables[palette] ?? [] : made(palette, spread: spread)
    }

    private static func made(_ palette: IridescencePalette, spread: Double) -> [UInt32] {
        let stops = stops(palette)
        func channel(_ shift: UInt32) -> [Double] {
            let values = (0..<count).map { index -> Double in
                let place = Double(index) / Double(count) * Double(stops.count), stop = Int(place), part = place - Double(stop)
                func value(_ index: Int) -> Double { Double(stops[index % stops.count] >> shift & 0xFF) }
                return value(stop) * (1 - part) + value(stop + 1) * part
            }
            return averaged(values, over: spread)
        }
        let red = channel(16), green = channel(8), blue = channel(0)
        return (0..<count).map { 0xFF00_0000 | UInt32(red[$0].rounded()) << 16 | UInt32(green[$0].rounded()) << 8 | UInt32(blue[$0].rounded()) }
    }

    // MARK: Light

    /// Soft bright streaks and the duller foil between them, from 1 for white to -1 for black, over a round of four that aren't alike.
    static func light(at place: Double, _ palette: IridescencePalette) -> Double {
        // Where each is, how wide, and how strong.
        let bright = [(0.50, 0.150, 0.92), (0.74, 0.030, 0.38), (1.46, 0.200, 0.66), (2.18, 0.026, 0.40), (2.52, 0.125, 0.86), (3.40, 0.220, 0.56), (3.71, 0.034, 0.42)]
        let dull = [(0.98, 0.200, 0.26), (1.98, 0.170, 0.32), (2.98, 0.220, 0.24), (3.96, 0.160, 0.30)]
        func sum(_ lobes: [(Double, Double, Double)]) -> Double {
            lobes.reduce(0) { total, lobe in
                var away = abs(place - lobe.0)
                away = min(away, streaksInRound - away)
                return total + lobe.2 * exp(-away * away / (2 * lobe.1 * lobe.1))
            }
        }
        // Metal has deeper shadows than a rainbow, whose colors would only look dirty.
        let (white, dark) = switch palette {
        case .rainbow: (0.90, 0.55)
        case .pastel: (0.80, 0.30)
        case .silver: (0.92, 0.95)
        case .gold: (0.82, 0.70)
        case .ice: (0.90, 0.45)
        }
        return min(max(sum(bright) * white - sum(dull) * dark, -1), 1)
    }

    private static let everyLight = Dictionary(uniqueKeysWithValues: IridescencePalette.allCases.map { palette in
        (palette, (0..<lightCount).map { light(at: Double($0) / Double(lightCount) * streaksInRound, palette) })
    })
    private static let lightTables = everyLight.mapValues { $0.map(packed) }

    /// One round of the light, each step the average of `spread` rounds around it, as `packed` has it.
    static func lights(_ palette: IridescencePalette, spread: Double) -> [UInt32] {
        if reach(of: spread, count: lightCount) == 0 { return lightTables[palette] ?? [] }
        return averaged(everyLight[palette] ?? [], over: spread).map(packed)
    }

    /// Light from 1 (white) to -1 (black) as what's done to a color: multiplied by the low half, in 256ths, with the high half added.
    static func packed(_ light: Double) -> UInt32 {
        let part = min(abs(light), 1), keep = UInt32(256 - (part * 256).rounded())
        return (light > 0 ? 255 - (255 * keep) >> 8 : 0) << 16 | keep
    }

    // MARK: Averages

    /// How many steps each way `spread` rounds are.
    private static func reach(of spread: Double, count: Int) -> Int {
        spread.isFinite ? Int((min(max(spread, 0), 1) * Double(count) / 2).rounded(.down)) : 0
    }

    /// Values that come round again, each averaged with those `spread` of a round around it.
    static func averaged(_ values: [Double], over spread: Double) -> [Double] {
        let count = values.count, reach = reach(of: spread, count: count)
        guard reach > 0 else { return values }
        guard reach * 2 + 1 < count else { return [Double](repeating: values.reduce(0, +) / Double(count), count: count) }
        var total = (-reach...reach).reduce(0) { $0 + values[($1 + count) % count] }
        return (0..<count).map { index in
            defer { total += values[(index + reach + 1) % count] - values[(index - reach + count) % count] }
            return total / Double(reach * 2 + 1)
        }
    }
}
