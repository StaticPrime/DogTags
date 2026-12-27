import AppKit
import DogTagsKit
import QuickLookUI
import UniformTypeIdentifiers

/// What the space bar shows for a badge in Finder.
///
/// PLACEHOLDER (finder worker)
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        guard let picture = BadgePreview.icon(of: try Data(contentsOf: request.fileURL), maxPixelSize: 1600) else { throw CocoaError(.fileReadCorruptFile) }
        return QLPreviewReply(contextSize: CGSize(width: picture.width, height: picture.height), isBitmap: true) { context, _ in
            context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        }
    }
}
