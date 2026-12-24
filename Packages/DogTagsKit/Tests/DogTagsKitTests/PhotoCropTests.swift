import CoreGraphics
import Foundation
import Testing
@testable import DogTagsKit

@Suite("Cropping pictures")
struct PhotoCropTests {
    private let size = CGSize(width: 1200, height: 900)

    /// A crop's proportions in pixels.
    private func aspect(_ crop: Rect, in size: CGSize) -> Double { crop.width * size.width / (crop.height * size.height) }

    private func isInside(_ crop: Rect) -> Bool {
        crop.x >= 0 && crop.y >= 0 && crop.width > 0 && crop.height > 0 && crop.x + crop.width <= 1 + 1e-9 && crop.y + crop.height <= 1 + 1e-9
    }

    /// A face of 200 × 200 pixels in the middle of a large picture.
    private let face = FaceMeasure(box: Rect(x: 500 / 1200, y: 350 / 900, width: 200 / 1200, height: 200 / 900), eyes: CGPoint(x: 0.5, y: 420.0 / 900))

    @Test("A face is centered with its eyes 45% of the way down", arguments: [0.75, 1, 1.5, 0.65])
    func headAndShoulders(_ wanted: Double) {
        let crop = PhotoCrop.headAndShoulders(of: face, in: size, aspect: wanted)
        #expect(isInside(crop))
        #expect(abs(aspect(crop, in: size) - wanted) < 0.001)
        #expect(abs(crop.x + crop.width / 2 - 0.5) < 0.001)
        #expect(abs((420.0 / 900 - crop.y) / crop.height - 0.45) < 0.001)
        // There's room over the head and the shoulders show: the face is well under half the height.
        #expect(abs(crop.height * 900 - 480) < 1)
    }

    @Test("The eyes are guessed at when they weren't found, or were found outside the face")
    func guessedEyes() {
        let guess = PhotoCrop.headAndShoulders(of: FaceMeasure(box: face.box), in: size, aspect: 0.75)
        #expect(abs((350.0 + 200 * PhotoCrop.eyesInBox) / 900 - guess.y - guess.height * 0.45) < 0.001)
        for eyes in [CGPoint(x: 0.9, y: 0.9), CGPoint(x: Double.nan, y: 0.4), CGPoint(x: 0.5, y: -Double.infinity)] {
            #expect(PhotoCrop.headAndShoulders(of: FaceMeasure(box: face.box, eyes: eyes), in: size, aspect: 0.75) == guess)
        }
    }

