#!/bin/bash
# Teaches the Raspberry Pi another Wi-Fi network. It doesn't have to be in range.
#
#   sudo bash add-wifi.sh "Network name"
#
# The password is asked for, never shown, and kept only on the Raspberry Pi. From
# then on it joins whichever network it knows and can see. A cable still comes first.
set -euo pipefail
stop() { echo "Stopped: $*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || stop "run it with sudo."
[[ $# -eq 1 && -n "$1" ]] || stop "give the network's name, in quotes, spelled exactly as it is."
NAME=$1
while :; do
  IFS= read -rsp "Password of the Wi-Fi \"$NAME\" (nothing shows as you type): " PASS; echo
  [[ ${#PASS} -ge 8 && ${#PASS} -le 63 ]] && break
  echo "A Wi-Fi password has 8 to 63 characters. Try again, or press Ctrl-C to stop."
done
if nmcli -e no -g NAME connection show | grep -qxF -- "$NAME"; then
  nmcli connection modify "$NAME" wifi-sec.key-mgmt wpa-psk wifi-sec.psk "$PASS"
else
  nmcli connection add type wifi ifname wlan0 con-name "$NAME" ssid "$NAME" \
    wifi-sec.key-mgmt wpa-psk wifi-sec.psk "$PASS" connection.autoconnect yes > /dev/null
fi
unset PASS
[[ ! -x /usr/local/sbin/mixingsurface-keep ]] || /usr/local/sbin/mixingsurface-keep /etc/netplan /etc/NetworkManager/system-connections
sync
echo "Saved. The Raspberry Pi joins \"$NAME\" by itself when it's in range."
