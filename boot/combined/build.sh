#!/usr/bin/env bash
# boot: combined BOOT (stock Android kernel + selector + Mu UEFI).
set -euo pipefail
. "$(dirname -- "$0")/../../tools/lib.sh"
: "${NUWA_SCHEME:=boot}"; export NUWA_SCHEME
require_scheme boot

SCHEME_DIR="$PROJECT_ROOT/boot/combined"
SEL_DIR="$SCHEME_DIR/selector"
OUT="$OUT_DIR/combined"
WORK="$WORK_DIR/combined"

STOCK_BOOT=${STOCK_BOOT:-}
UEFI_FD=${UEFI_FD:-}
BOOTSHIM=${BOOTSHIM:-}
TARGET=${TARGET:-none}
CMDLINE=${CMDLINE:-}
LABEL=${LABEL:-}
IMAGE=${IMAGE:-}
CONFIRM=${CONFIRM:-0}

usage() {
	cat <<EOF
Usage: ./build.sh boot combined <command>

Commands:
  all       build the selector and the combined boot image (default)
  selector  build only the freestanding selector
  image     build the selector and the combined boot image
  verify    verify the image structure, metadata and request page
  test      fastboot boot the image (RAM only; requires CONFIRM=1)

Inputs (environment):
  STOCK_BOOT=/path/to/boot.img or boot_a partition dump
  UEFI_FD=/path/to/SILICIUM_UEFI.fd   (must be 0x300000 bytes)
  BOOTSHIM=/path/to/BootShim.bin
  TARGET=none|uefi                    none: 5 s menu (default)
                                      uefi: request page, direct UEFI
  CMDLINE='...'                       optional boot image cmdline
  LABEL=miui14|hyperos3|...           output name suffix, e.g.
                                      nuwa-combined-<LABEL>-menu.img
  IMAGE=...                           image path for verify/test
  CONFIRM=1                           required for test

The script never flashes a partition.  The combined image expects the active
slot's stock vendor_boot/init_boot, normally slot A for MIUI/HyperOS.
EOF
}

need_inputs() {
	[ -n "$STOCK_BOOT" ] || die "set STOCK_BOOT to a stock boot.img or boot_a partition dump"
	[ -n "$UEFI_FD" ] || die "set UEFI_FD to SILICIUM_UEFI.fd"
	[ -n "$BOOTSHIM" ] || die "set BOOTSHIM to BootShim.bin"
	[ -f "$STOCK_BOOT" ] || die "STOCK_BOOT not found: $STOCK_BOOT"
	[ -f "$UEFI_FD" ] || die "UEFI_FD not found: $UEFI_FD"
	[ -f "$BOOTSHIM" ] || die "BOOTSHIM not found: $BOOTSHIM"
}

image_name() {
	local kind
	case "$TARGET" in
		none) kind=menu ;;
		uefi) kind=uefi ;;
		*) die "TARGET must be none or uefi" ;;
	esac
	if [ -n "$LABEL" ]; then
		printf 'nuwa-combined-%s-%s.img\n' "$LABEL" "$kind"
	else
		printf 'nuwa-combined-%s.img\n' "$kind"
	fi
}

