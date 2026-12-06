#!/usr/bin/env bash
# Read-only GPT backup from a rooted Android/TWRP device.
set -euo pipefail
. "$(dirname -- "$0")/../lib.sh"

OUT=${1:-"$PROJECT_ROOT/backups/gpt-$(date +%Y%m%d-%H%M%S)"}
SERIAL=${ANDROID_SERIAL:-$FASTBOOT_SERIAL}
need adb
mkdir -p "$OUT"

log "device: $SERIAL"
adb -s "$SERIAL" get-state >/dev/null

# The device uses 4096-byte logical sectors. Primary: header LBA1 + 128 entries
# (LBA2-5). Backup: entries LBA124331003-006 + header LBA124331007.
adb -s "$SERIAL" shell 'dd if=/dev/block/sda of=/tmp/gpt-primary.bin bs=4096 skip=1          count=5'
adb -s "$SERIAL" shell 'dd if=/dev/block/sda of=/tmp/gpt-backup.bin  bs=4096 skip=124331003 count=5'
adb -s "$SERIAL" pull /tmp/gpt-primary.bin "$OUT/gpt-primary.bin"
adb -s "$SERIAL" pull /tmp/gpt-backup.bin  "$OUT/gpt-backup.bin"
adb -s "$SERIAL" shell 'rm -f /tmp/gpt-primary.bin /tmp/gpt-backup.bin'

python3 "$PROJECT_ROOT/tools/partition/verify-gpt.py" "$OUT/gpt-primary.bin" | tee "$OUT/verify.txt"
sha256sum "$OUT"/*.bin | tee "$OUT/SHA256SUMS"
log "backup: $OUT"
