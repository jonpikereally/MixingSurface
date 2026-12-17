#!/bin/bash
# On a Raspberry Pi or another Linux, with no sudo: cuts the power of a pretend
# Raspberry Pi while it's connected, and checks the mixer lets it back in at once.
# The mixer is a pretend one that takes one connection, as a real SQ does, and the
# network between them is pretend too, so nothing real is touched.
#
#   bash Tests/powercut.sh [program]
set -uo pipefail
APP=$(realpath "${1:-$(dirname "$0")/../mixingsurface}")
if [[ ${INSIDE:-} != 1 ]]; then exec env INSIDE=1 unshare -rnm --fork bash "$0" "$APP"; fi
HERE=$(cd "$(dirname "$0")" && pwd); W=$(mktemp -d); export MS_FOLDER=$W/data MS_WEB=127.0.0.1:52361
trap 'kill -9 $(jobs -p) 2>/dev/null; rm -rf "$W"' EXIT
FAILED=0 NS= PI=
check() { if "${@:2}"; then echo "ok    $1"; else echo "FAIL  $1"; FAILED=1; fi; }
ms() { date +%s%3N; }
count() { grep -c "$1" "$W/mixer.log"; }

ip link set lo up
python3 -I "$HERE/fake_mixer.py" 51325 linear --one --at 0.0.0.0 --log "$W/mixer.log" < /dev/null > /dev/null &
plug() {            # a computer with nothing in it yet, always at the same address
  unshare -n sleep 1000 & NS=$!
  until [[ "$(readlink /proc/$NS/ns/net)" != "$(readlink /proc/self/ns/net)" ]]; do sleep 0.05; done
  ip link add name v0 type veth peer name v1 netns $NS || exit 1
  ip addr add 10.9.9.1/24 dev v0; ip link set v0 up
  nsenter -t $NS -n ip link set lo up; nsenter -t $NS -n ip addr add 10.9.9.2/24 dev v1; nsenter -t $NS -n ip link set v1 up
  nsenter -t $NS -n "$APP" > "$W/pi.txt" 2>&1 & PI=$!
}
cut_power() { ip link del v0; kill -9 $PI $NS; wait $PI $NS 2>/dev/null; }      # the network goes first, so nobody says goodbye
back() {            # back <connections so far>: how long until the mixer has let it in to stay
  local T=$(ms)
  until (( $(count ^CONNECTED) > $1 )); do (( $(ms) - T > 20000 )) && { echo "      not let in within 20 seconds"; return 1; }; sleep 0.05; done
  echo "      let in after $(( $(ms) - T )) ms, turned away $(count REFUSED) times so far"; (( $(ms) - T < 4000 ))
}

"$APP" --set mixer=sq mixerAddress=10.9.9.1 > /dev/null
plug; check "connects" back 0; sleep 2
for i in 1 2 3; do
  N=$(count ^CONNECTED); cut_power; sleep 2; plug; check "power cut $i: connected again" back "$N"; sleep 2
done
N=$(count ^CONNECTED); ip link set v0 down; sleep 12; ip link set v0 up
check "network gone for 12 seconds: connected again" back "$N"; sleep 2
N=$(count ^CONNECTED)
nsenter -t $NS -n python3 -I -c 'import urllib.request as u; u.urlopen(u.Request("http://127.0.0.1:52361/change", b"{\"what\":\"reconnect\"}", {"Content-Type": "application/json"}), timeout=5)'
check "Reconnect: connected again" back "$N"; sleep 3
N=$(count ^CONNECTED); kill -TERM $PI; wait $PI; sleep 0.3
nsenter -t $NS -n "$APP" > "$W/pi.txt" 2>&1 & PI=$!
check "stopped and started: connected again" back "$N"; sleep 2
check "always from the same port" bash -c "! grep ^CONNECTED '$W/mixer.log' | grep -qv 'from 21325$'"
check "and stays connected" bash -c "[[ \$(grep -E '^(CONN|CLOS|REF)' '$W/mixer.log' | tail -1) == CONNECTED* ]]"
[[ $FAILED == 0 ]] && echo "powercut: ok" || { echo "--- the mixer's side"; grep -E '^(CONN|CLOS|REF)' "$W/mixer.log" | uniq -c; echo "--- the program's"; tail -20 "$W/pi.txt"; exit 1; }
