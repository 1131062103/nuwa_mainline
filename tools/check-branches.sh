#!/usr/bin/env bash
# Check that shared paths have not drifted between main and the scheme branches.
# Run from any worktree of this repository.
set -euo pipefail
. "$(dirname -- "$0")/lib.sh"

base=${1:-main}
fail=0
git rev-parse --verify "$base" >/dev/null 2>&1 || die "base branch not found: $base"

# Paths that must be identical on every scheme branch.  Scheme-specific
# directories (boot/, uefi/) and their docs are intentionally excluded.
shared=(tools rootfs config kernel/patches)

for b in boot-dev uefi-dev; do
	if ! git rev-parse --verify "$b" >/dev/null 2>&1; then
		warn "branch not found: $b"
		continue
	fi
	drift=$(git diff --name-only "$base" "$b" -- "${shared[@]}" 2>/dev/null || true)
	if [ -n "$drift" ]; then
		printf 'drift %s vs %s:\n%s\n' "$b" "$base" "$drift"
		fail=1
	else
		printf 'ok    %s shared paths match %s\n' "$b" "$base"
	fi
done

exit "$fail"
