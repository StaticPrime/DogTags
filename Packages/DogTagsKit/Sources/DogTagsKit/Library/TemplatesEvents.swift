import CoreGraphics
import Foundation

// The Events templates: an attendee badge, a speaker badge and a volunteer badge.

extension BadgeTemplates {
    /// A 4 × 3 in attendee badge: the event in a violet header, the name large in the middle, and an ATTENDEE ribbon.
    static func eventBadge() -> BadgeTemplate {
        typealias P = TemplateParts
        let indigo = "#3A0CA3", magenta = "#B5179E"
        let avenir = "Avenir Next"
        let name = P.fullName, title = P.jobTitle, organization = DataField(name: "Organization")
        let front = CardSide(layers: [
            P.shape("Header", .rectangle, CGRect(x: -1, y: -1, width: 103.6, height: 27), fill: P.linear(indigo, magenta, angle: 0)),
            P.shape("Header Circle", .ellipse, CGRect(x: 72, y: -1, width: 27, height: 27), fill: .solid(.white), opacity: 0.1),
            P.shape("Header Circle", .ellipse, CGRect(x: 84, y: 10, width: 15, height: 15), fill: .solid(.white), opacity: 0.12),
            P.shape("Header Circle", .ellipse, CGRect(x: 62, y: 14, width: 10, height: 10), fill: .solid(.white), opacity: 0.08),
            P.text("Event", "Event Name 2027", CGRect(x: 6, y: 6, width: 68, height: 9.5),
                   font: P.font("AvenirNext-Heavy", avenir, 18), color: .white),
            P.text("Venue and Dates", "Venue Name · Event Dates", CGRect(x: 6, y: 15.5, width: 68, height: 5),
                   font: P.font("AvenirNext-Medium", avenir, 8), color: P.color("#FFFFFFD9")),
            P.text("Name", "{Full Name}", CGRect(x: 6, y: 31, width: 89.6, height: 12),
                   font: P.font("AvenirNext-Bold", avenir, 24), color: P.color("#1B1B3A"), alignment: .center),
            P.text("Title", "{Job Title}", CGRect(x: 6, y: 43.5, width: 89.6, height: 6),
                   font: P.font("AvenirNext-Medium", avenir, 11), color: P.color("#5A5A7A"), alignment: .center),
            P.text("Organization", "{Organization}", CGRect(x: 6, y: 49.8, width: 89.6, height: 6),
                   font: P.font("AvenirNext-DemiBold", avenir, 11), color: P.color(indigo), alignment: .center),
            P.shape("Ribbon", .rectangle, CGRect(x: -1, y: 60, width: 103.6, height: 17.2), fill: P.linear(magenta, "#F72585", angle: 0)),
            P.text("Attendee", "ATTENDEE", CGRect(x: 6, y: 62.5, width: 89.6, height: 10),
                   font: P.font("AvenirNextCondensed-Heavy", "Avenir Next Condensed", 20), color: .white, alignment: .center,
                   letterSpacing: 4),
        ])
        return BadgeTemplate(id: "event-badge", name: "Event Badge", category: "Events",
                             design: BadgeDesign(stock: .eventBadge, front: front, data: BadgeData(fields: [name, title, organization])))
    }

    /// A 3 × 4 in portrait speaker badge in midnight blue and gold, with a round photo and a SPEAKER band.
    static func conferenceSpeaker() -> BadgeTemplate {
        typealias P = TemplateParts
        let midnight = P.color("#14213D"), gold = "#FCA311", pale = P.color("#E5E5E5")
        let futura = "Futura"
        // A soft glow behind the photo, fading into midnight blue.
        let glow = Gradient(stops: [GradientStop(color: P.color("#2A3F6B"), location: 0), GradientStop(color: midnight, location: 0.75)],
                            centerX: 0.5, centerY: 0.3)
        let name = P.fullName, title = P.jobTitle, organization = DataField(name: "Organization"), photo = P.photo
        let front = CardSide(background: .radialGradient(glow), layers: [
            P.text("Event", "Conference Name 2027", CGRect(x: 6, y: 8, width: 64.2, height: 7),
                   font: P.font("Futura-Bold", futura, 12), color: .white, alignment: .center),
            P.text("Venue and Dates", "Venue Name · Event Dates", CGRect(x: 6, y: 15, width: 64.2, height: 5),
                   font: P.font("Futura-Medium", futura, 7.5), color: pale, alignment: .center),
            P.shape("Rule", .rectangle, CGRect(x: 30.6, y: 22.5, width: 15, height: 0.8), fill: .solid(P.color(gold))),
        ] + P.photo(photo, CGRect(x: 25.6, y: 27, width: 25, height: 25), background: "#2A3A5C", border: Stroke(color: P.color(gold), width: 1.5),
                    round: true) + [
            P.text("Name", "{Full Name}", CGRect(x: 6, y: 55, width: 64.2, height: 10),
                   font: P.font("Futura-Bold", futura, 19), color: .white, alignment: .center),
            P.text("Title", "{Job Title}", CGRect(x: 6, y: 65.5, width: 64.2, height: 6),
                   font: P.font("Futura-Medium", futura, 10), color: P.color(gold), alignment: .center),
            P.text("Organization", "{Organization}", CGRect(x: 6, y: 71.5, width: 64.2, height: 5.5),
                   font: P.font("Futura-Medium", futura, 9), color: pale, alignment: .center),
            P.shape("Speaker Band", .rectangle, CGRect(x: -1, y: 82, width: 78.2, height: 20.6), fill: P.linear(gold, "#F48C06", angle: 0)),
            P.text("Speaker", "SPEAKER", CGRect(x: 6, y: 85, width: 64.2, height: 12),
                   font: P.font("Futura-CondensedExtraBold", futura, 26), color: midnight, alignment: .center, letterSpacing: 5),
        ])
        return BadgeTemplate(id: "conference-speaker", name: "Conference Speaker", category: "Events",
                             design: BadgeDesign(stock: .eventBadge, orientation: .portrait, front: front,
                                                 data: BadgeData(fields: [name, title, organization, photo])))
    }

