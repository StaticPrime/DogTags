import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DogTagsKit

@Suite struct PictureLocationTests {
    /// A small picture, on its side, that says where it was taken and with what.
    private func file(_ type: UTType, located: Bool) throws -> Data {
        let context = try #require(CGContext(data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.9, green: 0.3, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
        context.setFillColor(CGColor(srgbRed: 0.1, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 10, y: 5, width: 20, height: 25))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [kCGImagePropertyOrientation: 6, kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Test Camera"]]
        if located {
            properties[kCGImagePropertyGPSDictionary] = [kCGImagePropertyGPSLatitude: 12.5, kCGImagePropertyGPSLatitudeRef: "N",
                                                         kCGImagePropertyGPSLongitude: 45.25, kCGImagePropertyGPSLongitudeRef: "E",
                                                         kCGImagePropertyGPSAltitude: 120.5, kCGImagePropertyGPSDateStamp: "2026:12:24",
                                                         kCGImagePropertyGPSImgDirection: 91.5, kCGImagePropertyGPSSpeed: 3.5]
        }
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func pixels(_ file: Data) throws -> [UInt8] {
        let source = try #require(CGImageSourceCreateWithData(file as CFData, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    @Test(arguments: [UTType.jpeg, .heic, .png, .tiff]) func theLocationGoesAndThePictureStays(_ type: UTType) throws {
        let located = try file(type, located: true)
        #expect(PictureLocation.isKept(in: located))
        let clean = PictureLocation.removed(from: located)
        #expect(!PictureLocation.isKept(in: clean))
        #expect(try pixels(clean) == pixels(located), "the pixels are the same")
        let source = try #require(CGImageSourceCreateWithData(clean as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == type.identifier)
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyOrientation] as? Int == 6)
        #expect((properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake] as? String == "Test Camera")
    }

    @Test func otherFilesComeBackAsTheyAre() throws {
        for type in [UTType.jpeg, .heic, .png, .tiff] {
            let file = try file(type, located: false)
            #expect(PictureLocation.removed(from: file) == file)
        }
        for other in [Data(), Data("not a picture".utf8), Data("%PDF-1.7".utf8), try file(.jpeg, located: true).prefix(80)] {
            #expect(PictureLocation.removed(from: other) == other)
        }
    }
}
