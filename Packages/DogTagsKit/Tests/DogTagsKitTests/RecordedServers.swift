import Foundation

/// What real servers said to DogTags, byte for byte: signing in, listing the tables, reading one and then the first rows of a query, all without
/// encryption. They were made for this and have only a made-up table, "people", in a database called "dogcmp". What DogTags said isn't here.
enum RecordedServer: String, CaseIterable, Sendable {
    /// PostgreSQL 18.3, to somebody it asks for no password.
    case postgreSQL
    /// The same, to somebody it does. Only the start: the proof is another one every time.
    case postgreSQLPassword
    /// MySQL 8.4.13, asking for the password, encrypted with a key it sends.
    case mySQL
    /// MariaDB 11.8.10.
    case mariaDB
    /// SQL Server 2022.
    case sqlServer

    /// Whether it says something before it's asked.
    var speaksFirst: Bool { self == .mySQL || self == .mariaDB }

    /// All it said, up to each time it waited for DogTags.
    var turns: [[UInt8]] {
        guard let packed = Data(base64Encoded: recording, options: .ignoreUnknownCharacters), let all = try? (packed as NSData).decompressed(using: .zlib) as Data else { return [] }
        var rest = [UInt8](all)[...], turns: [[UInt8]] = []
        while rest.count >= 4 {
            let count = rest.prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
            turns.append(Array(rest.dropFirst(4).prefix(count)))
            rest = rest.dropFirst(4 + count)
        }
        return turns
    }

