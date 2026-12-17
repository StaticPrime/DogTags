import Foundation
import Testing
@testable import DogTagsKit

/// The inflater against streams from an independent DEFLATE encoder (zlib, every block type and flush), against
/// Foundation's own compression, and against damage.
struct ZipInflateTests {
    /// Raw DEFLATE streams from zlib 1.2.12: stored, fixed-code and dynamic-code blocks, Huffman-only coding, sync and
    /// full flushes (empty stored blocks mid-stream), and a stored block between two coded ones.
    static let vectors: [(name: String, input: String, base64: String)] = [
        ("stored", "text", """
            AZ4MYfMwIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMDAwMDAwCjEgRnVsbCBOYW1lLCBKb2IgVGl0bGUsIE9y
            Z2FuaXphdGlvbiBOYW1lOyBJRCAwMDc5MTkKMiBGdWxsIE5hbWUsIEpvYiBUaXRsZSwgT3JnYW5pemF0aW9uIE5hbWU7IElEIDAxNTgzOAozIEZ1
            bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMDIzNzU3CjQgRnVsbCBOYW1lLCBKb2IgVGl0bGUsIE9yZ2FuaXphdGlv
            biBOYW1lOyBJRCAwMzE2NzYKNSBGdWxsIE5hbWUsIEpvYiBUaXRsZSwgT3JnYW5pemF0aW9uIE5hbWU7IElEIDAzOTU5NQo2IEZ1bGwgTmFtZSwg
            Sm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMDQ3NTE0CjcgRnVsbCBOYW1lLCBKb2IgVGl0bGUsIE9yZ2FuaXphdGlvbiBOYW1lOyBJ
            RCAwNTU0MzMKOCBGdWxsIE5hbWUsIEpvYiBUaXRsZSwgT3JnYW5pemF0aW9uIE5hbWU7IElEIDA2MzM1Mgo5IEZ1bGwgTmFtZSwgSm9iIFRpdGxl
            LCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMDcxMjcxCjEwIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMDc5MTkw
            CjExIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMDg3MTA5CjEyIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdh
            bml6YXRpb24gTmFtZTsgSUQgMDk1MDI4CjEzIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMTAyOTQ3CjE0IEZ1
            bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMTEwODY2CjE1IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRp
            b24gTmFtZTsgSUQgMTE4Nzg1CjE2IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMTI2NzA0CjE3IEZ1bGwgTmFt
            ZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMTM0NjIzCjE4IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFt
            ZTsgSUQgMTQyNTQyCjE5IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMTUwNDYxCjIwIEZ1bGwgTmFtZSwgSm9i
            IFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMTU4MzgwCjIxIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQg
            MTY2Mjk5CjIyIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMTc0MjE4CjIzIEZ1bGwgTmFtZSwgSm9iIFRpdGxl
            LCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMTgyMTM3CjI0IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMTkwMDU2
            CjI1IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMTk3OTc1CjI2IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdh
            bml6YXRpb24gTmFtZTsgSUQgMjA1ODk0CjI3IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMjEzODEzCjI4IEZ1
            bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMjIxNzMyCjI5IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRp
            b24gTmFtZTsgSUQgMjI5NjUxCjMwIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMjM3NTcwCjMxIEZ1bGwgTmFt
            ZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMjQ1NDg5CjMyIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFt
            ZTsgSUQgMjUzNDA4CjMzIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMjYxMzI3CjM0IEZ1bGwgTmFtZSwgSm9i
            IFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMjY5MjQ2CjM1IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQg
            Mjc3MTY1CjM2IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMjg1MDg0CjM3IEZ1bGwgTmFtZSwgSm9iIFRpdGxl
            LCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMjkzMDAzCjM4IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMzAwOTIy
            CjM5IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMzA4ODQxCjQwIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdh
            bml6YXRpb24gTmFtZTsgSUQgMzE2NzYwCjQxIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMzI0Njc5CjQyIEZ1
            bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMzMyNTk4CjQzIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRp
            b24gTmFtZTsgSUQgMzQwNTE3CjQ0IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMzQ4NDM2CjQ1IEZ1bGwgTmFt
            ZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMzU2MzU1CjQ2IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFt
            ZTsgSUQgMzY0Mjc0CjQ3IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMzcyMTkzCjQ4IEZ1bGwgTmFtZSwgSm9i
            IFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMzgwMTEyCjQ5IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQg
            Mzg4MDMxCjUwIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgMzk1OTUwCjUxIEZ1bGwgTmFtZSwgSm9iIFRpdGxl
            LCBPcmdhbml6YXRpb24gTmFtZTsgSUQgNDAzODY5CjUyIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgNDExNzg4
            CjUzIEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgNDE5NzA3CjU0IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdh
            bml6YXRpb24gTmFtZTsgSUQgNDI3NjI2CjU1IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgNDM1NTQ1CjU2IEZ1
            bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgNDQzNDY0CjU3IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRp
            b24gTmFtZTsgSUQgNDUxMzgzCjU4IEZ1bGwgTmFtZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgNDU5MzAyCjU5IEZ1bGwgTmFt
            ZSwgSm9iIFRpdGxlLCBPcmdhbml6YXRpb24gTmFtZTsgSUQgNDY3MjIxCg==
            """),
        ("fixed", "text", """
            M1BwK83JUfBLzE3VUfDKT1IIySzJATL9i9IT8zKrEksy8/PAstYKni4KBmDAZUiiJnNLQ0suI9I0GZpaGFtwGZOmycjY3NScy4Q0TcaGZuZmXKYk
            arI0tTTlMiNNk4m5qaEJlzlpmkxNTYyNuSxI02RmbGxqxGVJmiZzQyNzQy5DAxJ1ASMXmCRITBMW5oYGllyGJCYKS1MDIwsuQ9JShaGBkaWJOZch
            acnC0NDAwsyMy5C0dGFoaGFuYcplSFrCMDQyMzcw4TIkLWUYGpuYGRlzGZKWNAxNjExNjLgMSUsbhqYGJmaGXEakpQ1wHjbgMiItbRiamRlZAssL
            0tKGobmJkaEFlxGJacPCyNDYnMuIxLRhaWBgasZlRGLasDS3NDflMiItbRgZmFpYmnAZkZY2gL6yMDTmMiItbRgZGZobG3EZkZY2jIwszUwNuYxJ
            SxvgotqAy5i0tGFkYmpiYcllTFraMDI1NjEAViakpQ0jM0NjI3MuY9LShpGZpZGJGZcxaWnDyNzc0MyUy5jEtGFhamBhwmVMYtqwNDYwMOYyJi1t
            APVYGhlxGZOWNowNLCxMDLlMSEsb4BrZgMuEtLRhDAx3c0suE9LShrGxkamlBZcJaWkDmJ5MDYEtDdLShrGJhYmxGZcJaWnD2NTM2NSUy4S0tGFs
            ZmJkbsJlQlraMDY3MrQ05jIhMW1YGBgaGnGZkJg2LCyAbS8uUxLTBqjhZcBlSlraMDEwtjCz5DIlLW2YGBqaW1hwmZKWNkyABb2BOZcpaWkDGFtm
            RsBmKGlpwwSYMkxMuUxJSxsmJsCmgwmXKWlpw8QUWKkYc5mSljZMTIHFjRGXKWlpA5iTgZURFwA=
            """),
        ("huffmanOnly", "text", """
            BcE7CoUwEAXQPqu4C0hh/DwVWwnEIjZuYAKDDEwSkNi4+ndOB/+qIlJmi6MmXNKULc7npiIfNakFkTJvCDu6ruu6zjj4VxWRMlscNeGSpmxxPjcV
            +ahJLYiUeUPY0XXz6lbTw7+qiJTZ4qgJlzRli/O5qchHTWpBpMwbwo7OTcuwmAH+VUWkzBZHTbikKVucz01FPmpSCyJl3hB2dP0wT7MZ4V9VRMps
            cdSES5qyxfncVOSjJrUgUuYNYUc3uN/8MxP8q4pImS2OmnBJU7Y4n5uKfNSkFkTKvCHs6IZ1Wifzg39VESmzxVETLmnKFudzU5GPmtSCSJk3hB3d
            OE9uNDP8q4pImS2OmnBJU7Y4n5uKfNSkFkTKvCHs6KZpHAazwL+qiJTZ4qgJlzRli/O5qchHTWpBpMwbwo7uNwxTb1b4VxWRMlscNeGSpmxxPjcV
            +ahJLYiUeUPY0c2un51xHfyrikiZLY6acElTtjifm4p81KQWRMq8Iezo5tWtnXEO/lVFpMwWR024pClbnM9NRT5qUgsiZd4QdnTL7LrVuB7+VUWk
            zBZHTbikKVucz01FPmpSCyJl3hB2dOvU9YtxA/yrikiZLY6acElTtjifm4p81KQWRMq8IexwXb+Os3Ej/KuKSJktjppwSVO2OJ+binzUpBZEyrwh
            7HCuW34/4yb4VxWRMlscNeGSpmxxPjcV+ahJLYiUeUPY4dwyL5NxP/hXFZEyWxw14ZKmbHE+NxX5qEktiJR5Q9jh+t/cjcbN8K8qImW2OGrCJU3Z
            4nxuKvJRk1oQKfOGsMMN468fjFvgX1VEymxx1IRLmrLF+dxU5KMmtSBS5g1hhxv7aeyNW+FfVUTKbHHUhEuassX53FTkoya1IFLmDWGHm7rx50zf
            wb+qiJTZ4qgJlzRli/O5qchHTWpBpMwbwg43LcPSmd7Bv6qIlNniqAmXNGWL87mpyEdNakGkzBvCDvf79etq+h7+VUWkzBZHTbikKVucz01FPmpS
            CyJl3hB2uHns3WL6Af5VRaTMFkdNuKQpW5zPTUU+alILImXeEHa4pXfDbPoR/lVFpMwWR024pClbnM9NRT5qUgsiZd4Qdri166af6Sf4VxWRMlsc
            NeGSpmxxPjcV+ahJLYiUeUPY4dZ5nSfT/+BfVUTKbHHUhEuassX53FTkoya1IFLmDWFH303LOpp+hn9VESmzxVETLmnKFudzU5GPmtSCSJk3hB29
            GxY3mH6Bf1URKbPFURMuacoW53NTkY+a1IJImTeEHX3v5qE3/Qr/qiJSZoujJlzSlC3O56YiHzWpBZEybwg7+n79Tc4MHfyrikiZLY6acElTtjif
            m4p81KQWRMq8Iezoh3maOzM4+FcVkTJbHDXhkqZscT43FfmoSS2IlHlD2NGP07isZujhX1VEymxx1IRLmrLF+dxU5KMmtSBS5g1hRz8NY7eYYYB/
            VREps8VREy5pyhbnc1ORj5rUgkiZN4Qd/c8N/WyGEf5VRaTMFkdNuKQpW5zPTUU+alILImXeEHb0v7Uff2aY4F9VRMpscdSES5qyxfncVOSjJrUg
            UuYNYUc/z+43meEH/6oiUmaLoyZc0pQtzuemIh81qQWRMm8IO/pl6pbRDDP8q4pImS2OmnBJU7Y4n5uKfNSkFkTKvCHs6Neh6wYzLPCvKiJltjhq
            wiVN2eJ8biryUZNaECnzhrBj6Lq1782wwr+qiJTZ4qgJlzRli/O5qchHTWpBpMwbwo6hW5bRmbGDf1URKbPFURMuacoW53NTkY+a1IJImTeEHYP7
            zb/OjA7+VUWkzBZHTbikKVucz01FPmpSCyJl3hB2DP34m1cz9vCvKiJltjhqwiVN2eJ8biryUZNaECnzhrBjGPppXcw4wL+qiJTZ4qgJlzRli/O5
            qchHTWpBpMwbwo5h7CY3m3GEf1URKbPFURMuacoW53NTkY+a1IJImTeEHcO4jMPPjBP8q4pImS2OmnBJU7Y4n5uKfNSkFkTKvCHsGKbfME1m/MG/
            qoiU2eKoCZc0ZYvzuanIR01qQaTMG8KO4Tf282jGGf5VRaTMFkdNuKQpW5zPTUU+alILImXeEHYMc+/WwYwL/KuKSJktjppwSVO2OJ+binzUpBZE
            yrwh7BiWzrnejCv8q4pImS2OmnBJU7Y4n5uKfNSkFkTKvCHsGJalG5yZOvhXFZEyWxw14ZKmbHE+NxX5qEktiJR5Q9gxrNM6dWZy8K8qImW2OGrC
            JU3Z4nxuKvJRk1oQKfOGsGPshuW3mqmHf1URKbPFURMuacoW53NTkY+a1IJImTeEHaNz87KYaYB/VREps8VREy5pyhbnc1ORj5rUgkiZN4Qdo1vn
            bjbTCP+qIlJmi6MmXNKULc7npiIfNakFkTJvCDvGfv71PzNN8K8qImW2OGrCJU3Z4nxuKvJRk1oQKfOGsGMcpmmczPSDf1URKbPFURMuacoW53NT
            kY+a1IJImTeEHeM4jL/RTDP8q4pImS2OmnBJU7Y4n5uKfNSkFkTKvCHsGCc3LIOZFvhXFZEyWxw14ZKmbHE+NxX5qEktiJR5Q9gxTuvQ9WZa4V9V
            RMpscdSES5qyxfncVOSjJrUgUuYNYcf4m/vemT8=
            """),
        ("best", "text", """
            ldY7qhRRFIXhfI2iBmCw3w9MRdBAEyfQgkhDey/INXH0HnsGq6KC4g+q6jvnbLk+/nk8ri+3Xz/eXZ9fv1/f7m+Pc/v198/by/3v7e3++vJ8+v76
            9OGS5wUlo15dGBdpjg+ci8w7G8FFrtWFJKPNTRQXRacGmosywx3DReWehuWiVmuFClmdn3tIkCamVRZKotgUGyinQsU2GsqxUJWpgiZZTU9CORhq
            1RJQToZ6lDmUo6FhGQblbGhKlMKErM4aFhhnQ6tsz37B2dAO04GRNsbUG0baWJEsGGljezthnA2TnA0YZ+O81ajDOBtm2m6wJautVDhn47lVC5yz
            YZExC+dsWHrIOUw4G1bq1vAgq7UoOGfDurUSTtqYlAk4aWNdxOGcjdOsGXzJaiYUwdl4nsiC4Gz4+e69CM6Gu+UOgrNxPKWeSSPIasILwdnwLM9E
            cDa8wjoQnA1v03UEaWNE1RCkjZkzeyFJG/8HL0FyNkJ8apGcjVDtGaST1bY0krNx/lbZGUM5G3FkRCI5GxFndAgkZyPyHCqOHLI6240hORtnJZ/D
            CP8A
            """),
        ("syncFlush", "text", """
            lNIxagNBDIXh/p1iDuBi3mg0msGtMSRF0uQCGwhmYb0Lxm5yei8+gZ8qgfgq/TmdH8uSvqbr3yF9br/pZ74v+/p9u0zr/D/d5219XY/p45Tya0AR
            xeBA0RC9W4dpqFh4oGrI2KLBRTR8OJqGajgrQkPu1QxdQ83MC4aGgiUIZlHtz92TEJvowTxAMYrhuXRQq4K5jBqglgWZe2ug1gXZozuohcHSIldQ
            K4NWWzHwrTSeAAAA//+V1rGhRSEIA9A+00AIivsv9vm3eXUGsFAPJL9TYotIz0Z26CTo2fhmOEDPRp7Dt/vCs5FXzAFNG8OsC5o2XkQf0LTx7rsN
            ejYYPU+gZ2NvNVmgZ4PMWwQ9G+Q7nSjPxreqA+XZoFrzUJ4Ndik2TDwbPFm8KM8Gz6MOyrPBe/M0yrQxHSOUaeNVRKE8G3vmkSjPRsWMEvJsfIkc
            kGej9t3vgzwbVew3kGdjPXVu0/BslEZ1IM9G9aluyLNRR7yCPBt1ma8g08ZEJiHTxsx2L7Rp4794Bdqzoag5D+3ZUOadQXs2tIs+Ltqzsb91uDXU
            s6GVoUZ7NqStDkJ7NtQbKoX2bKh33RDt2dhJ3jDCHw==
            """),
        ("fullFlush", "text", """
            lNW9apwxEIXh/lzFdwEu5syPRkNaE0gKp8kNbCCYhbUNwW589fnYyu1RJRBvIfRIsuP7x+12PF1e/j4cP9/+HL+v77dz+uvf8+X1+nl5v7693le/
            HT8eD7sPUIx6OHAtYu3YCC3y6GqkFgVXL5QYTU1haVF2MdFaVJUR2Fq0IsoxWtT0JmhidR7uSUI0sZs2oIhiynyDmgqaTzaosSBtrwWWWO3eBWow
            6KstQU0GI5cHqNFgeqWDmg2W5SLcxOq8wwbXbHAtn/O90Gyw07nhoo3tjIaLNsasFly0MT1dcM2GW+1JuGbj3NVmwDUb7uxw+IjVrCJCs3F/qg2h
            2fCs3IPQbHhF2vmZaDZ8MbwRKVbjuRCaDe/mKoRoY5ftRHyx8R8AAP//ldQxagNBDIXh/p1iDrDFSHrSaEgbAk6RNLnABkxY2NgQ7Can95ILBLWC
            r9IvLe31+tk+ttt+Xtr7z9d62X7X23a9tLf1+/zUTs9Np/VusGwv933/my//q8NMVdgsqkwK2GtKYkQHpaaUMSaoNWXqM0GrKXaXAbKokhag15SH
            uYNRU0EdBEdNDZVpYLGN7CIKFtvI7CbwYhvTp3d4rQ12y5jwWhsUGZlwK6o5+oDX2ji2FRrwWhs8yqDDa22QxiC81gZdLA2eRXW8G4XX2jguWVXw
            AA==
            """),
        ("storedBetween", "textNoiseText", """
            lNRBSgQxEIXh/TtFH8BFvUoqlcKtDOhCN16gBZGGdgZk3Hh6m77ByyoQ/kXIl7Ll8rvvy+v6/fmwvNw+lvftvh/bt5+v9br9rfftdj1PH5fnp8XO
            BYpRFguuRYzZJpoWectIdC1qHDkQYlRRgaFFPYMdqUURvTVMLRqthaO0KOlJ0MTqeNyDhGhiJq1AEUWF+QQ1FTSvnqDGgrQ5Bqi5IGfOADUY9JHW
            QU0GWx/eQI0Gu0d3ULPBsD4I12ycf9jgmg2O4XXMC80GszsnXLQxnS3hoo0yiwEXbVRWBlyz4RazOlyzcdxq8h8AAP//AFgCp/24gx9YnmNx0vzz
            szMY+/VbQKsR5csDcBIeRib/vPvCpa2P0o74ppREfLmDvmseUwi+uvoCGAKDjrE+hdmDxA3z09CVhbFJroEp6DT92RRpgW3HfK9mdGm+qgbXp5w1
            Z3NXBnPe0IVUaL1k3Zu8yJA69eF/1htYo+GHJDfSYSQekkP57xrza75ni8O7Vu/PvTD5/aduNy27+M+685UHw1oGW04kFfpPNgz6Q/KgIeuelDQH
            tDtGlvqhy7+W3ylqcsp64W8ONLAPFoZC0ryhGysDGIFnE8aJnF/Fumiy2eDDiW6gkSINpB4DNjyfYqYhuzPpm+qcG/WHccP2eAYqIgaPVuJVTzu9
            qCWhPtPiI4ibI1fJs4346YAhyUIdJ0GvHzuAP7X2aXLcMmPj5cAPNCLPo9/pck1A3JOPJP6a20578sTsf91nDcZUIcuL2DNiQ2A1qUnossu7HMOV
            lHxhWt2OYZN4q9MOxLkCloQAejun3LsDjWRa9bgJxTgyYnKHuE1bqwfvTBh9qK1b2CW61EBYxnZNbnjyIvzjF4m97i8BR1lQUJ4XWFQOx6Kg8gO8
            XanpSmhmMmStsxbWqraIGYZaAKDlElRuXI/t3EnrbAU/lFIl5sMLhKlfQXKQls7DwZ7Qj+CQp9rPHDZdXBBeyi+A7CNh19HNuHHrdSKfuiowVYRF
            kEZj3AX+Kda/AmU9Faf4bOUMCyYC73+zuXS7Eyde6vOayjzo42hDS3+ceSmHxilQWKfkhulBBoAj9UfVJyFFLZ0hcYfWjuqPDh7PAWVQSN9dCZki
            QIYAAAD//5XXwQHEMAgDwb+qASRs3H9jx6UDFZCPM1krRHnNqcrLQnnNqXqnE/Sa802AAL3mlFrzQK851VTsSPGaUydZF/SaU+eVDug1p+7N06DZ
            nOkYgWZzHiMIejb2mVcFejYYM0rIs/EtvYA8G9xzvw/ybJDVbyDPxnrq3AXr2aBGPJBng33YDXk2eFRXkGeDt/IRMm1MZBZk2pjZTY82bfwHfaA9
            GwrOeWjPhjLvDNqzoR0QcdGejX1bp/b3xrOhlaFGezaknaRCezbUO1aI9myoNzeF9mzsl7yXEX4=
            """),
        ("empty", "empty", """
            AwA=
            """),
    ]

