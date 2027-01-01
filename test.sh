#!/bin/zsh
# Compiles the app's own code with Tests/main.swift and runs it: offline
# checks, then over TCP against a pretend SQ in both fader tapers, and
# a pretend CQ.
#
#   ./test.sh          the Mac app
#   ./test.sh --pi     the same checks on the Raspberry Pi's sockets and its
#                      command-line program, built for this Mac, then the
#                      Pi's own: MIDI files, settings, starting and stopping
set -e
setopt extendedglob
cd "$(dirname "$0")"
# The app in a synced folder may be the one in use, so it's never rebuilt there.
if [[ "$PWD" == */CloudStorage/* ]]; then echo "Not in this folder: copy the project to \$TMPDIR first (AGENTS.md, section 4)."; exit 1; fi
CACHE="${TMPDIR:-/tmp}/ms-modcache"
mkdir -p "$CACHE"
# A failed test mustn't leave a pretend mixer running.
# (zsh's $(jobs -p) is empty in here, so they're listed by hand.)
typeset -a FAKES
trap 'kill $FAKES $TURN 2>/dev/null || true' EXIT
python3 -I Tests/turn.py > "$CACHE/turn-$$" & TURN=$!
until grep -q go "$CACHE/turn-$$"; do sleep 0.2; done
rm -f "$CACHE/turn-$$"
# A copy with Version.swift but no app (as after a release) still needs the app for the probe checks.
[[ -f Sources/Core/Version.swift && -d MixingSurface.app ]] || ./build.sh >/dev/null
# On Linux Timer(timeInterval:) goes off at once, then keeps time. These tests run on a Mac, where it waits.
if grep -rn "Timer(timeInterval:[^)]*repeats" Sources/{Core,Pi} | grep -v "//.*Timer(timeInterval"; then echo "FAIL: use Timer(fire:interval:repeats:), because that goes off at once on a Raspberry Pi"; exit 1; fi
BUILD=(swiftc -target arm64-apple-macos13 -module-cache-path "$CACHE")
# The tests keep their own files, never the app's real settings and layouts.
export MS_FOLDER="$CACHE/mac-data"; rm -rf "$MS_FOLDER"
APP=MixingSurface.app/Contents/MacOS/MixingSurface SOCKETS=Mac
if [[ "$1" == "--pi" ]]; then
  SOCKETS=Pi APP="$CACHE/mixingsurface-pi"
  "${BUILD[@]}" -o "$APP" Sources/{Core,Pi}/*.swift
  "${BUILD[@]}" -o "$CACHE/pi-tests" Tests/pi/main.swift Sources/Core/*.swift Sources/Pi/^main.swift
  "$CACHE/pi-tests" || exit 1
fi
"${BUILD[@]}" -o "$CACHE/ms-tests" Tests/main.swift Sources/Core/*.swift Sources/Mac/^(main|TCPStream).swift Sources/$SOCKETS/TCPStream.swift
if [[ "$1" == "--dump" ]]; then "$CACHE/ms-tests" --dump $2; exit; fi
talk() {     # talk <name> <port> <what the test gets> -- <what the pretend mixer gets>
  local NAME=$1 PORT=$2 PIPE="$CACHE/fake-$1.in" LOG="$CACHE/fake-$1.log"; shift 2
  local -a TEST; while [[ $1 != -- ]]; do TEST+=("$1"); shift; done; shift
  rm -f "$PIPE"; mkfifo "$PIPE"
  python3 -I Tests/fake_mixer.py $PORT "$@" --log "$LOG" < "$PIPE" > /dev/null &
  local FAKE=$!; FAKES+=($FAKE)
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
native() {   # native <sq|cq> <port> <expected> [pretend mixer's options]: reading names; nothing may be written
  local KIND=$1 PORT=$2 WANT=$3 LOG="$CACHE/native-$1-$2.log"; shift 3
  python3 -I Tests/fake_${KIND}_native.py $PORT "$@" --log "$LOG" & local FAKE=$!; FAKES+=($FAKE)
  sleep 0.5
  local OK=0; "$CACHE/ms-tests" --native $PORT $WANT --$KIND || OK=1
  kill $FAKE 2>/dev/null || true
  [[ $OK == 0 ]] || exit 1
  if grep -E "WRITE|SOLO|^SET" "$LOG"; then echo "FAIL: the app tried to change something on the mixer"; exit 1; fi
}
rm -f "$CACHE"/native-*.log(N)
native sq 52331 ok
native sq 52332 MS-208 --size 97400
native sq 52333 MS-207 --hang-up
native cq 52334 ok
native cq 52335 MS-208 --size 42900
native cq 52336 MS-209 --taken
native cq 52337 MS-209 --reset
PIPE="$CACHE/fake-extender.in"; rm -f "$PIPE" "$CACHE/extender.log"; mkfifo "$PIPE"
python3 -I Tests/fake_extender.py 52350 --log "$CACHE/extender.log" < "$PIPE" & EXTENDER=$!; FAKES+=($EXTENDER)
exec 3> "$PIPE"
sleep 0.5
"$CACHE/ms-tests" --extender 52350 "$PIPE" "$CACHE/extender.log" || exit 1
exec 3>&-; kill $EXTENDER 2>/dev/null || true
if grep BAD "$CACHE/extender.log"; then echo "FAIL: the pretend Extender got something it doesn't know"; exit 1; fi
python3 -I Tests/fake_find.py 52338 --log "$CACHE/find.log" & FIND=$!; FAKES+=($FIND)
sleep 0.5
"$CACHE/ms-tests" --find 52338 || exit 1
kill $FIND 2>/dev/null || true
if grep BAD "$CACHE/find.log"; then echo "FAIL: the search asked something else"; exit 1; fi
PIPE="$CACHE/fake-dmix.in"; rm -f "$PIPE" "$CACHE/dmix.log"; mkfifo "$PIPE"
python3 -I Tests/fake_dmix.py 52370 52371 --log "$CACHE/dmix.log" < "$PIPE" & DMIX=$!; FAKES+=($DMIX)
exec 3> "$PIPE"
sleep 0.5
"$CACHE/ms-tests" --dmix 52370 52371 "$PIPE" || { exec 3>&-; kill $DMIX 2>/dev/null || true; exit 1; }
MS_PROBE_DMIX_PORT=52370 MS_PROBE_DMIX_WEB_PORT=52371 "$APP" --dmix-probe 127.0.0.1 > "$CACHE/dmix-probe.txt" || { cat "$CACHE/dmix-probe.txt"; exec 3>&-; kill $DMIX 2>/dev/null || true; exit 1; }
grep -q "Read-only probe OK." "$CACHE/dmix-probe.txt" || { cat "$CACHE/dmix-probe.txt"; exit 1; }
exec 3>&-; kill $DMIX 2>/dev/null || true
if grep -E "BAD" "$CACHE/dmix.log"; then echo "FAIL: the pretend dMix got something it doesn't know"; exit 1; fi
echo "dmix: ok"
python3 -I Tests/fake_sq_native.py 51326 --layer-key --log "$CACHE/native-bridge.log" & NATIVE=$!; FAKES+=($NATIVE)
talk bridge-sq 51325 --bridge PIPE -- linear
# The probe, on the real app: everything matches, then one thing doesn't.
probe() {
  MS_PROBE_STAY=1 MS_PROBE_FOLDER="$CACHE" MS_PROBE_NATIVE_PORT=$1 MS_PROBE_MIDI_PORT=52341 \
    "$APP" --sq-probe 127.0.0.1 > "$CACHE/probe.txt" || true
  grep -q "$2" "$CACHE/probe.txt" || { cat "$CACHE/probe.txt"; echo "FAIL: probe should say '$2'"; exit 1; }
}
python3 -I Tests/fake_mixer.py 52341 linear --log "$CACHE/fake-probe.log" < /dev/null > /dev/null & MIDI=$!; FAKES+=($MIDI)
python3 -I Tests/fake_sq_native.py 52342 --wrong --log "$CACHE/native-wrong.log" & WRONG=$!; FAKES+=($WRONG)
sleep 0.5
probe 51326 "65 of 65 match"; echo "probe: ok"
MS_PROBE_NATIVE_PORT=52342 "$APP" --sq-solo-test 127.0.0.1 ip45 > "$CACHE/solo.txt" || { cat "$CACHE/solo.txt"; echo "FAIL: solo test"; exit 1; }
[[ "$(grep SOLO "$CACHE/native-wrong.log" | tr '\n' ' ')" == "SOLO 2C 1 SOLO 2C 0 " ]] || { echo "FAIL: the solo test should send one on and one off"; exit 1; }
[[ "$(grep SOLO "$CACHE/native-bridge.log" | tr '\n' ' ')" == "SOLO 00 1 SOLO 00 0 SOLO 01 1 SOLO 01 0 " ]] || { echo "FAIL: the app sent other solos"; exit 1; }
echo "solo: ok"
# On layer B only Ip 18 and 21 can be selected. As an SQ-Rack it moves to layer A for Ip 2; then
# input 1, opened later, is on it, and LR and aux 1 aren't.
[[ "$(grep SELECT "$CACHE/native-bridge.log" | tr '\n' ' ')" == "SELECT 11 SELECT 14 SELECT 01 SELECT 00 " ]] || { echo "FAIL: the app selected other channels: $(grep SELECT "$CACHE/native-bridge.log" | tr '\n' ' ')"; exit 1; }
[[ "$(grep LAYER "$CACHE/native-bridge.log" | tr '\n' ' ')" == "LAYER 00 " ]] || { echo "FAIL: the app moved the SQ's layer: $(grep LAYER "$CACHE/native-bridge.log" | tr '\n' ' ')"; exit 1; }
for LOG in "$CACHE"/native-*.log; do [[ "$LOG" == */native-bridge.log ]] || ! grep -q LAYER "$LOG" || { echo "FAIL: $LOG: a layer moved"; exit 1; }; done
MS_PROBE_NATIVE_PORT=52342 "$APP" --sq-select-test 127.0.0.1 ip3 > "$CACHE/select.txt" || { cat "$CACHE/select.txt"; echo "FAIL: select test"; exit 1; }
[[ "$(grep SELECT "$CACHE/native-wrong.log" | tr '\n' ' ')" == "SELECT 02 " ]] || { echo "FAIL: the select test should send one"; exit 1; }
# Ip 20 is on layer B; that pretend SQ shows A, so strip 4 picks Ip 4, and Ip 20 can't be selected.
MS_PROBE_NATIVE_PORT=52342 "$APP" --sq-select-test 127.0.0.1 ip20 > "$CACHE/select20.txt" && { cat "$CACHE/select20.txt"; echo "FAIL: Ip 20 can't be selected on layer A"; exit 1; }
grep -q "It selected Ip 4, so it's showing layer A, and Ip 20 isn't on it" "$CACHE/select20.txt" || { cat "$CACHE/select20.txt"; echo "FAIL: the select test should say why"; exit 1; }
[[ "$(grep SELECT "$CACHE/native-wrong.log" | tr '\n' ' ')" == "SELECT 02 SELECT 03 " ]] || { echo "FAIL: the second select test should send one"; exit 1; }
echo "select: ok"
sets() { grep "^SET " "$CACHE/native-$1.log" | cut -d' ' -f2- | tr '\n' ' '; }
[[ "$(sets bridge)" == "COMP 00 1 HPF-FREQ 00 26006 LM-GAIN 00 32256 GATE 00 1 RATIO 00 22 GEQ-1 68 31232 GEQ 58 0 " ]] || { echo "FAIL: the app sent other settings: $(sets bridge)"; exit 1; }
control() { MS_PROBE_NATIVE_PORT=$1 "$APP" --sq-control-test 127.0.0.1 ip45 "${@:2}" > "$CACHE/control.txt"; }
control 52342 --look || { echo "FAIL: control test, looking"; exit 1; }
[[ -z "$(sets wrong)" ]] || { echo "FAIL: --look changed something"; exit 1; }
auxes() { MS_PROBE_NATIVE_PORT=52342 "$APP" --sq-control-test 127.0.0.1 "$@" > "$CACHE/control.txt"; }
for BAD in "aux1 comp" "aux1 compThreshold=32768" "lr gate" "ip45 geq" "lr lfShape=5" "fxr1 eq"; do
  if auxes ${=BAD}; then echo "FAIL: the control test should refuse $BAD"; exit 1; fi
