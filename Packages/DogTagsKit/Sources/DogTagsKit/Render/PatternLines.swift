import Foundation

// Lines side by side: waves across the frame, and rays from its middle.

extension PatternShape {
    /// About how far apart lines are where they come closest side by side. Lines that cross do that anyway.
    var closest: Double { kind == .fineLines ? spacing * (1 - 0.67 * depth) : spacing }

    /// Waves side by side. Each line swings a little out of step with the one before, so they close up and open out, which looks like
    /// light falling on folds.
    var fineLines: [PatternCurve] {
        var dice = dice
        let along = PatternPoint(cos(angle), sin(angle)), across = PatternPoint(-along.y, along.x)
        // How far the frame reaches from its middle, along the lines and across them.
        let reach = abs(along.x) * width / 2 + abs(along.y) * height / 2, rise = abs(across.x) * width / 2 + abs(across.y) * height / 2
        let wave = reach * 2 / Double(repeats)
        /// A swing: how high, how many to a wave along the line, and how far out of step a wave's length to the side is.
        struct Swing { var height, along, across, start: Double }
        let lean = dice.sign()
        let swings = [
            Swing(height: 0.125 * depth + 0.004, along: 1, across: lean * dice.number(0.4...0.6), start: dice.turn()),
            Swing(height: 0.05 * depth, along: dice.number(0.42...0.62), across: -lean * dice.number(0.45...0.75), start: dice.turn()),
            Swing(height: 0.012 * depth, along: dice.number(1.7...2.3), across: lean * dice.number(0.8...1.2), start: dice.turn()),
        ]
        let turn = 2 * Double.pi, most = swings.reduce(0) { $0 + $1.height } * wave
        let pieces = pieces(waves: Double(repeats) * 1.6)
        let lines = lineCount((rise + most) * 2 / spacing + 1, pieces: pieces), gap = max(spacing, (rise + most) * 2 / Double(lines))
        let start = -gap * Double(lines - 1) / 2
        return (0..<lines).map { index in
            let side = start + gap * Double(index)
            let phases = swings.map { $0.start + turn * $0.across * side / wave }
            return PatternCurve(pieces: pieces) { part in
                let distance = (part * 2 - 1) * reach
                var offset = side
                for (swing, phase) in zip(swings, phases) { offset += swing.height * wave * sin(turn * swing.along * distance / wave + phase) }
                return center + along * distance + across * offset
            }
        }
    }

    /// Lines from the middle to the frame's edge, all bent the same way. Each forks in two wherever there's room, so they're about as far
    /// apart everywhere, there's no blot in the middle, and no line starts from nowhere.
    var rays: [PatternCurve] {
        var dice = dice
        let reach = (width * width + height * height).squareRoot() / 2 * 1.02, turn = 2 * Double.pi
        let petals = Double(dice.whole(3...7)), pull = dice.number(0.3...0.5) * depth, pullStart = dice.turn(), drift = dice.sign() * dice.number(1...3)
        let bendStart = dice.turn(), lean = dice.sign(), first = dice.whole(4...7) * 4
        let pieces = pieces(waves: Double(repeats) + 4)
        // As many as go round the edge, doubling from the first few.
        let wanted = lineCount(turn * reach / spacing, pieces: pieces)
        var forks = 0
        while Double(first << (forks + 1)) <= min(Double(wanted) * 1.42, Double(PatternLimits.lines)) { forks += 1 }
        let lines = first << forks, gap = max(spacing, turn * reach / Double(lines) / 1.42)
        let inner = min(0.71 * gap * Double(first) / turn, reach / 4), grown = log(reach / inner)
        /// How far round a line is before it forks for the `level`th time, or what it came from was.
        func round(_ line: Int, _ level: Int) -> Double { (Double(line >> (forks - level)) + 0.5) / Double(first << level) * turn }
        /// Where on the way out that is: later where the lines are to be spread out.
        func fork(_ line: Int, _ level: Int) -> Double {
            (Double(level) * log(2) - log(1 + pull * cos(petals * round(line, level - 1) + pullStart))) / grown
        }
        // The waves grow with the distance from the middle, so they're as steep there as at the edge.
        let steep = 1.1 * depth, waves = turn * Double(repeats), tilt = 0.3 * depth, opening = 0.62 * log(2) / grown
        return (0..<lines).map { line in
            // One of the two goes on as the line they came from, and the other starts there.
            let level = line == 0 ? 0 : max(forks - line.trailingZeroBitCount, 0), from = level == 0 ? 0 : min(fork(line, level), 0.98)
            func way(_ level: Int) -> Double { round(line, level) - round(line, level - 1) }
            let ways: [(fork: Double, way: Double)] = if level < forks {
                (max(level, 1)...forks).map { (fork(line, $0), way($0)) }
            } else {
                level > 0 ? [(from, way(level))] : []
            }
            let start = level == 0 ? round(line, 0) : round(line, level - 1)
            return PatternCurve(pieces: max(Int(Double(pieces) * (1 - from)), 6)) { part in
                let part = from + (1 - from) * part
                var place = start
                for (fork, way) in ways where part > fork {
                    let open = min((part - fork) / opening, 1)
                    place += way * open * open * (3 - 2 * open)
                }
                let bend = lean * grown * (tilt * part - steep / waves * cos(waves * part + bendStart))
                let around = angle + place + pull / petals * sin(petals * place + pullStart + drift * part) + bend
                return center + PatternPoint(cos(around), sin(around)) * (inner * exp(grown * part))
            }
        }
    }
}
