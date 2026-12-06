#!/bin/sh
# Install the nuwa rootfs helpers and systemd units on the running device.
# Run as root from this directory.  --start also starts the safe, idempotent
# units; nuwa-usb-replug is never started from here (it can drop the SSH link).
set -eu
SELF=$(cd -- "$(dirname -- "$0")" && pwd)
START=0
for arg in "$@"; do
	case "$arg" in
		--start) START=1 ;;
		*) echo "usage: $0 [--start]" >&2; exit 2 ;;
	esac
done
[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }

install -d /usr/local/sbin /etc/systemd/system

install -m 0755 "$SELF/nuwa-usb-replug"      /usr/local/sbin/nuwa-usb-replug
install -m 0755 "$SELF/nuwa-rtc-sync"        /usr/local/sbin/nuwa-rtc-sync
install -m 0755 "$SELF/nuwa-fbcon-release"   /usr/local/sbin/nuwa-fbcon-release
install -m 0755 "$SELF/nuwa-boot-success"    /usr/local/sbin/nuwa-boot-success

install -m 0644 "$SELF/nuwa-usb-replug.service"      /etc/systemd/system/
install -m 0644 "$SELF/nuwa-rtc-sync.service"        /etc/systemd/system/
install -m 0644 "$SELF/nuwa-fbcon-release.service"   /etc/systemd/system/
install -m 0644 "$SELF/nuwa-boot-success.service"    /etc/systemd/system/
install -m 0644 "$SELF/nuwa-audio.service"           /etc/systemd/system/

install -d /etc/systemd/system/systemd-networkd-wait-online.service.d
install -m 0644 "$SELF/systemd-networkd-wait-online.service.d/any.conf" \
	/etc/systemd/system/systemd-networkd-wait-online.service.d/

systemctl daemon-reload
for unit in nuwa-usb-replug.service nuwa-rtc-sync.service \
	nuwa-fbcon-release.service nuwa-boot-success.service nuwa-audio.service; do
	systemctl enable "$unit" >/dev/null
	printf 'enabled %s\n' "$unit"
done

if [ "$START" = 1 ]; then
	# Keep usb-replug out of here: it cycles the UDC and would cut SSH.
	systemctl start nuwa-boot-success.service || true
	systemctl start nuwa-rtc-sync.service || true
	systemctl start nuwa-fbcon-release.service || true
fi

if ! command -v qbootctl >/dev/null 2>&1; then
	echo "note: qbootctl is missing; nuwa-boot-success will fail until it is installed" >&2
fi
