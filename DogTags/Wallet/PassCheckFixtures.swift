#if DEBUG
import Foundation

/// Certificate files for `PassCheck`, made up for it. **They open nothing**: nobody but this check ever signed anything with them, no Mac trusts them,
/// and no phone would take a pass from them. Their password is no secret either.
enum PassCheckFixtures {
    static let password = "fixture"

    private static func file(_ words: String) -> Data { Data(base64Encoded: words, options: .ignoreUnknownCharacters) ?? Data() }

    /// A certificate that says what one for passes says, with its key.
    static let pass = file("""
        MIIE8wIBAzCCBLkGCSqGSIb3DQEHAaCCBKoEggSmMIIEojCCA08GCSqGSIb3DQEHBqCCA0AwggM8AgEAMIIDNQYJKoZIhvcNAQcBMBwGCiqGSIb3DQEMAQMwDgQI5Ks/QVBDc3sCAggAgIIDCN3oMZqtyJkYA6ux
        7gnTrlExECPIitiBf0V8YF8tjBC3K95lvyHq2nkTiHPKLlhNzjF93ewYzoxYnS+cl029bXl+DSYMFqGaR+VkJUUXPi4jAcC4IiPumqv3vhuw55rtT/p0bxOQ7C7wSOHqIs2oCG/ZLbxfQWVED6tjzWfXq4jIUZz0
        lhDMhm/N9YTdXgjLLDZyt4Xyh3hh/qOH0s3+JwuL6B90PIj58a1rQyROtDxTyyYVw0pk7m5TrGVD/s0O0qt/AcFXf/KE858xWCSBIrFXjMUmOQzclUAFfYtZsmkT8ggHLTT1Op+hQMNDbl+BeJxnxYcwVpiGYTQa
        aOseL0AQd/980G6k2OhxGoo1WbpIsO/wKn8DPAlIhwRNwsTBo3nSawObuoG8APcdiIqBfV6sAmC4RKpIjPuat22rk/IFhLJnixiij0hVupYBZEvZpOmKnCmM5JPyD5ye58/oUyDVk9zW7nmySQpUcFCFTQlayAH1
        D+ru4zpxp242GGdV85/L6a7YDw1XDC+q365kaiUISKTh1y9mKLhWKyWVbvMBkzatrOCUGVOVNB3inP9Ag4gpTvuIarbeVxso/tIj+OPH5bEw13QuZ+8gfYRgkOe5HsvLUMWEojorece4m3uR1lg4502v22a9r3v0
        IvLcdDPZCdVMjcXC8Q1ZU7vjJuK6GNogvLlj6lKRqAbIj8zrCC2MggNhw2/nIh/F1yFwpCgSukEUwbdAO8KO7RSDj90yhJ1I3wbG1f0ZM9ppbRzYPec8dHQtqr6NGg9d8ppbSmj6MFcbCjz0Z3LFE/VjKTnR3dB8
        9gdZEdssAyF436O6a3hHN/GyN6ZKlcxLo8ksQevdJhFvnvnOH1563epQvZvWmcg1MvpcYI6BbsaKGsOkVnn8UtRmS32fGcQrCcNGvDxuXmmQTPU7J7xilIEc7HbIl2PifosP9sjvrQpW4cxIskw9/54fsM7nzQ8r
        BWZRAXTnUxEX6O3XHyl8XlYpwNKNmrMYn+58bQ00LfCax2veNh3Amctq9ihcMIIBSwYJKoZIhvcNAQcBoIIBPASCATgwggE0MIIBMAYLKoZIhvcNAQwKAQKggbQwgbEwHAYKKoZIhvcNAQwBAzAOBAgiS2/S/KlF
        jAICCAAEgZDMiVu+9ncgh62ULZxcs27SzleL/Rs8t4A8ALm1vvJ1R5sa7ti2ovIe2fr+hLKjQJTKLTXEtcbn85uzGLBruR5cHvpWzJ/tD1HKLR9KckXAz2v5xs+8O+/+uAuJHU6iKXc0sOnQHaFdu1KzupOIu9mM
        yw3zL9ueIkNBIoxeJbCdsyIBM3Idfm3hfvajdDGXYCoxajAjBgkqhkiG9w0BCRUxFgQU7Ey7P6nmVWQXLXDJ0ZA1jncPX/owQwYJKoZIhvcNAQkUMTYeNABGAGkAeAB0AHUAcgBlACAAdABoAGEAdAAgAG8AcABl
        AG4AcwAgAG4AbwB0AGgAaQBuAGcwMTAhMAkGBSsOAwIaBQAEFKWN2mjDG7ixMwLKwOBx60GiOSV/BAhweLFzDVpm5gICCAA=
        """)

