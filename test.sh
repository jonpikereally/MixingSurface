#!/bin/zsh
# Compiles the app's own code with Tests/main.swift and runs it: offline
# checks, then over TCP against the pretend SQ in both fader tapers.
set -e
cd "$(dirname "$0")"
CACHE="${TMPDIR:-/tmp}/ms-modcache"
mkdir -p "$CACHE"
[[ -f Sources/MixingSurface/Version.swift ]] || ./build.sh >/dev/null
swiftc -target arm64-apple-macos13 -module-cache-path "$CACHE" -o "$CACHE/ms-tests" \
  Tests/main.swift $(ls Sources/MixingSurface/*.swift | grep -v -e main.swift)
if [[ "$1" == "--dump" ]]; then "$CACHE/ms-tests" --dump; exit; fi
PORT=52325
for LAW in linear audio; do
  PORT=$((PORT + 1))
  PIPE="$CACHE/fake-$LAW.in"; rm -f "$PIPE"; mkfifo "$PIPE"
  EXTRA=(); [[ $LAW == audio ]] && EXTRA=(--echo)
  python3 -I Tests/fake_sq.py $PORT $LAW $EXTRA --log "$CACHE/fake-$LAW.log" < "$PIPE" > /dev/null &
  FAKE=$!
  exec 3> "$PIPE"
  sleep 0.7
  "$CACHE/ms-tests" --port $PORT $LAW "$PIPE" || { exec 3>&-; kill $FAKE; exit 1; }
  exec 3>&-; kill $FAKE 2>/dev/null || true
  if grep -E "BAD|UNKNOWN|OTHER" "$CACHE/fake-$LAW.log"; then echo "FAIL: the pretend SQ got messages it doesn't know"; exit 1; fi
done
PIPE="$CACHE/fake-bridge.in"; rm -f "$PIPE"; mkfifo "$PIPE"
python3 -I Tests/fake_sq.py 51325 linear --log "$CACHE/fake-bridge.log" < "$PIPE" > /dev/null &
FAKE=$!
exec 3> "$PIPE"
sleep 0.7
"$CACHE/ms-tests" --bridge "$PIPE" || { exec 3>&-; kill $FAKE; exit 1; }
exec 3>&-; kill $FAKE 2>/dev/null || true
echo "All tests passed."
