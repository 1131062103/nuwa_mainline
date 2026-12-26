#!/usr/bin/env bash
# boot: ABL direct boot image (Android header v4, built-in DTB).
set -euo pipefail
. "$(dirname -- "$0")/../tools/lib.sh"
: "${NUWA_SCHEME:=boot}"; export NUWA_SCHEME
require_scheme boot

SCHEME_DIR="$PROJECT_ROOT/boot"
KDIR="$WORK_DIR/boot-kernel"
BOOT_IR="$WORK_DIR/boot-initramfs-rootfs"
DIAG_IR="$WORK_DIR/boot-initramfs-diag"
OUT="$OUT_DIR/boot"
ART="$SCHEME_DIR/artifacts"
KREL="$KERNEL_RELEASE"
BOOT_IMG="nuwa-boot-$KREL.img"
DIAG_IMG="nuwa-diag-$KREL.img"

prepare() { "$PROJECT_ROOT/tools/prepare-kernel.sh" boot "$@"; }

kernel_rootfs() {
	"$PROJECT_ROOT/tools/mkinitramfs.sh" --out "$BOOT_IR" \
		--init "$PROJECT_ROOT/kernel/initramfs/init-rootfs"
	"$PROJECT_ROOT/tools/build-kernel.sh" \
		--config "$SCHEME_DIR/config/boot.config" \
		--out "$KDIR" --image Image.gz --dtb sm8550-xiaomi-nuwa-ufs \
		--initramfs "$BOOT_IR" --builtin-dtb 1
	cp -f "$KDIR/arch/arm64/boot/Image.gz" "$WORK_DIR/boot-rootfs-Image.gz"
}

kernel_diag() {
	"$PROJECT_ROOT/tools/mkinitramfs.sh" --out "$DIAG_IR" \
		--init "$SCHEME_DIR/initramfs/diag/init"
	"$PROJECT_ROOT/tools/build-kernel.sh" \
		--config "$SCHEME_DIR/config/boot.config" \
		--out "$KDIR" --image Image.gz --dtb sm8550-xiaomi-nuwa-ufs \
		--initramfs "$DIAG_IR" --builtin-dtb 1
}

package_image() {
	local img=$1 kernel=${2:-"$KDIR/arch/arm64/boot/Image.gz"}
	[ -f "$kernel" ] || die "kernel image not found: $kernel"
	mkdir -p "$OUT"
	"$PROJECT_ROOT/tools/mkbootimg.sh" \
		--kernel "$kernel" \
		--output "$OUT/$img" \
		--cmdline-file "$SCHEME_DIR/config/boot.cmdline"
}

publish() {
	mkdir -p "$ART"
	cp -f "$OUT/$BOOT_IMG" "$OUT/$DIAG_IMG" "$ART/"
	( cd "$ART" && sha256sum ./*.img > SHA256SUMS )
	log "published to $ART"
	cat "$ART/SHA256SUMS"
}

verify_one() {
	local img=$1 tmp
	tmp=$(mktemp -d)
	unpack_bootimg --boot_img "$img" --out "$tmp/unpacked" > "$tmp/header"
	grep -q 'boot image header version: 4' "$tmp/header" || die "$img is not header v4"
	grep -q 'kernel_size:' "$tmp/header" || die "$img has no kernel"
	local version
	version=$(gzip -dc "$tmp/unpacked/kernel" | strings -a | grep 'Linux version 7\.3\.0-sm8550 ' || true)
	if [ -z "$version" ]; then
		die "$img does not contain the expected 7.3.0-sm8550 kernel (no '+'/dirty suffix)"
	fi
	if [ "$(stat -c%s "$tmp/unpacked/ramdisk")" != 0 ]; then
		warn "$img has a non-empty ramdisk"
	fi
	log "OK: $(basename "$img") ($(stat -c%s "$img") bytes, $(sha256 "$img"))"
	cat "$tmp/header" | grep -E 'header version|command line args'
	rm -rf "$tmp"
}

verify() {
	local dir=${1:-$ART}
	if [ ! -f "$dir/$BOOT_IMG" ] && [ -f "$OUT/$BOOT_IMG" ]; then
		dir=$OUT
	fi
	[ -d "$dir" ] || die "artifact directory not found: $dir"
	need unpack_bootimg
	[ -f "$dir/$BOOT_IMG" ] || die "missing $dir/$BOOT_IMG"
	verify_one "$dir/$BOOT_IMG"
	[ -f "$dir/$DIAG_IMG" ] && verify_one "$dir/$DIAG_IMG"
	if [ -f "$dir/SHA256SUMS" ]; then
		( cd "$dir" && sha256sum -c SHA256SUMS )
	fi
	if [ -f "$KDIR/arch/arm64/boot/dts/qcom/sm8550-xiaomi-nuwa-ufs.dtb" ]; then
		python3 - "$KDIR/arch/arm64/boot/dts/qcom/sm8550-xiaomi-nuwa-ufs.dtb" <<'PY'
import sys
p=sys.argv[1]
b=open(p,'rb').read(8)
assert b[:4] == b'\xd0\x0d\xfe\xed', f"{p}: bad DTB magic {b!r}"
print(f"OK: DTB {p} ({len(open(p,'rb').read())} bytes)")
PY
	fi
}

flash_image() {
	local img=${1:-"$ART/$BOOT_IMG"}
	local mode=${2:-flash}
	[ -f "$img" ] || die "image not found: $img"
	verify_one "$img" >/dev/null
	need fastboot
	if [ "${CONFIRM:-0}" != 1 ]; then
		echo "About to write $img to boot_b and set slot b."
		echo "Set CONFIRM=1 to proceed (or use './build.sh boot boot' for a RAM-only boot)."
		exit 1
	fi
	fastboot devices
	if [ "$mode" = boot ]; then
		fastboot boot "$img"
	else
		fastboot flash boot_b "$img"
		fastboot --set-active=b
		fastboot reboot
	fi
}

case "${1:-all}" in
	all)
		shift || true
		prepare "$@"
		kernel_rootfs
		package_image "$BOOT_IMG" "$WORK_DIR/boot-rootfs-Image.gz"
		kernel_diag
		package_image "$DIAG_IMG"
		verify "$OUT"
		log "build outputs: $OUT"
		log "publish with: ./build.sh release"
		;;
	release)
		verify "$OUT"
		publish
		;;
	kernel)
		prepare
		kernel_rootfs
		;;
	diag)
		prepare
		kernel_diag
		package_image "$DIAG_IMG"
		;;
	image)
		[ -f "$WORK_DIR/boot-rootfs-Image.gz" ] || die "run './build.sh kernel' first"
		package_image "$BOOT_IMG" "$WORK_DIR/boot-rootfs-Image.gz"
		;;
	verify) verify "${2:-$ART}" ;;
	flash) shift || true; flash_image "${1:-}" flash ;;
	boot) shift || true; flash_image "${1:-}" boot ;;
	combined)
		shift || true
		exec "$SCHEME_DIR/combined/build.sh" "$@"
		;;
	manifest)
		( cd "$ART" && sha256sum ./*.img > SHA256SUMS )
		cat "$ART/SHA256SUMS"
		;;
	*)
		die "unknown boot command: $1 (all|kernel|diag|image|verify|release|flash|boot|manifest|combined)"
		;;
esac
