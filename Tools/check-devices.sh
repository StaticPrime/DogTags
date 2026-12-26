#!/bin/bash
# Checks how DogTags finds card printers and talks to them, with no printer.
#
#   Tools/check-devices.sh <DogTags.app> [port] [parts]
#
# The app is a Debug build. Virtual printers listen on nine of this Mac's own ports from `port` on (9310 unless it's given), which nothing
# outside this Mac can reach: one for each way a printer can go wrong, then a Magicard and a slow Evolis that save pictures of the cards
# they're sent. No device is opened, and no queue is given anything. `parts` runs only some of the checks: usb,list. Prints what the app
# does, and exits 1 if anything failed, or if a picture isn't the one the app says there should be.
#
# PICTURES=<folder> keeps the pictures there.
set -euo pipefail

fail() { echo "check-devices: $*" >&2; exit 1; }
[ $# -ge 1 ] && [ $# -le 3 ] || fail "usage: Tools/check-devices.sh <DogTags.app> [port] [parts]"
APP="$1/Contents/MacOS/DogTags" PORT="${2:-9310}" PARTS="${3:-}"
[ -x "$APP" ] || fail "there's no app at $1"

KIT="$(cd "$(dirname "$0")/.." && pwd)/Packages/DogTagsKit"
swift build --package-path "$KIT" --product virtual-card-printer < /dev/null > /dev/null
TOOL="$(swift build --package-path "$KIT" --show-bin-path < /dev/null)/virtual-card-printer"

WORK=$(mktemp -d)
STARTED=()
trap 'kill "${STARTED[@]}" 2> /dev/null || true; wait "${STARTED[@]}" 2> /dev/null || true; rm -rf "$WORK"' EXIT

# start <name> <ports> <arguments>: a virtual printer that writes what it does to <name>.txt, once it's listening on so many ports.
NEXT=$PORT
start() {
    local name="$1" ports="$2"
    shift 2
    "$TOOL" --port "$NEXT" "$@" > "$WORK/$name.txt" 2>&1 < /dev/null &
    STARTED+=($!)
    for _ in $(seq 100); do
        grep -q "port $((NEXT + ports - 1))" "$WORK/$name.txt" && break
        kill -0 $! 2> /dev/null || { cat "$WORK/$name.txt" >&2; fail "the virtual printers didn't start"; }
        sleep 0.1
    done
    NEXT=$((NEXT + ports))
}
start troubles 7 --language evolis --trouble all
start magicard 1 --language magicard --folder "$WORK/magicard"
start evolis 1 --language evolis --slow --folder "$WORK/evolis"

FLAGS=(-DTDevicesCheck YES -DTDevicesPort "$PORT" -ApplePersistenceIgnoreState YES -NSAppSleepDisabled YES -ShowsSplash NO)
[ -z "$PARTS" ] || FLAGS+=(-DTDevicesOnly "$PARTS")
# Two checks of the app at once would share its container, and slow each other down.
for _ in $(seq 300); do pgrep -f '^[^ ]*/MacOS/DogTags .*-DT' > /dev/null || break; sleep 1; done
! pgrep -f '^[^ ]*/MacOS/DogTags .*-DT' > /dev/null || fail "another check of DogTags is still running"
# An app writes to a terminal as it goes, and to a file only at the end.
perl -e 'alarm shift; exec @ARGV' 300 script -q /dev/null "$APP" "${FLAGS[@]}" 2>&1 < /dev/null | tr -d '\r' > "$WORK/out.txt" || true
grep "DTDevicesCheck" "$WORK/out.txt" | grep -v "^DTDevicesCheck: picture " || fail "the app said nothing; is it a Debug build?"
grep -q "^DTDevicesCheck: [0-9]* of [0-9]* checks, passed" "$WORK/out.txt"
case ",${PARTS:-cards}," in *,cards,*) ;; *) exit 0 ;; esac

# What the printers made of the cards. A slow one may still be at the last.
grep "^DTDevicesCheck: picture " "$WORK/out.txt" | cut -d' ' -f3- > "$WORK/pictures.txt" || fail "no cards were sent"
while read -r sum name; do
    for _ in $(seq 60); do grep -q "Saved $(basename "$name")" "$WORK/$(dirname "$name").txt" && break; sleep 1; done
    [ -f "$WORK/$name" ] || fail "$name never came"
    [ "$(shasum -a 256 "$WORK/$name" | cut -d' ' -f1)" = "$sum" ] || fail "$name isn't what was drawn"
done < "$WORK/pictures.txt"
SAVED=$(find "$WORK/magicard" "$WORK/evolis" -name '*.png' | wc -l | tr -d ' ') EXPECTED=$(wc -l < "$WORK/pictures.txt" | tr -d ' ')
[ "$SAVED" = "$EXPECTED" ] || fail "$SAVED sides were printed, not $EXPECTED"
[ "$(grep -c "^Asked" "$WORK/magicard.txt")" = 1 ] || fail "a printer that isn't to be asked anything was asked"
grep -q "ended partway through a job" "$WORK/evolis.txt" || fail "the card that was stopped wasn't cut off"
# The last card sends only its second track. The first is still there from the first card, and the third from the one that was stopped.
[ "$(grep "kept from an earlier card" "$WORK/evolis.txt" | tr -d ' ' | tr '\n' ' ')" = "Track1:keptfromanearliercard Track3:keptfromanearliercard " ] || fail "the tracks that were kept aren't the ones that should be"
! grep -q "SILVA" "$WORK"/*.txt || fail "a stripe's text was told"
[ -z "${PICTURES:-}" ] || { mkdir -p "$PICTURES" && cp -R "$WORK/magicard" "$WORK/evolis" "$PICTURES/"; }
echo "check-devices: $EXPECTED sides came out as they were drawn, passed"
