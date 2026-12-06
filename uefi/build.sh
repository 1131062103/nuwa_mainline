#!/usr/bin/env bash
# uefi-dev: EFI-stub kernel + DTB + menu for the Mu UEFI / UniXNU ESP chain.
set -euo pipefail
. "$(dirname -- "$0")/../tools/lib.sh"
require_scheme uefi

SCHEME_DIR="$PROJECT_ROOT/uefi"
KDIR="$WORK_DIR/uefi-kernel"
IR="$WORK_DIR/uefi-initramfs"
# Boot-critical: the UEFI hand-off is sensitive to the initramfs's unpacked
# memory footprint.  The verified cpio (extracted from the working efi7 image)
# must be pinned; recomposing from the base tree can hang a driver initcall.
# Set USE_COMPOSED_INITRAMFS=1 to experiment with the composed tree instead.
VERIFIED_IR="$SCHEME_DIR/config/initramfs-verified.cpio"
OUT="$OUT_DIR/uefi"
STAGE="$WORK_DIR/uefi-esp"
ART="$SCHEME_DIR/artifacts"
KREL="$KERNEL_RELEASE"
EFI_NAME="NUWA-Linux-$KREL.efi"
DTB_NAME="nuwa-ufs.dtb"
FW_NAME="Mu-nuwa-handoff-clear-e752e52a.img"
ESP_IMG="nuwa-esp-320m.img"
ESP_SIZE=320M

prepare() { "$PROJECT_ROOT/tools/prepare-kernel.sh" uefi "$@"; }

build_kernel() {
	local ir="$VERIFIED_IR"
	if [ "${USE_COMPOSED_INITRAMFS:-0}" = 1 ] || [ ! -f "$ir" ]; then
		"$PROJECT_ROOT/tools/mkinitramfs.sh" --out "$IR" \
			--init "$PROJECT_ROOT/kernel/initramfs/init-rootfs"
		ir="$IR"
	fi
	log "initramfs: $ir ($(sha256 "$ir"))"
	"$PROJECT_ROOT/tools/build-kernel.sh" \
		--config "$SCHEME_DIR/config/uefi.config" \
		--out "$KDIR" --image Image --dtb sm8550-xiaomi-nuwa-ufs \
		--initramfs "$ir" --builtin-dtb 0
}

stage() {
	mkdir -p "$OUT" "$STAGE/EFI/Linux" "$STAGE/EFI/UniXNU"
	if [ -f "$KDIR/arch/arm64/boot/Image" ]; then
		cp -f "$KDIR/arch/arm64/boot/Image" "$OUT/$EFI_NAME"
	fi
	# A fresh checkout may only have the verified release artifact.
	if [ ! -f "$OUT/$EFI_NAME" ] && [ -f "$ART/$EFI_NAME" ]; then
		cp -f "$ART/$EFI_NAME" "$OUT/$EFI_NAME"
		cp -f "$ART/$DTB_NAME" "$OUT/$DTB_NAME"
		cp -f "$ART/unixnu.toml" "$OUT/unixnu.toml"
	fi
	[ -f "$OUT/$EFI_NAME" ] || die "no EFI kernel; run './build.sh kernel' or restore artifacts/"
	# The verified DTB is preferred: the rebuilt DTB differs only in the
	# ramoops reserved-memory window, which is not exercised by this boot path.
	if [ "${REBUILD_DTB:-0}" = 1 ] && [ -f "$KDIR/arch/arm64/boot/dts/qcom/sm8550-xiaomi-nuwa-ufs.dtb" ]; then
		cp -f "$KDIR/arch/arm64/boot/dts/qcom/sm8550-xiaomi-nuwa-ufs.dtb" "$OUT/$DTB_NAME"
	else
		cp -f "$SCHEME_DIR/config/$DTB_NAME" "$OUT/$DTB_NAME"
	fi
	cp -f "$SCHEME_DIR/config/unixnu.toml" "$OUT/unixnu.toml"
	cp -f "$OUT/$EFI_NAME" "$STAGE/EFI/Linux/$EFI_NAME"
	cp -f "$OUT/$DTB_NAME" "$STAGE/$DTB_NAME"
	# UniXNU resolves the menu's relative "dtb = nuwa-ufs.dtb" next to the
	# toml; keep a copy there as well as at the ESP root.
	cp -f "$OUT/$DTB_NAME" "$STAGE/EFI/UniXNU/$DTB_NAME"
	cp -f "$OUT/unixnu.toml" "$STAGE/EFI/UniXNU/unixnu.toml"
	( cd "$OUT" && sha256sum "$EFI_NAME" "$DTB_NAME" unixnu.toml > SHA256SUMS )
	log "staged: $STAGE"
}

