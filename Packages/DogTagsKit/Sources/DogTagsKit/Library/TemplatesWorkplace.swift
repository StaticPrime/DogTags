import CoreGraphics
import Foundation

// The Workplace templates: an employee ID, a visitor pass and a contractor badge.

extension BadgeTemplates {
    /// A portrait staff badge: a deep blue header the photo overlaps, the name and title under it, and a back with a
    /// return note and a signature panel. Slot-punched at the top.
    static func employeeID() -> BadgeTemplate {
        typealias P = TemplateParts
        let navy = "#123A6B", blue = "#1F6FB2", teal = "#22B5A5", ink = P.color("#18212B"), muted = P.color("#5D6B7A")
        let avenir = "Avenir Next"
        let name = P.fullName, title = P.jobTitle, department = DataField(name: "Department"), number = P.number, photo = P.photo
        let expires = P.expires(years: 2)
        let front = CardSide(layers: [
            P.shape("Header", .rectangle, CGRect(x: -1, y: -1, width: 55.98, height: 29), fill: P.linear(navy, blue, angle: 60)),
            P.shape("Header Highlight", .ellipse, CGRect(x: 28, y: -1, width: 26.98, height: 26.98), fill: .solid(.white), opacity: 0.1),
            P.shape("Header Bubble", .ellipse, CGRect(x: 40, y: 14, width: 12, height: 12), fill: .solid(.white), opacity: 0.08),
            P.text("Organization", "Organization Name", CGRect(x: 4, y: 9, width: 45.98, height: 6),
                   font: P.font("AvenirNext-DemiBold", avenir, 10), color: .white, alignment: .center),
            P.text("Department", "{Department}", CGRect(x: 4, y: 15, width: 45.98, height: 4.5),
                   font: P.font("AvenirNext-Medium", avenir, 7), color: P.color("#FFFFFFC0"), alignment: .center, letterSpacing: 0.5),
        ] + P.photo(photo, CGRect(x: 14.99, y: 21, width: 24, height: 30), background: "#E4EAF2", border: Stroke(color: .white, width: 1.5)) + [
            P.text("Name", "{Full Name}", CGRect(x: 4, y: 54, width: 45.98, height: 7),
                   font: P.font("AvenirNext-Bold", avenir, 13), color: ink, alignment: .center),
            P.text("Title", "{Job Title}", CGRect(x: 4, y: 61.2, width: 45.98, height: 5),
                   font: P.font("AvenirNext-Medium", avenir, 8.5), color: P.color(blue), alignment: .center),
            P.shape("Accent", .roundedRectangle, CGRect(x: 21.99, y: 67.4, width: 10, height: 0.9), fill: .solid(P.color(teal)),
                    cornerRadius: 0.45),
            P.idNumber(number, CGRect(x: 4, y: 69.5, width: 45.98, height: 5), font: P.font("AvenirNext-DemiBold", avenir, 8), alignment: .center),
            P.text("Valid Through", "Valid Through {Expires}", CGRect(x: 4, y: 74.5, width: 45.98, height: 4),
                   font: P.font("AvenirNext-Regular", avenir, 6.5), color: muted, alignment: .center),
            P.shape("Footer", .rectangle, CGRect(x: -1, y: 80.6, width: 55.98, height: 6), fill: P.linear(teal, blue, angle: 0)),
        ], zones: [Zone(kind: .slotPunch)])

        let signature = P.signaturePanel(CGRect(x: 6, y: 60, width: 41.98, height: 9), caption: "Signature", captionColor: "#5D6B7A",
                                         font: P.font("AvenirNext-Regular", avenir, 5.5))
        let back = CardSide(background: .solid(P.color("#F3F6FA")), layers: [
            P.shape("Header", .rectangle, CGRect(x: -1, y: -1, width: 55.98, height: 10), fill: P.linear(navy, blue, angle: 60)),
            P.text("Return Heading", "If found, please return to", CGRect(x: 4, y: 15, width: 45.98, height: 5),
                   font: P.font("AvenirNext-DemiBold", avenir, 8), color: ink, alignment: .center),
            P.text("Return Organization", "Organization Name", CGRect(x: 4, y: 20.5, width: 45.98, height: 6),
                   font: P.font("AvenirNext-Bold", avenir, 9.5), color: P.color(navy), alignment: .center),
            P.text("Return Address", "Street Address\nCity, Region Postal Code\nPhone Number", CGRect(x: 4, y: 27, width: 45.98, height: 13),
                   font: P.font("AvenirNext-Regular", avenir, 7), color: muted, alignment: .center, vertical: .top, lineSpacing: 1.05),
            P.text("Policy", "This badge remains the property of Organization Name. Wear it where it can be seen, and return it when asked.",
                   CGRect(x: 5, y: 43, width: 43.98, height: 12), font: P.font("AvenirNext-Regular", avenir, 6.5), color: muted,
                   alignment: .center),
        ] + signature.layers + [
            P.shape("Footer", .rectangle, CGRect(x: -1, y: 80.6, width: 55.98, height: 6), fill: P.linear(teal, blue, angle: 0)),
        ], zones: [Zone(kind: .slotPunch), signature.zone])

        return BadgeTemplate(id: "employee-id", name: "Employee ID", category: "Workplace",
                             design: BadgeDesign(orientation: .portrait, front: front, back: back,
                                                 data: BadgeData(fields: [name, title, department, number, expires, photo])))
    }

