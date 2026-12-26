import CoreGraphics
import Foundation
import ImageIO

extension JobReading {
    /// What the job asks for, a line each. A stripe holds what somebody's card says, so only how much of it there is is told, unless
    /// `showsTracks`. What's in the `kept` tracks, written with what an earlier card's job sent, is never told: only that it happened.
    public func summary(showsTracks: Bool = false, kept: Set<StripeTrack> = []) -> [String] {
        var lines: [String] = []
        for side in sides {
            let panels = [("yellow", side.yellow), ("magenta", side.magenta), ("cyan", side.cyan), ("black", side.resinBlack), ("clear coat", side.overlay)]
            let printed = panels.filter { $0.1 != nil }.map { name, dots in dots?.isEmpty == true ? "\(name) (blank)" : name }
            let size = panels.compactMap(\.1).first.map { ", \($0.width) by \($0.height) dots" } ?? ""
            lines.append("\(side.side == .front ? "Front" : "Back"): \(printed.isEmpty ? "nothing" : printed.joined(separator: ", "))\(size)")
        }
        if sides.isEmpty { lines.append("No sides to print") }
        for track in StripeTrack.allCases {
            guard let text = tracks[track] else {
                if kept.contains(track) { lines.append("Track \(track.rawValue): kept from an earlier card") }
                continue
            }
            let count = "\(text.count) character\(text.count == 1 ? "" : "s")"
            lines.append("Track \(track.rawValue): written, \(count)" + (showsTracks ? ": \(Self.plain(text))" : ""))
        }
        if !tracks.isEmpty, let coercivity { lines.append("Stripe: \(coercivity == .high ? "high" : "low") coercivity") }
        if copies != 1 { lines.append("Copies: \(copies)") }
        func hides(_ line: String) -> Bool { !showsTracks && tracks.values.contains { !$0.isEmpty && line.contains($0) } }
        if !commands.isEmpty { lines.append("Words: " + commands.prefix(100).map { hides($0) ? "(a track)" : Self.plain($0) }.joined(separator: " ")) }
        lines += problems.prefix(100).map { hides($0) ? "Problem with a track" : "Problem: \(Self.plain($0))" }
        return lines
    }

    /// Text from outside, safe to put on a terminal: nothing in it can move the cursor or change its colors.
    private static func plain(_ text: String) -> String {
        String(text.prefix(200).map { character in
            character.unicodeScalars.allSatisfy { $0.properties.generalCategory != .control && $0.properties.generalCategory != .format } ? character : "."
        })
    }

    private static func png(_ picture: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, picture, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Saves a picture of each side as a PNG, "job-1-front.png", never over one that's there. Returns the files.
    public func savePictures(in folder: URL, job number: Int) throws -> [URL] {
        try sides.enumerated().compactMap { index, side in
            guard let picture = side.picture(), let png = Self.png(picture) else { return nil }
            // A job with one side twice still keeps both.
            let isAgain = sides[..<index].contains { $0.side == side.side }
            let name = "job-\(number)-\(side.side == .front ? "front" : "back")" + (isAgain ? "-\(index + 1)" : "")
            for attempt in 1...10_000 {
                let url = folder.appendingPathComponent(attempt == 1 ? "\(name).png" : "\(name) \(attempt).png")
                do {
                    try png.write(to: url, options: .withoutOverwriting)
                    return url
                } catch CocoaError.fileWriteFileExists {}
            }
            throw CocoaError(.fileWriteFileExists)
        }
    }
}
