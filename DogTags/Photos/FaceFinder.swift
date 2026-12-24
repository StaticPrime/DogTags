import CoreImage
import DogTagsKit
import Vision

/// Finds faces, with the Mac's own Vision framework: nothing leaves the Mac. Slow work: call it from `PictureWork`.
nonisolated enum FaceFinder {
    /// The faces in an upright picture, in no order.
    static func faces(in image: CGImage) -> [FaceMeasure] {
        let request = VNDetectFaceLandmarksRequest()
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return [] }
        return (request.results ?? []).map(measure)
    }

    /// Vision measures from the bottom left; records' crops, from the top left.
    static func measure(_ face: VNFaceObservation) -> FaceMeasure {
        let box = face.boundingBox
        let landmarks = face.landmarks
        let left = center(landmarks?.leftPupil) ?? center(landmarks?.leftEye), right = center(landmarks?.rightPupil) ?? center(landmarks?.rightEye)
        var eyes: CGPoint?
        if let left, let right {
            // Landmarks are fractions of the face's box.
            eyes = CGPoint(x: box.minX + (left.x + right.x) / 2 * box.width, y: 1 - (box.minY + (left.y + right.y) / 2 * box.height))
        }
        return FaceMeasure(box: Rect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height), eyes: eyes)
    }

    private static func center(_ region: VNFaceLandmarkRegion2D?) -> CGPoint? {
        guard let points = region?.normalizedPoints, !points.isEmpty else { return nil }
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
    }

    /// The part of a picture to show where the card uses it so: a photo's face, or all of a signature.
    static func crop(of image: CGImage, for use: PictureUse) -> Rect {
        use.crop(for: use.kind == .photo ? faces(in: image) : [], in: CGSize(width: image.width, height: image.height))
    }
}

extension RecordPhotoImport {
    /// Reads many files for a field shown as `use`, a few at a time, each photo cropped to its face. Each comes back as it's
    /// ready, with its place in `files`, or says why it couldn't be used; stop listening and the rest aren't read. Then keep
    /// each one's bytes with `addAsset`, and make the record's picture with `ImportedPhoto.picture(asset:)`.
    ///
    ///     for await (index, result) in RecordPhotoImport.photos(from: files, for: design.pictureUse(of: field)) { … }
    nonisolated static func photos(from files: [URL], for use: PictureUse)
        -> AsyncStream<(index: Int, result: Result<ImportedPhoto, RecordPhotoError>)> {
        photos(from: files) { FaceFinder.crop(of: $0, for: use) }
    }
}

/// Takes the background away from a picture. Slow work: call it from `PictureWork`.
nonisolated enum BackgroundRemover {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// The picture with its background transparent: around whoever's in a photo, at the photo's own size, or around the ink of
    /// a signature, trimmed to it.
    static func withoutBackground(_ image: CGImage, kind: PlaceholderKind) throws -> CGImage {
        guard kind == .photo else { return try SignatureInk.lifted(from: image) }
        let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: image)
        do { try handler.perform([request]) } catch { throw RecordPhotoError.backgroundNotFound }
        guard let found = request.results?.first, !found.allInstances.isEmpty else { throw RecordPhotoError.noSubject }
        guard let pixels = try? found.generateMaskedImage(ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: false),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw RecordPhotoError.backgroundNotFound }
        let masked = CIImage(cvPixelBuffer: pixels)
        guard let result = context.createCGImage(masked, from: masked.extent, format: .RGBA8, colorSpace: space) else {
            throw RecordPhotoError.backgroundNotFound
        }
        return result
    }
}
