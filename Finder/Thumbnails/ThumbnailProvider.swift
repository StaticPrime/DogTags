import AppKit
import DogTagsKit
import QuickLookThumbnailing

/// Gives Finder a badge's icon: the front of its card.
final class ThumbnailProvider: QLThumbnailProvider {
    /// One for every request: macOS makes a provider for each. A picture that never ends takes the extension with it, and macOS starts it
    /// again for the next file.
    private static let previewer = BadgePreviewer { exit(EXIT_FAILURE) }

    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, (any Error)?) -> Void) {
        let scale = max(request.scale, 1)
        let box = CGSize(width: request.maximumSize.width * scale, height: request.maximumSize.height * scale)
        // Finder takes the answer on any thread.
        nonisolated(unsafe) let handler = handler
        Self.previewer.icon(ofFileAt: request.fileURL, fitting: box) { picture in
            // Without a picture, Finder shows the plain icon of a badge.
            guard let picture else { return handler(nil, CocoaError(.fileReadCorruptFile)) }
            let size = CGSize(width: Double(picture.width) / scale, height: Double(picture.height) / scale)
            handler(QLThumbnailReply(contextSize: size) { context in
                // The context is as many pixels as the picture, whatever it calls a point, so each goes over as it is.
                context.interpolationQuality = context.width == picture.width && context.height == picture.height ? .none : .high
                context.draw(picture, in: context.convertToUserSpace(CGRect(x: 0, y: 0, width: context.width, height: context.height)))
                return true
            }, nil)
        }
    }
}