    /// A one-sided landscape pass with the visitor's name, who they're visiting, and a bold VISITOR band across the
    /// bottom. Slot-punched at the top.
    static func visitorPass() -> BadgeTemplate {
        typealias P = TemplateParts
        let ink = P.color("#1F2933"), muted = P.color("#5F6B76")
        let avenir = "Avenir Next"
        // A pass is good for the day it's printed.
        let name = P.fullName, host = DataField(name: "Host"), number = P.number, day = DataField(name: "Visit Date", kind: .computed, formula: .today)
        let front = CardSide(layers: [
            P.text("Organization", "Organization Name", CGRect(x: 5, y: 8, width: 50, height: 5.5),
                   font: P.font("AvenirNext-DemiBold", avenir, 9), color: ink),
            P.idNumber(number, CGRect(x: 55.6, y: 8, width: 25, height: 5.5), font: P.font("AvenirNext-DemiBold", avenir, 8), alignment: .right),
            P.shape("Accent", .roundedRectangle, CGRect(x: 5, y: 14.2, width: 12, height: 0.9), fill: .solid(P.color("#E4572E")),
                    cornerRadius: 0.45),
            P.text("Name", "{Full Name}", CGRect(x: 5, y: 17, width: 75.6, height: 8),
                   font: P.font("AvenirNext-Bold", avenir, 15), color: ink),
            P.text("Host", "Visiting: {Host}", CGRect(x: 5, y: 25.3, width: 75.6, height: 5),
                   font: P.font("AvenirNext-Medium", avenir, 8), color: muted),
            P.text("Visit Date", "Valid on {Visit Date}", CGRect(x: 5, y: 30.2, width: 75.6, height: 4.5),
                   font: P.font("AvenirNext-Regular", avenir, 7), color: muted),
            P.shape("Visitor Band", .rectangle, CGRect(x: -1, y: 36.5, width: 87.6, height: 18.48),
                    fill: P.linear("#F06A3B", "#D63F27", angle: 0)),
            P.text("Visitor", "VISITOR", CGRect(x: 3, y: 38.2, width: 79.6, height: 12.7),
                   font: P.font("AvenirNextCondensed-Heavy", "Avenir Next Condensed", 25), color: .white, alignment: .center,
                   letterSpacing: 6),
        ], zones: [Zone(kind: .slotPunch)])
        return BadgeTemplate(id: "visitor-pass", name: "Visitor Pass", category: "Workplace",
                             design: BadgeDesign(front: front, data: BadgeData(fields: [name, host, number, day])))
    }

