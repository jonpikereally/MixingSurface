#!/bin/bash
# Makes the Raspberry Pi safe to unplug at any moment: nothing is written to the memory
# card, except MixingSurface's own settings just after they change. It uses the overlay
# file system of Raspberry Pi OS. Everything else that changes is gone after a restart.
#
#   sudo bash readonly.sh prepare   installs what it needs and changes nothing yet
#   sudo bash readonly.sh on        turns it on and restarts
#   sudo bash readonly.sh off       turns it off and restarts, to update the system
#   sudo bash readonly.sh status
#
# If it ever doesn't start: put the card in a computer, open "cmdline.txt" on it, take
# out the words "overlayroot=tmpfs " and put the card back.
set -euo pipefail
cd "$(dirname "$0")"
CARD=/media/root-ro BOOT=/boot/firmware
LIST=/etc/mixingsurface-readonly.units
stop() { echo "Stopped: $*" >&2; exit 1; }
is_on() { [[ "$(findmnt -no FSTYPE /)" == overlay ]]; }
ready() {     # what starting read-only needs is in the file the Pi starts from
  local HAS; HAS=$(lsinitramfs "$BOOT/initramfs8") || return 1
  grep -q 'scripts/init-bottom/overlayroot' <<< "$HAS" || return 1
  grep -q '/overlay\.ko' <<< "$HAS" || grep -q '/overlay\.ko' "/lib/modules/$(uname -r)/modules.builtin"
}
[[ $EUID -eq 0 ]] || stop "run it with sudo."

case "${1:-}" in
prepare)
  is_on && stop "it's read-only already."
  [[ -x /usr/local/bin/mixingsurface ]] || stop "install MixingSurface first (install.sh)."
  [[ -f mixingsurface-keep && -f $BOOT/cmdline.txt ]] || stop "mixingsurface-keep must be in this folder, on Raspberry Pi OS."
  export DEBIAN_FRONTEND=noninteractive
  apt-get install -y --no-install-recommends overlayroot rsync || { apt-get update && apt-get install -y --no-install-recommends overlayroot rsync; }
  # Raspberry Pi OS keeps a swap file as big as the memory. Read-only, writing to it would fill the memory.
  if [[ -d /etc/rpi ]]; then
    mkdir -p /etc/rpi/swap.conf.d
    printf '# From MixingSurface: no swap file, only compressed memory.\n[Main]\nMechanism=zram\n' > /etc/rpi/swap.conf.d/90-mixingsurface.conf
  fi
  install -m 755 mixingsurface-keep /usr/local/sbin/mixingsurface-keep
  cat > /etc/systemd/system/mixingsurface-keep.service <<'UNIT'
[Unit]
Description=Copies changed MixingSurface settings through to the memory card
StartLimitIntervalSec=0

[Service]
Type=oneshot
ExecStartPre=/usr/bin/sleep 0.3
ExecStart=/usr/local/sbin/mixingsurface-keep
UNIT
  cat > /etc/systemd/system/mixingsurface-keep.path <<'UNIT'
[Unit]
Description=Notices when MixingSurface's settings change

[Path]
PathChanged=/var/lib/mixingsurface
PathChanged=/var/lib/mixingsurface/Configurations

[Install]
WantedBy=paths.target
UNIT
  systemctl daemon-reload
  systemctl enable --quiet --now mixingsurface-keep.path
  update-initramfs -u -k "$(uname -r)"
  sync
  ready || stop "the part that starts the Raspberry Pi read-only isn't in place. Nothing has been turned on."
  echo; echo "Ready. It isn't read-only yet: that's \"readonly.sh on\"."
  ;;
on)
  is_on && stop "it's read-only already."
  [[ -x /usr/local/sbin/mixingsurface-keep ]] && ready || stop "run \"readonly.sh prepare\" first."
  cp $BOOT/cmdline.txt $BOOT/cmdline.before-readonly.txt
  cp /etc/fstab /etc/fstab.before-readonly
  # Housekeeping that would fill the memory, or has nothing to do on a read-only card.
  : > "$LIST"
  for U in apt-daily.timer apt-daily-upgrade.timer man-db.timer dpkg-db-backup.timer logrotate.timer \
           fstrim.timer e2scrub_all.timer rpi-eeprom-update.service; do
    [[ "$(systemctl is-enabled "$U" 2>/dev/null)" == enabled ]] || continue
    echo "$U" >> "$LIST"; systemctl disable --quiet "$U"
  done
  raspi-config nonint do_overlayfs 0
  if ! grep -q '^overlayroot=tmpfs ' $BOOT/cmdline.txt || [[ $(wc -l < $BOOT/cmdline.txt) -gt 1 ]]; then
    cp $BOOT/cmdline.before-readonly.txt $BOOT/cmdline.txt; cp /etc/fstab.before-readonly /etc/fstab; sync
    stop "Raspberry Pi OS didn't turn it on. Everything is as it was."
  fi
  sync
  echo "On. Restarting; give it a minute."
  systemctl reboot
  ;;
off)
  is_on || stop "it isn't read-only."
  mount -o remount,rw $CARD
  cp $CARD/etc/fstab.before-readonly $CARD/etc/fstab
  while read -r U; do systemctl --root=$CARD enable --quiet "$U"; done < $CARD$LIST
  sync; mount -o remount,ro $CARD || true
  raspi-config nonint do_overlayfs 1
  grep -q 'overlayroot=tmpfs' $BOOT/cmdline.txt && stop "Raspberry Pi OS didn't turn it off."
  sync
  echo "Off. Restarting; give it a minute."
  systemctl reboot
  ;;
status)
  if is_on; then echo "Read-only: safe to unplug. $(df -h --output=used / | tail -1 | tr -d ' ') of changes in memory."
  else echo "Not read-only: switch it off with \"sudo poweroff\" before unplugging it."; fi
  ;;
*) stop "say prepare, on, off or status." ;;
esac
