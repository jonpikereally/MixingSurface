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
  if grep -E "WRITE|SOLO|^SET" "$LOG"; then echo "FAIL: the app tried to change something on the SQ"; exit 1; fi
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
sets() { grep "^SET " "$CACHE/native-$1.log" | cut -d' ' -f2- | tr '\n' ' '; }
[[ "$(sets bridge)" == "COMP 00 1 HPF-FREQ 00 26006 LM-GAIN 00 32256 GATE 00 1 RATIO 00 22 " ]] || { echo "FAIL: the app sent other settings: $(sets bridge)"; exit 1; }
control() { MS_PROBE_NATIVE_PORT=$1 MixingSurface.app/Contents/MacOS/MixingSurface --sq-control-test 127.0.0.1 ip45 "${@:2}" > "$CACHE/control.txt"; }
control 52342 --look || { echo "FAIL: control test, looking"; exit 1; }
[[ -z "$(sets wrong)" ]] || { echo "FAIL: --look changed something"; exit 1; }
control 52342 comp hpfFreq lfGain compRatio gateHold compGain hpfSlope lmWidth=1 compAttack=21823 || { cat "$CACHE/control.txt"; echo "FAIL: control test"; exit 1; }
if control 52342 compRatio=41; then echo "FAIL: a number out of range should be refused"; exit 1; fi
[[ "$(sets wrong)" == "COMP 2C 0 COMP 2C 1 HPF-FREQ 2C 26006 HPF-FREQ 2C 21398 LF-GAIN 2C 31232 LF-GAIN 2C 32768 RATIO 2C 26 RATIO 2C 20 GATE-HOLD 2C 32633 GATE-HOLD 2C 30840 MAKE-UP 2C 33536 MAKE-UP 2C 32768 HPF-SLOPE 2C 2 HPF-SLOPE 2C 1 LM-WIDTH 2C 1 " ]] || { echo "FAIL: the control test should move each once and put it back, or leave it when told a number: $(sets wrong)"; exit 1; }
python3 -I Tests/fake_sq_native.py 52343 --stuck --log "$CACHE/native-stuck.log" & STUCK=$!
sleep 0.5
if control 52343 eq gate; then echo "FAIL: the control test should stop when nothing changes"; exit 1; fi
[[ "$(sets stuck)" == "EQ 2C 0 " ]] || { echo "FAIL: it should stop after the first: $(sets stuck)"; exit 1; }
kill $STUCK 2>/dev/null || true
echo "controls: ok"
probe 52342 "64 of 65 match"; grep -q "Ip 3: .* muted" "$CACHE/probe.txt"; echo "probe finds a difference: ok"
kill $NATIVE $MIDI $WRONG 2>/dev/null || true
if grep -h WRITE "$CACHE"/native-*.log; then echo "FAIL: the app tried to change something on the SQ"; exit 1; fi
talk bridge-cq 51325 --bridge PIPE --cq -- --cq
echo "All tests passed."
