import CoreGraphics
import Foundation

// The templates that show what the security layers are for: fine line patterns, microtext, ghost images, hologram fills and codes.
// They're badges for a workplace, a show, a library and a club, and nothing on them is like a government's ID.

extension BadgeTemplates {
    /// A landscape staff badge with waving lines behind it, a line of microtext round the photo, a ghost image, and a QR code to check.
    static func secureStaff() -> BadgeTemplate {
        typealias P = TemplateParts
        let slate = "#1C2B3A", teal = "#0E8C8C", ink = P.color("#17222D"), muted = P.color("#566573")
        let avenir = "Avenir Next"
        let name = P.fullName, title = P.jobTitle, department = DataField(name: "Department"), number = P.number, expires = P.expires(years: 2), photo = P.photo
        let lines = Fill.linearGradient(Gradient(stops: [GradientStop(color: P.color("#2AA7A0"), location: 0), GradientStop(color: P.color("#4C7FC4"), location: 0.5),
                                                         GradientStop(color: P.color("#9A6BC2"), location: 1)], angle: 0))
        let front = CardSide(background: P.linear("#FBFDFE", "#EDF3F7", angle: 90), layers: [
            P.pattern("Fine Lines", .fineLines, CGRect(x: -1, y: -1, width: 87.6, height: 47), ink: lines, spacing: 1.1, depth: 0.75, repeats: 2, seed: 4, opacity: 0.45),
            P.text("Organization", "Organization Name", CGRect(x: 4.6, y: 4, width: 57, height: 5.5), font: P.font("AvenirNext-DemiBold", avenir, 10), color: P.color(slate)),
        ] + P.photo(photo, CGRect(x: 6.3, y: 13.2, width: 20.6, height: 25.9), background: "#DDE6ED", border: Stroke(color: .white, width: 0.75), cornerRadius: 1) + [
            P.microtext("\(FieldTokens.token(for: name)) \(FieldTokens.token(for: number))", .frame, CGRect(x: 4.4, y: 11.3, width: 24.4, height: 29.7)),
            P.text("Name", "{Full Name}", CGRect(x: 31, y: 13, width: 31, height: 7), font: P.font("AvenirNext-Bold", avenir, 13), color: ink),
            P.text("Title", "{Job Title}", CGRect(x: 31, y: 20.2, width: 31, height: 4.5), font: P.font("AvenirNext-DemiBold", avenir, 8), color: P.color(teal)),
            P.text("Department", "{Department}", CGRect(x: 31, y: 24.7, width: 31, height: 4.5), font: P.font("AvenirNext-Medium", avenir, 7.5), color: muted),
            P.idNumber(number, CGRect(x: 31, y: 31.6, width: 31, height: 5), font: P.font("AvenirNext-DemiBold", avenir, 9)),
            P.text("Valid Through", "Valid Through {Expires}", CGRect(x: 31, y: 36.6, width: 31, height: 4), font: P.font("AvenirNext-Regular", avenir, 6.5), color: muted),
            P.code(number, .qr, CGRect(x: 65.6, y: 4, width: 16, height: 16)),
            P.ghost(photo, CGRect(x: 66.1, y: 21.6, width: 15, height: 20), tint: "#2B5C86"),
            P.shape("Band", .rectangle, CGRect(x: -1, y: 44, width: 87.6, height: 10.98), fill: P.linear(slate, "#27506B", angle: 0)),
            P.shape("Foil", .rectangle, CGRect(x: -1, y: 43.1, width: 87.6, height: 1), fill: .iridescent(Iridescence(palette: .ice, texture: .brushed, angle: 0, bands: 2.5))),
            P.pattern("Ribbon", .ribbon, CGRect(x: 38, y: 45.6, width: 48.6, height: 7.6), ink: P.linear("#FFFFFF10", "#7FE3DCB0", angle: 0), repeats: 6, seed: 2),
            P.text("Staff", "STAFF", CGRect(x: 4.6, y: 45.4, width: 40, height: 5.4), font: P.font("AvenirNext-Heavy", avenir, 13), color: .white, letterSpacing: 4),
        ])

        let signature = P.signaturePanel(CGRect(x: 5, y: 31, width: 50, height: 9), caption: "Signature", captionColor: "#566573", font: P.font("AvenirNext-Regular", avenir, 5.5))
        let back = CardSide(background: .solid(P.color("#F4F8FA")), layers: [
            P.shape("Band", .rectangle, CGRect(x: -1, y: -1, width: 87.6, height: 6), fill: P.linear(slate, "#27506B", angle: 0)),
            P.shape("Foil", .rectangle, CGRect(x: -1, y: 4.9, width: 87.6, height: 1), fill: .iridescent(Iridescence(palette: .ice, texture: .brushed, angle: 0, bands: 2.5))),
            P.text("Return Heading", "If found, please return to Organization Name", CGRect(x: 5, y: 9, width: 75.6, height: 5), font: P.font("AvenirNext-DemiBold", avenir, 8), color: ink),
            P.text("Return Address", "Street Address · City, Region Postal Code · Phone Number", CGRect(x: 5, y: 14, width: 75.6, height: 4.5),
                   font: P.font("AvenirNext-Regular", avenir, 6.5), color: muted),
            P.text("Check", "To check this badge, scan the code on the front and compare what it says with the badge and the person. Their name and "
                       + "number also run around the photo in very small letters.",
                   CGRect(x: 5, y: 19.5, width: 75.6, height: 9.5), font: P.font("AvenirNext-Regular", avenir, 6.5), color: muted, vertical: .top, lineSpacing: 1.05),
        ] + signature.layers + [
            P.pattern("Signature Words", .words, CGRect(x: 5.4, y: 31.4, width: 49.2, height: 8.2), ink: .solid(P.color("#8FB4CC")), spacing: 2.9, angle: -12,
                      words: "VALID ONLY WHEN SIGNED", opacity: 0.55),
            P.pattern("Copy Mark", .copyMark, CGRect(x: 58.6, y: 31, width: 22, height: 9), ink: .solid(P.color(teal)), words: "COPY"),
            P.pattern("Ribbon", .ribbon, CGRect(x: -1, y: 46, width: 87.6, height: 7), ink: P.linear("#2AA7A0", "#9A6BC2", angle: 0), repeats: 10, seed: 2),
        ], zones: [signature.zone])
        return BadgeTemplate(id: "secure-staff", name: "Secure Staff Badge", category: "Workplace",
                             design: BadgeDesign(front: front, back: back, data: BadgeData(fields: [name, title, department, number, expires, photo])))
    }

