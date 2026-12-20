#!/usr/bin/env python3
"""Sets the maximum of the memory a wasm module imports.

unkernel's link gives a wasm64 kernel a memory import of at most 16 GiB ("a usual runtime limit");
the kernel reads only the size of the memory it is given (memory.size), never the maximum, so a
higher maximum lets a host give it more. linux-wasm's cmd/kwslots gives the kernel it translates
64 GiB (KERNEL_MAX_MEMORY), and so does kernel.yml here.

  memory-max.py IN.wasm OUT.wasm PAGES

PAGES is the new maximum in 64 KiB pages (1048576 for 64 GiB). Only the import section changes; it
is written back with its other entries byte for byte.
"""
import sys


def uleb(b, p):
    r = s = 0
    while True:
        x = b[p]; p += 1
        r |= (x & 0x7f) << s; s += 7
        if x < 0x80:
            return r, p


def enc(v):
    out = bytearray()
    while True:
        x = v & 0x7f
        v >>= 7
        if v:
            out.append(x | 0x80)
        else:
            out.append(x)
            return bytes(out)


def skip_limits(b, p):
    flags = b[p]; p += 1
    _, p = uleb(b, p)
    if flags & 1:
        _, p = uleb(b, p)
    return p


def main():
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    b = open(sys.argv[1], "rb").read()
    pages = int(sys.argv[3])
    if b[:8] != b"\0asm\1\0\0\0":
        raise SystemExit("memory-max: not a wasm module")
    p = 8
    while p < len(b):
        start = p
        sid = b[p]
        size, p = uleb(b, p + 1)
        end = p + size
        if sid != 2:
            p = end
            continue
        n, q = uleb(b, p)
        for _ in range(n):
            for _ in range(2):
                ln, q = uleb(b, q); q += ln
            kind = b[q]; q += 1
            if kind == 0:      # func
                _, q = uleb(b, q)
            elif kind == 1:    # table: reftype (a ref type with a heap type is two bytes or more)
                if b[q] in (0x63, 0x64):
                    q += 1
                    _, q = uleb(b, q)  # heap type (s33; small values fit in one uleb read)
                else:
                    q += 1
                q = skip_limits(b, q)
            elif kind == 2:    # memory
                at = q
                flags = b[q]; q += 1
                mn, q = uleb(b, q)
                old = None
                if flags & 1:
                    old, q = uleb(b, q)
                if mn > pages:
                    raise SystemExit(f"memory-max: the memory's minimum {mn} is above {pages}")
                limits = bytes([flags | 1]) + enc(mn) + enc(pages)
                body = b[p:at] + limits + b[q:end]
                out = b[:start] + bytes([2]) + enc(len(body)) + body + b[end:]
                open(sys.argv[2], "wb").write(out)
                print(f"memory-max: {'64' if flags & 4 else '32'}-bit memory import, "
                      f"minimum {mn} pages, maximum {old} -> {pages} pages")
                return
            elif kind == 3:    # global
                q += 1 if b[q] < 0x63 else 2
                q += 1
            elif kind == 4:    # tag
                q += 1
                _, q = uleb(b, q)
            else:
                raise SystemExit(f"memory-max: unknown import kind {kind}")
        break
    raise SystemExit("memory-max: the module imports no memory")


if __name__ == "__main__":
    main()
