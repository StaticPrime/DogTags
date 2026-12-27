import Foundation
import Testing
@testable import DogTagsKit

/// Addresses pasted whole. Every one here is invented.
struct DatabaseAddressTextTests {
    private func read(_ text: String) -> DatabaseAddress? { DatabaseAddress.pasted(text)?.address }

    @Test func aWholeAddressIsReadIntoItsParts() throws {
        let pasted = try #require(DatabaseAddress.pasted("  postgres://reader:s3cret@db.example.com:6432/hr\n"))
        #expect(pasted.address == DatabaseAddress(kind: .postgreSQL, host: "db.example.com", port: 6432, database: "hr", user: "reader"))
        #expect(pasted.password == "s3cret")
        #expect(read("postgresql://db.example.com/hr") == DatabaseAddress(kind: .postgreSQL, host: "db.example.com", database: "hr"))
        #expect(read("PostgreSQL+asyncpg://reader@db.example.com/hr")?.user == "reader")
        #expect(read("mysql://reader:x@10.0.0.5/people") == DatabaseAddress(kind: .mySQL, host: "10.0.0.5", port: 3306, database: "people", user: "reader"))
        #expect(read("mariadb://db.example.com:3307/people")?.port == 3307)
        #expect(read("mssql://sa:x@db.example.com/HR") == DatabaseAddress(kind: .sqlServer, host: "db.example.com", port: 1433, database: "HR", user: "sa"))
    }

    @Test func whatIsEscapedIsPutBack() throws {
        let pasted = try #require(DatabaseAddress.pasted("mysql://ana%40example.com:p%2Fa%3As%20s@db.example.com/my%20people"))
        #expect(pasted.address.user == "ana@example.com" && pasted.address.database == "my people" && pasted.password == "p/a:s s")
        // Left as they are by people who don't know better.
        #expect(DatabaseAddress.pasted("postgres://reader:a@b:c@db.example.com/hr")?.password == "a@b:c")
        #expect(DatabaseAddress.pasted("postgres://reader:100%sure@db.example.com/hr")?.password == "100%sure")
        // Where such a password ends can't be told.
        #expect(DatabaseAddress.pasted("postgres://reader:a/b@db.example.com/hr") == nil)
        #expect(DatabaseAddress.pasted("postgres://reader:a?b@db.example.com/hr") == nil)
    }

    @Test func serversAreNamedInManyWays() {
        #expect(read("postgres://[2001:db8::5]:6000/hr")?.host == "2001:db8::5")
        #expect(read("postgres://[2001:db8::5]/hr")?.port == 5432)
        #expect(read("postgres://one.example.com:6000,two.example.com:6001/hr").map { [$0.host, "\($0.port)"] } == ["one.example.com", "6000"])
        #expect(read("postgres:///hr?host=db.example.com&port=6000&user=reader") == DatabaseAddress(kind: .postgreSQL, host: "db.example.com", port: 6000, database: "hr", user: "reader"))
        #expect(read("sqlserver://sa:x@db.example.com/STAFF?database=HR") == DatabaseAddress(kind: .sqlServer, host: "db.example.com\\STAFF", database: "HR", user: "sa"))
        #expect(read("mssql://db.example.com%5CSTAFF:1500/HR")?.host == "db.example.com\\STAFF")
    }

    @Test func whatJavaProgramsWriteIsReadToo() throws {
        let pasted = try #require(DatabaseAddress.pasted("jdbc:sqlserver://db.example.com\\STAFF:1500;databaseName=HR;user=ana@example.com;password={a;b}}c};encrypt=true;trustServerCertificate=true;"))
        #expect(pasted.address == DatabaseAddress(kind: .sqlServer, host: "db.example.com\\STAFF", port: 1500, database: "HR", user: "ana@example.com", security: .unchecked))
        #expect(pasted.password == "a;b}c")
        #expect(read("jdbc:sqlserver://db.example.com;instanceName=STAFF;databaseName=HR")?.host == "db.example.com\\STAFF")
        let postgres = try #require(DatabaseAddress.pasted("jdbc:postgresql://db.example.com/hr?user=reader&password=a%26b&ssl=true"))
        #expect(postgres.address == DatabaseAddress(kind: .postgreSQL, host: "db.example.com", database: "hr", user: "reader") && postgres.password == "a&b")
        #expect(DatabaseAddress.pasted("jdbc:sqlserver://db.example.com;password={open") == nil)
    }

    @Test func itsNeverLessPrivateThanTheAddressSays() {
        func security(_ options: String, _ kind: String = "postgres") -> DatabaseSecurity? { read("\(kind)://db.example.com/hr?\(options)")?.security }
        #expect(read("postgres://db.example.com/hr")?.security == .checked)
        for options in ["sslmode=require", "sslmode=prefer", "sslmode=verify-full", "ssl=true", "sslmode=nonsense"] { #expect(security(options) == .checked, "\(options)") }
        #expect(security("sslmode=disable") == DatabaseSecurity.none && security("ssl-mode=DISABLED", "mysql") == DatabaseSecurity.none && security("encrypt=false", "mssql") == DatabaseSecurity.none)
        #expect(security("sslmode=no-verify") == .unchecked && security("encrypt=true&TrustServerCertificate=True", "mssql") == .unchecked)
        // Nothing to trust when nothing's encrypted.
        #expect(security("encrypt=false&trustServerCertificate=true", "mssql") == DatabaseSecurity.none)
    }

    @Test func anythingElseIsLeftAlone() {
        for text in ["", "db.example.com", "https://example.com/hr", "postgres:", "postgres://", "postgres:///hr", "://db/hr", "postgres://db.example.com:0/hr", "postgres://db.example.com:99999/hr", "postgres://db.example.com:12a/hr",
                     "postgres://db.example.com:٣٣/hr", "postgres://[::1/hr", "postgres://[::1]x/hr", "postgres://a b/hr", "postgres://db%0A.example.com/hr", "postgres://db.example.com/h%00r", "postgres://db.example.com/%zz",
                     "redis://db.example.com", "jdbc:db.example.com", String(repeating: "a", count: 10_000), "postgres://" + String(repeating: "a", count: 10_000)] {
            #expect(DatabaseAddress.pasted(text) == nil, "\(text.prefix(60))")
        }
        #expect(DatabaseAddress.looksPasted("postgres://x") && !DatabaseAddress.looksPasted("db.example.com"))
    }

    @Test func damagedAddressesNeverTrap() {
        var random = SystemRandomNumberGenerator()
        let samples = ["postgres://reader:s3cret@db.example.com:6432/hr?sslmode=disable&host=x", "jdbc:sqlserver://db.example.com\\S:1500;databaseName={a}}b};user=x", "mysql://[::1]:33/a%20b"].map { Array($0.unicodeScalars) }
        let odd = Array("@:/?;={}%[]\\&,\u{0}\u{202E}é😀".unicodeScalars)
        for turn in 0..<6_000 {
            var text = samples[turn % samples.count]
            for _ in 0..<Int.random(in: 1...5, using: &random) where !text.isEmpty {
                let place = Int.random(in: 0..<text.count, using: &random)
                switch Int.random(in: 0..<3, using: &random) {
                case 0: text.remove(at: place)
                case 1: text[place] = odd.randomElement(using: &random)!
                default: text.insert(odd.randomElement(using: &random)!, at: place)
                }
            }
            let read = DatabaseAddress.pasted(String(String.UnicodeScalarView(text)))
            #expect(read.map { !$0.address.host.isEmpty && (1...65_535).contains($0.address.port) } ?? true)
        }
    }
}
