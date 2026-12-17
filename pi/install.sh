#!/bin/bash
# Installs or updates MixingSurface on a Raspberry Pi (64-bit Raspberry Pi OS).
# Copy this folder and the built program to the Pi, then run there:
#
#   sudo bash install.sh            the program is "mixingsurface" beside this file
#   sudo bash install.sh --remove   takes it off again; the settings stay
#
# Settings and layers in /var/lib/mixingsurface are never touched.
set -euo pipefail
cd "$(dirname "$0")"
NAME=mixingsurface
BIN=/usr/local/bin/$NAME
UNIT=/etc/systemd/system/$NAME.service
WIFI=/etc/NetworkManager/conf.d/$NAME-wifi.conf
stop() { echo "Stopped: $*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || stop "run it with sudo."
KEEP=/usr/local/sbin/mixingsurface-keep         # for a read-only system (readonly.sh)
if [[ "${1:-}" == --remove ]]; then
  [[ "$(findmnt -no FSTYPE /)" != overlay ]] || stop "the system is read-only. Run \"sudo bash readonly.sh off\" first."
  systemctl disable --now $NAME 2>/dev/null || true
  rm -f "$BIN" "$UNIT" "$WIFI"
  systemctl daemon-reload
  echo "MixingSurface is off this Raspberry Pi. Its settings are still in /var/lib/$NAME."
  exit 0
fi
[[ $# -eq 0 ]] || stop "unknown option: $1"

[[ "$(uname -m)" == aarch64 ]] || stop "this needs the 64-bit Raspberry Pi OS, and this one is $(uname -m)."
[[ -f $NAME && -f $NAME.service ]] || stop "$NAME and $NAME.service must be in this folder."

# Try the new program before it replaces one that works.
install -m 755 "$NAME" "$BIN.new"
VERSION=$("$BIN.new" --version) || { rm -f "$BIN.new"; stop "the program doesn't run on this Raspberry Pi. Nothing was changed."; }

id -u $NAME >/dev/null 2>&1 || useradd --system --user-group --no-create-home --home-dir /var/lib/$NAME --shell /usr/sbin/nologin $NAME
mv -f "$BIN.new" "$BIN"                 # in one step, so a power cut can't leave half a program
install -m 644 "$NAME.service" "$UNIT"

# Wi-Fi that naps between packets makes faders lag. Only used when there's no cable.
if [[ -d /etc/NetworkManager/conf.d ]]; then
  printf '[connection]\nwifi.powersave=2\n' > "$WIFI"
  systemctl reload NetworkManager 2>/dev/null || true
fi

systemctl daemon-reload
systemctl enable --quiet $NAME
systemctl restart $NAME
[[ ! -x $KEEP ]] || $KEEP "$BIN" "$UNIT" $([[ -f $WIFI ]] && echo "$WIFI")
sync
sleep 3
echo "$VERSION"
if systemctl is-active --quiet $NAME; then
  echo "Running, and it will start by itself whenever the Raspberry Pi gets power."
  echo "Settings: http://$(hostname).local"
else
  echo "Installed, but it isn't running. What it said:" >&2
  journalctl -u $NAME -n 20 --no-pager >&2
  exit 1
fi
