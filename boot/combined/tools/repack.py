#!/usr/bin/env python3
"""Build and verify the nuwa combined-BOOT kernel container.

The combined image keeps the stock Android kernel entry intact except for the
first branch, which is redirected to the selector appended after the original
ARM64 Image footprint.  The selector either restores the stock entry or jumps
to the BootShim + Mu UEFI FD stored later in the same container.
"""

import argparse
import hashlib
import struct
import subprocess
import sys

META_MAGIC = b"SUNUEFI-SPLITv1\0"
APP = b"NUWA-APPv1".ljust(64, b"\0")
NEXT_MAGIC = b"SUNUEFI-NEXTv1".ljust(16, b"\0")
FD_BYTES = 0x300000
MAX_IMAGE = 0x08000000
SELECTOR_GAP = 0x2000
TARGETS = {"none": 0, "uefi": 1}


def align(value, alignment):
    return (value + alignment - 1) & ~(alignment - 1)


def fail(message):
    raise SystemExit(f"ERROR: {message}")


def read_symbols(elf):
    last_error = None
    for tool in ("llvm-nm", "nm"):
        try:
            output = subprocess.check_output(
                [tool, "-n", elf], text=True, stderr=subprocess.DEVNULL
            )
        except (FileNotFoundError, subprocess.CalledProcessError) as exc:
            last_error = exc
            continue
        symbols = {}
        for line in output.splitlines():
            fields = line.split()
            if len(fields) < 3:
                continue
            try:
                address = int(fields[0], 16)
            except ValueError:
                continue
            symbols[fields[2]] = address
        missing = [
            name
            for name in ("_start", "bootselect_metadata", "__image_end")
            if name not in symbols
        ]
        if missing:
            fail(f"{elf}: missing symbols: {', '.join(missing)}")
        return symbols
    fail(f"cannot read symbols from {elf}: {last_error}")


def read_boot_image(path):
    with open(path, "rb") as handle:
        header = handle.read(4096)
        if len(header) < 4096 or header[:8] != b"ANDROID!":
            fail(f"{path}: not an Android boot image")
        version = struct.unpack_from("<I", header, 40)[0]
        if version != 4:
            fail(f"{path}: header version {version}, expected 4")
        kernel_size, ramdisk_size = struct.unpack_from("<II", header, 8)
        kernel = handle.read(kernel_size)
        if len(kernel) != kernel_size:
            fail(f"{path}: truncated kernel")
    if struct.unpack_from("<I", kernel, 56)[0] != 0x644D5241:
        fail(f"{path}: kernel is not a raw ARM64 Image")
    image_size = struct.unpack_from("<Q", kernel, 16)[0]
    if not 64 <= image_size <= MAX_IMAGE:
        fail(f"{path}: bad ARM64 image_size {image_size:#x}")
    if kernel_size > image_size:
        fail(f"{path}: kernel_size {kernel_size:#x} > image_size {image_size:#x}")
    return header, kernel, image_size


def crc32_record(record):
    crc = 0xFFFFFFFF
    for index, byte in enumerate(record):
        if 36 <= index < 40:
            byte = 0
        crc ^= byte
        for _ in range(8):
            crc = (crc >> 1) ^ (0xEDB88320 & (-(crc & 1) & 0xFFFFFFFF))
    return (~crc) & 0xFFFFFFFF


def request_record(generation, target):
    record = bytearray(64)
    record[0:16] = NEXT_MAGIC
    struct.pack_into("<II", record, 16, 1, 64)
    struct.pack_into("<Q", record, 24, 1)
    struct.pack_into("<I", record, 32, target)
    record[40:56] = generation[:16]
    struct.pack_into("<I", record, 36, crc32_record(record))
    return record


def metadata_fields(meta):
    return struct.unpack("<16sIIQQIIQQQQQQ32s", meta)


def metadata_valid_block(meta):
    (
        magic,
        version,
        size,
        selector_offset,
        original_size,
        code0,
        code1,
        shim_offset,
        shim_bytes,
        fd_bytes,
        app_offset,
        app_bytes,
        container_bytes,
        _appsha,
    ) = metadata_fields(meta)
    if magic != META_MAGIC or version != 1 or size != 128:
        return False
    if not 64 <= original_size <= MAX_IMAGE:
        return False
    if selector_offset < original_size or selector_offset % 4096:
        return False
    if container_bytes > MAX_IMAGE:
        return False
    if not 64 <= shim_bytes <= MAX_IMAGE:
        return False
    if fd_bytes != FD_BYTES or not 64 <= app_bytes <= MAX_IMAGE:
        return False
    if not shim_offset <= container_bytes or shim_offset + shim_bytes > container_bytes:
        return False
    if shim_offset + shim_bytes + fd_bytes > container_bytes:
        return False
    if app_offset < shim_offset + shim_bytes + fd_bytes:
        return False
    if app_offset + app_bytes > container_bytes:
        return False
    if not ((code0 & 0xFFFF) == 0x5A4D or code0 == 0xD503201F):
        return False
    if (code1 >> 26) != 5:
        return False
    shifted = (code1 << 6) & 0xFFFFFFFF
    if shifted & 0x80000000:
        shifted -= 0x100000000
    target = 4 + (shifted >> 4)
    if not 64 <= target < original_size:
        return False
    return True


