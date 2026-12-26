#!/bin/bash
# Checks how DogTags finds card printers and talks to them, with no printer.
#
#   Tools/check-devices.sh <DogTags.app> [port] [parts]
#
# The app is a Debug build. Virtual printers, one for each way a printer can go wrong, listen on seven of this Mac's own ports from
# `port` on (9310 unless it's given), which nothing outside this Mac can reach. No device is opened, and no queue is given anything.
# `parts` runs only some of the checks: usb,list. Prints what the app does, and exits 1 if anything failed.
set -euo pipefail

fail() { echo "check-devices: $*" >&2; exit 1; }
[ $# -ge 1 ] && [ $# -le 3 ] || fail "usage: Tools/check-devices.sh <DogTags.app> [port] [parts]"
APP="$1/Contents/MacOS/DogTags" PORT="${2:-9310}" PARTS="${3:-}"
[ -x "$APP" ] || fail "there's no app at $1"

KIT="$(cd "$(dirname "$0")/.." && pwd)/Packages/DogTagsKit"
swift build --package-path "$KIT" --product virtual-card-printer < /dev/null > /dev/null
TOOL="$(swift build --package-path "$KIT" --show-bin-path < /dev/null)/virtual-card-printer"

WORK=$(mktemp -d)
"$TOOL" --language evolis --port "$PORT" --trouble all > "$WORK/printers.txt" 2>&1 < /dev/null &
PRINTERS=$!
trap 'kill $PRINTERS 2> /dev/null || true; wait $PRINTERS 2> /dev/null || true; rm -rf "$WORK"' EXIT
for _ in $(seq 50); do
    grep -q "$((PORT + 6))" "$WORK/printers.txt" && break
    kill -0 $PRINTERS 2> /dev/null || { cat "$WORK/printers.txt" >&2; fail "the virtual printers didn't start"; }
    sleep 0.1
done

FLAGS=(-DTDevicesCheck YES -DTDevicesPort "$PORT" -ApplePersistenceIgnoreState YES -NSAppSleepDisabled YES -ShowsSplash NO)
[ -z "$PARTS" ] || FLAGS+=(-DTDevicesOnly "$PARTS")
# Two checks of the app at once would share its container, and slow each other down.
for _ in $(seq 300); do pgrep -f '^[^ ]*/MacOS/DogTags .*-DT' > /dev/null || break; sleep 1; done
! pgrep -f '^[^ ]*/MacOS/DogTags .*-DT' > /dev/null || fail "another check of DogTags is still running"
# An app writes to a terminal as it goes, and to a file only at the end.
perl -e 'alarm shift; exec @ARGV' 300 script -q /dev/null "$APP" "${FLAGS[@]}" > "$WORK/out.txt" 2>&1 < /dev/null || true
grep "DTDevicesCheck" "$WORK/out.txt" | tr -d '\r' || fail "the app said nothing; is it a Debug build?"
grep -q "^DTDevicesCheck: [0-9]* of [0-9]* checks, passed" "$WORK/out.txt"
