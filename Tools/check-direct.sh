#!/bin/bash
# Checks File > Print Directly from the menu to what a printer makes of each card, with no printer.
#
#   Tools/check-direct.sh <DogTags.app> [port] [parts]
#
# The app is a Debug build. It plays the printers itself, but its sandbox doesn't let it open a port, so a relay opens two of this Mac's own
# for it, `port` (9330 unless it's given) and the next, which nothing outside this Mac can reach. No printer is looked for or sent anything.
# `parts` runs only some of the checks; "wire" is the one that needs the relay. Prints what the app does, and exits 1 if anything failed.
set -euo pipefail

fail() { echo "check-direct: $*" >&2; exit 1; }
[ $# -ge 1 ] && [ $# -le 3 ] || fail "usage: Tools/check-direct.sh <DogTags.app> [port] [parts]"
APP="$1/Contents/MacOS/DogTags" PORT="${2:-9330}" PARTS="${3:-}"
[ -x "$APP" ] || fail "there's no app at $1"

WORK=$(mktemp -d) RELAY=""
trap '[ -z "$RELAY" ] || { kill "$RELAY" && wait "$RELAY"; } 2> /dev/null || true; rm -rf "$WORK"' EXIT
xcrun swiftc -swift-version 5 -o "$WORK/relay" "$(dirname "$0")/printer-relay.swift"
"$WORK/relay" "$PORT" > "$WORK/relay.txt" 2>&1 < /dev/null &
RELAY=$!
for _ in $(seq 100); do
    grep -q "Joining" "$WORK/relay.txt" && break
    kill -0 "$RELAY" 2> /dev/null || { cat "$WORK/relay.txt" >&2; fail "the ports couldn't be opened"; }
    sleep 0.1
done

FLAGS=(-DTDirectCheck YES -DTDirectPort "$PORT" -ApplePersistenceIgnoreState YES -NSAppSleepDisabled YES -ShowsSplash NO)
[ -z "$PARTS" ] || FLAGS+=(-DTDirectCheckOnly "$PARTS")
# Two checks of the app at once would share its container, and slow each other down.
for _ in $(seq 600); do pgrep -f '^[^ ]*/MacOS/DogTags .*-DT' > /dev/null || break; sleep 1; done
! pgrep -f '^[^ ]*/MacOS/DogTags .*-DT' > /dev/null || fail "another check of DogTags is still running"
# An app writes to a terminal as it goes, and to a file only at the end. The whole of it takes about half an hour.
perl -e 'alarm shift; exec @ARGV' "${SECONDS_ALLOWED:-3600}" script -q /dev/null "$APP" "${FLAGS[@]}" 2>&1 < /dev/null \
    | perl -ne 'BEGIN { $| = 1 } s/\r//g; print if /DTDirectCheck/' | tee "$WORK/out.txt" || true
[ -s "$WORK/out.txt" ] || fail "the app said nothing; is it a Debug build?"
grep -q "^DTDirectCheck: [0-9]* of [0-9]* checks, passed" "$WORK/out.txt"
