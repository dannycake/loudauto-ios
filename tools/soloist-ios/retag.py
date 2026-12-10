#!/usr/bin/env python3
"""Turn Spotify's macOS (arm64) Soloist executable into a dylib an iOS app can dlopen.

Load commands only: Soloist's code, data and fixups are never edited, and the 90-day build
expiry is untouched. The output is written to a new file; the input is only read. Signing
happens afterwards (codesign -f), since these edits void Spotify's signature.

  retag.py <soloist> <out.dylib> --platform ios|ios-sim

What it changes:
  - the header: MH_EXECUTE -> MH_DYLIB (as LiveContainer does), with an LC_ID_DYLIB first;
  - __PAGEZERO: one page below 4 GiB instead of 4 GiB at 0, so a dylib can map it;
  - LC_BUILD_VERSION: macOS -> iOS (2) or iOS simulator (7), minos 17.0;
  - framework paths: macOS's X.framework/Versions/A/X -> iOS's X.framework/X;
  - AppKit, ApplicationServices and AudioUnit (nothing is bound from any; on iOS the first two
    don't exist and AudioUnit is headers only): weak, so iOS skips them;
  - IOKit keeps its deep path: iOS's IOKit is installed as IOKit.framework/Versions/A/IOKit too;
  - CoreServices, Security, CFNetwork: our shims next to the dylib, which supply the few
    symbols iOS lacks (shims/*.c);
  - AudioToolbox: a shim that maps macOS's output units to RemoteIO (shims/laat.c).
"""
import argparse
import struct
import sys

MH_MAGIC_64 = 0xFEEDFACF
MH_EXECUTE, MH_DYLIB = 0x2, 0x6
MH_PIE, MH_NO_REEXPORTED_DYLIBS = 0x200000, 0x100000
LC_REQ_DYLD = 0x80000000
LC_SEGMENT_64 = 0x19
LC_LOAD_DYLIB, LC_ID_DYLIB = 0xC, 0xD
LC_LOAD_WEAK_DYLIB = 0x18 | LC_REQ_DYLD
LC_REEXPORT_DYLIB = 0x1F | LC_REQ_DYLD
LC_LOAD_UPWARD_DYLIB = 0x23 | LC_REQ_DYLD
LC_BUILD_VERSION = 0x32
LC_MAIN = 0x28 | LC_REQ_DYLD
LC_CODE_SIGNATURE = 0x1D
DYLIB_CMDS = {LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB, LC_LOAD_UPWARD_DYLIB}
PLATFORMS = {"ios": 2, "ios-sim": 7}
MINOS = (17 << 16)  # 17.0.0

ID_NAME = b"@rpath/libSoloistCore.dylib"
WEAK = {"AppKit", "ApplicationServices", "AudioUnit"}
KEEP = {"IOKit"}  # same install name on iOS
SHIMS = {
    "CoreServices": b"@loader_path/LAcs.dylib",
    "Security": b"@loader_path/LAsec.dylib",
    "CFNetwork": b"@loader_path/LAcfn.dylib",
    "AudioToolbox": b"@loader_path/LAat.dylib",
}


def rnd8(n):
    return (n + 7) & ~7


def framework_name(path):
    """`Foo` for /System/Library/Frameworks/Foo.framework/..., else None."""
    prefix = "/System/Library/Frameworks/"
    if not path.startswith(prefix):
        return None
    return path[len(prefix):].split(".framework/", 1)[0]


def load_commands(buf, ncmds):
    off = 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", buf, off)
        yield off, cmd, size
        off += size