    /// A tall pass for behind the scenes: rays of color on black, with a strip of foil and a code to scan at the door.
    static func backstagePass() -> BadgeTemplate {
        typealias P = TemplateParts
        let night = "#0B0A14", avenir = "Avenir Next", condensed = "Avenir Next Condensed", pale = P.color("#C9C6DD")
        let name = P.fullName, role = DataField(name: "Role"), number = P.number
        let rainbow = Fill.radialGradient(Gradient(stops: [GradientStop(color: P.color("#FFB347"), location: 0), GradientStop(color: P.color("#FF4F81"), location: 0.45),
                                                           GradientStop(color: P.color("#7A5CFF"), location: 0.8), GradientStop(color: P.color("#25C7D9"), location: 1)]))
        // The rays sink into the dark behind the title.
        let dusk = Fill.linearGradient(Gradient(stops: [GradientStop(color: P.color("#0B0A1400"), location: 0), GradientStop(color: P.color("#0B0A14E6"), location: 0.32),
                                                        GradientStop(color: P.color("#0B0A14E6"), location: 1)], angle: 90))
        let front = CardSide(background: .solid(P.color(night)), layers: [
            P.pattern("Rays", .rays, CGRect(x: -1, y: -1, width: 55.98, height: 58), ink: rainbow, lineWidth: 0.4, spacing: 1.3, depth: 0.45, seed: 3, opacity: 0.9),
            P.shape("Title Panel", .rectangle, CGRect(x: -1, y: 11, width: 55.98, height: 30), fill: dusk),
            P.text("Event", "EVENT NAME", CGRect(x: 4, y: 8, width: 45.98, height: 6), font: P.font("AvenirNext-DemiBold", avenir, 9), color: .white, alignment: .center, letterSpacing: 1.5),
            P.text("Backstage", "BACKSTAGE", CGRect(x: 3.5, y: 18.5, width: 46.98, height: 12), font: P.font("AvenirNextCondensed-Heavy", condensed, 27), color: .white, alignment: .center),
            P.text("All Areas", "ALL AREAS", CGRect(x: 4, y: 30.5, width: 45.98, height: 7), font: P.font("AvenirNextCondensed-DemiBold", condensed, 14), color: P.color("#FFB347"),
                   alignment: .center, letterSpacing: 5),
            P.shape("Foil", .rectangle, CGRect(x: -1, y: 40.4, width: 55.98, height: 2.4), fill: .iridescent(Iridescence(palette: .rainbow, texture: .facets, angle: 10, bands: 2))),
            P.shape("Name Panel", .rectangle, CGRect(x: -1, y: 42.8, width: 55.98, height: 43.8), fill: P.linear(night, "#1B1730", angle: 90)),
            P.text("Name", "{Full Name}", CGRect(x: 4, y: 45.5, width: 45.98, height: 7.5), font: P.font("AvenirNext-Bold", avenir, 14), color: .white, alignment: .center),
            P.text("Role", "{Role}", CGRect(x: 4, y: 53, width: 45.98, height: 5), font: P.font("AvenirNext-Medium", avenir, 8.5), color: pale, alignment: .center),
            P.shape("Code Panel", .roundedRectangle, CGRect(x: 16.99, y: 60, width: 20, height: 20), fill: .solid(.white), cornerRadius: 1.2),
            P.code(number, .qr, CGRect(x: 17.99, y: 61, width: 18, height: 18)),
        ], zones: [Zone(kind: .slotPunch)])
        return BadgeTemplate(id: "backstage-pass", name: "Backstage Pass", category: "Events",
                             design: BadgeDesign(orientation: .portrait, front: front, data: BadgeData(fields: [name, role, number])))
    }

