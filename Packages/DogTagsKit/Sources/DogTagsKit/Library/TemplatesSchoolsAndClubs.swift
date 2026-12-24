import CoreGraphics
import Foundation

// The Education and Clubs templates: a student card and a membership card.

extension BadgeTemplates {
    /// A landscape student card in maroon and gold, with the school's name across the top and a back with a return note
    /// and a signature panel.
    static func studentID() -> BadgeTemplate {
        typealias P = TemplateParts
        let maroon = "#7A1F2B", gold = "#D4A017", cream = P.color("#FBF7EF"), ink = P.color("#2A1F1F"), muted = P.color("#6B5B57")
        let avenir = "Avenir Next", georgia = "Georgia"
        let name = P.fullName, program = DataField(name: "Program"), number = P.number, expires = P.expires(), photo = P.photo
        let front = CardSide(background: .solid(cream), layers: [
            P.shape("Header", .rectangle, CGRect(x: -1, y: -1, width: 87.6, height: 13), fill: P.linear(maroon, "#5E1621", angle: 0)),
            P.shape("Header Line", .rectangle, CGRect(x: -1, y: 12, width: 87.6, height: 1), fill: .solid(P.color(gold))),
            P.text("School", "School Name", CGRect(x: 5, y: 3.5, width: 55, height: 6.5), font: P.font("Georgia-Bold", georgia, 11),
                   color: .white),
            P.text("Student", "STUDENT", CGRect(x: 58.6, y: 4.25, width: 22, height: 5), font: P.font("AvenirNext-DemiBold", avenir, 7),
                   color: P.color(gold), alignment: .right, letterSpacing: 2),
        ] + P.photo(photo, CGRect(x: 5, y: 16.5, width: 22, height: 28), background: "#E9E2D6", border: Stroke(color: P.color(gold), width: 0.75)) + [
            P.text("Name", "{Full Name}", CGRect(x: 31, y: 17, width: 49.6, height: 7), font: P.font("Georgia-Bold", georgia, 12), color: ink),
            P.text("Program", "{Program}", CGRect(x: 31, y: 24.3, width: 49.6, height: 5),
                   font: P.font("AvenirNext-Medium", avenir, 8), color: P.color(maroon)),
            P.idNumber(number, CGRect(x: 31, y: 31.5, width: 49.6, height: 5.5), font: P.font("AvenirNext-DemiBold", avenir, 9)),
            P.text("Valid Through", "Valid Through {Expires}", CGRect(x: 31, y: 37.3, width: 49.6, height: 4.5),
                   font: P.font("AvenirNext-Regular", avenir, 7), color: muted),
            P.shape("Footer Line", .rectangle, CGRect(x: -1, y: 47.8, width: 87.6, height: 0.7), fill: .solid(P.color(gold))),
            P.shape("Footer", .rectangle, CGRect(x: -1, y: 48.5, width: 87.6, height: 6.48), fill: .solid(P.color(maroon))),
        ])
        let signature = P.signaturePanel(CGRect(x: 5, y: 32, width: 50, height: 8.5), caption: "Student Signature",
                                         captionColor: "#6B5B57", font: P.font("AvenirNext-Regular", avenir, 5.5))
        let back = CardSide(background: .solid(cream), layers: [
            P.shape("Header", .rectangle, CGRect(x: -1, y: -1, width: 87.6, height: 5), fill: .solid(P.color(maroon))),
            P.text("Property", "This card is the property of School Name.", CGRect(x: 5, y: 8, width: 75.6, height: 5),
                   font: P.font("Georgia-Bold", georgia, 8), color: ink),
            P.text("Terms", "It must be shown on request and may not be lent to anyone else. If found, please return it to:",
                   CGRect(x: 5, y: 13, width: 75.6, height: 8), font: P.font("AvenirNext-Regular", avenir, 6.5), color: muted,
                   vertical: .top),
            P.text("Return Address", "School Name · Street Address · City, Region Postal Code", CGRect(x: 5, y: 21, width: 75.6, height: 4.5),
                   font: P.font("AvenirNext-DemiBold", avenir, 6.5), color: P.color(maroon)),
        ] + signature.layers + [
            P.shape("Footer Line", .rectangle, CGRect(x: -1, y: 47.8, width: 87.6, height: 0.7), fill: .solid(P.color(gold))),
            P.shape("Footer", .rectangle, CGRect(x: -1, y: 48.5, width: 87.6, height: 6.48), fill: .solid(P.color(maroon))),
        ], zones: [signature.zone])
        return BadgeTemplate(id: "student-id", name: "Student ID", category: "Education",
                             design: BadgeDesign(front: front, back: back, data: BadgeData(fields: [name, program, number, expires, photo])))
    }

