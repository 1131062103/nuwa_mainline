#!/usr/bin/env bash
# Package an Image.gz into an Android boot image (header v4) for ABL.
set -euo pipefail
. "$(dirname -- "$0")/lib.sh"

KERNEL=
OUTPUT=
CMDLINE_FILE=
RAMDISK=
while [ $# -gt 0 ]; do
	case "$1" in
		--kernel) KERNEL=$2; shift 2 ;;
		--output) OUTPUT=$2; shift 2 ;;
		--cmdline-file) CMDLINE_FILE=$2; shift 2 ;;
		--ramdisk) RAMDISK=$2; shift 2 ;;
		*) die "unknown argument: $1" ;;
	esac
done
[ -n "$KERNEL" ] && [ -n "$OUTPUT" ] && [ -n "$CMDLINE_FILE" ] || \
	die "usage: mkbootimg.sh --kernel Image.gz --output boot.img --cmdline-file FILE [--ramdisk FILE]"
[ -f "$KERNEL" ] || die "kernel not found: $KERNEL"
[ -f "$CMDLINE_FILE" ] || die "cmdline file not found: $CMDLINE_FILE"
need mkbootimg unpack_bootimg

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [ -n "$RAMDISK" ]; then
	[ -f "$RAMDISK" ] || die "ramdisk not found: $RAMDISK"
	cp "$RAMDISK" "$tmp/ramdisk"
else
	: > "$tmp/ramdisk"
fi
cmdline=$(tr '\n' ' ' < "$CMDLINE_FILE" | sed 's/[[:space:]]*$//')

log "packaging $(basename "$OUTPUT")"
mkbootimg --header_version 4 --os_version 13.0.0 --os_patch_level 2022-11 \
	--pagesize 4096 \
	--kernel "$KERNEL" \
	--ramdisk "$tmp/ramdisk" \
	--cmdline "$cmdline" \
	--output "$OUTPUT"

unpack_bootimg --boot_img "$OUTPUT" --out "$tmp/unpacked" --format mkbootimg \
	> "$tmp/header.txt"
grep -E 'header version|kernel_size|ramdisk size|command line args' "$tmp/header.txt"
printf 'sha256 %s\n' "$(sha256 "$OUTPUT")"
printf 'size   %s bytes\n' "$(stat -c%s "$OUTPUT")"
