import CoreGraphics
import Foundation

/// A face found in a picture, in fractions of the picture's width and height from its top-left corner.
public struct FaceMeasure: Hashable, Sendable {
    /// From the brow to the chin, about, and from cheek to cheek: what face finders give.
    public var box: Rect
    /// Halfway between the eyes, if they were found.
    public var eyes: CGPoint?

    public init(box: Rect, eyes: CGPoint? = nil) {
        self.box = box
        self.eyes = eyes
    }
}

/// Choosing the part of a picture a badge shows. Crops are fractions of the picture's width and height, as records keep
/// them, always inside the picture. An aspect is a width divided by a height, in pixels (or millimeters on the card).
public enum PhotoCrop {
    /// The proportions of a photo nothing on the card shows yet: 3 across to 4 down.
    public static let usualAspect = 3.0 / 4

    /// Where the eyes go in a head-and-shoulders photo, as a fraction of the way down.
    static let eyeLevel = 0.45
    /// How much taller than the face's box the photo is. The box runs from the brow to the chin, about 70% of the head, so
    /// the head takes up a little under 60% of the photo, with the rest for some room over it and the shoulders below.
    static let heightInFaces = 2.4
    /// The least the photo is across, in faces, so a narrow place on the card doesn't cut into the ears.
    static let leastWidthInFaces = 1.5
    /// How far down a face's box the eyes are, when they weren't found.
    static let eyesInBox = 0.38

    // MARK: Choosing one

    /// The best crop for a badge: the head and shoulders of the largest face, or with no face, the middle of the picture.
    public static func best(for faces: [FaceMeasure], in size: CGSize, aspect: Double) -> Rect {
        let largest = faces.max { $0.box.width * size.width * $0.box.height * size.height < $1.box.width * size.width * $1.box.height * size.height }
        guard let largest else { return centered(in: size, aspect: aspect) }
        return headAndShoulders(of: largest, in: size, aspect: aspect)
    }

    /// As much of the picture as the aspect allows, from its middle.
    public static func centered(in size: CGSize, aspect: Double) -> Rect {
        let crop = largestSize(in: size, aspect: aspect)
        return Rect(x: (1 - crop.width) / 2, y: (1 - crop.height) / 2, width: crop.width, height: crop.height)
    }

    /// A face with its hair and shoulders: centered across, its eyes 45% of the way down. Near the picture's edges it moves
    /// over to stay inside, and a face that fills the picture gets as much of it as there is.
    public static func headAndShoulders(of face: FaceMeasure, in size: CGSize, aspect: Double) -> Rect {
        let aspect = usable(aspect), size = usable(size), box = face.box
        guard [box.x, box.y, box.width, box.height].allSatisfy(\.isFinite), box.width > 0, box.height > 0 else {
            return centered(in: size, aspect: aspect)
        }
        let faceWidth = box.width * size.width, faceHeight = box.height * size.height
        let height = max(faceHeight * heightInFaces, faceWidth * leastWidthInFaces / aspect)
        let largest = largestSize(in: size, aspect: aspect)
        let shrink = min(1, largest.height * size.height / height)
        let shown = CGSize(width: height * aspect * shrink / size.width, height: height * shrink / size.height)
        var eyes = CGPoint(x: box.x + box.width / 2, y: box.y + box.height * eyesInBox)
        // Eyes outside the face's box weren't really found.
        if let found = face.eyes, found.x.isFinite, found.y.isFinite, box.cgRect.contains(found) { eyes.y = found.y }
        return inside(Rect(x: eyes.x - shown.width / 2, y: eyes.y - shown.height * eyeLevel, width: shown.width, height: shown.height))
    }

    // MARK: Changing one by hand

    /// The most a picture can be zoomed: until what's shown is too small to print well, or 8 times.
    public static func largestZoom(in size: CGSize, aspect: Double) -> Double {
        let largest = largestSize(in: size, aspect: aspect), size = usable(size)
        return min(max(min(largest.width * size.width, largest.height * size.height) / 48, 1), 8)
    }

    /// How far a crop is zoomed in: 1 for the largest one there can be.
    public static func zoom(of crop: Rect, in size: CGSize, aspect: Double) -> Double {
        let largest = largestSize(in: size, aspect: aspect)
        guard crop.width.isFinite, crop.width > 0 else { return 1 }
        return min(max(largest.width / crop.width, 1), largestZoom(in: size, aspect: aspect))
    }

    /// A crop of the aspect at another zoom, keeping still the point of it at `anchor` (fractions of the crop; its middle by
    /// default).
    public static func zoomed(_ crop: Rect, to zoom: Double, anchor: CGPoint = CGPoint(x: 0.5, y: 0.5), in size: CGSize, aspect: Double) -> Rect {
        let largest = largestSize(in: size, aspect: aspect)
        let zoom = zoom.isFinite ? min(max(zoom, 1), largestZoom(in: size, aspect: aspect)) : 1
        let width = largest.width / zoom, height = largest.height / zoom
        let still = CGPoint(x: crop.x + crop.width * anchor.x, y: crop.y + crop.height * anchor.y)
        return inside(Rect(x: still.x - width * anchor.x, y: still.y - height * anchor.y, width: width, height: height))
    }

    /// A crop moved over the picture, by fractions of the picture's size, as far as its edges.
    public static func moved(_ crop: Rect, x: Double, y: Double) -> Rect {
        inside(Rect(x: crop.x + x, y: crop.y + y, width: crop.width, height: crop.height))
    }

    /// The crop of the aspect nearest to another crop: what's shown when a picture cropped for one place goes in another.
    /// One that already has the aspect stays as it is.
    public static func fitted(_ crop: Rect, in size: CGSize, aspect: Double) -> Rect {
        let aspect = usable(aspect), size = usable(size)
        guard [crop.x, crop.y, crop.width, crop.height].allSatisfy(\.isFinite), crop.width > 0, crop.height > 0 else {
            return centered(in: size, aspect: aspect)
        }
        let width = crop.width * size.width, height = crop.height * size.height
        if abs(width / height / aspect - 1) < 0.005 { return inside(crop) }
        // What the card shows of it: as much as fills the place.
        let shown = CGSize(width: min(width, height * aspect) / size.width, height: min(height, width / aspect) / size.height)
        return inside(Rect(x: crop.x + (crop.width - shown.width) / 2, y: crop.y + (crop.height - shown.height) / 2, width: shown.width,
                           height: shown.height))
    }

    // MARK: Sizes

    /// The size of the largest crop of the aspect, in fractions of the picture.
    static func largestSize(in size: CGSize, aspect: Double) -> CGSize {
        let aspect = usable(aspect), size = usable(size)
        let width = min(size.width, size.height * aspect)
        return CGSize(width: width / size.width, height: min(width / aspect / size.height, 1))
    }

    /// A crop moved, and if need be made smaller, to stay inside the picture.
    static func inside(_ crop: Rect) -> Rect {
        let width = min(max(crop.width, 0.001), 1), height = min(max(crop.height, 0.001), 1)
        return Rect(x: min(max(crop.x, 0), 1 - width), y: min(max(crop.y, 0), 1 - height), width: width, height: height)
    }

    /// An aspect that makes sense: a place drawn on the card can be a sliver, or in a damaged file not a number.
    public static func usable(_ aspect: Double) -> Double {
        aspect.isFinite && aspect > 0 ? min(max(aspect, 0.05), 20) : usualAspect
    }

    private static func usable(_ size: CGSize) -> CGSize {
        CGSize(width: size.width.isFinite ? max(size.width, 1) : 1, height: size.height.isFinite ? max(size.height, 1) : 1)
    }
}
