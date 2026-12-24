import Foundation

/// What fields and columns are for, by the names people give them: "Emp #" and "Employee ID" are the same thing.
enum FieldNames {
    enum Role: Sendable {
        case name, fullName, firstName, middleName, lastName
        /// Numbers a person is known by: any of them, and the ones that say whose.
        case id, employeeID, badgeID, memberID, studentID
        case userName, email, phone, mobile
        case jobTitle, department, company, location, accessLevel, address, postalCode
        case birthDate, issueDate, expiryDate, hireDate
        case photo, signature

        /// Whether it tells one person from another.
        var isIdentity: Bool {
            switch self {
            case .name, .fullName, .id, .employeeID, .badgeID, .memberID, .studentID, .userName, .email: true
            default: false
            }
        }
    }

    /// A name without its case, accents, spaces or punctuation: "E-mail" is "email" and "Emp #" is "emp#".
    static func plain(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let kept = folded.unicodeScalars.filter { $0.properties.isAlphabetic || $0.properties.numericType != nil || $0 == "#" }
        return String(String.UnicodeScalarView(kept))
    }

    /// What a field with this name is for; nil when the name isn't one of the common ones.
    static func role(of name: String) -> Role? {
        guard name.utf8.count <= 100 else { return nil }
        let plain = plain(name)
        if let role = roles[plain] { return role }
        // The names for a number, whatever word stands for "number": "Badge No.", "Emp #", "Staff Nr".
        for ending in ["number", "num", "nbr", "no", "nr", "#", "code"] where plain.hasSuffix(ending) {
            if let role = numbered[String(plain.dropLast(ending.count))] { return role }
        }
        return nil
    }

    /// A name ready to compare with many others.
    struct Meaning {
        let plain: String
        let role: Role?

        init(_ name: String) {
            plain = FieldNames.plain(name)
            role = FieldNames.role(of: name)
        }

        func hasSameName(as other: Meaning) -> Bool { !plain.isEmpty && plain == other.plain }

        /// Whether both are for the same thing. A plain "ID" goes with any kind of ID number.
        func isAlike(_ other: Meaning) -> Bool {
            if hasSameName(as: other) { return true }
            guard let role, let otherRole = other.role else { return false }
            return Self.family(role) == Self.family(otherRole) || (role == .id && Self.isID(otherRole)) || (otherRole == .id && Self.isID(role))
        }

        private static func family(_ role: Role) -> Role { role == .fullName ? .name : role }
        private static func isID(_ role: Role) -> Bool { [.id, .employeeID, .badgeID, .memberID, .studentID].contains(role) }
    }

    private static let numbered: [String: Role] = [
        "id": .id, "identification": .id, "employee": .employeeID, "employeeid": .employeeID, "emp": .employeeID, "empid": .employeeID,
        "staff": .employeeID, "personnel": .employeeID, "badge": .badgeID, "badgeid": .badgeID, "card": .badgeID, "member": .memberID,
        "membership": .memberID, "student": .studentID, "pupil": .studentID, "phone": .phone, "telephone": .phone, "contact": .phone,
        "mobile": .mobile, "cell": .mobile, "zip": .postalCode, "post": .postalCode, "postal": .postalCode,
    ]

    private static let roles: [String: Role] = {
        let names: [Role: [String]] = [
            .name: ["name", "names"],
            .fullName: ["fullname", "displayname", "completename", "nameinfull", "employeename", "staffname", "cardholder", "cardholdername",
                        "badgeholder", "holdername", "personname", "membername", "studentname", "visitorname", "guestname", "attendeename"],
            .firstName: ["firstname", "first", "givenname", "givennames", "given", "forename", "forenames", "fname", "vorname", "prenom", "nombre"],
            .middleName: ["middlename", "middle", "middleinitial", "mi", "secondname"],
            .lastName: ["lastname", "last", "surname", "familyname", "family", "lname", "sname", "nachname", "familienname", "nomdefamille",
                        "apellido", "apellidos", "cognome", "sobrenome"],
            .id: ["id", "ids", "idcard", "identifier", "identification", "uid"],
            .employeeID: ["employeeid", "empid", "staffid", "personnelid", "workerid", "eid"],
            .badgeID: ["badgeid", "badge", "cardid"],
            .memberID: ["memberid", "membershipid"],
            .studentID: ["studentid", "pupilid"],
            .userName: ["username", "userid", "login", "loginname", "accountname"],
            .email: ["email", "emailaddress", "mail", "workemail", "emails", "companyemail"],
            .phone: ["phone", "telephone", "tel", "workphone", "officephone", "businessphone"],
            .mobile: ["mobile", "cell", "cellphone", "mobilephone"],
            .jobTitle: ["title", "jobtitle", "position", "role", "jobrole", "designation", "jobposition", "job", "occupation"],
            .department: ["department", "dept", "division", "departmentname", "deptname"],
            .company: ["company", "companyname", "organization", "organisation", "organizationname", "organisationname", "org", "employer",
                       "business"],
            .location: ["location", "site", "worklocation", "sitename"],
            .accessLevel: ["accesslevel", "access", "clearance", "clearancelevel", "securitylevel"],
            .address: ["address", "streetaddress", "street", "homeaddress", "addr"],
            .postalCode: ["zip", "postcode", "postalcode", "zippostalcode"],
            .birthDate: ["dob", "dateofbirth", "birthdate", "birthday", "born", "bday"],
            .issueDate: ["issued", "issuedate", "dateissued", "issuedon", "dateofissue", "validfrom"],
            .expiryDate: ["expires", "expiry", "expirydate", "expirationdate", "expiredate", "expiration", "expdate", "exp", "expireson", "expirydt",
                          "validuntil", "validthru", "validthrough", "validto", "dateofexpiry"],
            .hireDate: ["hiredate", "datehired", "hired", "startdate", "dateofhire", "joindate", "joined", "datejoined", "joiningdate"],
            .photo: ["photo", "picture", "image", "portrait", "headshot", "photofile", "photofilename", "photoname", "picturefile",
                     "picturefilename", "imagefile", "imagefilename", "photograph", "pic"],
            .signature: ["signature", "signaturefile", "signatureimage"],
        ]
        return names.reduce(into: [:]) { roles, entry in
            for name in entry.value { roles[name] = entry.key }
        }
    }()
}
