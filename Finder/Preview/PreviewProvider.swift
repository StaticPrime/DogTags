import AppKit
import DogTagsKit
import ImageIO
import QuickLookUI
import UniformTypeIdentifiers

/// What the space bar shows for a badge in Finder: every side of its card. The window's title is the file's name, as macOS makes it.
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    /// A picture that never ends takes the extension with it, and macOS starts it again for the next file.
    private static let previewer = BadgePreviewer { exit(EXIT_FAILURE) }

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let picture = await withCheckedContinuation { answer in Self.previewer.sides(ofFileAt: request.fileURL) { answer.resume(returning: $0) } }
        // Without a picture, macOS shows the badge's plain icon and what it knows of the file.
        guard let picture else { throw CocoaError(.fileReadCorruptFile) }
        // A file of its own rather than a drawing, since it says how many pixels go to a point. It keeps the card's cut corners clear, so the
        // window shows through them, light or dark.
        let size = CGSize(width: picture.width / 2, height: picture.height / 2)
        return QLPreviewReply(dataOfContentType: .png, contentSize: size) { _ in
            guard let data = Self.png(picture) else { throw CocoaError(.fileReadCorruptFile) }
            return data
        }
    }

    /// A picture as a PNG file with two pixels to a point.
    private static func png(_ picture: CGImage) -> Data? {
        let data = NSMutableData(), dots = 144
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, picture, [kCGImagePropertyDPIWidth: dots, kCGImagePropertyDPIHeight: dots] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