def cstr(buf, off, limit):
    end = buf.index(b"\0", off, limit)
    return buf[off:end].decode()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("input")
    ap.add_argument("output")
    ap.add_argument("--platform", choices=PLATFORMS, required=True)
    args = ap.parse_args()

    buf = bytearray(open(args.input, "rb").read())
    magic, cputype, _sub, filetype, ncmds, sizeofcmds, flags, _r = struct.unpack_from("<IiiIIIII", buf, 0)
    if magic != MH_MAGIC_64 or cputype != 0x0100000C:
        sys.exit("not a thin arm64 Mach-O (a universal file needs lipo -thin arm64 first)")
    if filetype != MH_EXECUTE:
        sys.exit(f"filetype {filetype:#x}, expected MH_EXECUTE")

    first_section = len(buf)
    entryoff = None
    for off, cmd, size in load_commands(buf, ncmds):
        if cmd == LC_SEGMENT_64:
            segname = buf[off + 8:off + 24].rstrip(b"\0").decode()
            vmaddr, vmsize, fileoff, filesize = struct.unpack_from("<QQQQ", buf, off + 24)
            nsects = struct.unpack_from("<I", buf, off + 64)[0]
            for s in range(nsects):
                soff = off + 72 + 80 * s
                sect_offset = struct.unpack_from("<I", buf, soff + 48)[0]
                if sect_offset:
                    first_section = min(first_section, sect_offset)
            if segname == "__PAGEZERO":
                if vmaddr != 0 or filesize != 0:
                    sys.exit("unexpected __PAGEZERO")
                struct.pack_into("<QQ", buf, off + 24, 0x100000000 - 0x4000, 0x4000)
                print("__PAGEZERO: 4 GiB at 0 -> one page at 0xFFFFC000")
        elif cmd == LC_BUILD_VERSION:
            platform, minos, sdk = struct.unpack_from("<III", buf, off + 8)
            if platform != 1:
                sys.exit(f"platform {platform}, expected macOS (1)")
            struct.pack_into("<II", buf, off + 8, PLATFORMS[args.platform], MINOS)
            print(f"LC_BUILD_VERSION: macOS minos {minos >> 16}.{(minos >> 8) & 0xFF}"
                  f" -> {args.platform} minos 17.0")
        elif cmd == LC_MAIN:
            entryoff = struct.unpack_from("<Q", buf, off + 8)[0]
        elif cmd in DYLIB_CMDS:
            name_off = struct.unpack_from("<I", buf, off + 8)[0]
            start, limit = off + name_off, off + size
            path = cstr(buf, start, limit)
            fw = framework_name(path)
            new = None
            if fw in SHIMS:
                new = SHIMS[fw]
            elif fw in WEAK:
                struct.pack_into("<I", buf, off, LC_LOAD_WEAK_DYLIB)
                print(f"weak: {path}")
            elif fw and fw not in KEEP and "/Versions/" in path:
                new = f"/System/Library/Frameworks/{fw}.framework/{fw}".encode()
            if new is not None:
                if len(new) + 1 > limit - start:
                    sys.exit(f"no room for {new!r} in the command for {path}")
                buf[start:limit] = new + b"\0" * (limit - start - len(new))
                print(f"{path} -> {new.decode()}")

    if entryoff is None:
        sys.exit("no LC_MAIN")

    # LC_ID_DYLIB goes first (as LiveContainer and dylibify put it), in the header's padding.
    id_size = 24 + rnd8(len(ID_NAME) + 1)
    end_cmds = 32 + sizeofcmds
    room = first_section - end_cmds
    if room < id_size:
        sys.exit(f"only {room} bytes of load-command padding; LC_ID_DYLIB needs {id_size}")
    cmds = bytes(buf[32:end_cmds])
    id_cmd = struct.pack("<IIIIII", LC_ID_DYLIB, id_size, 24, 2, 0x10000, 0x10000)
    id_cmd += ID_NAME + b"\0" * (id_size - 24 - len(ID_NAME))
    buf[32:32 + id_size + len(cmds)] = id_cmd + cmds
    flags = (flags | MH_NO_REEXPORTED_DYLIBS) & ~MH_PIE
    struct.pack_into("<IIII", buf, 12, MH_DYLIB, ncmds + 1, sizeofcmds + id_size, flags)
    print(f"MH_EXECUTE -> MH_DYLIB, LC_ID_DYLIB {ID_NAME.decode()} ({room - id_size} bytes of padding left)")
    print(f"entryoff {entryoff:#x}")

    with open(args.output, "wb") as f:
        f.write(buf)


if __name__ == "__main__":
    main()