    /// One for something else.
    static let other = file("""
        MIIEywIBAzCCBJEGCSqGSIb3DQEHAaCCBIIEggR+MIIEejCCAycGCSqGSIb3DQEHBqCCAxgwggMUAgEAMIIDDQYJKoZIhvcNAQcBMBwGCiqGSIb3DQEMAQMwDgQILvINAgHyAyICAggAgIIC4I6otupkA1ddbdlj
        9jO37dkFh3C6H5lC93kvsUoD6KuNiQzbKC/zdlE0aUOTBHpsatf8ldt6gjoCXFGA2iIGZEzmGsX0mMUTW5bIYCKPHsNmmm1k7G8YS8+A1aUF6l4ZMg/mNKz9tRcbrxroYYzEnBVtwhWJCH+YEnWqyGLMY8lZSDoC
        Yag++y2bCdfZ4BwxjZhnWWE9lWMhBOC7ik+jQC/r7CGqswchdii4g4xi4CQlVY2CPUThZBdxaofkpNWhvlrOdoV9cVuQe6lyR4p9WF5g4sIxaRWXCN9ZxYO867dpF63a0aLaOvo79dA1fOYjnIkdA/A0RywazPx6
        nzQ/1THgzLfz56nnZ1VkdF3/yrBIaBNoDYIObU0tnelgrpKz7T5AOsl9BtbCj5Jam8DBMMICe1EGPm3K44LyUQ27mSVUsT1Y0hz/N7RPVS1E8ZU8Bi9omS+qYahQ20Nft1yzD0pnmofbG2hB4vJl7DOp+LVdcrSR
        zi0gpSl2/95Zi9To15GrzuHKDf1x9fvhN0fGqHVe0yKigmbHuWMk0YMvJV5a4wU0Jpv2M/jNbQMxaKbwCFFKqb+jCMFOJoQavr27QM3QnGxvQ0MdH6RGFC8S+HzloR8pN/Wmbt3IOj63bkcrZUw41Iralubm+LVI
        BnydLOqnrLexuw3M5ycZ3nWaIkijcuSy937wfJ+d34lmYGBqirhleikwkW3BcNgxWIulj1OYVOdhmO+TXkQ6ZsD+6r42hgFXykFgw3CJulrQCb8vQ0+383fT7Kh4J5Ltt/pQh1O1no5iL/HbpER5XxDkO3/PmTwb
        UdVwIi5vFsAe+AxUhKYNSSOnXjdPu21jgeVGOzEs6iN1HAx8R2GwqOndovlwLgzojB5NjJ3L0OQuVXLHlqz2zzqDomo3N7AApLML2zvvUBSLdx68SLjCvpXPfDddAOA+1RGqsrim/g5xf4kMuOBTKSUGhxPYVP/5
        p0xaPw0wggFLBgkqhkiG9w0BBwGgggE8BIIBODCCATQwggEwBgsqhkiG9w0BDAoBAqCBtDCBsTAcBgoqhkiG9w0BDAEDMA4ECOctc37cVrA0AgIIAASBkMXNtWnbvJgEYQmjklmBCSY9JZjqS+THC/jgPMtOC6A1
        iNPycp1pJOgRK1oD4q2nO2whTrzbhjOlu13nfkqSr3pna4yE+5Wsb9MxCCxwqveMfvDVVLcTZRNO5Gn6U4ilfq7MVS1IFSR85PbCqskntvc/w/gHt/XMlJC453oQjoj7DiUt9pIgvXehPyLfqpxxwTFqMCMGCSqG
        SIb3DQEJFTEWBBTASRuO7+4JnmRLvL3ej/SmJHFPpjBDBgkqhkiG9w0BCRQxNh40AEYAaQB4AHQAdQByAGUAIAB0AGgAYQB0ACAAbwBwAGUAbgBzACAAbgBvAHQAaABpAG4AZzAxMCEwCQYFKw4DAhoFAAQU5DnX
        jRNZd3nPjpsScxl56nxD4XcECMXCvVPrjKsvAgIIAA==
        """)