    /// A landscape membership card on a deep indigo gradient with gold touches; its back has a magnetic stripe, a
    /// signature panel and a return note.
    static func membershipCard() -> BadgeTemplate {
        typealias P = TemplateParts
        let deep = "#1E1B4B", indigo = "#3730A3", gold = "#E9B949", lavender = P.color("#E0E7FF")
        // Gill Sans draws 1 like a capital I, so lines with digits use Avenir Next.
        let gill = "Gill Sans", avenir = "Avenir Next"
        let name = P.fullName, since = DataField(name: "Member Since", kind: .date, format: "yyyy"), number = P.number, expires = P.expires(years: 1)
        let front = CardSide(background: P.linear(deep, indigo, angle: 30), layers: [
            P.shape("Glow", .ellipse, CGRect(x: 41, y: 6, width: 44.6, height: 44.6), fill: .solid(.white), opacity: 0.06),
            P.shape("Ring", .ellipse, CGRect(x: 51, y: -1, width: 34.6, height: 34.6), fill: .none,
                    stroke: Stroke(color: P.color("#FFFFFF26"), width: 1)),
            P.text("Organization", "Organization Name", CGRect(x: 6, y: 6, width: 55, height: 5.5),
                   font: P.font("GillSans-SemiBold", gill, 10), color: .white),
            P.text("Member", "MEMBER", CGRect(x: 6, y: 12, width: 40, height: 4), font: P.font("GillSans-SemiBold", gill, 7),
                   color: P.color(gold), letterSpacing: 3),
            P.shape("Emblem", .star, CGRect(x: 73.6, y: 5, width: 8, height: 8), fill: P.linear(gold, "#C99A2E", angle: 90), sides: 5),
            P.text("Name", "{Full Name}", CGRect(x: 6, y: 28, width: 60, height: 7), font: P.font("GillSans-SemiBold", gill, 14),
                   color: .white),
            P.text("Member Since", "Member Since {Member Since}", CGRect(x: 6, y: 35.5, width: 40, height: 4.5), font: P.font("AvenirNext-Regular", avenir, 7),
                   color: lavender),
            P.text("Valid Through", "Valid Through {Expires}", CGRect(x: 6, y: 41, width: 40, height: 4.5), font: P.font("AvenirNext-Regular", avenir, 7),
                   color: lavender),
            P.shape("ID Panel", .roundedRectangle, CGRect(x: 53.6, y: 38.5, width: 27, height: 8.5), fill: .solid(.white), cornerRadius: 1.5),
            P.idNumber(number, CGRect(x: 54.6, y: 39.75, width: 25, height: 6), font: P.font("AvenirNext-DemiBold", avenir, 8.5), alignment: .center),
        ])
        let signature = P.signaturePanel(CGRect(x: 6, y: 20, width: 48, height: 8.5), caption: "Authorized Signature",
                                         captionColor: "#6B7280", font: P.font("GillSans", gill, 5.5))
        // Nothing is printed over the stripe, which has to stay clean to be read.
        let tint = P.shape("Tint", .rectangle, CGRect(x: -1, y: 17, width: 87.6, height: 37.98), fill: .solid(P.color("#F5F6FB")))
        let back = CardSide(background: .solid(.white), layers: [tint] + signature.layers + [
            P.idNumber(number, CGRect(x: 58, y: 21.25, width: 21.6, height: 6), font: P.font("AvenirNext-DemiBold", avenir, 7.5), alignment: .right),
            P.text("Terms", "This card is the property of Organization Name and must be shown on request. If found, please return it to "
                       + "Street Address, City, Region Postal Code.",
                   CGRect(x: 6, y: 34, width: 73.6, height: 11), font: P.font("GillSans", gill, 6.5), color: P.color("#4B5563"),
                   vertical: .top, lineSpacing: 1.1),
            P.shape("Footer", .rectangle, CGRect(x: -1, y: 49.5, width: 87.6, height: 5.48), fill: P.linear(deep, indigo, angle: 0)),
        ], zones: [Zone(kind: .magneticStripe), signature.zone])
        return BadgeTemplate(id: "membership-card", name: "Membership Card", category: "Clubs",
                             design: BadgeDesign(front: front, back: back, data: BadgeData(fields: [name, since, number, expires])))
    }
}