done
[[ -z "$(sets wrong)" ]] || { echo "FAIL: a refused control test sent something"; exit 1; }
control 52342 comp hpfFreq lfGain compRatio gateHold compGain hpfSlope lmWidth=1 compAttack=21823 || { cat "$CACHE/control.txt"; echo "FAIL: control test"; exit 1; }
auxes aux8 geq g31 lfShape hfWidth && auxes lr g16k=32768 || { cat "$CACHE/control.txt"; echo "FAIL: control test on auxes and LR"; exit 1; }
if control 52342 compRatio=41; then echo "FAIL: a number out of range should be refused"; exit 1; fi
[[ "$(sets wrong)" == "COMP 2C 0 COMP 2C 1 HPF-FREQ 2C 26006 HPF-FREQ 2C 21398 LF-GAIN 2C 31232 LF-GAIN 2C 32768 RATIO 2C 26 RATIO 2C 20 GATE-HOLD 2C 32633 GATE-HOLD 2C 30840 MAKE-UP 2C 33536 MAKE-UP 2C 32768 HPF-SLOPE 2C 2 HPF-SLOPE 2C 1 LM-WIDTH 2C 1 GEQ 5F 0 GEQ 5F 1 GEQ-0 5F 31232 GEQ-0 5F 32768 LF-SHAPE 5F 6 LF-SHAPE 5F 0 HF-WIDTH 5F 22 HF-WIDTH 5F 16 " ]] || { echo "FAIL: the control test should move each once and put it back, or leave it when told a number: $(sets wrong)"; exit 1; }
python3 -I Tests/fake_sq_native.py 52343 --stuck --log "$CACHE/native-stuck.log" & STUCK=$!; FAKES+=($STUCK)
sleep 0.5
if control 52343 eq gate; then echo "FAIL: the control test should stop when nothing changes"; exit 1; fi
[[ "$(sets stuck)" == "EQ 2C 0 " ]] || { echo "FAIL: it should stop after the first: $(sets stuck)"; exit 1; }
kill $STUCK 2>/dev/null || true
echo "controls: ok"
probe 52342 "64 of 65 match"; grep -q "Ip 3: .* muted" "$CACHE/probe.txt"; echo "probe finds a difference: ok"
kill $NATIVE $MIDI $WRONG 2>/dev/null || true
if grep -h WRITE "$CACHE"/native-*.log; then echo "FAIL: the app tried to change something on the SQ"; exit 1; fi
# The CQ: the whole bridge, then the probe and the control test on the real app.
python3 -I Tests/fake_cq_native.py 51326 --log "$CACHE/native-cq-bridge.log" & FAKES+=($!)
talk bridge-cq 51325 --bridge PIPE --cq -- --cq
[[ "$(sets cq-bridge)" == "HPF-FREQ 00 26006 EQ2-GAIN 00 32256 COMP 00 1 " ]] || { echo "FAIL: the app sent other settings to the CQ: $(sets cq-bridge)"; exit 1; }
[[ "$(grep SOLO "$CACHE/native-cq-bridge.log" | tr '\n' ' ')" == "SOLO 00 1 SOLO 00 0 " ]] || { echo "FAIL: the app sent other solos to the CQ"; exit 1; }
grep -q ALIVE "$CACHE/native-cq-bridge.log" && ! grep -q SILENT "$CACHE/native-cq-bridge.log" || { echo "FAIL: the app didn't keep telling the CQ it's there"; exit 1; }
python3 -I Tests/fake_mixer.py 52351 audio --cq --log "$CACHE/fake-cq-probe.log" < /dev/null > /dev/null & FAKES+=($!)
python3 -I Tests/fake_cq_native.py 52352 --log "$CACHE/native-cq-tools.log" & FAKES+=($!)
sleep 0.5
export MS_PROBE_STAY=1 MS_PROBE_FOLDER="$CACHE" MS_PROBE_NATIVE_PORT=52352 MS_PROBE_MIDI_PORT=52351
"$APP" --cq-probe 127.0.0.1 > "$CACHE/probe.txt" && grep -q "31 of 31 match" "$CACHE/probe.txt" || { cat "$CACHE/probe.txt"; echo "FAIL: the CQ probe"; exit 1; }
"$APP" --cq-control-test 127.0.0.1 ip8 --look > "$CACHE/control.txt" || { cat "$CACHE/control.txt"; echo "FAIL: the CQ control test, looking"; exit 1; }
for BAD in "aux1 comp" "usb gate" "lr gate" "ip8 hpfSlope" "lr geq" "ip8 compRatio=41" "ip17 comp"; do
  if "$APP" --cq-control-test 127.0.0.1 ${=BAD} > "$CACHE/control.txt"; then echo "FAIL: the CQ control test should refuse $BAD"; exit 1; fi