    /// The first, without its key.
    static let withoutKey = file("""
        MIIDNAIBAzCCAvoGCSqGSIb3DQEHAaCCAusEggLnMIIC4zCCAt8GCSqGSIb3DQEHBqCCAtAwggLMAgEAMIICxQYJKoZIhvcNAQcBMBwGCiqGSIb3DQEMAQMwDgQI4c2WjYEFRXUCAggAgIICmN9WwH6dVjVlu8Hu
        Oq9x/EUe4mIOMYa+DkIy6VPWu3a+dV2NqPFXXxuSfkWsFHZGDkPMYte4MYLXC1PFH3IreM0h/lCCa9tcQVwgqe9YqnkZmPHk2vbYOhybe6PWOVuJq2PoCX96JO/YIKqWViQOUKItQksZCsJsYBlkOw5uiA5wc1j4
        YpMLkOOfL3A2HKA/Nu0BYgS26JL0llp75+dRhzLnjsaUN2E1yWZ/2PcANVevnmRbVJrgL58k9OBEKdaPr4BSm/Hqz+H3AZYdklxOPvs2/gfd4pBETUgT90zbo2vrNF3CPRtMn3DFUelpZ6sdkLumfKvvXEXMYGWM
        mEEeABXy0u+sKnE2shktgYMx52/WarasYfQ9tEm9XFZHrk5CuT1efc3weMpsK4DbzU+859rvmuQMiXNE1JgYoX6znkY/BWokbvJodkwwfjxw149SVt5mqpGp8tjUk3INKKas7iYKPHya9SKLiQYAcDjMXzA9S5qH
        BjmLhkzLiY2VqFOW/LSSuX0hxsNv8EEbqxJUAAWBRsDaFYjiBqupztdGyKElEZk3xh4TM00tUQMn+ruk7jodz5IV0+3J/ZEOqWZwJ8bpZ7RpEASJGkIbAdcoi9ccNgAotXxJVju/q9uHT79A6Pw1CwH0F01HpKBi
        hg43WvoVJwREHxK2rUXbPnP3tsprT17wD6ZISwVkXc2QrD8ben36n4ZMT5s2Z5W9Srvajc3cORRVXSvJGqs8+/huOP2+7Vr6rAClTFjnc0iQzrD41wa2cEbZ/0+0ZGw3Qkft2uSwV3tSZlLJPWF7Ch4D1pMyRSXJ
        ORbp09zS0LbiVjV5E1PuLBzcDwa4vdnPuVhV1TyRCqOzy/wzojKbq3XgMITN7PEAd6ibWAQwMTAhMAkGBSsOAwIaBQAEFLwjJK/I8jlrlRcNtzeRKXKyTVvsBAhIRvkTudTMKwICCAA=
        """)

    /// Two certificates for the same passes in one file: one that ran out on January 1, 2025, which macOS gives first, and the one in `pass`.
    static let two = file("""
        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
        COOmrvj+/K+jAgIIAA==
        """)
}
#endif
