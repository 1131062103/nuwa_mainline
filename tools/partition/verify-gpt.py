#!/usr/bin/env python3
"""Validate a raw nuwa GPT dump against tools/partition/layout.json.

The device uses 4096-byte logical sectors. A dump may be 512-byte or 4096-byte
addressed; detect the GPT header by searching the first few sectors for
"EFI PART" and use the firmware's sector size for all LBA arithmetic.
"""
from __future__ import annotations

import argparse
import json
import struct
import sys
import zlib
from pathlib import Path


def parse_gpt(blob: bytes):
    candidates = []
    for sector in (4096, 512):
        limit = min(len(blob), sector * 8)
        pos = blob.find(b"EFI PART", 0, limit)
        if pos >= 0 and pos % sector == 0:
            candidates.append((sector, pos))
    if not candidates:
        raise ValueError("no GPT header found in the first 8 sectors")
    # A dump may start at LBA1 (common: dd skip=1) or at LBA0.
    sector, hdr_off = candidates[0]
    h = blob[hdr_off:hdr_off + 92]
    if len(h) < 92:
        raise ValueError("truncated GPT header")
    header_size = struct.unpack_from("<I", h, 12)[0]
    header_crc = struct.unpack_from("<I", h, 16)[0]
    if header_size < 92 or header_size > sector:
        raise ValueError(f"bad header size {header_size}")
    check = bytearray(blob[hdr_off:hdr_off + header_size])
    struct.pack_into("<I", check, 16, 0)
    if zlib.crc32(check) & 0xFFFFFFFF != header_crc:
        raise ValueError("GPT header CRC mismatch")
    my_lba = struct.unpack_from("<Q", h, 24)[0]
    base_lba = my_lba - hdr_off // sector
    alt_lba = struct.unpack_from("<Q", h, 32)[0]
    first_usable = struct.unpack_from("<Q", h, 40)[0]
    last_usable = struct.unpack_from("<Q", h, 48)[0]
    entries_lba = struct.unpack_from("<Q", h, 72)[0]
    entry_count = struct.unpack_from("<I", h, 80)[0]
    entry_size = struct.unpack_from("<I", h, 84)[0]
    entries_crc = struct.unpack_from("<I", h, 88)[0]
    table_off = (entries_lba - base_lba) * sector
    if table_off < 0:
        raise ValueError("entry table starts before the dump")
    table = blob[table_off:table_off + entry_count * entry_size]
    if len(table) != entry_count * entry_size:
        raise ValueError("truncated GPT entry table")
    if zlib.crc32(table) & 0xFFFFFFFF != entries_crc:
        raise ValueError("GPT entry table CRC mismatch")

    entries = []
    for idx in range(entry_count):
        ent = table[idx * entry_size:(idx + 1) * entry_size]
        if ent[:16] == b"\0" * 16:
            continue
        first, last, attrs = struct.unpack_from("<QQQ", ent, 32)
        name = ent[56:128].decode("utf-16le", "ignore").split("\0", 1)[0]
        entries.append({
            "index": idx + 1,
            "name": name,
            "first_lba": first,
            "last_lba": last,
            "sectors": last - first + 1,
            "attrs": attrs,
        })
    return {
        "sector_size": sector,
        "my_lba": my_lba,
        "alt_lba": alt_lba,
        "first_usable": first_usable,
        "last_usable": last_usable,
        "entries_lba": entries_lba,
        "entry_count": entry_count,
        "entry_size": entry_size,
        "entries": entries,
    }


def main() -> int:
    here = Path(__file__).resolve().parent
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("dump", type=Path, help="raw GPT dump (header + entry table)")
    ap.add_argument("--layout", type=Path, default=here / "layout.json")
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args()

    blob = args.dump.read_bytes()
    layout = json.loads(args.layout.read_text())
    try:
        gpt = parse_gpt(blob)
    except ValueError as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1

    expected = {p["name"]: p for p in layout["partitions"]}
    found = {p["name"]: p for p in gpt["entries"]}
    errors = []

    disk = layout["disk"]
    if gpt["sector_size"] != disk["sector_size"]:
        errors.append(f"sector size {gpt['sector_size']} != {disk['sector_size']}")
    if gpt["last_usable"] != disk["last_usable_lba"]:
        errors.append(f"last_usable {gpt['last_usable']} != {disk['last_usable_lba']}")
    if gpt["entry_count"] < 128:
        errors.append(f"entry count {gpt['entry_count']} < 128")

    for name, exp in expected.items():
        got = found.get(name)
        if got is None:
            errors.append(f"missing partition {name}")
            continue
        for key in ("first_lba", "last_lba"):
            if got[key] != exp[key]:
                errors.append(f"{name}.{key}={got[key]} expected {exp[key]}")
        if got["sectors"] != exp["last_lba"] - exp["first_lba"] + 1:
            errors.append(f"{name} sector count mismatch")

    ordered = sorted(found.values(), key=lambda p: p["first_lba"])
    for a, b in zip(ordered, ordered[1:]):
        if a["last_lba"] >= b["first_lba"]:
            errors.append(f"overlap: {a['name']} and {b['name']}")
    if ordered and ordered[-1]["last_lba"] != disk["last_usable_lba"]:
        errors.append("last partition does not end at last_usable_lba")

    if args.json:
        print(json.dumps({"gpt": gpt, "errors": errors}, indent=2))
    else:
        print(f"sector size: {gpt['sector_size']}")
        print(f"header LBA {gpt['my_lba']}, backup LBA {gpt['alt_lba']}, "
              f"entries {gpt['entry_count']} x {gpt['entry_size']}")
        for p in ordered:
            gib = p["sectors"] * gpt["sector_size"] / 1024**3
            print(f"{p['index']:3d} {p['name']:<16} {p['first_lba']:>11} "
                  f"{p['last_lba']:>11} {p['sectors']:>10} {gib:8.3f} GiB")
        if errors:
            for e in errors:
                print(f"FAIL: {e}", file=sys.stderr)
            return 1
        print("OK: layout matches tools/partition/layout.json")
    return 1 if errors else 0


if __name__ == "__main__":
    raise SystemExit(main())
