#!/bin/sh
# Launch smoke test: starts dist/LiteNotch-bench.app on an empty data
# directory, waits until its socket answers `litenotch status`, checks the
# answer, quits it with SIGTERM and checks that it and its now-playing helper
# are gone. The bench build is the only one that takes LITENOTCH_DATA_DIR,
# so the user's own state and ~/.claude are never touched, and a bench run
# shows no welcome card.
# Usage: scripts/smoke.sh   (after scripts/build-app.sh --bench)
set -eu
cd "$(dirname "$0")/.."
APP="$PWD/dist/LiteNotch-bench.app"
[ -x "$APP/Contents/MacOS/LiteNotch" ] || { echo "smoke: build $APP first (scripts/build-app.sh --bench)" >&2; exit 1; }

# Signature: valid, the hardened runtime on the app and its CLI, and exactly
# the two entitlements CLAUDE.md lists (the audio taps need only a usage
# string in Info.plist, no entitlement).
codesign --verify --strict --deep "$APP" || { echo "smoke: FAIL: codesign --verify --strict" >&2; exit 1; }
for bin in "$APP" "$APP/Contents/Helpers/litenotch"; do
    codesign -dv "$bin" 2>&1 | grep -q 'flags=.*runtime' || { echo "smoke: FAIL: no hardened runtime on $bin" >&2; exit 1; }
done
ENTS=$(codesign -d --entitlements :- "$APP" 2>/dev/null | python3 -c '
import plistlib, sys
print(" ".join(sorted(k for k, v in plistlib.loads(sys.stdin.buffer.read()).items() if v)))')
[ "$ENTS" = "com.apple.security.automation.apple-events com.apple.security.personal-information.calendars" ] ||
    { echo "smoke: FAIL: unexpected entitlements: $ENTS" >&2; exit 1; }
echo "smoke: signature, hardened runtime and entitlements ok"

# Short path: the socket inside must fit a Unix socket address.
DIR=$(mktemp -d /tmp/ln-smoke.XXXXXX)
export LITENOTCH_SOCKET="$DIR/litenotch.sock"
PID=
fail() {
    echo "smoke: FAIL: $*" >&2
    [ -s "$DIR/app.log" ] && sed 's/^/  app: /' "$DIR/app.log" >&2
    exit 1
}
cleanup() {
    [ -n "$PID" ] && kill -9 "$PID" 2>/dev/null || true
    pkill -f "$APP/Contents/Helpers/libnowplaying" 2>/dev/null || true
    rm -rf "$DIR"
}
trap cleanup EXIT

LITENOTCH_DATA_DIR="$DIR" "$APP/Contents/MacOS/LiteNotch" >"$DIR/app.log" 2>&1 &
PID=$!

i=0
until "$APP/Contents/Helpers/litenotch" status >"$DIR/status.json" 2>/dev/null; do
    kill -0 "$PID" 2>/dev/null || fail "the app exited during start-up"
    i=$((i + 1))
    [ "$i" -le 100 ] || fail "no answer on $LITENOTCH_SOCKET after 10 s"
    sleep 0.1
done
python3 -c '
import json, sys
v = json.load(open(sys.argv[1]))
assert isinstance(v, dict) and v, "status is not a JSON object"
' "$DIR/status.json" || fail "status output is not well-formed: $(cat "$DIR/status.json")"
echo "smoke: up after $((i / 10)).$((i % 10)) s, status ok"

kill -TERM "$PID"
i=0
while kill -0 "$PID" 2>/dev/null; do
    i=$((i + 1))
    [ "$i" -le 50 ] || fail "still running 5 s after SIGTERM"
    sleep 0.1
done
wait "$PID" || fail "exited with status $?"
PID=
sleep 0.5 # the helper notices its parent is gone on its next read
if pgrep -f "$APP/Contents/Helpers/libnowplaying" >/dev/null; then
    fail "now-playing helper left running: $(pgrep -lf "$APP/Contents/Helpers/libnowplaying")"
fi
[ -e "$LITENOTCH_SOCKET" ] && fail "socket left behind"
echo "smoke: quit cleanly"
