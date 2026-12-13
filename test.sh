#!/bin/zsh
# Compiles the app's own code with Tests/main.swift and runs it: offline
# checks, then over TCP against a pretend SQ in both fader tapers, and
# a pretend CQ.
set -e
cd "$(dirname "$0")"
CACHE="${TMPDIR:-/tmp}/ms-modcache"
mkdir -p "$CACHE"
[[ -f Sources/MixingSurface/Version.swift ]] || ./build.sh >/dev/null
swiftc -target arm64-apple-macos13 -module-cache-path "$CACHE" -o "$CACHE/ms-tests" \
  Tests/main.swift $(ls Sources/MixingSurface/*.swift | grep -v -e main.swift)
if [[ "$1" == "--dump" ]]; then "$CACHE/ms-tests" --dump $2; exit; fi
talk() {     # talk <name> <port> <what the test gets> -- <what the pretend mixer gets>
  local NAME=$1 PORT=$2 PIPE="$CACHE/fake-$1.in" LOG="$CACHE/fake-$1.log"; shift 2
  local -a TEST; while [[ $1 != -- ]]; do TEST+=("$1"); shift; done; shift
  rm -f "$PIPE"; mkfifo "$PIPE"
  python3 -I Tests/fake_mixer.py $PORT "$@" --log "$LOG" < "$PIPE" > /dev/null &
  local FAKE=$!
  exec 3> "$PIPE"
  sleep 0.7
  local OK=0; "$CACHE/ms-tests" "${TEST[@]/PIPE/$PIPE}" || OK=1
  exec 3>&-; kill $FAKE 2>/dev/null || true
  [[ $OK == 0 ]] || exit 1
  if grep -E "BAD|UNKNOWN|OTHER" "$LOG"; then echo "FAIL: the pretend mixer ($NAME) got messages it doesn't know"; exit 1; fi
}
talk linear 52326 --port 52326 linear PIPE -- linear
talk audio  52327 --port 52327 audio PIPE -- audio --echo
talk cq     52328 --port 52328 audio PIPE --cq -- --cq
talk bridge-sq 51325 --bridge PIPE -- linear
talk bridge-cq 51325 --bridge PIPE --cq -- --cq
echo "All tests passed."