    @Test("Faces at the edges, and ones filling the picture, get crops inside it")
    func edges() {
        for x in [-0.05, 0, 0.45, 0.9] {
            for y in [-0.05, 0, 0.4, 0.9] {
                for side in [0.02, 0.1, 0.5, 1.1] {
                    for wanted in [0.05, 0.4, 0.75, 1, 3, 20] {
                        let face = FaceMeasure(box: Rect(x: x, y: y, width: side, height: side))
                        let crop = PhotoCrop.headAndShoulders(of: face, in: size, aspect: wanted)
                        #expect(isInside(crop))
                        #expect(abs(aspect(crop, in: size) / wanted - 1) < 0.01)
                    }
                }
            }
        }
        let filling = PhotoCrop.headAndShoulders(of: FaceMeasure(box: Rect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)), in: size, aspect: 0.75)
        #expect(filling.height == 1)
    }

    @Test("A narrow place still shows the whole head")
    func narrow() {
        let crop = PhotoCrop.headAndShoulders(of: face, in: CGSize(width: 1200, height: 900), aspect: 0.4)
        #expect(crop.width * 1200 >= 300 - 0.001)
    }

    @Test("The largest of several faces is the one shown, and with none it's the middle")
    func choosing() {
        let small = FaceMeasure(box: Rect(x: 0.1, y: 0.1, width: 0.05, height: 0.06))
        #expect(PhotoCrop.best(for: [small, face, small], in: size, aspect: 0.75) == PhotoCrop.headAndShoulders(of: face, in: size, aspect: 0.75))
        let middle = PhotoCrop.best(for: [], in: size, aspect: 0.75)
        #expect(middle.height == 1 && abs(middle.width - 675.0 / 1200) < 1e-9 && abs(middle.x - (1 - middle.width) / 2) < 1e-9)
        let tall = PhotoCrop.centered(in: CGSize(width: 300, height: 900), aspect: 0.75)
        #expect(tall.width == 1 && abs(tall.height - 400.0 / 900) < 1e-9 && abs(tall.y - (1 - tall.height) / 2) < 1e-9)
    }

    @Test("Nonsense sizes and proportions still give a crop inside the picture")
    func nonsense() {
        let odd = [Double.nan, .infinity, -.infinity, 0, -1, 1e-300, 1e300]
        for aspect in odd {
            for width in odd {
                let size = CGSize(width: width, height: 900)
                #expect(isInside(PhotoCrop.centered(in: size, aspect: aspect)))
                #expect(isInside(PhotoCrop.best(for: [face], in: size, aspect: aspect)))
                #expect(isInside(PhotoCrop.fitted(Rect(x: width, y: 0, width: aspect, height: 1), in: size, aspect: 1)))
                #expect(isInside(PhotoCrop.zoomed(.unit, to: aspect, in: size, aspect: width)))
            }
            #expect(isInside(PhotoCrop.best(for: [FaceMeasure(box: Rect(x: aspect, y: 0, width: 0.1, height: aspect))], in: size, aspect: 0.75)))
        }
    }

    @Test("Zooming keeps the anchor still and stops at the limits")
    func zooming() {
        let start = PhotoCrop.centered(in: size, aspect: 0.75)
        #expect(PhotoCrop.zoom(of: start, in: size, aspect: 0.75) == 1)
        let closer = PhotoCrop.zoomed(start, to: 2, anchor: CGPoint(x: 0.25, y: 0.5), in: size, aspect: 0.75)
        #expect(abs(PhotoCrop.zoom(of: closer, in: size, aspect: 0.75) - 2) < 1e-9)
        #expect(abs(closer.x + closer.width * 0.25 - (start.x + start.width * 0.25)) < 1e-9)
        let most = PhotoCrop.zoomed(start, to: 1000, in: size, aspect: 0.75)
        #expect(abs(PhotoCrop.zoom(of: most, in: size, aspect: 0.75) - PhotoCrop.largestZoom(in: size, aspect: 0.75)) < 1e-9)
        #expect(PhotoCrop.zoomed(closer, to: 0.1, in: size, aspect: 0.75).height == 1)
        // A picture too small to zoom doesn't.
        #expect(PhotoCrop.largestZoom(in: CGSize(width: 40, height: 40), aspect: 1) == 1)
    }

    @Test("Moving stops at the picture's edges")
    func moving() {
        let crop = PhotoCrop.zoomed(PhotoCrop.centered(in: size, aspect: 0.75), to: 2, in: size, aspect: 0.75)
        let corner = PhotoCrop.moved(crop, x: -5, y: 5)
        #expect(corner.x == 0 && abs(corner.y + corner.height - 1) < 1e-9 && corner.width == crop.width && corner.height == crop.height)
    }

    @Test("A crop made for one place fits another by what the card would show of it")
    func refitting() {
        let crop = PhotoCrop.headAndShoulders(of: face, in: size, aspect: 0.75)
        #expect(PhotoCrop.fitted(crop, in: size, aspect: 0.75) == crop)
        let square = PhotoCrop.fitted(crop, in: size, aspect: 1)
        #expect(abs(aspect(square, in: size) - 1) < 1e-9 && square.width == crop.width)
        #expect(abs(square.y + square.height / 2 - (crop.y + crop.height / 2)) < 1e-9)
    }

    // MARK: Fields

    private func badge(_ fields: [DataField], _ layers: [Layer] = []) -> BadgeDesign {
        var design = BadgeDesign.blank()
        design.front.layers = layers
        design.data = BadgeData(fields: fields, records: [BadgeRecord(), BadgeRecord()])
        return design
    }

    private func placeholder(_ kind: PlaceholderKind, _ field: FieldID?, width: Double, height: Double, mask: MaskShape = .none) -> Layer {
        Layer(name: kind.title, content: .placeholder(PlaceholderContent(kind: kind, field: field, mask: mask)),
              placement: Placement(x: 5, y: 5, width: width, height: height))
    }

    private let picture = RecordPicture(asset: AssetID(rawValue: "a.jpg"), pixelWidth: 300, pixelHeight: 400)

    @Test("A field's proportions come from the placeholder showing it, even in a group or on the back")
    func uses() {
        let photo = DataField(name: "Portrait", kind: .picture), sign = DataField(name: "Signed", kind: .picture)
        var design = badge([photo, sign], [Layer(name: "Group", content: .group(GroupContent(layers: [placeholder(.photo, photo.id, width: 20, height: 25, mask: .ellipse)])),
                                                 placement: Placement(x: 5, y: 5, width: 20, height: 25))])
        design.back = CardSide(layers: [placeholder(.signature, sign.id, width: 40, height: 10)])
        #expect(design.pictureUse(of: photo.id) == PictureUse(kind: .photo, aspect: 0.8, mask: .ellipse, cornerFraction: 0.15))
        #expect(design.pictureUse(of: sign.id).kind == .signature && design.pictureUse(of: sign.id).aspect == 4)
        // One nothing shows is judged by its name.
        let bare = badge([DataField(name: "Employee Signature", kind: .picture), DataField(name: "Picture", kind: .picture)])
        #expect(bare.pictureUse(of: bare.data.fields[0].id).kind == .signature)
        #expect(bare.pictureUse(of: bare.data.fields[1].id) == PictureUse(kind: .photo, aspect: 0.75))
    }

    @Test("Photos fill their place and signatures are shown whole")
    func cropping() {
        let photo = PictureUse(kind: .photo, aspect: 0.8), sign = PictureUse(kind: .signature, aspect: 4)
        #expect(photo.cropAspect(for: size) == 0.8 && sign.cropAspect(for: size) == 1200.0 / 900)
        #expect(sign.crop(for: [face], in: size) == .unit)
        #expect(photo.crop(for: [face], in: size) == PhotoCrop.headAndShoulders(of: face, in: size, aspect: 0.8))
    }

    @Test("Photos and signatures go to a field of their own kind, or a new one")
    func destinations() {
        let photo = DataField(name: "Photo", kind: .picture), sign = DataField(name: "Signature", kind: .picture), name = DataField(name: "Full Name")
        #expect(badge([name]).pictureDestinations(for: .photo) == [.newField(.photo)])
        #expect(badge([name, sign, photo]).pictureDestinations(for: .photo) == [.field(photo.id), .field(sign.id)])
        #expect(badge([name, sign, photo]).pictureDestinations(for: .signature) == [.field(sign.id), .field(photo.id)])
        #expect(badge([photo]).pictureDestinations(for: .signature) == [.newField(.signature), .field(photo.id)])
    }

    @Test("A new field is added, named and shown by the placeholders waiting for one")
    func newField() throws {
        // A column of file names, brought in from a spreadsheet, already has the name.
        var design = badge([DataField(name: "photo")], [placeholder(.photo, nil, width: 20, height: 20), placeholder(.signature, nil, width: 40, height: 10)])
        #expect(design.pictureUse(of: PictureDestination.newField(.photo)).aspect == 1)
        let record = design.data.records[1].id
        let added = design.setPicture(picture, at: .newField(.photo), in: record)
        let id = try #require(added)
        #expect(design.data.fields.count == 2 && design.data.fields[1].name == "Photo 2" && design.data.fields[1].kind == .picture)
        #expect(design.data.records[1].pictures == [id: picture] && design.data.records[0].pictures.isEmpty)
        #expect(design.front.layers[0].placeholder?.field == id && design.front.layers[1].placeholder?.field == nil)
        #expect(design.pictureDestinations(for: .photo) == [.field(id)])
    }

    @Test("A picture for a record or a field that's gone changes nothing")
    func gone() {
        let photo = DataField(name: "Photo", kind: .picture), text = DataField(name: "Name")
        let before = badge([photo, text])
        var design = before
        let record = before.data.records[0].id
        for (destination, record) in [(.field(photo.id), UUID()), (.newField(.photo), UUID()), (.field(UUID()), record),
                                      (.field(text.id), record)] as [(PictureDestination, RecordID)] {
            let kept = design.setPicture(picture, at: destination, in: record)
            #expect(kept == nil && design == before)
        }
        let kept = design.setPicture(picture, at: .field(photo.id), in: record)
        #expect(kept == photo.id)
    }
}
