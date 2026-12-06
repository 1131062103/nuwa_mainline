#!/usr/bin/env bash
# Record the exact firmware inputs: upstream commit, UniXNUPkg tree hash,
# local patches, final image, and host toolchain versions.
set -euo pipefail
SRC=${1:-${UEFI_SRC:-}}
[ -n "$SRC" ] && [ -d "$SRC/UniXNUPkg" ] || {
	echo "usage: $0 UEFI_SOURCE_ROOT [OUT]" >&2
	exit 2
}
HERE=$(cd -- "$(dirname -- "$0")" && pwd)
OUT=${2:-"$HERE/manifest.txt"}
img=$(ls "$HERE"/Mu-nuwa-handoff-clear-*.img 2>/dev/null | head -1 || true)
{
	echo "# Mu UEFI firmware source manifest"
	echo "generated: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
	echo "upstream_commit: $(git -C "$SRC" rev-parse HEAD 2>/dev/null || echo unknown)"
	echo "upstream_dirty_files: $(git -C "$SRC" status --porcelain 2>/dev/null | wc -l)"
	echo "unixnu_pkg_sha256: $(cd "$SRC/UniXNUPkg" && find . -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | awk '{print $1}')"
	echo "patch_0001: $(sha256sum "$HERE/patches/0001-nuwa-uefi-local.patch" | awk '{print $1}')"
	echo "patch_0002: $(sha256sum "$HERE/patches/0002-unixnu-clear-before-boot.patch" | awk '{print $1}')"
	if [ -n "$img" ]; then
		echo "image: $(basename "$img") $(sha256sum "$img" | awk '{print $1}')"
	fi
	echo "clang: $(clang --version 2>/dev/null | head -1)"
	echo "python: $(python3 --version 2>&1)"
	echo "edk2-pytool-extensions: $(python3 -m pip show edk2-pytool-extensions 2>/dev/null | awk '/^Version:/{print $2}')"
} > "$OUT"
cat "$OUT"
