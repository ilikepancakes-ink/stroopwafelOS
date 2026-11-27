#!/usr/bin/env python3
"""mkexc.py — wrap a flat binary in the StroopwafelOS .exc format.

.exe header, 32 bytes, little-endian:
    0   magic         4 bytes  "EXC1"
    4   version       u16      1
    6   header_size   u16      32
    8   payload_size  u32      bytes after the header
    12  entry_offset  u32      offset of _start within the payload (0:
                                the payload starts at the entry point)
    16  stack_size    u32      bytes the loader reserves (default 4096)
    20  name          8 bytes  NUL-padded, e.g. "hello"
    28  reserved      u32      0

Usage: mkexc.py app.bin -o app.exc [-n name] [--stack N]
"""
import argparse
import struct
import sys

HEADER_SIZE = 32


def main():
    ap = argparse.ArgumentParser(description="Wrap a flat binary as .exc")
    ap.add_argument("input", help="flat binary (objcopy -O binary output)")
    ap.add_argument("-o", "--output", required=True, help="output .exc file")
    ap.add_argument("-n", "--name", default="", help="app name (max 8 chars)")
    ap.add_argument("--stack", type=int, default=4096, help="stack size in bytes")
    args = ap.parse_args()

    with open(args.input, "rb") as f:
        payload = f.read()

    name = args.name[:8].encode()
    name = name + b"\0" * (8 - len(name))
    header = struct.pack(
        "<4sHHIII8sI",
        b"EXC1", 1, HEADER_SIZE, len(payload), 0, args.stack, name, 0,
    )
    assert len(header) == HEADER_SIZE
    with open(args.output, "wb") as f:
        f.write(header)
        f.write(payload)
    print(f"{args.output}: {len(payload)} payload bytes + 32 header", file=sys.stderr)


if __name__ == "__main__":
    main()
