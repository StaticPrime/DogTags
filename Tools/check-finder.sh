#!/bin/bash
# Checks the two extensions that show badges in Finder, without Finder.
#
#   Tools/check-finder.sh <DogTags.app> [badge…]
#
# The app is a Debug or a Release build, and isn't opened or built. Nothing is registered with macOS: a small program loads each
# extension's own code, asks it what Finder would, and looks at the answer. It can't write files or reach the network, as the extensions
# needn't. The files are made here: badges with invented people, damaged ones, and ones crafted to take long or a lot of memory. Prints
# a line for each check, and exits 1 if one failed. With badges of your own, it only makes pictures of those.
#
# PICTURES=<folder> keeps the pictures there.
set -euo pipefail

fail() { echo "check-finder: $*" >&2; exit 1; }
[ $# -ge 1 ] || fail "usage: Tools/check-finder.sh <DogTags.app> [badge…]"
APP="$1"
shift
[ -d "$APP/Contents/PlugIns/Thumbnails.appex" ] && [ -d "$APP/Contents/PlugIns/Preview.appex" ] || fail "there's no app with both extensions at $APP"
[ -z "${PICTURES:-}" ] || mkdir -p "$PICTURES"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/badges" "$WORK/pictures"

cat > "$WORK/asker.swift" <<'SWIFT'
import AppKit
import QuickLookThumbnailing
import QuickLookUI

// asker <extension's code> icon|space <edge> <scale> <folder for pictures> <badge…>: a line for each badge with what the extension answered.

final class IconRequest: QLFileThumbnailRequest {
    let file: URL, edge: CGFloat, pixels: CGFloat
    init(_ file: URL, edge: CGFloat, pixels: CGFloat) { (self.file, self.edge, self.pixels) = (file, edge, pixels) }
    override var fileURL: URL { file }
    override var maximumSize: CGSize { CGSize(width: edge, height: edge) }
    override var minimumSize: CGSize { .zero }
    override var scale: CGFloat { pixels }
}

final class SpaceRequest: QLFilePreviewRequest {
    let file: URL
    init(_ file: URL) { self.file = file }
    override var fileURL: URL { file }
}

func memory() -> Double {
    var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
    _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
    return Double(info.ledger_phys_footprint_peak) / 1_048_576
}

/// The picture Finder would show, drawn as it would have it drawn.
func picture(_ reply: QLThumbnailReply, _ scale: CGFloat) -> CGImage? {
    guard let size = (reply.value(forKey: "contextSize") as? NSValue)?.sizeValue, let block = reply.value(forKey: "drawingBlock") ?? reply.value(forKey: "drawInContextBlock"),
          let context = CGContext(data: nil, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
    typealias Drawing = @convention(block) (CGContext) -> Bool
    return unsafeBitCast(block as AnyObject, to: Drawing.self)(context) ? context.makeImage() : nil
}

func picture(_ reply: QLPreviewReply) -> CGImage? {
    guard let block = reply.value(forKey: "dataCreationBlock") else { return nil }
    typealias Making = @convention(block) (QLPreviewReply, UnsafeMutablePointer<NSError?>?) -> NSData?
    guard let data = unsafeBitCast(block as AnyObject, to: Making.self)(reply, nil), let source = CGImageSourceCreateWithData(data, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

setvbuf(stdout, nil, _IOLBF, 0)
let arguments = CommandLine.arguments, isIcon = arguments[2] == "icon", edge = CGFloat(Double(arguments[3])!), scale = CGFloat(Double(arguments[4])!)
guard dlopen(arguments[1], RTLD_NOW) != nil else { print("no code: \(String(cString: dlerror()))"); exit(3) }
guard let found = NSClassFromString(isIcon ? "Thumbnails.ThumbnailProvider" : "Preview.PreviewProvider") as? NSObject.Type else { print("no provider"); exit(3) }
for path in arguments.dropFirst(6) { autoreleasepool {
    let file = URL(fileURLWithPath: path), name = file.deletingPathExtension().lastPathComponent, start = DispatchTime.now().uptimeNanoseconds
    let isAnswered = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var image: CGImage?
    let provider = found.init()
    if isIcon, let provider = provider as? QLThumbnailProvider {
        provider.provideThumbnail(for: IconRequest(file, edge: edge, pixels: scale)) { reply, _ in
            image = reply.flatMap { picture($0, scale) }
            isAnswered.signal()
        }
    } else if let provider = provider as? QLPreviewProvider & QLPreviewingController {
        provider.providePreview?(for: SpaceRequest(file)) { reply, _ in
            image = reply.flatMap { picture($0) }
            isAnswered.signal()
        }
    }
    let isInTime = isAnswered.wait(timeout: .now() + 60) == .success
    let took = Int(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
    var middle = "-"
    if let image {
        if arguments[5] != "-" {
            // Handed over as text: this program can't write a file.
            let data = NSMutableData(), destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
            print("picture \(name)-\(arguments[2])-\(Int(edge * scale)) \((data as Data).base64EncodedString())")
        }
        var dot = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &dot, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .none
        // Three quarters across the card's own middle line, or for both sides, the front's.
        context.draw(image, in: CGRect(x: -image.width * 3 / 4, y: isIcon ? -image.height / 2 : -image.height * 3 / 4, width: image.width, height: image.height))
        middle = dot.prefix(3).map { String(format: "%02X", $0) }.joined()
    }
    print("answer \(name) \(isInTime ? image.map { "\($0.width)x\($0.height)" } ?? "none" : "late") \(took) \(Int(memory())) \(middle)")
} }
SWIFT
xcrun swiftc -swift-version 5 -suppress-warnings -o "$WORK/asker" "$WORK/asker.swift" < /dev/null

python3 -I - "$WORK" "$APP" "${PICTURES:-}" "$@" <<'PYTHON'
import base64, json, os, plistlib, shutil, struct, subprocess, sys, zipfile, zlib

work, app, keep, own = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
failures = checks = 0

def check(what, passed, detail=""):
    global checks, failures
    checks += 1
    failures += not passed
    print(f"{'ok    ' if passed else 'FAILED'}  {what}{'  (' + str(detail) + ')' if detail != '' else ''}", flush=True)

# The extensions as they are in the app.
def info(bundle):
    with open(os.path.join(bundle, "Contents/Info.plist"), "rb") as file: return plistlib.load(file)
mine = info(app)
badge = next(kind["UTTypeIdentifier"] for kind in mine["UTExportedTypeDeclarations"] if kind["UTTypeTagSpecification"]["public.filename-extension"] == ["dogtags"])
for name, point in [("Thumbnails", "com.apple.quicklook.thumbnail"), ("Preview", "com.apple.quicklook.preview")]:
    extension = f"{app}/Contents/PlugIns/{name}.appex"
    its = info(extension)
    asks = its["NSExtension"]
    check(f"{name} is for badges", asks["NSExtensionPointIdentifier"] == point and asks["NSExtensionAttributes"]["QLSupportedContentTypes"] == [badge])
    check(f"{name} has the app's version", all(its[key] == mine[key] for key in ["CFBundleShortVersionString", "CFBundleVersion"]), its["CFBundleShortVersionString"])
    signed = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", extension], capture_output=True).stdout
    rights = plistlib.loads(signed) if signed else {}
    rights.pop("com.apple.security.get-task-allow", None)
    check(f"{name} is sandboxed, and may only read what it's given",
          rights == {"com.apple.security.app-sandbox": True, "com.apple.security.files.user-selected.read-only": True}, "" if rights else "no entitlements")

def code(name):
    """An extension's code, to be loaded. A Debug build has it in a library. A Release build's is a program, which no other can load, so a copy is
    marked as a part of one. It's only loaded here."""
    folder = f"{app}/Contents/PlugIns/{name}.appex/Contents/MacOS"
    if os.path.exists(f"{folder}/{name}.debug.dylib"): return f"{folder}/{name}.debug.dylib"
    copy = f"{work}/{name}.bundle"
    subprocess.run(["lipo", f"{folder}/{name}", "-thin", "arm64", "-output", copy], stderr=subprocess.DEVNULL).returncode and shutil.copy(f"{folder}/{name}", copy)
    with open(copy, "r+b") as file:
        data = bytearray(file.read())
        assert struct.unpack_from("<I", data)[0] == 0xFEEDFACF
        struct.pack_into("<I", data, 12, 8)
        file.seek(0)
        file.write(data)
    subprocess.run(["codesign", "--force", "--sign", "-", copy], check=True, capture_output=True)
    return copy

def ask(name, what, edge, scale, badges, seconds=120):
    """What an extension answers for some badges: by name, its size, the milliseconds and megabytes it took, and the color in the front's middle."""
    rules = "(version 1)(allow default)(deny network*)(deny file-write* (require-not (literal \"/dev/null\")))"
    made = subprocess.run(["sandbox-exec", "-p", rules, f"{work}/asker", codes[name], what, str(edge), str(scale), "-" if not keep else "yes", *badges],
                          capture_output=True, text=True, timeout=seconds)
    answers = {}
    for line in made.stdout.splitlines():
        words = line.split(" ")
        if words[0] == "answer": answers[" ".join(words[1:-4])] = (words[-4], int(words[-3]), int(words[-2]), words[-1])
        elif words[0] == "picture":
            with open(os.path.join(keep, " ".join(words[1:-1]) + ".png"), "wb") as file: file.write(base64.b64decode(words[-1]))
        else: print("  " + line)
    return answers, made.returncode

codes = {name: code(name) for name in ["Thumbnails", "Preview"]}

if own:
    for name, what, edges in [("Thumbnails", "icon", [(16, 1), (32, 2), (128, 2), (512, 2)]), ("Preview", "space", [(0, 1)])]:
        for edge, scale in edges:
            for badge, (size, took, memory, _) in ask(name, what, edge, scale, own)[0].items():
                check(f"{badge}, {what} {edge * scale or ''}", size not in ("none", "late"), f"{size}, {took} ms, {memory} MB")
    sys.exit(1 if failures else 0)

# The badges. Their people are invented.
def layer(kind, content, x, y, width, height, **more):
    return dict(name=kind, content={"type": kind, kind: content}, placement=dict(x=x, y=y, width=width, height=height), **more)
def box(color, *frame, **more): return layer("shape", dict(kind="rectangle", fill=dict(type="solid", color=color)), *frame, **more)
def words(string, *frame, **more): return layer("text", dict(string=string, font=dict(name="HelveticaNeue-Bold", family="Helvetica Neue", size=14)), *frame, **more)
def design(layers, color="#2050C0", back=None, **more):
    made = dict(formatVersion=6, orientation="landscape", front=dict(background=dict(type="solid", color=color), layers=layers), **more)
    if back: made["back"] = dict(background=dict(type="solid", color=back), layers=[])
    return made
def write(name, contents, files={}):
    path = f"{work}/badges/{name}.dogtags"
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as file:
        file.writestr("badge.json", contents if isinstance(contents, str) else json.dumps(contents))
        for entry, data in files.items(): file.writestr(zipfile.ZipInfo(entry), data)
    return path
def png(width, height, depth=8, kind=6, row=None):
    def chunk(name, data): return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))
    row = b"\0" + (row or b"\x00\xCC\x00\xFF" * width)
    packed = zlib.compressobj(1)
    body = b"".join(packed.compress(row) for _ in range(height)) + packed.flush()
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, depth, kind, 0, 0, 0)) + chunk(b"IDAT", body) + chunk(b"IEND", b"")

people = [dict(id="%08X-0000-4000-8000-000000000000" % number, values={"11111111-0000-4000-8000-000000000000": "Ana Silva"}) for number in range(125)]
fields = [dict(id="11111111-0000-4000-8000-000000000000", name="Full Name", kind="text")]
name = [words("{Full Name}", 5, 5, 50, 10)]
good = {
    "plain": write("plain", design(name)),
    "white": write("white", design([], color="#FFFFFF")),
    "tall": write("tall", dict(design([box("#E02020", 5, 5, 20, 20)]), orientation="portrait")),
    "both sides": write("both sides", design([box("#E02020", 5, 25, 20, 20)], back="#20A040", data=dict(fields=fields), contents=dict(records=125)),
                        {"records/records.json": json.dumps(dict(records=people))}),
    "with a picture": write("with a picture", design(name + [layer("image", dict(asset="a.png", pixelWidth=60, pixelHeight=40), 5, 20, 20, 20)]), {"assets/a.png": png(60, 40)}),
}
own_picture = write("own picture", design([]), {"preview.png": png(512, 323)})
large = write("large", design(name), {**{f"records/photos/{number:064x}.jpg": os.urandom(1 << 20) for number in range(50)}, "preview.png": png(512, 323)})
large_drawn = write("large drawn", design(name), {f"records/photos/{number:064x}.jpg": os.urandom(1 << 20) for number in range(50)})
bad = {
    "not a badge": write("not a badge", dict(hello=1)),
    "too many values": write("too many values", '{"formatVersion":6,"front":{"layers":[' + "0," * 1_000_000 + "0]}}"),
    "too deep": write("too deep", '{"formatVersion":6,"front":' + "[" * 50_000 + "]" * 50_000 + "}"),
    "huge picture": write("huge picture", design([layer("image", dict(asset="a.png", pixelWidth=9, pixelHeight=9), 0, 0, 85, 54)]), {"assets/a.png": png(20_000, 20_000, 1, 0, bytes(2_500))}),
    "sliver": write("sliver", dict(design([]), stock=dict(id="custom", width=100_000, height=1))),
}
with open(f"{work}/badges/noise.dogtags", "wb") as file: file.write(os.urandom(100_000))
bad["noise"] = f"{work}/badges/noise.dogtags"
bad["gone"] = f"{work}/badges/gone.dogtags"
slow = {
    "shadows": write("shadows", design([box("#103060", number % 40, number % 20, 40, 30, opacity=0.5, shadow=dict(blur=10_000, offsetX=5)) for number in range(5_000)])),
    "texts": write("texts", design([words(f"Row {number}", number % 60, number % 40, 9, 3) for number in range(3_000)])),
}

def close(color, wanted): return color != "-" and all(abs(int(color[at:at + 2], 16) - int(wanted[at:at + 2], 16)) <= 4 for at in (0, 2, 4))

# Icons.
for edge, scale in [(16, 1), (32, 1), (128, 2), (512, 2), (1024, 2)]:
    answers, _ = ask("Thumbnails", "icon", edge, scale, good.values())
    pixels = edge * scale
    short = round(pixels * 53.98 / 85.6)
    for badge in good:
        size, took, memory, color = answers.get(badge, ("nothing", 0, 0, "-"))
        shape = f"{short}x{pixels}" if badge == "tall" else f"{pixels}x{short}"
        check(f"{badge}, {pixels} pixels", size == shape and close(color, "FFFFFF" if badge == "white" else "2050C0"), f"{size}, {took} ms, {memory} MB")
answers, _ = ask("Thumbnails", "icon", 256, 2, [own_picture, large, large_drawn])
check("the file's own picture is shown", close(answers["own picture"][3], "00CC00"), f"{answers['own picture'][1]} ms")
check("a 50 MB badge takes no time or memory", close(answers["large"][3], "00CC00") and answers["large drawn"][0] == "512x323" and answers["large drawn"][2] < 100,
      f"{answers['large'][1]} ms, drawn {answers['large drawn'][1]} ms, {answers['large drawn'][2]} MB")

# The space bar.
answers, _ = ask("Preview", "space", 0, 1, good.values())
for badge, shape, color in [("plain", "1728x1137", "2050C0"), ("both sides", "1728x2350", "2050C0"), ("tall", "1137x1728", "2050C0"), ("white", "1728x1137", "FFFFFF")]:
    size, took, memory, found = answers.get(badge, ("nothing", 0, 0, "-"))
    check(f"{badge}, for the space bar", size == shape and (badge == "tall" or close(found, color)), f"{size}, {took} ms, {memory} MB")

# What came from somebody else.
for name, what in [("Thumbnails", "icon"), ("Preview", "space")]:
    answers, ended = ask(name, what, 256, 2, [*bad.values(), *slow.values(), good["plain"]])
    for badge in bad:
        size, took, memory, _ = answers.get(badge, ("nothing", 0, 0, "-"))
        check(f"{badge}, {what}", size == "none", f"{size}, {took} ms, {memory} MB")
    for badge in slow:
        size, took, memory, _ = answers.get(badge, ("nothing", 0, 0, "-"))
        check(f"{badge}, {what}: answered in time", size not in ("late", "nothing") and took < 8_000 and memory < 600, f"{size}, {took} ms, {memory} MB")
    # What drawing keeps is thrown away after each, so it's drawn from nothing again.
    size, _, _, color = answers.get("plain", ("nothing", 0, 0, "-"))
    check(f"a good one after those, {what}", ended == 0 and size == ("512x323" if what == "icon" else "1728x1137") and close(color, "2050C0"), size)

print(f"check-finder: {checks} checks, " + (f"{failures} FAILED" if failures else "passed"))
sys.exit(1 if failures else 0)
PYTHON
