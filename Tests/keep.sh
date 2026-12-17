#!/bin/bash
# Checks pi/mixingsurface-keep on Linux with a pretend read-only system, made of memory
# inside its own namespace, so nothing real is touched and no sudo is needed:
#
#   bash keep.sh path/to/mixingsurface-keep
set -uo pipefail
KEEP=$(realpath "$1")
if [[ "${2:-}" != inside ]]; then exec unshare -rm bash "$(realpath "$0")" "$KEEP" inside; fi
W=$(mktemp -d); mount -t tmpfs none "$W"; cd "$W" || exit 1
# Remounting memory in a namespace trips over its own uid option, which a real card doesn't have.
mkdir bin; printf '#!/bin/bash\n[[ "$*" == *remount* ]] && set -- --options-source=disable "$@"\nexec /usr/bin/mount "$@"\n' > bin/mount; chmod +x bin/mount; PATH=$W/bin:$PATH
mkdir card mem top; mount -t tmpfs none card; mount -t tmpfs none mem; mkdir mem/up mem/work
D=var/lib/mixingsurface; mkdir -p card/$D card/usr/local/bin
echo old > card/$D/config.json; echo gone > "card/$D/Old one.json"; echo v1 > card/usr/local/bin/app
mount -o remount,ro card || { echo "can't make the pretend card read-only here"; exit 1; }
mount -t overlay -o lowerdir=card,upperdir=mem/up,workdir=mem/work,userxattr overlay top || { echo "no overlay here"; exit 1; }
export MS_TOP=$W/top MS_CARD=$W/card MS_LOCK=$W/lock
FAILED=0; check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; FAILED=1; fi; }
ro() { findmnt -no FS-OPTIONS "$W/card" | grep -qE '(^|,)ro(,|$)'; }
keep() { bash "$KEEP" "$@" > out.txt 2>&1; }

check "the card starts read-only" 'ro && ! touch card/x 2>/dev/null'
before=$(stat -c %Y card/$D/config.json); keep
check "nothing changed, so nothing is written" '[[ ! -s out.txt ]] && ro'
put() { echo "$1" > top/$D/n.new; mv top/$D/n.new "top/$D/$2"; }        # the way the app saves
put new config.json; mkdir top/$D/Configurations; echo a > "top/$D/Configurations/Friday's gig – big.json"; rm "top/$D/Old one.json"; echo half > top/$D/layout.json.new; : > top/$D/lock
check "changes are only in memory at first" '[[ $(cat card/$D/config.json) == old ]]'
keep; R=$?
check "copied through" '[[ $R == 0 && $(cat card/$D/config.json) == new ]]'
check "a folder and odd names too" '[[ $(cat "card/$D/Configurations/Friday'"'"'s gig – big.json") == a ]]'
check "a deleted one is deleted" '[[ ! -e "card/$D/Old one.json" ]]'
check "half-written files and the lock stay behind" '[[ ! -e card/$D/layout.json.new && ! -e card/$D/lock ]]'
check "read-only again afterwards" ro
check "the running system still sees its settings" '[[ $(cat top/$D/config.json) == new ]]'
echo v2 > top/usr/local/bin/new; mv top/usr/local/bin/new top/usr/local/bin/app; echo other > top/usr/local/bin/other
keep /usr/local/bin/app
check "one file by name, and only that one" '[[ $(cat card/usr/local/bin/app) == v2 && ! -e card/usr/local/bin/other ]] && ro'
keep /no/such; R=$?; check "a missing file is an error" '[[ $R != 0 && -s out.txt ]] && ro'
( for i in $(seq 1 40); do echo "$i" > top/$D/n; mv top/$D/n top/$D/config.json; sleep 0.02; done ) & for i in 1 2 3 4 5 6; do keep & done; wait; keep
check "many at once, while it changes" '[[ $(cat card/$D/config.json) == 40 ]] && ro'
( exec 8< top/usr/local/bin/app; echo v3 > top/usr/local/bin/new; mv top/usr/local/bin/new top/usr/local/bin/app; keep /usr/local/bin/app; cat out.txt > held.txt; check "a replaced file that's still open: saved, and it says the card isn't locked" '[[ $(cat card/usr/local/bin/app) == v3 && -s held.txt ]]'; [[ $FAILED == 0 ]] ) || FAILED=1
keep; check "locked the next time, with nothing to copy" ro
# after a restart: the memory is gone, the card is what's left
umount top; mount -t overlay -o lowerdir=card,upperdir=mem/up2,workdir=mem/work2,userxattr overlay top 2>/dev/null || { mkdir mem/up2 mem/work2; mount -t overlay -o lowerdir=card,upperdir=mem/up2,workdir=mem/work2,userxattr overlay top; }
check "still there after a restart" '[[ $(cat top/$D/config.json) == 40 && -e "top/$D/Configurations/Friday'"'"'s gig – big.json" && $(cat top/usr/local/bin/app) == v3 ]]'
umount top; mount --bind card top; export MS_LOCK=$W/lock2; keep; check "does nothing when the system isn't read-only" '[[ ! -s out.txt ]]'
[[ $FAILED == 0 ]] && echo "keep: ok" || { echo "keep: FAILED"; cat out.txt; exit 1; }