    /// A landscape badge in safety amber and charcoal, with site rules and a return note on the back.
    static func contractor() -> BadgeTemplate {
        typealias P = TemplateParts
        let amber = "#F5B700", charcoal = P.color("#23272F"), slate = P.color("#5A6270")
        let din = "DIN Alternate", avenir = "Avenir Next"
        let chevrons = [64.0, 70.5, 77].map { x in
            P.shape("Chevron", .triangle, CGRect(x: x, y: 5.5, width: 6, height: 6), fill: .solid(charcoal), rotation: 90, opacity: 0.9)
        }
        let name = P.fullName, company = DataField(name: "Company"), number = P.number, expires = P.expires(), photo = P.photo
        let front = CardSide(layers: [
            P.shape("Header", .rectangle, CGRect(x: -1, y: -1, width: 87.6, height: 18), fill: P.linear(amber, "#E09F00", angle: 0)),
        ] + chevrons + [
            P.text("Contractor", "CONTRACTOR", CGRect(x: 5, y: 4, width: 56, height: 9),
                   font: P.font("DINCondensed-Bold", "DIN Condensed", 22), color: charcoal, letterSpacing: 1.5),
        ] + P.photo(photo, CGRect(x: 61.6, y: 20.5, width: 19, height: 24), background: "#E6E8EC", border: Stroke(color: charcoal, width: 0.75),
                    cornerRadius: 1) + [
            P.text("Name", "{Full Name}", CGRect(x: 5, y: 20.5, width: 54, height: 7.5),
                   font: P.font("DINAlternate-Bold", din, 13), color: charcoal),
            P.text("Company", "{Company}", CGRect(x: 5, y: 28, width: 54, height: 5),
                   font: P.font("AvenirNext-Medium", avenir, 8), color: slate),
            P.idNumber(number, CGRect(x: 5, y: 35, width: 40, height: 5), font: P.font("DINAlternate-Bold", din, 9)),
            P.text("Valid Through", "Valid Through {Expires}", CGRect(x: 5, y: 40.3, width: 50, height: 4.5),
                   font: P.font("AvenirNext-Regular", avenir, 7), color: slate),
            P.shape("Footer Line", .rectangle, CGRect(x: -1, y: 48.6, width: 87.6, height: 0.9), fill: .solid(P.color(amber))),
            P.shape("Footer", .rectangle, CGRect(x: -1, y: 49.5, width: 87.6, height: 5.48), fill: .solid(charcoal)),
        ])
        let back = CardSide(layers: [
            P.shape("Header", .rectangle, CGRect(x: -1, y: -1, width: 87.6, height: 7), fill: .solid(charcoal)),
            P.text("Rules Heading", "Site Rules", CGRect(x: 5, y: 9.5, width: 75.6, height: 5),
                   font: P.font("DINAlternate-Bold", din, 9), color: charcoal),
            P.text("Rules", "Wear this badge where it can be seen at all times.\nStay within the areas you’re authorized for.\n"
                       + "Return this badge when your work is complete.",
                   CGRect(x: 5, y: 15, width: 75.6, height: 15), font: P.font("AvenirNext-Regular", avenir, 6.5), color: charcoal,
                   vertical: .top, lineSpacing: 1.15),
            P.shape("Divider", .rectangle, CGRect(x: 5, y: 32.5, width: 75.6, height: 0.4), fill: .solid(P.color("#D5D8DD"))),
            P.text("Return Note", "If found, please return to Organization Name\nStreet Address, City, Region Postal Code",
                   CGRect(x: 5, y: 35, width: 75.6, height: 9), font: P.font("AvenirNext-Regular", avenir, 6.5), color: slate,
                   vertical: .top, lineSpacing: 1.1),
            P.shape("Footer Line", .rectangle, CGRect(x: -1, y: 48.6, width: 87.6, height: 0.9), fill: .solid(P.color(amber))),
            P.shape("Footer", .rectangle, CGRect(x: -1, y: 49.5, width: 87.6, height: 5.48), fill: .solid(charcoal)),
        ])
        return BadgeTemplate(id: "contractor", name: "Contractor", category: "Workplace",
                             design: BadgeDesign(front: front, back: back, data: BadgeData(fields: [name, company, number, expires, photo])))
    }
}
