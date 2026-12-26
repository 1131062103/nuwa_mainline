#!/usr/bin/env bash
# Regenerate the shared kernel patch series from edits in work/linux.
#
# The split series in kernel/patches/ is the source of truth.  This tool
# rebuilds it by diffing a baseline (pinned commit + scheme patches + the
# USB gadget rename) against the current work/linux tree.  Files owned by
# the scheme patch or by 0002 are excluded; edit those patches directly.
#
# Usage: tools/regen-kernel-patches.sh [--check]
# Temporary trees default to /var/tmp (NUWA_REGEN_TMP overrides); KEEP_TMP=1
# keeps them for debugging.
set -euo pipefail
. "$(dirname -- "$0")/lib.sh"

SCHEME=$(scheme_name)
[ "$SCHEME" != shared ] || die "no scheme directory found (expected uefi/ or boot/)"
TREE="$WORK_DIR/linux"
[ -d "$TREE" ] || die "kernel tree not found: $TREE (run ./build.sh sources)"
[ -f "$WORK_DIR/linux.stamp" ] || warn "no source stamp; tree may not match the series"

CHECK=0
[ "${1:-}" = "--check" ] && CHECK=1
[ $# -le 1 ] || die "usage: $0 [--check]"

need git tar patch diff python3

REGEN_TMP=${NUWA_REGEN_TMP:-/var/tmp}
mkdir -p "$REGEN_TMP"
TMP=$(mktemp -d "$REGEN_TMP/nuwa-regen.XXXXXX")
log "work dir: $TMP"
if [ "${KEEP_TMP:-0}" = 1 ]; then
	trap ':' EXIT
else
	trap 'rm -rf "$TMP"' EXIT
fi
BASE="$TMP/base"
VERIFY="$TMP/verify"
mkdir -p "$BASE" "$VERIFY" "$TMP/out"

SRC=$(kernel_source_repo)
log "baseline: $KERNEL_COMMIT + scheme patches"
git -C "$SRC" archive "$KERNEL_COMMIT" | tar -x -C "$BASE"

apply_to() {
	local tree=$1 p=$2
	patch -s -p1 --forward --remove-empty-files --no-backup-if-mismatch \
		-d "$tree" < "$p" || \
		die "failed to apply $(basename "$p")"
}

if [ -d "$PROJECT_ROOT/$SCHEME/patches" ]; then
	while IFS= read -r p; do apply_to "$BASE" "$p"; done < \
		<(patch_list "$PROJECT_ROOT/$SCHEME/patches")
fi
if [ "$SCHEME" != boot ]; then
	apply_to "$BASE" "$PROJECT_ROOT/kernel/patches/0002-nuwa-usb-gadget-name.patch"
fi

git -C "$BASE" init -q
git -C "$BASE" add -A
git -C "$BASE" -c user.name=nuwa-regen -c user.email=nuwa@localhost \
	commit -q -m baseline

# Paths owned by scheme patches and 0002 must not be folded into the
# shared series.
: > "$TMP/owned.txt"
if [ -d "$PROJECT_ROOT/$SCHEME/patches" ]; then
	while IFS= read -r p; do
		git apply --numstat "$p" | awk '{print $3}' >> "$TMP/owned.txt"
	done < <(patch_list "$PROJECT_ROOT/$SCHEME/patches")
fi
if [ "$SCHEME" != boot ]; then
	git apply --numstat "$PROJECT_ROOT/kernel/patches/0002-nuwa-usb-gadget-name.patch" |
		awk '{print $3}' >> "$TMP/owned.txt"
fi
sort -u -o "$TMP/owned.txt" "$TMP/owned.txt"

LC_ALL=C diff -rq --no-dereference "$BASE" "$TREE" > "$TMP/diff.txt" || {
	rc=$?
	[ "$rc" = 1 ] || die "diff failed (rc=$rc)"
}

python3 - "$TMP/diff.txt" "$BASE" "$TREE" "$TMP/owned.txt" \
	"$TMP/changes.tsv" "$TMP/groups.tsv" <<'PY'
import fnmatch
import os
import sys

diff_file, base, tree, owned_file, changes_out, groups_out = sys.argv[1:]
base = base.rstrip("/")
tree = tree.rstrip("/")
owned = {line.strip() for line in open(owned_file) if line.strip()}

ARTIFACT_NAMES = {
    ".config", ".version", ".scmversion", "Module.symvers", "modules.order",
    "System.map", "vmlinux", "vmlinux.o", "vmlinux.a", "Image", "zImage",
}
ARTIFACT_GLOBS = (
    "*.o", "*.o.*", "*.cmd", "*.ko", "*.ko.*", "*.mod", "*.mod.c", "*.d",
    "*.dtb", "*.dtbo", "*.a", "*.so", "*.pyc", "*.order", "*.symvers", "*.su",
    "*.tmp", ".tmp_*", "*.rej", "*.orig",
)


def is_artifact(rel):
    name = rel.rsplit("/", 1)[-1]
    if name in ARTIFACT_NAMES:
        return True
    if any(fnmatch.fnmatch(name, pat) for pat in ARTIFACT_GLOBS):
        return True
    if rel.startswith(("include/config/", "include/generated/")):
        return True
    if "/include/generated/" in rel or "/include/config/" in rel:
        return True
    if rel.startswith("usr/") and name.startswith("initramfs"):
        return True
    return False


def group_of(rel):
    # Keep this order identical to tools/split-kernel-patches.sh: DTS is
    # matched before the generic arch rule.
    if rel.startswith("arch/arm64/boot/dts/"):
        return "07-dts"
    if rel.startswith("arch/arm64/"):
        return "01-arch"
    if rel.startswith("drivers/gpu/drm/"):
        return "02-drm"
    if rel.startswith("drivers/usb/"):
        return "03-usb"
    if rel.startswith(("drivers/interconnect/", "drivers/iommu/")):
        return "04-soc"
    if rel.startswith("drivers/net/wireless/"):
        return "05-wifi"
    if rel.startswith("sound/soc/"):
        return "06-audio"
    return "08-other"


changes = []
skipped = []
for line in open(diff_file, errors="surrogateescape"):
    line = line.rstrip("\n")
    if not line:
        continue
    if line.startswith("Files "):
        rest = line[len("Files "):]
        if not rest.endswith(" differ"):
            continue
        rest = rest[: -len(" differ")]
        a = rest.split(" and ", 1)[0]
        rel, status = os.path.relpath(a, base), "M"
    elif line.startswith("Only in "):
        rest = line[len("Only in "):]
        directory, name = rest.split(": ", 1)
        path = os.path.join(directory, name)
        if directory == base or directory.startswith(base + os.sep):
            status = "D"
            rel = os.path.relpath(path, base)
        elif directory == tree or directory.startswith(tree + os.sep):
            status = "A"
            rel = os.path.relpath(path, tree)
        else:
            continue
    elif line.startswith("File "):
        a = line[len("File "):].split(" is a ", 1)[0]
        rel, status = os.path.relpath(a, base), "M"
    else:
        continue

    rel = rel.replace(os.sep, "/")
    if rel == ".git" or rel.startswith(".git/"):
        continue
    if is_artifact(rel):
        continue
    if rel in owned:
        skipped.append(rel)
        continue
    changes.append((status, rel))

seen = set()
unique = []
for status, rel in changes:
    if rel in seen:
        continue
    seen.add(rel)
    unique.append((status, rel))

with open(changes_out, "w") as f:
    for status, rel in unique:
        f.write(f"{status}\t{rel}\n")

groups = {}
for status, rel in unique:
    groups.setdefault(group_of(rel), []).append(rel)
with open(groups_out, "w") as f:
    for group in sorted(groups):
        for rel in sorted(groups[group]):
            f.write(f"{group}\t{rel}\n")

for rel in sorted(set(skipped)):
    print(f"warn: {rel} is owned by 0002 or the scheme patch; edit it there",
          file=sys.stderr)
print(f"changed files: {len(unique)}; groups: {len(groups)}")
PY

if [ ! -s "$TMP/changes.tsv" ]; then
	log "no changed files; nothing to regenerate"
	exit 0
fi

while IFS=$'\t' read -r status rel; do
	case "$status" in
		A|M)
			mkdir -p "$BASE/$(dirname "$rel")"
			cp -a "$TREE/$rel" "$BASE/$rel"
			;;
		D) rm -rf "$BASE/$rel" ;;
	esac
