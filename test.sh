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
# A failed test mustn't leave a pretend mixer running.
trap 'kill $(jobs -p) 2>/dev/null || true' EXIT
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
native() {   # native <port> <expected> [pretend SQ options]: reading names; nothing may be written
  local PORT=$1 WANT=$2 LOG="$CACHE/native-$2.log"; shift 2
  python3 -I Tests/fake_sq_native.py $PORT "$@" --log "$LOG" & local FAKE=$!
  sleep 0.5
  local OK=0; "$CACHE/ms-tests" --native $PORT $WANT || OK=1
  kill $FAKE 2>/dev/null || true
  [[ $OK == 0 ]] || exit 1
  if grep -E "WRITE|SOLO|EQ|GATE|COMP" "$LOG"; then echo "FAIL: the app tried to change something on the SQ"; exit 1; fi
}
native 52331 ok
native 52332 MS-208 --size 97400
native 52333 MS-207 --hang-up
python3 -I Tests/fake_sq_native.py 51326 --log "$CACHE/native-bridge.log" & NATIVE=$!
talk bridge-sq 51325 --bridge PIPE -- linear
# The probe, on the real app: everything matches, then one thing doesn't.
probe() {
  MS_PROBE_STAY=1 MS_PROBE_FOLDER="$CACHE" MS_PROBE_NATIVE_PORT=$1 MS_PROBE_MIDI_PORT=52341 \
    MixingSurface.app/Contents/MacOS/MixingSurface --sq-probe 127.0.0.1 > "$CACHE/probe.txt" || true
  grep -q "$2" "$CACHE/probe.txt" || { cat "$CACHE/probe.txt"; echo "FAIL: probe should say '$2'"; exit 1; }
}
python3 -I Tests/fake_mixer.py 52341 linear --log "$CACHE/fake-probe.log" < /dev/null > /dev/null & MIDI=$!
python3 -I Tests/fake_sq_native.py 52342 --wrong --log "$CACHE/native-wrong.log" & WRONG=$!
sleep 0.5
probe 51326 "65 of 65 match"; echo "probe: ok"
MS_PROBE_NATIVE_PORT=52342 MixingSurface.app/Contents/MacOS/MixingSurface --sq-solo-test 127.0.0.1 ip45 > "$CACHE/solo.txt" || { cat "$CACHE/solo.txt"; echo "FAIL: solo test"; exit 1; }
[[ "$(grep SOLO "$CACHE/native-wrong.log" | tr '\n' ' ')" == "SOLO 2C 1 SOLO 2C 0 " ]] || { echo "FAIL: the solo test should send one on and one off"; exit 1; }
[[ "$(grep SOLO "$CACHE/native-bridge.log" | tr '\n' ' ')" == "SOLO 00 1 SOLO 00 0 SOLO 01 1 SOLO 01 0 " ]] || { echo "FAIL: the app sent other solos"; exit 1; }
echo "solo: ok"
MS_PROBE_NATIVE_PORT=52342 MixingSurface.app/Contents/MacOS/MixingSurface --sq-switch-test 127.0.0.1 ip45 eq gate comp > "$CACHE/switch.txt" || { cat "$CACHE/switch.txt"; echo "FAIL: switch test"; exit 1; }
flips() { grep -E "^(EQ|GATE|COMP) " "$CACHE/native-$1.log" | tr '\n' ' '; }
[[ "$(flips wrong)" == "EQ 2C 1 EQ 2C 0 GATE 2C 1 GATE 2C 0 COMP 2C 0 COMP 2C 1 " ]] || { echo "FAIL: the switch test should flip each once and put it back"; exit 1; }
[[ "$(flips bridge)" == "EQ 00 1 GATE 00 1 COMP 00 1 GATE 00 0 " ]] || { echo "FAIL: the app sent other switches"; exit 1; }
echo "switches: ok"
probe 52342 "64 of 65 match"; grep -q "Ip 3: .* muted" "$CACHE/probe.txt"; echo "probe finds a difference: ok"
kill $NATIVE $MIDI $WRONG 2>/dev/null || true
if grep -h WRITE "$CACHE"/native-*.log; then echo "FAIL: the app tried to change something on the SQ"; exit 1; fi
talk bridge-cq 51325 --bridge PIPE --cq -- --cq
echo "All tests passed."
