#!/usr/bin/env bash
# Single entry point for the nuwa mainline project.
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=tools/lib.sh
. "$ROOT/tools/lib.sh"

usage() {
	cat <<EOF
Usage: ./build.sh <command> [args]

Shared:
  doctor              check host tools, source pin and artifacts
  sources             export the pinned kernel and apply patches
  source-path         print the materialised source tree path
  source-archive      export the patched source as a tarball
  patches-merge       merge the split series into one review patch
  patches-regen       regenerate the split series from work/linux
  clean               remove work/ and out/
  gpt <dump>          validate a raw GPT dump against tools/partition/layout.json

Scheme branches:
  all                 build kernel, DTB, initramfs and boot image / EFI
  kernel              kernel and DTB only
  image               package the already-built kernel
  esp                 uefi-dev: build a FAT32 ESP image
  verify              verify artifacts and headers
  release             verify out/ and copy the result to the branch artifacts/
  flash               boot-dev: write boot.img to boot_b (explicit confirmation)
  deploy              uefi-dev: copy EFI files to a running Linux ESP over SSH
  boot                fastboot boot without writing a partition

Run on main to see the shared commands; scheme commands require switching to
boot-dev or uefi-dev.
EOF
}

cmd=${1:-help}
if [ $# -gt 0 ]; then shift; fi

case "$cmd" in
	help|-h|--help) usage ;;
	doctor) exec "$ROOT/tools/doctor.sh" "$@" ;;
	sources)
		s=$(scheme_name)
		if [ "$s" = shared ]; then
			die "sources needs a scheme branch (boot-dev or uefi-dev)"
		fi
		exec "$ROOT/tools/prepare-kernel.sh" "$s" "$@"
		;;
	source-path)
		s=$(scheme_name)
		if [ "$s" = shared ]; then
			die "source-path needs a scheme branch (boot-dev or uefi-dev)"
		fi
		"$ROOT/tools/prepare-kernel.sh" "$s" >/dev/null
		printf '%s\n' "$WORK_DIR/linux"
		;;
	source-archive)
		s=$(scheme_name)
		if [ "$s" = shared ]; then
			die "source-archive needs a scheme branch (boot-dev or uefi-dev)"
		fi
		exec "$ROOT/tools/export-source.sh" "$@"
		;;
	patches-merge) exec "$ROOT/tools/merge-kernel-patches.sh" "$@" ;;
	patches-regen) exec "$ROOT/tools/regen-kernel-patches.sh" "$@" ;;
	clean)
		rm -rf "$WORK_DIR" "$OUT_DIR"
		log "removed $WORK_DIR and $OUT_DIR"
		;;
	gpt)
		exec python3 "$ROOT/tools/partition/verify-gpt.py" "$@"
		;;
	*)
		s=$(scheme_name)
		if [ "$s" = shared ]; then
			usage
			die "unknown or scheme-only command on main: $cmd"
		fi
		[ -x "$ROOT/$s/build.sh" ] || die "scheme script missing: $s/build.sh"
		exec "$ROOT/$s/build.sh" "$cmd" "$@"
		;;
esac
