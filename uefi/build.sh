#!/usr/bin/env bash
# uefi: EFI-stub kernel + DTB + menu for the Mu UEFI / UniXNU ESP chain.
set -euo pipefail
. "$(dirname -- "$0")/../tools/lib.sh"
: "${NUWA_SCHEME:=uefi}"; export NUWA_SCHEME
require_scheme uefi

SCHEME_DIR="$PROJECT_ROOT/uefi"
KDIR="$WORK_DIR/uefi-kernel"
IR="$WORK_DIR/uefi-initramfs"
# The composed initramfs (base tree + init/rescue + diag-init) is the default;
# it was validated on hardware on 2026-12-06.  The cpio extracted from the
# working efi7 image is kept as a fallback: USE_VERIFIED_INITRAMFS=1.
VERIFIED_IR="$SCHEME_DIR/config/initramfs-verified.cpio"
OUT="$OUT_DIR/uefi"
STAGE="$WORK_DIR/uefi-esp"
ART="$SCHEME_DIR/artifacts"
KREL="$KERNEL_RELEASE"
EFI_NAME="NUWA-Linux-$KREL.efi"
PREV_NAME="NUWA-Linux-previous.efi"
DTB_NAME="nuwa-ufs.dtb"
FW_NAME="Mu-nuwa-handoff-clear-e752e52a.img"
ESP_IMG="nuwa-esp-320m.img"
ESP_SIZE=320M

prepare() { "$PROJECT_ROOT/tools/prepare-kernel.sh" uefi "$@"; }

build_kernel() {
	local ir="$IR"
	if [ "${USE_VERIFIED_INITRAMFS:-0}" = 1 ]; then
		ir="$VERIFIED_IR"
		[ -f "$ir" ] || die "verified initramfs not found: $ir"
	else
		"$PROJECT_ROOT/tools/mkinitramfs.sh" --out "$IR" \
			--init "$PROJECT_ROOT/kernel/initramfs/init-rootfs"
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
	# A fresh ESP has no previous kernel; keep the image self-consistent.
	cp -f "$STAGE/EFI/Linux/$EFI_NAME" "$STAGE/EFI/Linux/$PREV_NAME"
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
	python3 - "$dir/unixnu.toml" <<'PY'
import sys
import tomllib

with open(sys.argv[1], "rb") as f:
    cfg = tomllib.load(f)
ids = [e["id"] for e in cfg.get("entry", [])]
assert ids, "menu has no entries"
assert len(ids) == len(set(ids)), f"duplicate menu ids: {ids}"
print(f"OK: menu {sys.argv[1]} ({len(ids)} entries: {', '.join(ids)})")
PY
}

publish() {
	[ -f "$OUT/$EFI_NAME" ] || die "build first: ./build.sh all"
	verify "$OUT"
	mkdir -p "$ART"
	cp -f "$OUT/$EFI_NAME" "$OUT/$DTB_NAME" "$OUT/unixnu.toml" "$ART/"
	( cd "$ART" && sha256sum "$EFI_NAME" "$DTB_NAME" unixnu.toml > SHA256SUMS )
	log "published to $ART"
}

remote_mount_esp() {
	local host=$1 user=$2
	ssh "$user@$host" "mkdir -p /boot/EFI/Linux /boot/EFI/UniXNU
		mountpoint -q /boot || mount $ESP_PART /boot 2>/dev/null || true
		mountpoint -q /boot" || die "ESP is not mounted on $host"
}

put_atomic() {
	local host=$1 user=$2 src=$3 dst=$4 sha
	sha=$(sha256 "$src")
	scp "$src" "$user@$host:$dst.new"
	ssh "$user@$host" "sha256sum '$dst.new' | grep -q '$sha' && mv -f '$dst.new' '$dst'" || \
		die "atomic install failed: $dst"
}

