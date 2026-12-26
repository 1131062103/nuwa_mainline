#!/usr/bin/env bash
# Shared shell helpers. Source only.
set -euo pipefail

_lib_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$_lib_dir/.." && pwd)
# shellcheck source=../config/device.env
. "$PROJECT_ROOT/config/device.env"

WORK_DIR=${NUWA_WORK:-"$PROJECT_ROOT/work"}
OUT_DIR=${NUWA_OUT:-"$PROJECT_ROOT/out"}

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARN:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

need() {
	local cmd
	for cmd in "$@"; do
		command -v "$cmd" >/dev/null 2>&1 || die "missing command: $cmd"
	done
}

# Scheme selection.  Both boot/ and uefi/ live on main; NUWA_SCHEME picks one
# (default: uefi).  The top-level build.sh sets it from a leading scheme arg.
scheme_name() {
	local s=${NUWA_SCHEME:-}
	if [ -n "$s" ]; then
		[ -d "$PROJECT_ROOT/$s" ] || die "unknown scheme: $s (expected boot or uefi)"
		printf '%s\n' "$s"
		return 0
	fi
	if [ -d "$PROJECT_ROOT/uefi" ]; then echo uefi
	elif [ -d "$PROJECT_ROOT/boot" ]; then echo boot
	else echo shared
	fi
}

scheme_dir() {
	local s
	s=$(scheme_name)
	[ "$s" != shared ] || die "no scheme directory found (expected uefi/ or boot/)"
	echo "$PROJECT_ROOT/$s"
}

sha256() { sha256sum "$1" | awk '{print $1}'; }

# Resolve a usable local kernel git checkout.
kernel_source_repo() {
	local candidate
	for candidate in \
		"${NUWA_LINUX_SRC:-}" \
		"$PROJECT_ROOT/sources/linux" \
		"$NUWA_LINUX_SRC_DEFAULT"
	do
		[ -n "$candidate" ] || continue
		if [ -d "$candidate/.git" ] && git -C "$candidate" cat-file -e "$KERNEL_COMMIT^{commit}" 2>/dev/null; then
			printf '%s\n' "$candidate"
			return 0
		fi
	done
	die "kernel repository not found (set NUWA_LINUX_SRC to a checkout containing $KERNEL_COMMIT)"
}

# Apply a patch to an extracted (non-git) tree.  The tree lives inside the
# project's git worktree, so "cd $tree && git apply" resolves paths against
# the repository root and silently skips them; run git apply from the
# repository top with --directory instead.
apply_kernel_patch() {
	local tree=$1 patch=$2 top rel
	top=$(git -C "$tree" rev-parse --show-toplevel 2>/dev/null || true)
	if [ -n "$top" ] && [ "$top" != "$tree" ]; then
		rel=$(realpath --relative-to="$top" "$tree")
		( cd "$top" && git apply --whitespace=nowarn --directory="$rel" "$patch" )
	else
		( cd "$tree" && git apply --whitespace=nowarn "$patch" )
	fi
}

# List patches in series order when a series file exists, otherwise use the
# sorted glob so older checkouts keep working.
patch_list() {
	local dir=$1 p
	if [ -f "$dir/series" ]; then
		while IFS= read -r p; do
			[ -n "$p" ] || continue
			[ -f "$dir/$p" ] || die "series lists missing patch: $dir/$p"
			printf '%s\n' "$dir/$p"
		done < <(sed -e 's/#.*//' -e 's/[[:space:]]*$//' "$dir/series")
	else
		for p in "$dir"/*.patch; do
			[ -e "$p" ] || continue
			printf '%s\n' "$p"
		done
	fi
}

# Materialise a clean, non-git source tree at $WORK_DIR/linux.
# A stamp ties the tree to the commit and patch series.
prepare_kernel_tree() {
	local scheme=$1 force=${2:-0}
	local src tree stamp patch_hash want
	src=$(kernel_source_repo)
	tree="$WORK_DIR/linux"
	stamp="$WORK_DIR/linux.stamp"
	patch_hash=$(
		{
			while IFS= read -r p; do
				if [ "$scheme" = boot ] && [ "$(basename "$p")" = "0002-nuwa-usb-gadget-name.patch" ]; then
					continue
				fi
				cat "$p"
			done < <(patch_list "$PROJECT_ROOT/kernel/patches")
			if [ -d "$PROJECT_ROOT/$scheme/patches" ]; then
				while IFS= read -r p; do cat "$p"; done < <(patch_list "$PROJECT_ROOT/$scheme/patches")
			fi
		} | sha256sum | awk '{print $1}'
	)
	want="$KERNEL_COMMIT $patch_hash"

	if [ "$force" != 1 ] && [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$want" ] && [ -d "$tree" ]; then
		log "kernel tree is current: $tree"
		return 0
	fi

	need git tar
	log "materialising $KERNEL_COMMIT from $src"
	rm -rf "$tree"
	mkdir -p "$tree"
	git -C "$src" archive "$KERNEL_COMMIT" | tar -x -C "$tree"

	log "applying kernel patch series"
	local p
	while IFS= read -r p; do
		if [ "$scheme" = boot ] && [ "$(basename "$p")" = "0002-nuwa-usb-gadget-name.patch" ]; then
			log "  $(basename "$p") (skipped for boot)"
			continue
		fi
		log "  $(basename "$p")"
		apply_kernel_patch "$tree" "$p"
	done < <(patch_list "$PROJECT_ROOT/kernel/patches")
	if [ -d "$PROJECT_ROOT/$scheme/patches" ]; then
		while IFS= read -r p; do
			log "  $(basename "$p")"
			apply_kernel_patch "$tree" "$p"
		done < <(patch_list "$PROJECT_ROOT/$scheme/patches")
	fi

	printf '%s\n' "$want" > "$stamp"
}

require_scheme() {
	local want=$1 got
	got=$(scheme_name)
	[ "$got" = "$want" ] || \
		die "this command requires scheme $want (current: $got); use './build.sh $want <cmd>'"
}
