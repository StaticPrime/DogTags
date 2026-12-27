import Foundation

/// Who passes are given out by, as Apple's certificate for them says.
public struct WalletIssuer: Hashable, Sendable {
    /// "pass.com.example.badge".
    public var passType: String
    public var team: String

    public init(passType: String, team: String) {
        self.passType = passType
        self.team = team
    }
}

/// Signs passes with an organization's own certificate from Apple. The certificate's private half stays with whatever is behind this.
public protocol WalletSigning: Sendable {
    var issuer: WalletIssuer { get }
    /// The detached signature (CMS) of a pass's manifest, with the certificates that lead from the organization's to Apple's.
    func signature(for manifest: Data, on date: Date) throws -> Data
}

/// Why a pass couldn't be made.
public enum WalletPassError: Error, Hashable, Sendable {
    /// Nothing on the badge says what goes on the pass.
    case noPass
    case noOrganization
    /// The code has nothing in it for this person, or something its kind can't hold.
    case badCode(String)
    case badCertificate(String)
    case certificateExpired(Date)
    case cantSign(String)
}

/// The `.pkpass` files Apple Wallet opens.
public enum WalletPassFile {
    public static let fileExtension = "pkpass"
    public static let typeIdentifier = "com.apple.pkpass"

    /// One person's pass, signed.
    ///
    /// PLACEHOLDER (passes worker)
    public static func data(for record: BadgeRecord, in design: BadgeDesign, assets: AssetStore, signer: any WalletSigning, date: Date = Date(),
                            context: ValueContext = ValueContext()) throws -> Data {
        throw WalletPassError.noPass
    }
}