    /// A landscape library card: a woven band, a wave of small type, and a barcode that old scanners read.
    static func libraryCard() -> BadgeTemplate {
        typealias P = TemplateParts
        let green = "#1F5F50", leaf = "#4E9A6B", paper = P.color("#FBF8F0"), ink = P.color("#23312B"), muted = P.color("#66736B")
        let avenir = "Avenir Next", georgia = "Georgia"
        let name = P.fullName, number = P.number, expires = P.expires(years: 3)
        let front = CardSide(background: .solid(paper), layers: [
            P.shape("Header", .rectangle, CGRect(x: -1, y: -1, width: 87.6, height: 17), fill: P.linear(green, "#2D7A5F", angle: 0)),
            P.pattern("Weave", .ribbon, CGRect(x: -1, y: 11.5, width: 87.6, height: 9), ink: P.linear("#E8C25A", "#F2DC9A", angle: 0), lineWidth: 0.3, depth: 0.7, repeats: 9, seed: 5),
            P.text("Library", "Library Name", CGRect(x: 5, y: 3.6, width: 56, height: 7), font: P.font("Georgia-Bold", georgia, 13), color: .white),
            P.text("Card Kind", "LIBRARY CARD", CGRect(x: 50.6, y: 4.2, width: 30, height: 5), font: P.font("AvenirNext-DemiBold", avenir, 6.5), color: P.color("#F2DC9A"), alignment: .right,
                   letterSpacing: 1.2),
            P.text("Name", "{Full Name}", CGRect(x: 5, y: 22.5, width: 50, height: 7), font: P.font("Georgia-Bold", georgia, 12), color: ink),
            P.text("Valid Through", "Valid Through {Expires}", CGRect(x: 5, y: 29.3, width: 50, height: 4.5), font: P.font("AvenirNext-Regular", avenir, 7), color: muted),
            P.pattern("Rosette", .rosette, CGRect(x: 58.6, y: 20.5, width: 22, height: 22), ink: P.linear(green, leaf, angle: 45), spacing: 0.9, repeats: 9, seed: 7, opacity: 0.8),
            P.code(number, .code128, CGRect(x: 5, y: 36, width: 48, height: 14), showsText: true),
        ])
        let back = CardSide(background: .solid(paper), layers: [
            P.shape("Header", .rectangle, CGRect(x: -1, y: -1, width: 87.6, height: 5), fill: .solid(P.color(green))),
            P.text("Hours Heading", "Opening Hours", CGRect(x: 5, y: 8, width: 36, height: 5), font: P.font("Georgia-Bold", georgia, 8.5), color: ink),
            P.text("Hours", "Monday to Friday\nSaturday\nSunday", CGRect(x: 5, y: 13.5, width: 36, height: 12), font: P.font("AvenirNext-Regular", avenir, 7), color: muted, vertical: .top,
                   lineSpacing: 1.1),
            P.text("Return Heading", "If found, please return to", CGRect(x: 44, y: 8, width: 36.6, height: 5), font: P.font("Georgia-Bold", georgia, 8.5), color: ink),
            P.text("Return Address", "Library Name\nStreet Address\nCity, Region Postal Code", CGRect(x: 44, y: 13.5, width: 36.6, height: 12), font: P.font("AvenirNext-Regular", avenir, 7),
                   color: muted, vertical: .top, lineSpacing: 1.1),
            P.microtext("Library Name lends to everyone", .wave, CGRect(x: 5, y: 28, width: 75.6, height: 8), size: 5, color: P.color(green)),
            P.pattern("Weave", .ribbon, CGRect(x: -1, y: 40, width: 87.6, height: 11), ink: P.linear(green, leaf, angle: 0), depth: 0.7, repeats: 9, seed: 5),
        ])
        return BadgeTemplate(id: "library-card", name: "Library Card", category: "Education",
                             design: BadgeDesign(front: front, back: back, data: BadgeData(fields: [name, number, expires])))
    }