    /// A cheerful portrait badge in greens, with a round photo, and an emergency contact and return note on the back.
    /// Slot-punched at the top.
    static func volunteer() -> BadgeTemplate {
        typealias P = TemplateParts
        let green = "#2D9C5A", lime = "#8CC63F", forest = P.color("#1E5631"), muted = P.color("#5E6B5E"), cream = P.color("#FFFDF7")
        let avenir = "Avenir Next"
        let name = P.fullName, team = DataField(name: "Team"), number = P.number, photo = P.photo
        let front = CardSide(background: .solid(cream), layers: [
            P.shape("Header", .rectangle, CGRect(x: -1, y: -1, width: 55.98, height: 23), fill: P.linear(green, lime, angle: 45)),
            P.shape("Header Circle", .ellipse, CGRect(x: 36, y: -1, width: 18.98, height: 18.98), fill: .solid(.white), opacity: 0.12),
            P.shape("Header Circle", .ellipse, CGRect(x: -1, y: 9, width: 12, height: 12), fill: .solid(.white), opacity: 0.1),
            P.text("Volunteer", "VOLUNTEER", CGRect(x: 4, y: 9.5, width: 45.98, height: 9),
                   font: P.font("AvenirNextCondensed-Heavy", "Avenir Next Condensed", 19), color: .white, alignment: .center,
                   letterSpacing: 2),
        ] + P.photo(photo, CGRect(x: 14.49, y: 26, width: 25, height: 25), background: "#E8F3E8", border: Stroke(color: P.color(green), width: 1.5),
                    round: true) + [
            P.text("Name", "{Full Name}", CGRect(x: 4, y: 54, width: 45.98, height: 7),
                   font: P.font("AvenirNext-Bold", avenir, 13), color: forest, alignment: .center),
            P.text("Team", "{Team}", CGRect(x: 4, y: 61, width: 45.98, height: 5),
                   font: P.font("AvenirNext-DemiBold", avenir, 8), color: P.color(green), alignment: .center),
            P.text("Organization", "Organization Name", CGRect(x: 4, y: 66, width: 45.98, height: 4.5),
                   font: P.font("AvenirNext-Regular", avenir, 7), color: muted, alignment: .center),
            P.idNumber(number, CGRect(x: 4, y: 71.5, width: 45.98, height: 4.5), font: P.font("AvenirNext-DemiBold", avenir, 7.5), alignment: .center),
            P.shape("Footer", .rectangle, CGRect(x: -1, y: 80.6, width: 55.98, height: 6), fill: P.linear(lime, green, angle: 0)),
        ], zones: [Zone(kind: .slotPunch)])
        let back = CardSide(background: .solid(cream), layers: [
            P.shape("Header", .rectangle, CGRect(x: -1, y: -1, width: 55.98, height: 10), fill: P.linear(green, lime, angle: 45)),
            P.text("Emergency Heading", "In case of emergency", CGRect(x: 4, y: 15, width: 45.98, height: 5),
                   font: P.font("AvenirNext-DemiBold", avenir, 8.5), color: forest, alignment: .center),
            P.shape("Emergency Panel", .roundedRectangle, CGRect(x: 6, y: 21, width: 41.98, height: 15), fill: .solid(P.color("#EEF6EA")),
                    cornerRadius: 1.5),
            P.text("Emergency Contact", "Emergency Contact Name\nPhone Number", CGRect(x: 8, y: 23, width: 37.98, height: 11),
                   font: P.font("AvenirNext-Regular", avenir, 7.5), color: forest, alignment: .center, lineSpacing: 1.05),
            P.text("Thanks", "Thank you for volunteering!", CGRect(x: 4, y: 41, width: 45.98, height: 5.5),
                   font: P.font("AvenirNext-DemiBold", avenir, 8.5), color: P.color(green), alignment: .center),
            P.shape("Divider", .rectangle, CGRect(x: 16.99, y: 51, width: 20, height: 0.5), fill: .solid(P.color("#CFE3CF"))),
            P.text("Return Note", "If found, please return to\nOrganization Name\nStreet Address, City", CGRect(x: 4, y: 56, width: 45.98, height: 13),
                   font: P.font("AvenirNext-Regular", avenir, 6.5), color: muted, alignment: .center, vertical: .top, lineSpacing: 1.05),
            P.shape("Footer", .rectangle, CGRect(x: -1, y: 80.6, width: 55.98, height: 6), fill: P.linear(lime, green, angle: 0)),
        ], zones: [Zone(kind: .slotPunch)])
        return BadgeTemplate(id: "volunteer", name: "Volunteer", category: "Events",
                             design: BadgeDesign(orientation: .portrait, front: front, back: back,
                                                 data: BadgeData(fields: [name, team, number, photo])))
    }
}