    /// The turns one after another, each behind its length, compressed.
    private var recording: String {
        switch self {
        case .postgreSQL: """
        7VbNbxtFFB8nzid12iqBKlSEVQAVlKw7u+uvDUj9SFIaNU2kxj00QlqN12N71fWutbsmSW9InFD5ONELqBduHIALpxYO6ZELZ04cQEJc+A/CezNre5M4iUIFJ0be2Xlv3nvze7+ZeetfUoTcIYSMwk
        M24LngeFbDj6wwYl61skP8Wk3opx0v4nUeWFUW8chp8pD4npiZKYO06XucXGvywLHZ5TW+Zd3zg/ti+uIKOAbvM3cj2nE5aflhVA/AG+eUkLPAblgtFjXI7OvtkAez80qrXXEdWxi86IRW2G7xAKe6
        WF5hrRZYsMjxPctjTU6W/HqZ1WXQN6q8xtpuZEUB80JmC6uAs6rle+5OB/XLoR2wpuUANhEnJDlqFiQFS5CiRLuysT6v3F66J/SvCU5YULVs36v5QdPx6sBTAK8uGZdCHoa4IGtHDT9wHojgpOrXI8
        Bn+S0u7aZt1+FeZHHP9qsQgNwt3yjFqwBbwDM8GIhopayhvHnTb/JKwLfekt6xzX7vWzBzhpCfz158uP35JghDK3noF+EZv7787sqaGI5uLJePGwjH8kfQl+G5Swa9sCU4hihFMgCvSXJ1DxohAXfj
        mfSf+2eu2L7bbnpXSLedIyk5tQTCq2QQ+uF4o3HE/ZaLgVI1BJLZWF5dXiwrWoxmKk4jc2d9dfX6tcVb5DnTu5yS6SkkxaKok8Sv+5NYEnyCJRlwqihMCCGN5knRj4R4XogjIDZgS1CTEZrBilNPmF
        e57SQmqxU3sU7gJixrLks6VvzAS4gh50I8K8Qh2/Xt+yjfEPI7i2IDlO1/0pCsic4WGDFlDyCshgtHuGGCvlSdZJwqiFeHxKIXSFoyFxMKaiR0em8vVgNTUj14QI2MyZl0cgaYk9oheE2RUalFBqUa
        YAx/BaoZIIUAk1I7AkQ+7RgHsRIK3MCTDj5kVqrHkkcTGZbqcchzoWONTEv1C6De7EQWjEs93Lr02x398zAvw2WSHEj2H6Vj9nXs/uf+v+Ee79NToUoh+ec3/d2vldu7T1yXB8pfjz/7HiubNCWTpq
        4bRlGnRqGUzxWL+RItYqnTdCOXLxRLJu2Nsr0xetKsQfe3HJYGmsVFU3jfxrWSaaqarhqomtSpXkBJzylabsGgCxQr4SgtiTEVzrSI6L+T6PHUnFm/dJMFTHlPmd2exRuuKNGWryhhi9k8VOI0ptTD
        eZSwXKmAutMQxJDGVQ2XymjZQrFY1LUCnxMpp2oCcb6kg4GqIbRJzSyYKi2qOlV0uqAVF3JUIEa4MWKN5xHxI4nYgG7s9y8/+e3bT//44WMk33U8rsDfjHExAOgx4hR6T2iUZvNdgBhby+b5nCHGaV
        XP5mPzcdNMUtmTFN1YyJvwQ+fEeECliOuZxIU7M7L7hbf7zU8foGHEKmMNHvA4+jkTiNdMUwfq4A+FiWnMaPRQ63GJ+F5Szex+P53PCeIyRjZH9ZJuYC6l3nEAP5VqKu0dB2qouqlQvXsERjU9Qe68
        IHdRJiFOy1rbdRXmununaMmPc/7f+jg/Joe+NOQhGT5NtTuiePWtUqerPBLij6kD5Zh8SIZt2gegrfWBZ+t90NlGH3B2rg80O98HGG5viHQdU6uOqFFHFKCTiw6uyeSa/SrMUbWkWzpOLhK4wppc4V
        BFSB285idf7ZAIyo47tn8D
        """
        case .postgreSQLPassword: """
        VVFdb9MwFLWQkNDgCSHxJVA1QALR0Y19tHvIQ1jokqK1pUlh7QOW49wk7hI7s52m7c/il/CTcNIOiYcjyz73nHvv8TOE0MTgqcGefzGxrw581z74fHqGEOy4yOChtNwlXU1ClyYfr0Vnai+q1ebngN
        72jtYn4fL863W+EYvOeFaOqvGoLzvz3AkHP27GVVtZveWhV32RwWTkOgHPJovBZRrYltVm1snh+dnevW0j0xM9WlqDUJ/aIl5D8H3YHU5z5uSDMb8dd/s89C4vIPX87nG16a4y26plDwyQXy/BOE6F
        xkoTHoVrJOK4eX/OuIYEJI6IBs1yUEjwhnkdmNtccEB2DpJR0hlChWdC3jT0S88I5ZJkvl5ngAqhdCKNuuZaCoikKS6ITtH+21KB3G+3ijLMGG0KnjCFVVmArKm7hq9IUZgCopngmJMckCOSgCRbz3
        cRxKTMNNaScEVoUyWBRFjwbH3n8UJRSXLMzGiNj0J1iNsEHLPhdljPH7VbV86seX/TREJkhKngsZA544mJSZrjXxZmIaXqhqTUqZBs05gjUXEzfhMjzRhwjYFTERklmgb93s7epGTyNagd0FHv03Hr
        vStyCCVUH7bqXc3/6m/1lyP05/H8128yN5f73l8=
        """
        case .mySQL: """
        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
        """
        case .mariaDB: """
        7VdNc9tEGH5lyVbiOEnTBloOTUTKkDCDHSn+npKJv+RpprVdmsC0pYwr20riqSwZ2UkLw5D0B/DxA2CAMwfohQsfw0x6DCcOHYYDHIDh49ITpzTh3ZXU1K2VpGWGk3e0q5W0z7v7PrvPq90yALyG2S
        9JoURIEoMFxawruUxwtbI6ExEjwOPH/Oxc7fLq1auwsxv0wO7Np4CmWcyp1+OJC2tvPTf38qUiNN5svaGVdaVdX1PLTaXVum6YNShgs3kAD1g5zUiJ3MxMWErL+XA8LYWT6YiYjOUz2ZlIJiblY5FM
        IiNHxGwylkvKmXgsl5MSmbCcl8RkPCaKcm4brTB4eQW0yNbUJXzuf1W+sDBfKk69ABD4Ba7gq3sMTAI8D8DabYazpWJRzi5is/J8jracAz9+YD8l7jwLwNkt/anUitFq60pDpeZEYg6IuZMAXruRL5
        VqGmabWiGM9H1CrEzgB7vBQCrVUs011SzXaw+1CgHwx10oZ+KBuLQUjyiVhBiuilw4LMYYCeehb8dicAAzTyno9njbZsdTstk5WteXDLOBs2Lo5VZ1RW0ofLZ07pVCccG5BxbTmXNyeSF7Ri6kOx6I
        98TcPeY82j1rk3kIk37LSjFdkB+odpobQsZ9NWO52mj6mqrR1FT0w7tDSYQTjOUHW3D3w0ctL9i3w3hxxFqM7KEMHuSDbYx7HGOLl87LD1Q7jT2D7ncS4s+kF2SBtkdufDY37iuARU0EWVxt5LEfXw
        xaWg3aJHZat2+eeg0vskKJJZYlcyPZJHUFcEQZtCDjTzFUHRaI2wdktK2CgLZ3WdgmPkPcllRXEI/tV+r6snMn0Clw+pu2xdYVylbqyyQTv0aJ8pwh8u5DrKnVOi0ICKmEf4BECOynz72fWkUjmUCe
        RogXYJwS3u9OuKnhRQA4T8BRAA7M7z6wJU1ZpgUBMZbELW8G3EEVw9Rp4QQ6/4YNCriDWqqq04KAjmHzAAWFcSm5grxVzahes0qnrwEKw8g65Ap7KWtoqw1duPEk6T+BO5fRfcH4e4LpCaYnmAMFc4
        ez/s2DPZX0VNJTiYtK6njkwNkmlI5cNjY/EwqbX2uaagp3P/7gS9i10vq4NBOORGPxRFLcq4X26pEwST/Mfb+1Nctw1/jAOP8XHzgxNOa1Vl7fGLCiGL8IcAQ7I9vBQGnyjGIqwhVh4sbEkCC0rxuC
        0GoqVbUlWD832BgMYh9Okr765s6PP7/9Ex7oNs4CF/L5h/lbPD86OjIFrKRGy+gACBxLzlm/f/Teb1+8/+e3745odV0VDF310wp2YtuGIUkUQ9H71qMXYSn4d/odAOE7bngSx0+K46dPW+PHiico4n
        npKA6fIzvZzQ/1zc+3bva1lUr/imqq1poUYEwSH0l7TohW56lN5HSd4f5gGQaJYk96xmyJoiZY6cUoBodjcHfdS6grrmqaoGgabp5HcWt9SjjocPXQTjvP2BsH8t73f24cpvcLid1D1PR+AbF7tJH2
        C4T7xAH+sePAr/Zpz9ej70noi9JRdo80TqBxAklHDEHV9MOjUcMJE05g6IgJQfrz6owGjvYdsXcIHRUz0F1e/wI=
        """
        case .sqlServer: """
        xVZdbBRVFP7uzOzsdLul20ir8Xdogy0gpmi7LJGixBipWgio0RAi0N3tLrjbbbZbWxLjyoOJL5r4wHN90ETSiM9gNDU8+CAatmpEJZGkDxtClDejCWX97r0zw/SHLE94J3PvPefec+6555zvzGwBYA
        lsAQRn98MWcCEMbIAw0c01dqKRQOI6YACzQm4Xs0gKLD4AYWdQQg5pFDEBu4ijmEQFWZQxN4HnuqTMRjyLPBfGuS+LDNVnSFX4jqrtWXLS1DKuBGfYu3xL7HsR1t6LxxGXQmN8d3AphW1I4gkuD2rr
        Fx1EIy3WRQxg8V4YsSlqP0yd8uQCjpHKA3MVPN8l9/eusqvgUVMcc8ouaV2FzzHF9+1aS28z2z5PQlTou64RCqTpnxLFStwvr/sy9uMlNUrPvaV62aTbF++BZaXQrx5rgN0Oaj4Tk0qFo/rGEkJtWE
        d0WIZoSeBssEDiXJj49zYE8HVAVLWyqlR20lRXcVCHUF62xumoIq29HZttA74w0GIlqKaCEwxjFqct7jdQs+mnUfogrrgl9gWOBl51lxL4RnlNtiM65Y4oEwx1VsvaZznoXzfJQ3QKFhkj/8jDdHoG
        pymNmqXmqZoDX7au5iUlVa+t8+Z5L+p1GjrKeQ5V7stwT5rUcc/8AnZRY5njU1wdUzmUQ55zebUyNfRxLvNI5svmWozSBa6k8SY21WaYgyXSU7RjnAkwc9eeuvJxm+fjHh3mHgXrVjhOKxlJLxt+Cr
        KhYMptZkGFos3zecqQ/pSNYfkYq8NCdqPhs7WXPfZ6vTu63OF68VHH1F7X5PGOh2OW73zNKjqmjoBHWkY5IPLC8mOhGX2WHw9Nb4blB0UzNiFyKzLL7dv5fwWppmvyQR5/jQeP4AbNKKjy4GLoUvJy
        GPeNhtPQrdohOn+24n9dmTz/d/vVD6USZ+BJ2X582vr+woUhIcyDp2L2n9/hvRdazfenYavqsh01iZD7sI/FcQ+dV+br4hDfblrTjQe9o+ToqnI4rQqiLJQT3JumaZOkPHO83e9GFJadL7/65dc/3v
        59yCLrRQHz24uOnXlInPonxrSiCdsoPYgFR2hyb6790Aez3Z4SORZUgsi6XFJjLMTRpuiM9FoLq8zczauSNfg6xrZe2/0Oj3bnzd/Obrer+wUHk4OFrbw7QSxFL1PddX76Ep4OOepPFXNKOT7r307X
        JxdtcpI4amzc9cYP+1zv9GfOW4xDlY4e+Shi9/VgerjVnP9M3fIxecsbj0SU+r1MKxlTl4fIUcEy4p3er2HZ75Xy+SDWxGgMAUiJ0YVw+ZYyS0qmI1RHT0bvHLArwLcCaU2wBKSiB5hDr/F79gp28/
        2knX8Ky6r8p50QwjGYBUJaGxHyxyOK9SzRAg1ptt9OyO6mwJXw12p+xTJCy6tqWXzNWpbTn5WcqmX2XXCNulpTRAcYDhAbgmoTeAaAC6AWwlgtjKoAIwEyQqBYAYUg0YPUDuX0ws47SONOHZFOlZIu
        bv2tNMnv+Fr5/R8=
        """
        }
    }
}