    /// A landscape season pass: gold foil and a rosette on midnight blue, the holder's seat, and a code for the gate.
    static func seasonPass() -> BadgeTemplate {
        typealias P = TemplateParts
        let midnight = "#0C1B33", blue = "#17406E", gold = P.color("#E6C36A"), pale = P.color("#C7D3E3")
        let avenir = "Avenir Next", condensed = "Avenir Next Condensed"
        let name = P.fullName, seat = DataField(name: "Seat"), number = P.number, expires = P.expires(years: 1)
        let foil = Iridescence(palette: .gold, texture: .brushed, angle: 25, bands: 2, strength: 0.45)
        let front = CardSide(background: P.linear(midnight, blue, angle: 25), layers: [
            P.pattern("Rosette", .rosette, CGRect(x: 40.6, y: -1, width: 46, height: 46), ink: P.linear("#4C86C4", "#1D4F86", angle: 90), lineWidth: 0.3, spacing: 1.2, repeats: 16, seed: 2, opacity: 0.7),
            P.shape("Foil", .rectangle, CGRect(x: -1, y: 36.5, width: 87.6, height: 1.6), fill: .iridescent(foil)),
            P.text("Club", "Club Name", CGRect(x: 5, y: 4.5, width: 50, height: 6), font: P.font("AvenirNext-DemiBold", avenir, 10), color: .white),
            P.text("Season Pass", "SEASON PASS", CGRect(x: 5, y: 12, width: 62, height: 12), font: P.font("AvenirNextCondensed-Heavy", condensed, 28), color: gold),
            P.text("Through", "Valid Through {Expires}", CGRect(x: 5, y: 24.4, width: 50, height: 5), font: P.font("AvenirNext-Medium", avenir, 8), color: pale),
            P.text("Name", "{Full Name}", CGRect(x: 5, y: 39.4, width: 52, height: 6.3), font: P.font("AvenirNext-Bold", avenir, 12), color: .white),
            P.text("Seat", "{Seat}", CGRect(x: 5, y: 45.6, width: 52, height: 4.8), font: P.font("AvenirNext-Medium", avenir, 8), color: pale),
            P.shape("Code Panel", .roundedRectangle, CGRect(x: 63.1, y: 32.5, width: 17.5, height: 17.5), fill: .solid(.white), stroke: Stroke(color: gold, width: 0.75), cornerRadius: 1.2),
            P.code(number, .qr, CGRect(x: 63.85, y: 33.25, width: 16, height: 16)),
        ])
        let back = CardSide(background: P.linear(midnight, blue, angle: 25), layers: [
            P.pattern("Frame", .frame, CGRect(x: 1.2, y: 1.2, width: 83.2, height: 51.58), ink: .solid(P.color("#E6C36AB0")), depth: 0.4, repeats: 30, seed: 3),
            P.text("Terms Heading", "This pass belongs to its holder", CGRect(x: 12, y: 13, width: 61.6, height: 5.5), font: P.font("AvenirNext-DemiBold", avenir, 9), color: gold, alignment: .center),
            P.text("Terms", "Bring it to every event and show it at the gate. It can’t be sold or lent. If it’s lost, tell the ticket office.",
                   CGRect(x: 14, y: 19.5, width: 57.6, height: 12), font: P.font("AvenirNext-Regular", avenir, 7), color: pale, alignment: .center, vertical: .top, lineSpacing: 1.1),
            P.text("Contact", "Club Name · Street Address · Phone Number", CGRect(x: 12, y: 35, width: 61.6, height: 5), font: P.font("AvenirNext-Medium", avenir, 7), color: .white, alignment: .center),
        ])
        return BadgeTemplate(id: "season-pass", name: "Season Pass", category: "Clubs",
                             design: BadgeDesign(front: front, back: back, data: BadgeData(fields: [name, seat, number, expires])))
    }
}