selector() {
	need clang ld.lld llvm-objcopy nm
	mkdir -p "$WORK"
	local cflags=(
		--target=aarch64-linux-gnu -O2 -std=c11 -ffreestanding -fno-builtin
		-fno-stack-protector -fno-unwind-tables -fno-asynchronous-unwind-tables
		-mgeneral-regs-only -mstrict-align -fshort-wchar -Wall -Wextra -Werror
		-Wno-unused-function -DPIANO_EARLY_CHOOSER
	)
	local source
	for source in Entry.S EarlyMmio.S EarlyMap.S; do
		clang --target=aarch64-linux-gnu -c "$SEL_DIR/$source" \
			-o "$WORK/${source%.S}.o"
	done
	for source in BootSelect.c BootRequest.c EarlySplash.c EarlyKeys.c trace_stub.c; do
		clang "${cflags[@]}" -c "$SEL_DIR/$source" -o "$WORK/${source%.c}.o"
	done
	local objects=(
		"$WORK/Entry.o" "$WORK/BootSelect.o" "$WORK/BootRequest.o"
		"$WORK/EarlySplash.o" "$WORK/EarlyKeys.o" "$WORK/EarlyMmio.o"
		"$WORK/EarlyMap.o" "$WORK/trace_stub.o"
	)
	ld.lld -T "$SEL_DIR/BootSelect.ld" "${objects[@]}" -o "$WORK/bootselect.elf"
	llvm-objcopy -O binary "$WORK/bootselect.elf" "$WORK/bootselect.bin"
	log "selector: $WORK/bootselect.bin"
	nm -n "$WORK/bootselect.elf" |
		grep -E '_start$|bootselect_metadata|__image_end' || true
}

verify_image() {
	local img=$1
	need_inputs
	[ -f "$img" ] || die "image not found: $img"
	[ -f "$WORK/bootselect.elf" ] || selector
	python3 -I "$SCHEME_DIR/tools/repack.py" verify \
		--image "$img" \
		--boot-image "$STOCK_BOOT" \
		--elf "$WORK/bootselect.elf" \
		--bin "$WORK/bootselect.bin" \
		--shim "$BOOTSHIM" \
		--fd "$UEFI_FD" \
		--target "$TARGET" \
		--cmdline "$CMDLINE"
}

image() {
	need_inputs
	need mkbootimg python3
	local name
	name=$(image_name)
	mkdir -p "$OUT"
	selector
	python3 -I "$SCHEME_DIR/tools/repack.py" build \
		--boot-image "$STOCK_BOOT" \
		--elf "$WORK/bootselect.elf" \
		--bin "$WORK/bootselect.bin" \
		--shim "$BOOTSHIM" \
		--fd "$UEFI_FD" \
		--target "$TARGET" \
		--output "$WORK/container.bin"
	: > "$WORK/empty"
	if [ -n "$CMDLINE" ]; then
		mkbootimg --header_version 4 --pagesize 4096 \
			--kernel "$WORK/container.bin" --ramdisk "$WORK/empty" \
			--cmdline "$CMDLINE" -o "$OUT/$name"
	else
		mkbootimg --header_version 4 --pagesize 4096 \
			--kernel "$WORK/container.bin" --ramdisk "$WORK/empty" \
			-o "$OUT/$name"
	fi
	verify_image "$OUT/$name"
	log "image: $OUT/$name"
}

verify() {
	need_inputs
	local img=$IMAGE
	if [ -z "$img" ]; then
		img="$OUT/$(image_name)"
	fi
	verify_image "$img"
}

test_image() {
	need fastboot
	[ "$CONFIRM" = 1 ] || die "set CONFIRM=1 to run fastboot boot (no partition is written)"
	local img=$IMAGE
	if [ -z "$img" ]; then
		img="$OUT/$(image_name)"
	fi
	[ -f "$img" ] || die "image not found: $img (run './build.sh combined image' first)"
	fastboot devices
	local slot
	slot=$(fastboot getvar current-slot 2>&1 | sed -n 's/^current-slot: //p' | tail -n1)
	log "current slot: ${slot:-unknown}"
	if [ "$slot" != a ]; then
		warn "combined image expects slot A's stock vendor_boot/init_boot; switch with 'fastboot --set-active=a' if needed"
	fi
	log "fastboot boot $img (RAM only; no partition write)"
	fastboot boot "$img"
}

case "${1:-all}" in
	all|image) image ;;
	selector) selector ;;
	verify) verify ;;
	test)
		shift || true
		if [ $# -gt 0 ]; then IMAGE=$1; fi
		test_image
		;;
	help|-h|--help) usage ;;
	*)
		usage
		die "unknown combined command: $1 (all|selector|image|verify|test)"
		;;
esac