done
[[ -z "$(sets cq-tools)" ]] || { echo "FAIL: looking, or a refused test, changed something on the CQ"; exit 1; }
"$APP" --cq-control-test 127.0.0.1 ip8 hpf hfWidth compGain lmFreq=10699 eq lfShape > "$CACHE/control.txt" &&
  "$APP" --cq-control-test 127.0.0.1 lr eq hfShape comp > "$CACHE/control.txt" && "$APP" --cq-control-test 127.0.0.1 aux6 lfWidth > "$CACHE/control.txt" || { cat "$CACHE/control.txt"; echo "FAIL: the CQ control test"; exit 1; }
[[ "$(sets cq-tools)" == "HPF 07 1 HPF 07 0 EQ4-WIDTH 07 22 EQ4-WIDTH 07 16 MAKE-UP 07 33536 MAKE-UP 07 32768 EQ2-FREQ 07 10699 EQ 07 0 EQ 07 1 EQ1-SHAPE 07 6 EQ1-SHAPE 07 0 EQ 38 0 EQ 38 1 EQ4-SHAPE 38 7 EQ4-SHAPE 38 0 COMP 38 1 COMP 38 0 EQ1-WIDTH 35 22 EQ1-WIDTH 35 16 " ]] || { echo "FAIL: the CQ control test should move each once and put it back: $(sets cq-tools)"; exit 1; }
if "$APP" --cq-solo-test 127.0.0.1 dca1 > "$CACHE/solo.txt"; then echo "FAIL: the CQ solo test should refuse a DCA"; exit 1; fi
"$APP" --cq-solo-test 127.0.0.1 ip8 > "$CACHE/solo.txt" || { cat "$CACHE/solo.txt"; echo "FAIL: the CQ solo test"; exit 1; }
[[ "$(grep SOLO "$CACHE/native-cq-tools.log" | tr '\n' ' ')" == "SOLO 07 1 SOLO 07 0 " ]] || { echo "FAIL: the CQ solo test should toggle once on and once off"; exit 1; }
if grep -h "WRITE\|SILENT" "$CACHE"/native-cq-*.log; then echo "FAIL: the app sent the CQ something it shouldn't"; exit 1; fi
echo "CQ tools: ok"
if [[ $SOCKETS == Pi ]]; then
  # The service itself: connects, changes nothing, refuses a second copy, stops when told.
  export MS_FOLDER="$CACHE/pi-data" MS_WEB=127.0.0.1:52361; rm -rf "$MS_FOLDER"
  if "$APP" --set mixer=sq mixerAddress=mixer > /dev/null; then echo "FAIL: a bad address should be refused"; exit 1; fi
  [[ ! -e "$MS_FOLDER/config.json" ]] || { echo "FAIL: a refused setting was saved"; exit 1; }
  "$APP" --set mixer=sq mixerAddress=127.0.0.1 showsMeters=off > /dev/null
  kill ${FAKES[@]} 2>/dev/null || true; sleep 0.5
  python3 -I Tests/fake_mixer.py 51325 linear --log "$CACHE/fake-service.log" < /dev/null > /dev/null & FAKES+=($!)
  python3 -I Tests/fake_sq_native.py 51326 --log "$CACHE/native-service.log" & FAKES+=($!)
  sleep 0.5
  "$APP" > "$CACHE/service.txt" & SERVICE=$!; FAKES+=($SERVICE)
  sleep 6
  if "$APP" > "$CACHE/second.txt"; then echo "FAIL: a second copy should stop"; exit 1; fi
  grep -q "already running" "$CACHE/second.txt" || { cat "$CACHE/second.txt"; echo "FAIL: the second copy should say why"; exit 1; }
  python3 -I Tests/page.py 52361 || { cat "$CACHE/service.txt"; exit 1; }
  kill -TERM $SERVICE; wait $SERVICE || { cat "$CACHE/service.txt"; echo "FAIL: the service should stop cleanly"; exit 1; }
  grep -q '"mixerAddress" : "127.0.0.1"' "$MS_FOLDER/config.json" && grep -q '<b>Kick' "$MS_FOLDER/layout.json" || { echo "FAIL: what the page changed should be saved"; exit 1; }
  for LINE in "Settings page: http" "SQ connected" "MS-302 The X-Touch Extender isn't connected to the Raspberry Pi" "MixingSurface stopped"; do
    grep -q "$LINE" "$CACHE/service.txt" || { cat "$CACHE/service.txt"; echo "FAIL: the service's log should have '$LINE'"; exit 1; }
  done
  if grep -hE "^(SET|SOLO|WRITE|BAD|UNKNOWN|OTHER)" "$CACHE/fake-service.log" "$CACHE/native-service.log"; then echo "FAIL: the service changed something on the mixer by starting, or from the settings page"; exit 1; fi
  echo "service: ok"
  # Personal Mix end-to-end against fake_dmix.py over the real HTTP server
  kill $SERVICE 2>/dev/null || true; wait $SERVICE 2>/dev/null || true
  export MS_FOLDER="$CACHE/pmix-data" MS_WEB=127.0.0.1:52362 MS_DMIX_PORT=52375 MS_DMIX_WEB_PORT=52376; rm -rf "$MS_FOLDER"
  "$APP" --set mixer=dmix mixerAddress=127.0.0.1 > /dev/null
  PMIX_PIPE="$CACHE/pmix-dmix.in"; rm -f "$PMIX_PIPE"; mkfifo "$PMIX_PIPE"
  python3 -I Tests/fake_dmix.py 52375 52376 --log "$CACHE/pmix-dmix.log" < "$PMIX_PIPE" > /dev/null & PMIX_FAKE=$!; FAKES+=($PMIX_FAKE)
  exec 4> "$PMIX_PIPE"
  sleep 0.5
  "$APP" > "$CACHE/pmix-service.txt" & PMIX_SVC=$!; FAKES+=($PMIX_SVC)
  sleep 1
  PMIX_OK=0
  python3 -I Tests/personal_mix.py 52362 "$CACHE/pmix-dmix.log" || { cat "$CACHE/pmix-service.txt"; PMIX_OK=1; }
  kill -TERM $PMIX_SVC 2>/dev/null || true; wait $PMIX_SVC 2>/dev/null || true
  exec 4>&-; kill $PMIX_FAKE 2>/dev/null || true
  [[ $PMIX_OK == 0 ]] || exit 1
fi
echo "All tests passed."