def build(args):
    symbols = read_symbols(args.elf)
    start = symbols["_start"]
    meta_off = symbols["bootselect_metadata"] - start
    selector_span = symbols["__image_end"] - start
    if start != 0:
        fail(f"{args.elf}: _start is {start:#x}, expected 0")
    selector = open(args.bin, "rb").read()
    if len(selector) > selector_span:
        fail(f"{args.bin}: {len(selector)} bytes exceed symbol span {selector_span:#x}")
    if meta_off + 128 > len(selector):
        fail(f"{args.bin}: metadata offset {meta_off:#x} is outside the binary")
    shim = open(args.shim, "rb").read()
    fd = open(args.fd, "rb").read()
    if len(fd) != FD_BYTES:
        fail(f"{args.fd}: {len(fd)} bytes, expected {FD_BYTES:#x}")
    if len(shim) < 64:
        fail(f"{args.shim}: too small ({len(shim)} bytes)")

    _header, kernel, image_size = read_boot_image(args.boot_image)
    code0, code1 = struct.unpack_from("<II", kernel, 0)
    pages = align(image_size, 4096)
    selector_offset = pages + SELECTOR_GAP
    shim_offset = align(selector_offset + selector_span, 16)
    fd_offset = shim_offset + len(shim)
    app_offset = fd_offset + len(fd)
    container_bytes = app_offset + len(APP)
    if container_bytes > MAX_IMAGE:
        fail(f"container is too large: {container_bytes:#x}")
    if selector_offset + selector_span > container_bytes:
        fail("selector span does not fit before the BootShim")

    container = bytearray(container_bytes)
    container[: len(kernel)] = kernel
    container[selector_offset : selector_offset + len(selector)] = selector
    container[shim_offset : shim_offset + len(shim)] = shim
    container[fd_offset : fd_offset + len(fd)] = fd
    container[app_offset : app_offset + len(APP)] = APP

    branch = 0x14000000 | (((selector_offset - 4) >> 2) & 0x03FFFFFF)
    struct.pack_into("<I", container, 4, branch)
    struct.pack_into("<Q", container, 16, container_bytes)

    appsha = hashlib.sha256(APP).digest()
    meta = struct.pack(
        "<16sIIQQIIQQQQQQ32s",
        META_MAGIC,
        1,
        128,
        selector_offset,
        image_size,
        code0,
        code1,
        shim_offset,
        len(shim),
        len(fd),
        app_offset,
        len(APP),
        container_bytes,
        appsha,
    )
    container[selector_offset + meta_off : selector_offset + meta_off + 128] = meta

    target = TARGETS[args.target]
    if target:
        container[pages : pages + 64] = request_record(appsha, target)

    with open(args.output, "wb") as handle:
        handle.write(container)
    print(
        "container",
        f"image_size={image_size:#x}",
        f"selector_offset={selector_offset:#x}",
        f"selector_span={selector_span:#x}",
        f"meta_off={meta_off:#x}",
        f"shim_offset={shim_offset:#x}",
        f"fd_offset={fd_offset:#x}",
        f"app_offset={app_offset:#x}",
        f"container={container_bytes:#x}",
        f"target={args.target}",
        f"sha256={hashlib.sha256(container).hexdigest()}",
    )