deploy() {
	local host="${LINUX_HOST:-192.168.42.1}"
	local user="${LINUX_USER:-root}"
	[ -f "$STAGE/EFI/Linux/$EFI_NAME" ] || stage
	need scp ssh sha256sum
	log "deploying to $user@$host:/boot (ESP)"
	remote_mount_esp "$host" "$user"
	ssh "$user@$host" 'cp -f /boot/EFI/UniXNU/unixnu.toml /boot/EFI/UniXNU/unixnu.toml.bak 2>/dev/null || true'
	# Keep the kernel currently on the ESP as "previous" before replacing it.
	# Resolve it from the filenames, not just today's $EFI_NAME, so a version
	# bump (7.3.0 -> 7.4.0) still preserves the old kernel.
	ssh "$user@$host" "old=\$(ls -1 /boot/EFI/Linux/NUWA-Linux-*.efi 2>/dev/null |
		grep -vE 'previous|known-good' | head -1);
		if [ -n \"\$old\" ] && [ -f \"\$old\" ]; then
			cp -f \"\$old\" '/boot/EFI/Linux/$PREV_NAME.new' &&
			cmp -s \"\$old\" '/boot/EFI/Linux/$PREV_NAME.new' &&
			mv -f '/boot/EFI/Linux/$PREV_NAME.new' '/boot/EFI/Linux/$PREV_NAME'
		fi" || die "failed to keep previous kernel"
	put_atomic "$host" "$user" "$OUT/$DTB_NAME" "/boot/$DTB_NAME"
	put_atomic "$host" "$user" "$OUT/$DTB_NAME" "/boot/EFI/UniXNU/$DTB_NAME"
	put_atomic "$host" "$user" "$OUT/unixnu.toml" "/boot/EFI/UniXNU/unixnu.toml"
	# Kernel last: until this succeeds, the menu still points at the old one.
	put_atomic "$host" "$user" "$OUT/$EFI_NAME" "/boot/EFI/Linux/$EFI_NAME"
	# A fresh ESP has no previous kernel; make the entry valid.
	ssh "$user@$host" "if [ ! -f '/boot/EFI/Linux/$PREV_NAME' ]; then
		cp -f '/boot/EFI/Linux/$EFI_NAME' '/boot/EFI/Linux/$PREV_NAME'
	fi" || die "failed to seed previous kernel"
	ssh "$user@$host" "sync; ls -l '/boot/EFI/Linux/$EFI_NAME' '/boot/EFI/Linux/$PREV_NAME';
		sha256sum '/boot/EFI/Linux/$EFI_NAME' '/boot/EFI/Linux/$PREV_NAME'"
	log "deployed; use 'previous' in UniXNU to roll back"
}

deploy_rootfs() {
	local host="${LINUX_HOST:-192.168.42.1}"
	local user="${LINUX_USER:-root}"
	need scp ssh tar
	log "installing rootfs helpers on $user@$host"
	tar -C "$PROJECT_ROOT" -cf - rootfs | \
		ssh "$user@$host" 'rm -rf /tmp/nuwa-rootfs && mkdir -p /tmp/nuwa-rootfs && tar -C /tmp/nuwa-rootfs -xf - && sh /tmp/nuwa-rootfs/rootfs/install.sh'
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
	local host="${LINUX_HOST:-192.168.42.1}"
	local user="${LINUX_USER:-root}"
	[ -f "$fw" ] || die "firmware not found: $fw"
	need fastboot
	if [ "${CONFIRM:-0}" != 1 ]; then
		echo "About to replace boot_b with $FW_NAME and set slot b."
		echo "Mu UEFI becomes the ABL default; keep fastboot/known-good recovery."
		echo "Set CONFIRM=1 to proceed. For a RAM-only test use './build.sh boot'."
		exit 1
	fi
	if ! ssh -o ConnectTimeout=5 "$user@$host" 'mkdir -p /root/nuwa-backup; f=/root/nuwa-backup/boot_b-$(date +%Y%m%d-%H%M%S).img; dd if=/dev/disk/by-partlabel/boot_b of=$f bs=1M 2>/dev/null; sync; test -s $f && echo "backup: $f"'; then
		[ "${ALLOW_NO_BACKUP:-0}" = 1 ] || \
			die "cannot back up boot_b (device not running Linux); set ALLOW_NO_BACKUP=1 only if a backup already exists"
	fi
	fastboot flash boot_b "$fw"
	fastboot --set-active=b
	fastboot getvar current-slot 2>&1 | tail -1
	log "boot_b now holds Mu UEFI; reboot to enter UniXNU"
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
	rootfs) deploy_rootfs ;;
	boot) boot_firmware ;;
	flash) flash_firmware ;;
	menu) cat "$SCHEME_DIR/config/unixnu.toml" ;;
	*)
		die "unknown uefi command: $1 (all|kernel|image|esp|verify|release|deploy|rootfs|boot|flash|menu)"
		;;
esac
