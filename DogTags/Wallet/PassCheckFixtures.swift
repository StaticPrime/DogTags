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
}
#endif
