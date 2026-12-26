#!/usr/bin/env bash
# Export the exact patched kernel source for the current scheme as a
# distributable tarball.  The repository intentionally does not vendor the
# kernel tree; this is the "corresponding source" artifact for a release.
set -euo pipefail
. "$(dirname -- "$0")/lib.sh"

SCHEME=$(scheme_name)
[ "$SCHEME" != shared ] || die "no scheme directory found (expected uefi/ or boot/)"

need tar zstd sha256sum
prepare_kernel_tree "$SCHEME" 0

OUT="$OUT_DIR/nuwa-linux-$KERNEL_RELEASE-$SCHEME-source.tar.zst"
TMP=$(mktemp -d /tmp/nuwa-source.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
MANIFEST="$TMP/SOURCE.txt"

{
	printf 'kernel_repo=%s\n' "$KERNEL_REPO"
	printf 'kernel_branch=%s\n' "$KERNEL_BRANCH"
	printf 'kernel_commit=%s\n' "$KERNEL_COMMIT"
	printf 'kernel_release=%s\n' "$KERNEL_RELEASE"
	printf 'scheme=%s\n' "$SCHEME"
	printf 'patches:\n'
	while IFS= read -r p; do
		if [ "$SCHEME" = boot ] && [ "$(basename "$p")" = "0002-nuwa-usb-gadget-name.patch" ]; then
			continue
		fi
		printf '  %s  %s\n' "$(sha256 "$p")" "${p#"$PROJECT_ROOT/"}"
	done < <(patch_list "$PROJECT_ROOT/kernel/patches")
	if [ -d "$PROJECT_ROOT/$SCHEME/patches" ]; then
		while IFS= read -r p; do
			printf '  %s  %s\n' "$(sha256 "$p")" "${p#"$PROJECT_ROOT/"}"
		done < <(patch_list "$PROJECT_ROOT/$SCHEME/patches")
	fi
} > "$MANIFEST"

rm -f "$OUT"
mkdir -p "$OUT_DIR"
# Deterministic archive; SOURCE.txt is added from TMP so it lands in the
# archive root without touching the materialised tree.
tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
	--transform="s#^#nuwa-linux-$KERNEL_RELEASE-$SCHEME/#" \
	--zstd -cf "$OUT" -C "$WORK_DIR/linux" . -C "$TMP" SOURCE.txt

log "source archive: $OUT ($(stat -c%s "$OUT") bytes, $(sha256 "$OUT"))"
log "manifest:"
sed 's/^/  /' "$MANIFEST"
