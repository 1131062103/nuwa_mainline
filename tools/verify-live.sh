#!/usr/bin/env bash
# Verify a running nuwa Linux (UEFI or ABL-direct) over SSH.
# Usage: tools/verify-live.sh [user@host]
set -euo pipefail
HOST=${1:-root@192.168.42.1}
SSH=(ssh -o ConnectTimeout=8 -o StrictHostKeyChecking=no "$HOST")
fail=0
ok()   { printf '  ok    %s\n' "$*"; }
warn() { printf '  warn  %s\n' "$*"; }
bad()  { printf '  FAIL  %s\n' "$*"; fail=1; }
# ssh already runs the command through the remote shell; wrapping it in
# sh -c splits multi-word commands and loses the pipes/quotes.
remote() { "${SSH[@]}" "$1"; }

krel=$(remote 'uname -r')
case "$krel" in
	*7.3.0-sm8550*) ok "kernel $krel" ;;
	*) bad "kernel $krel (expected 7.3.0-sm8550)" ;;
esac

cmdline=$(remote 'cat /proc/cmdline')
case "$cmdline" in
	*iommu.passthrough=0*) ok "iommu.passthrough=0" ;;
	*) bad "iommu.passthrough=0 missing" ;;
esac
case "$cmdline" in
	*keep_bootcon*) warn "keep_bootcon present (debug entry?)" ;;
esac

if remote 'test -r /sys/class/graphics/fb0/virtual_size'; then
	fb=$(remote 'cat /sys/class/graphics/fb0/virtual_size')
	if [ "$fb" = "1440,3200" ]; then ok "fb0 $fb"; else warn "fb0 $fb"; fi
	if remote 'dmesg | grep -q "Console: switching.*90x62"'; then
		ok "fbcon 90x62"
	else
		warn "fbcon is not 90x62 (boot_b DRM path?)"
	fi
else
	warn "no /sys/class/graphics/fb0"
fi

state=$(remote 'systemctl is-system-running 2>/dev/null || true')
case "$state" in
	running) ok "systemd running" ;;
	starting|degraded) warn "systemd $state" ;;
	*) bad "systemd $state" ;;
esac
failed=$(remote 'systemctl --failed --no-legend 2>/dev/null | wc -l')
if [ "$failed" -eq 0 ]; then ok "no failed units"; else bad "$failed failed unit(s)"; fi

if remote 'command -v qbootctl >/dev/null 2>&1'; then
	if remote 'qbootctl -n b 2>/dev/null | grep -q "marked successful"'; then
		ok "slot b marked successful"
	else
		bad "slot b is not marked successful"
	fi
else
	warn "qbootctl not installed (slot retry drain returns)"
fi

bind=$(remote 'cat /sys/class/vtconsole/vtcon1/bind 2>/dev/null || echo n/a')
printk_line=$(remote 'cat /proc/sys/kernel/printk 2>/dev/null || true')
printk=${printk_line%%[[:space:]]*}
if [ "$bind" = 0 ]; then ok "fbcon released (vtcon1 bind=0)"; else warn "vtcon1 bind=$bind"; fi
if [ "$printk" = 1 ]; then ok "console loglevel=1"; else warn "console loglevel=$printk"; fi

usb0=$(remote 'ip -4 -o addr show usb0 2>/dev/null || true')
case "$usb0" in
	*192.168.42.1*) ok "usb0 192.168.42.1" ;;
	*) warn "usb0 address not found" ;;
esac

bat=$(remote 'cat /sys/class/power_supply/qcom-battmgr-bat/uevent 2>/dev/null || true')
case "$bat" in
	*POWER_SUPPLY_STATUS=Charging*) ok "battery charging" ;;
	*POWER_SUPPLY_STATUS=Discharging*) warn "battery discharging" ;;
	*) warn "battery status not found" ;;
esac
typec_logs=$(remote 'dmesg | grep -icE "typec|ucsi|fsa4480" || true')
if [ "${typec_logs:-0}" -lt 20 ]; then
	ok "typec log count ${typec_logs:-0}"
else
	warn "typec log count $typec_logs (possible event storm)"
fi

if [ "$fail" -ne 0 ]; then
	echo "live check FAILED"
	exit 1
fi
echo "live check OK"