done < "$TMP/changes.tsv"

git -C "$BASE" add -A

PATCH_GROUPS=(01-arch 02-drm 03-usb 04-soc 05-wifi 06-audio 07-dts 08-other)
for group in "${PATCH_GROUPS[@]}"; do
	mapfile -t paths < <(awk -F'\t' -v g="$group" '$1 == g { print $2 }' \
		"$TMP/groups.tsv")
	[ "${#paths[@]}" -gt 0 ] || continue
	log "generating $group (${#paths[@]} files)"
	git -C "$BASE" diff --cached --binary --full-index -- "${paths[@]}" > "$TMP/out/$group.patch"
	[ -s "$TMP/out/$group.patch" ] || die "empty regenerated patch: $group"
done
log "generated $(find "$TMP/out" -name '*.patch' | wc -l) patches"

# Verify the regenerated series (plus scheme patches and 0002) reproduces
# the current work tree for every changed path.
git -C "$SRC" archive "$KERNEL_COMMIT" | tar -x -C "$VERIFY"
for group in "${PATCH_GROUPS[@]}"; do
	[ -f "$TMP/out/$group.patch" ] || continue
	apply_to "$VERIFY" "$TMP/out/$group.patch"
done
if [ "$SCHEME" != boot ]; then
	# 0002 is not part of the regenerated series; apply the repo copy.
	apply_to "$VERIFY" "$PROJECT_ROOT/kernel/patches/0002-nuwa-usb-gadget-name.patch"
fi
if [ -d "$PROJECT_ROOT/$SCHEME/patches" ]; then
	while IFS= read -r p; do apply_to "$VERIFY" "$p"; done < \
		<(patch_list "$PROJECT_ROOT/$SCHEME/patches")
fi

while IFS=$'\t' read -r status rel; do
	case "$status" in
		A|M) cmp -s "$VERIFY/$rel" "$TREE/$rel" || die "verify failed: $rel" ;;
		D) [ ! -e "$VERIFY/$rel" ] || die "verify failed (not deleted): $rel" ;;
	esac
done < "$TMP/changes.tsv"
log "verification passed"

if [ "$CHECK" = 1 ]; then
	log "check only; regenerated patches are in $TMP/out"
	exit 0
fi

for group in "${PATCH_GROUPS[@]}"; do
	[ -f "$TMP/out/$group.patch" ] || continue
	cp -f "$TMP/out/$group.patch" "$PROJECT_ROOT/kernel/patches/$group.patch"
done
{
	for group in "${PATCH_GROUPS[@]}"; do
		[ -f "$PROJECT_ROOT/kernel/patches/$group.patch" ] && printf '%s\n' "$group.patch"
	done
	printf '%s\n' "0002-nuwa-usb-gadget-name.patch"
} > "$PROJECT_ROOT/kernel/patches/series"

log "regenerated kernel/patches/series from $TREE"
log "review 'git diff kernel/patches' before committing"
