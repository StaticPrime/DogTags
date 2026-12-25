import CoreGraphics
import DogTagsKit
import Foundation
import Vision

/// Finds codes in what a camera sees, or in a picture, on this Mac. Every call takes a while: none belongs on the main thread.
nonisolated enum CodeReader {
    /// The most codes told apart at once. No badge has so many.
    static let most = 20

    /// The kinds DogTags signs, and the ones other badges mostly have. Fewer kinds means fewer stripes in the room taken for a code.
    private static let kinds: [VNBarcodeSymbology] = [.qr, .dataMatrix, .aztec, .pdf417, .code128, .code39, .ean13, .ean8]

    /// What the codes in a camera's frame hold, the largest first.
    static func texts(in frame: CameraFrame) -> [String] {
        switch frame {
        case let .live(buffer): texts(VNImageRequestHandler(cvPixelBuffer: buffer))
        case let .still(image): texts(VNImageRequestHandler(cgImage: image))
        }
    }

    /// What the codes in a picture hold. A picture is looked at harder than a frame: there's no other coming.
    static func texts(inPicture image: CGImage) -> [String] {
        let found = texts(VNImageRequestHandler(cgImage: image))
        guard found.isEmpty else { return found }
        // A code that fills the whole picture has no clear space round it, and one in a huge picture can be too small to be noticed.
        for scale in [1, 2, 0.5] {
            if let other = redrawn(image, scale: scale) {
                let found = texts(VNImageRequestHandler(cgImage: other))
                if !found.isEmpty { return found }
            }
        }
        return []
    }

    private static func texts(_ handler: VNImageRequestHandler) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = kinds
        guard (try? handler.perform([request])) != nil else { return [] }
        let found = (request.results ?? []).sorted { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }
        var texts: [String] = []
        for code in found {
            guard let text = code.payloadStringValue, !text.isEmpty, !texts.contains(text) else { continue }
            texts.append(text)
            if texts.count == most { break }
        }
        return texts
    }

    /// The picture on white, with room round it.
    private static func redrawn(_ image: CGImage, scale: Double) -> CGImage? {
        let width = Double(image.width) * scale, height = Double(image.height) * scale, margin = (max(width, height) * 0.1).rounded()
        guard min(width, height) >= 16, max(width, height) <= 6000,
              let context = CGContext(data: nil, width: Int(width + margin * 2), height: Int(height + margin * 2), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: margin, y: margin, width: width, height: height))
        return context.makeImage()
    }
}
