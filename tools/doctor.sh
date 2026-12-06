#!/usr/bin/env bash
# Report whether this host can build and what source/artifact is available.
set -uo pipefail
. "$(dirname -- "$0")/lib.sh"

status=0
ok()   { printf '  %-24s %s\n' "$1" "$2"; }
bad()  { printf '  %-24s %s\n' "$1" "$2"; status=1; }

echo "project: $PROJECT_ROOT"
echo "scheme:  $(scheme_name)"
echo "work:    $WORK_DIR"
echo
echo "tools:"
for c in aarch64-linux-gnu-gcc make clang ld.lld mkbootimg unpack_bootimg mkfs.vfat mformat mcopy; do
	if command -v "$c" >/dev/null 2>&1; then
		ok "$c" "$(command -v "$c")"
	else
		bad "$c" "MISSING"
	fi
done
if command -v fastboot >/dev/null 2>&1; then
	ok fastboot "$(fastboot --version 2>/dev/null | head -1)"
else
	ok fastboot "not installed (only needed to flash)"
fi
if command -v adb >/dev/null 2>&1; then
	ok adb "$(command -v adb)"
else
	ok adb "not installed (only needed for adb/TWRP workflows)"
fi

echo
echo "kernel source:"
if src=$(kernel_source_repo 2>/dev/null); then
	ok "repo" "$src"
	if git -C "$src" cat-file -e "$KERNEL_COMMIT^{commit}" 2>/dev/null; then
		ok "commit" "$KERNEL_COMMIT"
	else
		bad "commit" "$KERNEL_COMMIT not present"
	fi
else
	bad "repo" "not found; set NUWA_LINUX_SRC"
fi

echo
echo "tree:"
if [ -d "$WORK_DIR/linux" ]; then
	ok "prepared" "$WORK_DIR/linux"
else
	ok "prepared" "no (run ./build.sh sources)"
fi
if [ -f "$WORK_DIR/linux.stamp" ]; then
	ok "stamp" "$(cat "$WORK_DIR/linux.stamp")"
fi

echo
echo "artifacts:"
find "$PROJECT_ROOT/artifacts" -type f -printf '  %10s  %p\n' 2>/dev/null | sort -k2 | head -20
[ "$status" -eq 0 ] || echo
exit "$status"
