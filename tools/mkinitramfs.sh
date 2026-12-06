#!/usr/bin/env bash
# Compose an initramfs directory from the shared base plus a scheme init.
set -euo pipefail
. "$(dirname -- "$0")/lib.sh"

OUT=
INIT=
usage() {
	echo "usage: mkinitramfs.sh --out DIR --init FILE" >&2
	exit 2
}
while [ $# -gt 0 ]; do
	case "$1" in
		--out) OUT=$2; shift 2 ;;
		--init) INIT=$2; shift 2 ;;
		*) usage ;;
	esac
done
[ -n "$OUT" ] && [ -n "$INIT" ] || usage
[ -f "$INIT" ] || die "init script not found: $INIT"
[ -x "$PROJECT_ROOT/kernel/initramfs/base/bin/busybox" ] || die "initramfs base is incomplete"

rm -rf "$OUT"
mkdir -p "$OUT"
cp -a "$PROJECT_ROOT/kernel/initramfs/base/." "$OUT/"

# git does not track empty directories, so the base tree's mount points
# (dev, proc, run, sys, tmp) disappear on a fresh checkout.  Recreate them;
# without /dev the init cannot mount devtmpfs, /dev/tty0 never exists, and
# PID 1 dies on the first redirection.
for d in dev proc run sys tmp; do
	mkdir -p "$OUT/$d"
done

install -m 0755 "$INIT" "$OUT/init"
install -m 0755 "$PROJECT_ROOT/kernel/initramfs/rescue" "$OUT/rescue"
# The verified efi7 initramfs also shipped /diag-init; keep it so the
# composed tree carries the same rescue tooling.
if [ -f "$PROJECT_ROOT/kernel/initramfs/diag-init" ]; then
	install -m 0755 "$PROJECT_ROOT/kernel/initramfs/diag-init" "$OUT/diag-init"
fi

# Make the embedded initramfs byte-stable: normalized timestamps and modes.
find "$OUT" -exec touch -h -d @0 {} +
find "$OUT" -type d -exec chmod 0755 {} +
find "$OUT" -type f -exec chmod 0644 {} +
chmod 0755 "$OUT/init" "$OUT/rescue" "$OUT/diag-init" "$OUT/bin/busybox" \
	"$OUT/bin/nuwa-diag" "$OUT/bin/dsi-regs" 2>/dev/null || true

for d in dev proc run sys tmp; do
	[ -d "$OUT/$d" ] || die "initramfs is missing /$d"
done
[ -x "$OUT/init" ] || die "initramfs has no executable /init"
[ -x "$OUT/rescue" ] || die "initramfs has no executable /rescue"

log "initramfs: $OUT"
