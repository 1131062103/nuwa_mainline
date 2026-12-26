#!/usr/bin/env bash
# Build and stage the kernel modules for the current scheme.
#
# The kernel has no CONFIG_MODVERSIONS, so modules are tied to the exact
# build's vermagic.  Rebuild them after every kernel rebuild; never mix a
# module from an older kernel with a newer one.
set -euo pipefail
. "$(dirname -- "$0")/lib.sh"

SCHEME=$(scheme_name)
[ "$SCHEME" != shared ] || die "no scheme directory found (expected uefi/ or boot/)"

KDIR=${NUWA_MODULE_KDIR:-"$WORK_DIR/$SCHEME-kernel"}
DEST=${NUWA_MODULE_DEST:-"$OUT_DIR/modules-$KERNEL_RELEASE"}
CROSS=${CROSS_COMPILE:-aarch64-linux-gnu-}
JOBS=${JOBS:-$(nproc)}

prepare_kernel_tree "$SCHEME" 0
[ -f "$KDIR/.config" ] || die "kernel is not built: run './build.sh kernel' first (looked in $KDIR)"

need make depmod
MAKE=(make -j"$JOBS" -C "$WORK_DIR/linux" O="$KDIR" ARCH=arm64 "CROSS_COMPILE=$CROSS")

log "building modules ($JOBS jobs)"
"${MAKE[@]}" modules
rm -rf "$DEST"
mkdir -p "$DEST"
"${MAKE[@]}" INSTALL_MOD_PATH="$DEST" modules_install

# Strip the build-host symlinks (source/build) from the staging tree; they
# are meaningless on the device and modules_install points them at $KDIR.
rm -f "$DEST/lib/modules/$KERNEL_RELEASE/build" "$DEST/lib/modules/$KERNEL_RELEASE/source"
depmod -b "$DEST" "$KERNEL_RELEASE"

manifest="$DEST/modules.manifest"
{
	printf '# kernel %s\n' "$KERNEL_RELEASE"
	printf '# vermagic must match exactly; CONFIG_MODVERSIONS is off\n'
	find "$DEST/lib/modules/$KERNEL_RELEASE" -name '*.ko*' -printf '%P\n' | sort
} > "$manifest"
log "modules staged in $DEST ($(wc -l < "$manifest") entries)"
log "install with: rsync -a $DEST/ root@192.168.42.1:/"
