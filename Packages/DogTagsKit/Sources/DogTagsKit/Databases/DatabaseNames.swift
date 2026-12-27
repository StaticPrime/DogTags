import Foundation

extension String {
    /// Between two of a mark, with those in it doubled, the way SQL writes names (`"`) and text (`'`). It goes by the characters a server reads:
    /// an accent right after a mark doesn't hide it.
    func quoted(with mark: Unicode.Scalar) -> String {
        var quoted = String.UnicodeScalarView([mark])
        for scalar in unicodeScalars {
            quoted.append(scalar)
            if scalar == mark { quoted.append(mark) }
        }
        quoted.append(mark)
        return String(quoted)
    }
}
