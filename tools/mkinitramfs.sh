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
install -m 0755 "$INIT" "$OUT/init"
install -m 0755 "$PROJECT_ROOT/kernel/initramfs/rescue" "$OUT/rescue"

# Make the embedded initramfs byte-stable: normalized timestamps and modes.
find "$OUT" -exec touch -h -d @0 {} +
find "$OUT" -type d -exec chmod 0755 {} +
find "$OUT" -type f -exec chmod 0644 {} +
chmod 0755 "$OUT/init" "$OUT/rescue" "$OUT/bin/busybox" \
	"$OUT/bin/nuwa-diag" "$OUT/bin/dsi-regs" 2>/dev/null || true

log "initramfs: $OUT"
