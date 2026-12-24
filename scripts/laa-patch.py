#!/usr/bin/env python3
import struct
import sys


def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <PE32 executable>", file=sys.stderr)
        return 2

    path = sys.argv[1]
    with open(path, "r+b") as f:
        header = f.read(2)
        if header != b"MZ":
            print(f"error: {path} is not a PE executable", file=sys.stderr)
            return 1
        f.seek(0x3C)
        (pe_offset,) = struct.unpack("<I", f.read(4))
        f.seek(pe_offset)
        if f.read(4) != b"PE\x00\x00":
            print("error: PE signature not found", file=sys.stderr)
            return 1
        char_offset = pe_offset + 4 + 18
        f.seek(char_offset)
        (characteristics,) = struct.unpack("<H", f.read(2))
        if characteristics & 0x0020:
            print(f"{path}: Large Address Aware already set")
            return 0
        f.seek(char_offset)
        f.write(struct.pack("<H", characteristics | 0x0020))
    print(f"{path}: Large Address Aware flag set (0x0020)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
