#!/usr/bin/env bash
# Preview or apply migration of large firmware/kernel binaries to Git LFS.
# Applying rewrites history on every ref; run it only in a maintenance window
# and after coordinating with everyone who uses the repository.
set -euo pipefail
. "$(dirname -- "$0")/lib.sh"

command -v git-lfs >/dev/null 2>&1 || die "git-lfs is not installed"
git lfs install --local >/dev/null

INCLUDE="*.efi,*.img"
if [ "${1:-}" != "--apply" ]; then
	log "preview only (pass --apply to rewrite history)"
	git lfs migrate info --include="$INCLUDE" --everything
	exit 0
fi

echo "This rewrites history for all refs and must be force-pushed."
printf 'Type APPLY to continue: '
read -r answer
[ "$answer" = APPLY ] || die "aborted"

git lfs migrate import --include="$INCLUDE" --everything
log "history rewritten; add .gitattributes and force-push every branch"
log "suggested .gitattributes:"
printf '  *.efi filter=lfs diff=lfs merge=lfs -text\n'
printf '  *.img filter=lfs diff=lfs merge=lfs -text\n'
