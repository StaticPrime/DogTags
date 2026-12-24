#!/bin/bash
# Checks that a card printer's driver is given every dot of a badge exactly as DogTags made it.
#
#   Tools/check-card-pages.sh <DogTags.app> <printer.ppd>
#
# The app is a Debug build, and the printer one with 300 dots per inch whose default paper is an upright card. The app
# prints invented badges to PDF files, turned each way on paper turned each way. macOS's own filters then make them into the dots
# they'd hand to the driver, and each is compared to the page the app composed. Nothing is sent to a printer: the filters only
# write files, and neither the driver nor a queue is used. Prints a line for each page, and exits 1 if a dot is different.
set -euo pipefail

fail() { echo "check-card-pages: $*" >&2; exit 1; }
[ $# -eq 2 ] || fail "usage: Tools/check-card-pages.sh <DogTags.app> <printer.ppd>"
APP="$1/Contents/MacOS/DogTags"
[ -x "$APP" ] || fail "there's no app at $1"
[ -f "$2" ] || fail "there's no file at $2"
! pgrep -x DogTags > /dev/null || fail "DogTags is open. Quit it first."

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
"$APP" -DTPrintCheck YES -DTPrintCheckOnly cards -DTCardPages YES -ShowsSplash NO > "$WORK/out.txt" 2> /dev/null || true

python3 -I - "$WORK" "$2" <<'PYTHON'
import base64, os, re, struct, subprocess, sys, zlib

work, ppd = sys.argv[1:]
pages, prints = {}, []
for line in open(os.path.join(work, "out.txt"), encoding="utf-8", errors="replace"):
    if m := re.match(r"DTCardPage (\S+) (\d+) (\d+)x(\d+): (.*)", line):
        pages.setdefault(m[1], {})[int(m[2])] = (int(m[3]), int(m[4]), zlib.decompress(base64.b64decode(m[5]), -15))
    elif m := re.match(r"DTCardPages (\S+) (\S+): (.*)", line):
        prints.append((m[1], m[2], base64.b64decode(m[3])))
if not prints:
    sys.exit("check-card-pages: the app wrote no pages; is it a Debug build?")

def raster(data):
    """The pages of an uncompressed raster, as (width, height, rows of RGB)."""
    order = "<" if data[:4] in (b"3SaR", b"2SaR") else ">"
    at, found = 4, []
    while at + 1796 <= len(data):
        width, height = struct.unpack(order + "II", data[at + 372:at + 380])
        bits, line = struct.unpack(order + "II", data[at + 388:at + 396])
        if bits != 24: sys.exit(f"check-card-pages: the driver takes {bits} bits a dot, not 24")
        at += 1796
        found.append((width, height, [data[at + y * line:at + y * line + width * 3] for y in range(height)]))
        at += height * line
    return found

wrong = 0
for name, turned, pdf in prints:
    path = os.path.join(work, name + ".pdf")
    open(path, "wb").write(pdf)
    options = [] if turned == "-" else ["-o", "orientation-requested=" + turned]
    made = subprocess.run(["/usr/sbin/cupsfilter", "-p", ppd, "-i", "application/pdf", "-m", "application/vnd.cups-raster", *options, path],
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout
    sheets = raster(made)
    for number, (width, height, dots) in sorted(pages[name].items()):
        wide, high, rows = sheets[number - 1]
        bad = 0
        for y in range(high):
            for x in range(wide):
                # An upright card is as it is. A wide one's top edge is along the paper's left edge.
                px, py = (x, y) if width < height else (width - 1 - y, x)
                at = (py * width + px) * 3
                want = dots[at:at + 3] if 0 <= px < width and 0 <= py < height else b"\xff\xff\xff"
                if rows[y][x * 3:x * 3 + 3] != want: bad += 1
        ink = sum(1 for at in range(0, len(dots), 3) if dots[at:at + 3] != b"\xff\xff\xff")
        print(f"{name}, page {number}: {bad} of {wide * high} dots changed; the page is {width} x {height}, {ink} of its dots printed")
        wrong += bad + (ink == 0)
print("check-card-pages: " + ("FAILED" if wrong else "every dot is as it was made"))
sys.exit(1 if wrong else 0)
PYTHON
