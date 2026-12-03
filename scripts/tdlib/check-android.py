#!/usr/bin/env python3
"""Checks an Android TDLib build before it replaces the shipped binaries.

usage: check-android.py <android output dir> <tdlib commit>

- every shipped ABI has libtdjni.so of the right ELF class and machine
- 64-bit libraries align LOAD segments to 16 KB (Google Play requires this
  for apps targeting Android 15+)
- TdApi.java was generated from the expected TDLib commit
"""
import pathlib
import struct
import sys

ABIS = {
    # abi: (64-bit, e_machine, minimum LOAD alignment)
    "arm64-v8a": (True, 183, 0x4000),
    "armeabi-v7a": (False, 40, 0x1000),
    "x86_64": (True, 62, 0x4000),
}


def load_alignments(data, is64):
    if is64:
        phoff = struct.unpack_from("<Q", data, 0x20)[0]
        phentsize, phnum = struct.unpack_from("<HH", data, 0x36)
    else:
        phoff = struct.unpack_from("<I", data, 0x1C)[0]
        phentsize, phnum = struct.unpack_from("<HH", data, 0x2A)
    for i in range(phnum):
        offset = phoff + i * phentsize
        if struct.unpack_from("<I", data, offset)[0] != 1:  # PT_LOAD
            continue
        if is64:
            yield struct.unpack_from("<Q", data, offset + 48)[0]
        else:
            yield struct.unpack_from("<I", data, offset + 28)[0]


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    root, commit = pathlib.Path(sys.argv[1]), sys.argv[2]
    errors = []

    for abi, (is64, machine, min_align) in ABIS.items():
        path = root / "libs" / abi / "libtdjni.so"
        if not path.is_file():
            errors.append(f"{path}: missing")
            continue
        data = path.read_bytes()
        if data[:4] != b"\x7fELF" or (data[4] == 2) != is64:
            errors.append(f"{path}: wrong ELF class")
            continue
        if struct.unpack_from("<H", data, 0x12)[0] != machine:
            errors.append(f"{path}: wrong machine")
        aligns = list(load_alignments(data, is64))
        if not aligns or min(aligns) < min_align:
            errors.append(f"{path}: LOAD alignment {[hex(a) for a in aligns]}, need >= {hex(min_align)}")
        print(f"{abi}: {len(data)} bytes, LOAD alignment {sorted({hex(a) for a in aligns})}")

    tdapi = root / "java" / "org" / "drinkless" / "tdlib" / "TdApi.java"
    if not tdapi.is_file():
        errors.append(f"{tdapi}: missing")
    elif f'GIT_COMMIT_HASH = "{commit}"' not in tdapi.read_text(encoding="utf-8"):
        errors.append(f"{tdapi}: not generated from {commit}")
    if not (tdapi.parent / "Client.java").is_file():
        errors.append(f"{tdapi.parent / 'Client.java'}: missing")

    if errors:
        print("\n".join(errors), file=sys.stderr)
        sys.exit(1)
    print("Android build OK")


if __name__ == "__main__":
    main()
