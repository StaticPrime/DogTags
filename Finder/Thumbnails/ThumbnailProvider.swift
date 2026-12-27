import AppKit
import DogTagsKit
import QuickLookThumbnailing

/// Gives Finder a badge's icon: the front of its card.
///
/// PLACEHOLDER (finder worker)
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, (any Error)?) -> Void) {
        let edge = max(request.maximumSize.width, request.maximumSize.height) * request.scale
        guard let data = try? Data(contentsOf: request.fileURL), let picture = BadgePreview.icon(of: data, maxPixelSize: edge) else {
            return handler(nil, CocoaError(.fileReadCorruptFile))
        }
        let size = CGSize(width: Double(picture.width) / request.scale, height: Double(picture.height) / request.scale)
        handler(QLThumbnailReply(contextSize: size) { context in
            context.draw(picture, in: CGRect(origin: .zero, size: CGSize(width: context.width, height: context.height)))
            return true
        }, nil)
    }
}