build_esp() {
	[ -f "$OUT/$EFI_NAME" ] || stage
	need mkfs.vfat mcopy mdir fsck.fat
	mkdir -p "$OUT"
	rm -f "$OUT/$ESP_IMG"
	truncate -s "$ESP_SIZE" "$OUT/$ESP_IMG"
	mkfs.vfat -F 32 -S 4096 -n ESP "$OUT/$ESP_IMG" >/dev/null
	mcopy -s -i "$OUT/$ESP_IMG" "$STAGE/EFI" ::/
	mcopy -s -i "$OUT/$ESP_IMG" "$STAGE/$DTB_NAME" ::/
	fsck.fat -n "$OUT/$ESP_IMG"
	log "ESP image: $OUT/$ESP_IMG"
	mdir -i "$OUT/$ESP_IMG" ::/EFI
}

verify_efi() {
	local file=$1
	[ -f "$file" ] || die "missing $file"
	file "$file" | grep 'ARM64' >/dev/null || die "$file is not an ARM64 image"
	strings -a "$file" | grep 'Linux version 7\.3\.0-sm8550 ' >/dev/null || \
		die "$file does not contain 7.3.0-sm8550"
	log "OK: $(basename "$file") ($(stat -c%s "$file") bytes, $(sha256 "$file"))"
}

verify() {
	local dir=${1:-$ART}
	[ -d "$dir" ] || die "artifact directory not found: $dir"
	verify_efi "$dir/$EFI_NAME"
	python3 - "$dir/$DTB_NAME" <<'PY'
import sys
p=sys.argv[1]
b=open(p,'rb').read(8)
assert b[:4] == b'\xd0\x0d\xfe\xed', f"{p}: bad DTB magic {b!r}"
print(f"OK: DTB {p} ({len(open(p,'rb').read())} bytes)")
PY
	[ -f "$dir/SHA256SUMS" ] && ( cd "$dir" && sha256sum -c SHA256SUMS )
}

publish() {
	[ -f "$OUT/$EFI_NAME" ] || die "build first: ./build.sh all"
	verify "$OUT"
	mkdir -p "$ART"
	cp -f "$OUT/$EFI_NAME" "$OUT/$DTB_NAME" "$OUT/unixnu.toml" "$ART/"
	( cd "$ART" && sha256sum "$EFI_NAME" "$DTB_NAME" unixnu.toml > SHA256SUMS )
	log "published to $ART"
}

deploy() {
	local host="${LINUX_HOST:-192.168.42.1}"
	local user="${LINUX_USER:-root}"
	[ -f "$STAGE/EFI/Linux/$EFI_NAME" ] || stage
	need scp ssh
	log "deploying to $user@$host:/boot (ESP)"
	ssh "$user@$host" 'mkdir -p /boot/EFI/Linux /boot/EFI/UniXNU && [ ! -f /boot/EFI/UniXNU/unixnu.toml ] || cp /boot/EFI/UniXNU/unixnu.toml /boot/EFI/UniXNU/unixnu.toml.bak'
	scp "$OUT/$EFI_NAME" "$user@$host:/boot/EFI/Linux/$EFI_NAME"
	scp "$OUT/$DTB_NAME" "$user@$host:/boot/$DTB_NAME"
	scp "$OUT/$DTB_NAME" "$user@$host:/boot/EFI/UniXNU/$DTB_NAME"
	scp "$OUT/unixnu.toml" "$user@$host:/boot/EFI/UniXNU/unixnu.toml"
	ssh "$user@$host" 'sync'
	log "deployed; reboot into UEFI with './build.sh boot'"
}

boot_firmware() {
	local fw="$SCHEME_DIR/firmware/$FW_NAME"
	[ -f "$fw" ] || die "firmware not found: $fw"
	need fastboot
	if [ "${CONFIRM:-0}" != 1 ]; then
		echo "About to fastboot boot $fw"
		echo "Set CONFIRM=1 to proceed."
		exit 1
	fi
	fastboot boot "$fw"
}

flash_firmware() {
	local fw="$SCHEME_DIR/firmware/$FW_NAME"
	[ -f "$fw" ] || die "firmware not found: $fw"
	need fastboot
	if [ "${CONFIRM:-0}" != 1 ]; then
		echo "About to write $fw to boot_b and set slot b."
		echo "Set CONFIRM=1 to proceed. For a RAM-only test use './build.sh boot'."
		exit 1
	fi
	fastboot flash boot_b "$fw"
	fastboot --set-active=b
	fastboot reboot
}

case "${1:-all}" in
	all)
		shift || true
		prepare "$@"
		build_kernel
		stage
		verify "$OUT"
		;;
	kernel)
		prepare
		build_kernel
		;;
	image)
		stage
		verify "$OUT"
		;;
	esp)
		build_esp
		;;
	verify) verify "${2:-$ART}" ;;
	release) publish ;;
	deploy) deploy ;;
	boot) boot_firmware ;;
	flash) flash_firmware ;;
	menu) cat "$SCHEME_DIR/config/unixnu.toml" ;;
	*)
		die "unknown uefi command: $1 (all|kernel|image|esp|verify|release|deploy|boot|flash|menu)"
		;;
esac
