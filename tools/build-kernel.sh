#!/usr/bin/env bash
# Build one kernel image from the prepared tree in $WORK_DIR/linux.
set -euo pipefail
. "$(dirname -- "$0")/lib.sh"

CONFIG=
OUT=
IMAGE=
DTB=
INITRAMFS=
BUILTIN_DTB=
JOBS=${JOBS:-$(nproc)}

usage() {
	cat >&2 <<'EOF'
usage: build-kernel.sh --config FILE --out DIR --image Image|Image.gz \
       [--dtb sm8550-xiaomi-nuwa-ufs] [--initramfs DIR] [--builtin-dtb 0|1] [--jobs N]
EOF
	exit 2
}

while [ $# -gt 0 ]; do
	case "$1" in
		--config) CONFIG=$2; shift 2 ;;
		--out) OUT=$2; shift 2 ;;
		--image) IMAGE=$2; shift 2 ;;
		--dtb) DTB=$2; shift 2 ;;
		--initramfs) INITRAMFS=$2; shift 2 ;;
		--builtin-dtb) BUILTIN_DTB=$2; shift 2 ;;
		--jobs) JOBS=$2; shift 2 ;;
		*) usage ;;
	esac
done
[ -n "$CONFIG" ] && [ -n "$OUT" ] && [ -n "$IMAGE" ] || usage
[ -f "$CONFIG" ] || die "config not found: $CONFIG"
[ -d "$WORK_DIR/linux" ] || die "kernel tree missing; run ./build.sh sources"

need make aarch64-linux-gnu-gcc

mkdir -p "$OUT"
cp "$CONFIG" "$OUT/.config"

if [ -n "$INITRAMFS" ]; then
	# The kernel accepts either a directory tree or a .cpio archive
	# (see usr/Kconfig, INITRAMFS_SOURCE).
	[ -d "$INITRAMFS" ] || [ -f "$INITRAMFS" ] || \
		die "initramfs not found: $INITRAMFS"
	"$WORK_DIR/linux/scripts/config" --file "$OUT/.config" --set-str INITRAMFS_SOURCE "$INITRAMFS"
fi
if [ -n "$BUILTIN_DTB" ]; then
	if [ "$BUILTIN_DTB" = 1 ]; then
		"$WORK_DIR/linux/scripts/config" --file "$OUT/.config" --enable NUWA_FORCE_BUILTIN_DTB
	else
		"$WORK_DIR/linux/scripts/config" --file "$OUT/.config" --disable NUWA_FORCE_BUILTIN_DTB
	fi
fi
# The source tree is intentionally not a git checkout. Pin the version so the
# module vermagic stays 7.3.0-sm8550 and does not acquire a -g<sha> suffix.
"$WORK_DIR/linux/scripts/config" --file "$OUT/.config" \
	--disable LOCALVERSION_AUTO --set-str LOCALVERSION "$KERNEL_LOCALVERSION"

export ARCH=arm64
export CROSS_COMPILE=aarch64-linux-gnu-
export KBUILD_BUILD_TIMESTAMP='Thu Jan  1 00:00:00 UTC 1970'
export KBUILD_BUILD_USER=nuwa
export KBUILD_BUILD_HOST=nuwa-build
export KBUILD_BUILD_VERSION=1

log "olddefconfig ($OUT)"
make -C "$WORK_DIR/linux" O="$OUT" olddefconfig >/dev/null

if [ -n "$DTB" ]; then
	log "building qcom/$DTB.dtb"
	make -C "$WORK_DIR/linux" O="$OUT" -j"$JOBS" "qcom/$DTB.dtb"
fi

log "building $IMAGE"
if [ -n "$DTB" ]; then
	touch "$WORK_DIR/linux/arch/arm64/kernel/nuwa_dtb.S"
	make -C "$WORK_DIR/linux" O="$OUT" -j"$JOBS" NUWA_DTB_NAME="$DTB" "$IMAGE"
else
	make -C "$WORK_DIR/linux" O="$OUT" -j"$JOBS" "$IMAGE"
fi

case "$IMAGE" in
	Image.gz) built="$OUT/arch/arm64/boot/Image.gz" ;;
	Image) built="$OUT/arch/arm64/boot/Image" ;;
	*) die "unsupported image target: $IMAGE" ;;
esac
[ -s "$built" ] || die "build produced no $built"

log "kernel: $built"
printf 'sha256 %s\n' "$(sha256 "$built")"
if [ -n "$DTB" ]; then
	printf 'dtb    %s (%s bytes)\n' "$OUT/arch/arm64/boot/dts/qcom/$DTB.dtb" \
		"$(stat -c%s "$OUT/arch/arm64/boot/dts/qcom/$DTB.dtb")"
fi
