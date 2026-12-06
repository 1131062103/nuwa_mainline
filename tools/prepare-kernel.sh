#!/usr/bin/env bash
# Export the pinned kernel commit and apply the patch series for a scheme.
set -euo pipefail
. "$(dirname -- "$0")/lib.sh"

SCHEME=${1:-}
[ -n "$SCHEME" ] || die "usage: prepare-kernel.sh boot|uefi [--force]"
shift || true
FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1

prepare_kernel_tree "$SCHEME" "$FORCE"
log "source ready: $WORK_DIR/linux"
printf 'commit %s\n' "$KERNEL_COMMIT"
printf 'stamp  %s\n' "$(cat "$WORK_DIR/linux.stamp")"
