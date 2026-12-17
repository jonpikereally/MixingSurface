#!/bin/bash
# Tries MixingSurface on the Raspberry Pi with a pretend SQ, before it meets a real
# mixer. Nothing is installed and its settings go in a temporary folder.
#
#   bash try.sh      beside the program, with the project's Tests folder next to it
set -uo pipefail
cd "$(dirname "$0")"
APP=$PWD/mixingsurface
W=$(mktemp -d); export MS_FOLDER=$W/data MS_WEB=127.0.0.1:52361
KIDS=(); trap 'kill ${KIDS[@]} 2>/dev/null; rm -rf "$W"' EXIT
FAILED=0
check() { if "${@:2}"; then echo "ok    $1"; else echo "FAIL  $1"; FAILED=1; fi; }
said() { grep -q "$1" "$W/service.txt"; }

"$APP" --set mixer=sq mixerAddress=127.0.0.1 > /dev/null; check "settings are saved" test -f "$MS_FOLDER/config.json"
python3 -I Tests/fake_mixer.py 51325 linear --log "$W/midi.log" < /dev/null > /dev/null & KIDS+=($!)
python3 -I Tests/fake_sq_native.py 51326 --log "$W/native.log" > /dev/null & KIDS+=($!)
sleep 1
"$APP" > "$W/service.txt" 2>&1 & SERVICE=$!; KIDS+=($SERVICE)
sleep 8
check "starts and stays up" kill -0 $SERVICE
check "connects to the mixer" said "SQ connected"
check "serves the settings page" said "Settings page: http"
check "a second copy stops" bash -c "! '$APP' > /dev/null"
check "the settings page works" python3 -I Tests/page.py 52361
read -r CPU0 < <(awk '{print $14+$15}' /proc/$SERVICE/stat); sleep 10; read -r CPU1 < <(awk '{print $14+$15}' /proc/$SERVICE/stat)
echo "      uses $(( (CPU1 - CPU0) * 10 / $(getconf CLK_TCK) ))% of one core and $(awk '/VmRSS/{print int($2/1024)}' /proc/$SERVICE/status) MB"
kill -TERM $SERVICE; wait $SERVICE; check "stops cleanly" test $? -eq 0
check "changed nothing on the mixer" bash -c "! grep -hE '^(SET|SOLO|WRITE|BAD|UNKNOWN|OTHER)' '$W/midi.log' '$W/native.log'"
[[ $FAILED == 0 ]] && echo "All of it works on this Raspberry Pi." || { echo "--- what it said"; cat "$W/service.txt"; exit 1; }
