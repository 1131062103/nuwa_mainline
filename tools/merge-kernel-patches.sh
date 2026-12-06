#!/usr/bin/env bash
# Concatenate the split kernel series into one patch for review/upstream.
# By default the USB gadget rename (0002) is left out; pass --all to include
# it.  The split files remain the source of truth.
#
# Usage: tools/merge-kernel-patches.sh [OUT] [--all]
set -euo pipefail
. "$(dirname -- "$0")/lib.sh"

OUT="$OUT_DIR/patches-monolithic/0001-nuwa-kernel-support.patch"
ALL=0
for arg in "$@"; do
	case "$arg" in
		--all) ALL=1 ;;
		-*) die "unknown option: $arg" ;;
		*) OUT=$arg ;;
	esac
done

SERIES="$PROJECT_ROOT/kernel/patches/series"
[ -f "$SERIES" ] || die "series not found: $SERIES"
mkdir -p "$(dirname "$OUT")"
: > "$OUT"

while IFS= read -r p; do
	[ -n "$p" ] || continue
	case "$p" in
		0002-*) [ "$ALL" = 1 ] || continue ;;
	esac
	cat "$PROJECT_ROOT/kernel/patches/$p" >> "$OUT"
	# Keep patch sections separated even if a file lacks a final newline.
	[ -z "$(tail -c 1 "$OUT")" ] || printf '\n' >> "$OUT"
done < "$SERIES"

[ -s "$OUT" ] || die "no patches merged"
log "merged patch: $OUT ($(wc -l < "$OUT") lines, $(sha256 "$OUT"))"
log "split series is still the source of truth; do not edit the merged file"