def verify(args):
    symbols = read_symbols(args.elf)
    start = symbols["_start"]
    meta_off = symbols["bootselect_metadata"] - start
    selector_span = symbols["__image_end"] - start
    if start != 0:
        fail(f"{args.elf}: _start is {start:#x}, expected 0")
    selector = open(args.bin, "rb").read()
    shim = open(args.shim, "rb").read()
    fd = open(args.fd, "rb").read()
    if len(fd) != FD_BYTES:
        fail(f"{args.fd}: {len(fd)} bytes, expected {FD_BYTES:#x}")

    _stock_header, stock_kernel, image_size = read_boot_image(args.boot_image)
    stock_code0, stock_code1 = struct.unpack_from("<II", stock_kernel, 0)
    pages = align(image_size, 4096)
    selector_offset = pages + SELECTOR_GAP
    shim_offset = align(selector_offset + selector_span, 16)
    fd_offset = shim_offset + len(shim)
    app_offset = fd_offset + len(fd)
    container_bytes = app_offset + len(APP)

    image = open(args.image, "rb").read()
    header = image[:4096]
    if len(header) < 4096 or header[:8] != b"ANDROID!":
        fail(f"{args.image}: not an Android boot image")
    if struct.unpack_from("<I", header, 40)[0] != 4:
        fail(f"{args.image}: not header version 4")
    kernel_size, ramdisk_size = struct.unpack_from("<II", header, 8)
    if ramdisk_size != 0:
        fail(f"{args.image}: ramdisk is not empty")
    if kernel_size != container_bytes:
        fail(
            f"{args.image}: kernel_size {kernel_size:#x} != container {container_bytes:#x}"
        )
    container = image[4096 : 4096 + kernel_size]
    if len(container) != kernel_size:
        fail(f"{args.image}: truncated kernel")

    cmdline = header[44 : 44 + 1536].split(b"\0", 1)[0].decode("utf-8", "replace")
    if cmdline != args.cmdline:
        fail(f"{args.image}: cmdline {cmdline!r} != expected {args.cmdline!r}")

    if struct.unpack_from("<I", container, 56)[0] != 0x644D5241:
        fail("container does not start with an ARM64 Image")
    if struct.unpack_from("<Q", container, 16)[0] != container_bytes:
        fail("container image_size field does not match its length")

    branch = struct.unpack_from("<I", container, 4)[0]
    if branch & 0xFC000000 != 0x14000000:
        fail(f"patched code1 {branch:#x} is not an unconditional branch")
    immediate = branch & 0x03FFFFFF
    if immediate & 0x02000000:
        immediate -= 0x04000000
    if 4 + immediate * 4 != selector_offset:
        fail("patched branch does not point at the selector")

    meta = container[selector_offset + meta_off : selector_offset + meta_off + 128]
    if len(meta) != 128 or not metadata_valid_block(meta):
        fail("selector metadata is invalid")
    (
        _magic,
        _version,
        _size,
        meta_selector_offset,
        meta_original_size,
        meta_code0,
        meta_code1,
        meta_shim_offset,
        meta_shim_bytes,
        meta_fd_bytes,
        meta_app_offset,
        meta_app_bytes,
        meta_container_bytes,
        meta_appsha,
    ) = metadata_fields(meta)
    if meta_selector_offset != selector_offset:
        fail("metadata selector offset mismatch")
    if meta_original_size != image_size:
        fail("metadata original image size mismatch")
    if (meta_code0, meta_code1) != (stock_code0, stock_code1):
        fail("metadata stock entry code mismatch")
    if meta_shim_offset != shim_offset or meta_shim_bytes != len(shim):
        fail("metadata BootShim placement mismatch")
    if meta_fd_bytes != len(fd):
        fail("metadata UEFI FD size mismatch")
    if meta_app_offset != app_offset or meta_app_bytes != len(APP):
        fail("metadata app placement mismatch")
    if meta_container_bytes != container_bytes:
        fail("metadata container size mismatch")
    if meta_appsha != hashlib.sha256(APP).digest():
        fail("metadata app digest mismatch")
    if selector_offset + selector_span > container_bytes:
        fail("selector span does not fit in the container")

    if container[
        selector_offset : selector_offset + meta_off
    ] != selector[:meta_off]:
        fail("selector bytes before the metadata differ")
    if container[
        selector_offset + meta_off + 128 : selector_offset + len(selector)
    ] != selector[meta_off + 128 :]:
        fail("selector bytes after the metadata differ")
    if any(container[selector_offset + len(selector) : selector_offset + selector_span]):
        fail("selector stack area is not zero")

    pages_record = container[pages : pages + 64]
    target = TARGETS[args.target]
    if target:
        magic, version, size = struct.unpack_from("<16sII", pages_record, 0)
        if magic != NEXT_MAGIC or version != 1 or size != 64:
            fail("request page header mismatch")
        sequence, record_target = struct.unpack_from("<QI", pages_record, 24)
        if sequence != 1 or record_target != target:
            fail("request page target mismatch")
        if struct.unpack_from("<I", pages_record, 36)[0] != crc32_record(pages_record):
            fail("request page CRC mismatch")
        if pages_record[40:56] != meta_appsha[:16]:
            fail("request page generation mismatch")
    else:
        if any(pages_record):
            fail("request page is not zero for target=none")
    if any(container[pages + 64 : selector_offset]):
        fail("bytes between the request page and selector are not zero")

    print(
        "OK",
        args.image,
        f"size={len(image)}",
        f"kernel_size={kernel_size:#x}",
        f"sha256={hashlib.sha256(image).hexdigest()}",
    )


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)

    build_parser = sub.add_parser("build")
    build_parser.add_argument("--boot-image", required=True)
    build_parser.add_argument("--elf", required=True)
    build_parser.add_argument("--bin", required=True)
    build_parser.add_argument("--shim", required=True)
    build_parser.add_argument("--fd", required=True)
    build_parser.add_argument("--target", choices=sorted(TARGETS), default="none")
    build_parser.add_argument("--output", required=True)
    build_parser.set_defaults(func=build)

    verify_parser = sub.add_parser("verify")
    verify_parser.add_argument("--image", required=True)
    verify_parser.add_argument("--boot-image", required=True)
    verify_parser.add_argument("--elf", required=True)
    verify_parser.add_argument("--bin", required=True)
    verify_parser.add_argument("--shim", required=True)
    verify_parser.add_argument("--fd", required=True)
    verify_parser.add_argument("--target", choices=sorted(TARGETS), default="none")
    verify_parser.add_argument("--cmdline", default="")
    verify_parser.set_defaults(func=verify)

    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