    /// The text the vectors were made from.
    static let text = Data((0..<60).map { "\($0) Full Name, Job Title, Organization Name; ID \(String(format: "%06d", $0 * 7919 % 1_000_000))\n" }
        .joined().utf8)

    /// 600 bytes of noise, made the same way as for the vectors.
    static let noise: Data = {
        var state: UInt64 = 11
        return Data((0..<600).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return UInt8(truncatingIfNeeded: state >> 33)
        })
    }()

    static func input(_ kind: String) -> Data {
        switch kind {
        case "text": text
        case "textNoiseText": text.prefix(1500) + noise + text.dropFirst(1500)
        default: Data()
        }
    }

    static func inflate(_ data: Data, expectedSize: Int) throws -> Data {
        try data.withUnsafeBytes { try ZipDeflate.decompress($0, expectedSize: expectedSize) }
    }

    @Test(arguments: vectors.map(\.name))
    func expandsZlibStreams(_ name: String) throws {
        let vector = try #require(Self.vectors.first { $0.name == name })
        let stream = try #require(Data(base64Encoded: vector.base64, options: .ignoreUnknownCharacters))
        let expected = Self.input(vector.input)
        #expect(try Self.inflate(stream, expectedSize: expected.count) == expected)
        // One byte more or less than the stream holds is refused.
        #expect(throws: ZipError.damaged) { try Self.inflate(stream, expectedSize: expected.count + 1) }
        if !expected.isEmpty {
            #expect(throws: ZipError.damaged) { try Self.inflate(stream, expectedSize: expected.count - 1) }
        }
    }

    @Test func expandsWhatFoundationCompresses() throws {
        var random = ZipTestRandom(seed: 9)
        // Long repeats far back (distances near the 32 KB window), runs, text and noise, at many sizes.
        let far = random.bytes(30_000)
        var samples: [Data] = [far + far.prefix(2000), Data(repeating: 7, count: 100_000), Self.text, Self.noise + Self.noise]
        for size in [1, 2, 3, 10, 100, 257, 258, 259, 1000, 4096, 65_535, 65_536, 70_000] {
            var sample = Data()
            while sample.count < size {
                sample.append(random.below(3) == 0 ? random.bytes(1 + random.below(40)) : Self.text.prefix(1 + random.below(200)))
            }
            samples.append(sample.prefix(size))
        }
        for sample in samples {
            let compressed = try (sample as NSData).compressed(using: .zlib) as Data
            #expect(try Self.inflate(compressed, expectedSize: sample.count) == sample)
        }
    }

    @Test func handMadeStreamsCoverTheCorners() throws {
        // A stored block holding "abc" (BFINAL 1, BTYPE 00, then LEN and its complement).
        let stored = Data([0x01, 0x03, 0x00, 0xFC, 0xFF, 0x61, 0x62, 0x63])
        #expect(try Self.inflate(stored, expectedSize: 3) == Data("abc".utf8))
        // The same with a wrong complement.
        #expect(throws: ZipError.damaged) { try Self.inflate(Data([0x01, 0x03, 0x00, 0xFC, 0xFE, 0x61, 0x62, 0x63]), expectedSize: 3) }
        // A stored block cut short.
        #expect(throws: ZipError.damaged) { try Self.inflate(stored.prefix(6), expectedSize: 3) }
        // Block type 3 doesn't exist.
        #expect(throws: ZipError.damaged) { try Self.inflate(Data([0x07, 0x00]), expectedSize: 0) }
        // A last block that isn't final runs off the end.
        #expect(throws: ZipError.damaged) { try Self.inflate(Data([0x02, 0x00]), expectedSize: 0) }
        // Nothing at all.
        #expect(throws: ZipError.damaged) { try Self.inflate(Data(), expectedSize: 0) }
        // A distance reaching back before the start: fixed codes, length 3 (symbol 257), distance 1, nothing written yet.
        // Bits: BFINAL 1, BTYPE 01, then 0000001 (257) and 00000 (distance code 0).
        #expect(throws: ZipError.damaged) { try Self.inflate(Data([0x03, 0x02, 0x00, 0x00]), expectedSize: 3) }
    }

    /// Damaged streams either expand to the size asked for or throw `ZipError.damaged`; they never crash or run past it.
    @Test func damagedStreamsNeverCrash() throws {
        var random = ZipTestRandom(seed: 77)
        var streams: [(Data, Int)] = []
        for vector in Self.vectors {
            guard let stream = Data(base64Encoded: vector.base64, options: .ignoreUnknownCharacters) else { continue }
            streams.append((stream, Self.input(vector.input).count))
        }
        for iteration in 0..<3000 {
            let (original, size) = streams[iteration % streams.count]
            var damaged = original
            if !damaged.isEmpty {
                for _ in 0..<(1 + random.below(4)) {
                    damaged[random.below(damaged.count)] ^= UInt8(truncatingIfNeeded: 1 << random.below(8))
                }
            }
            if iteration % 4 == 0 { damaged = Data(damaged.prefix(random.below(damaged.count + 1))) }
            if iteration % 5 == 0 { damaged = random.bytes(random.below(300)) }
            do {
                let expanded = try Self.inflate(damaged, expectedSize: size)
                #expect(expanded.count == size)
            } catch let error as ZipError {
                #expect(error == .damaged)
            }
        }
    }
}
