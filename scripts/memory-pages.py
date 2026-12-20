#!/usr/bin/env python3
"""Prints the minimum pages of the memory a wasm module imports (its image size).

  memory-pages.py MODULE.wasm          the minimum
  memory-pages.py MODULE.wasm --max    the maximum (65536, 4 GiB, for a 32-bit memory without one)
  memory-pages.py MODULE.wasm --is64   true for a memory64 memory, else false
"""
import sys

def uleb(b, p):
    r = s = 0
    while True:
        x = b[p]; p += 1
        r |= (x & 0x7f) << s; s += 7
        if x < 0x80:
            return r, p

def main():
    b = open(sys.argv[1], "rb").read()
    p = 8
    while p < len(b):
        sid = b[p]; size, p = uleb(b, p + 1); end = p + size
        if sid == 2:
            n, p = uleb(b, p)
            for _ in range(n):
                for _ in range(2):
                    ln, p = uleb(b, p); p += ln
                kind = b[p]; p += 1
                if kind == 0:   # func
                    _, p = uleb(b, p)
                elif kind == 1: # table
                    p += 1; flags = b[p]; p += 1; _, p = uleb(b, p)
                    if flags & 1: _, p = uleb(b, p)
                elif kind == 2: # memory
                    flags = b[p]; p += 1
                    mn, p = uleb(b, p)
                    mx = uleb(b, p)[0] if flags & 1 else (1 << 48 if flags & 4 else 65536)
                    what = sys.argv[2] if len(sys.argv) > 2 else ""
                    print({"": mn, "--max": mx, "--is64": "true" if flags & 4 else "false"}[what])
                    return
                elif kind == 3: # global
                    p += 2
                elif kind == 4: # tag
                    p += 1; _, p = uleb(b, p)
            break
        p = end
    sys.exit("memory-pages: the module imports no memory")

main()
