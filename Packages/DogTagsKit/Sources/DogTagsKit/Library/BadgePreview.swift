import CoreGraphics
import Foundation
import ImageIO

/// Pictures of a badge file for Finder: its icon, and what the space bar shows. They show the design, never one of the people in it.
///
/// Finder asks for them in a program of its own that has little time and memory, often for files that came from somebody else.
public enum BadgePreview {
    /// The front of the card, no larger than this on its longer edge; nil when the file isn't a badge that can be drawn.
    ///
    /// PLACEHOLDER (finder worker)
    public static func icon(of file: Data, maxPixelSize: Double) -> CGImage? {
        guard let contents = try? BadgeFile.read(file) else { return nil }
        return CardRenderer.thumbnail(of: .front, in: contents.design, assets: contents.assets, maxPixelSize: maxPixelSize)
    }
}
