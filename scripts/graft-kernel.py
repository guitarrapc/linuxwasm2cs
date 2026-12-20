#!/usr/bin/env python3
"""Makes a release-shaped kernel module from a kernel built from source.

unkernel's release splits unkernel-up.wasm and unkernel-smp.wasm from its bundle: each is a
kernel module (vmlinux32.wasm of the UP or the SMP build) followed by the bundle's unkernel.*
custom sections (the initramfs, the command line and the data disk template). The kernel workflow
(.github/workflows/kernel.yml) builds the kernels from the release's own commit with the patches
in kernel/patches; this script puts the release's unkernel.* sections after such a kernel, so
gen-kernel.sh translates it exactly as it does the release's.

  graft-kernel.py BUILT RELEASE OUT
  graft-kernel.py --check KERNEL RELEASE

BUILT is the built vmlinux32.wasm, RELEASE the release asset of the same kind (unkernel-up.wasm or
unkernel-smp.wasm), OUT the module to write: BUILT's sections, without any unkernel.* section, then
RELEASE's unkernel.* sections in their order. Prints whether OUT is RELEASE byte for byte (the
kernel workflow's build without patches checks that it reproduces the release).
With --check, checks that KERNEL's unkernel.* sections are RELEASE's, byte for byte and in order
(scripts/verify-attestation.sh: what a kernel built from source carries is the attested release's).
"""
import hashlib
import sys

PREFIX = "unkernel."


def uleb(b, p):
    r = s = 0
    while True:
        x = b[p]; p += 1
        r |= (x & 0x7f) << s; s += 7
        if x < 0x80:
            return r, p


def sections(b):
    """(start, end, custom name or None) of each section."""
    if b[:8] != b"\0asm\1\0\0\0":
        raise SystemExit("graft-kernel: not a wasm module")
    p, out = 8, []
    while p < len(b):
        start = p
        sid = b[p]
        size, p = uleb(b, p + 1)
        end = p + size
        name = None
        if sid == 0:
            n, q = uleb(b, p)
            name = b[q:q + n].decode()
        out.append((start, end, name))
        p = end
    if p != len(b):
        raise SystemExit("graft-kernel: truncated module")
    return out


def check(kernel_path, release_path):
    kernel = open(kernel_path, "rb").read()
    release = open(release_path, "rb").read()
    got = [kernel[a:b] for a, b, n in sections(kernel) if n and n.startswith(PREFIX)]
    want = [release[a:b] for a, b, n in sections(release) if n and n.startswith(PREFIX)]
    if not want or got != want:
        raise SystemExit(f"graft-kernel: the {PREFIX}* sections of {kernel_path} are not {release_path}'s")
    print(f"{kernel_path}: its {len(got)} {PREFIX}* sections are {release_path}'s")


def main():
    if len(sys.argv) == 4 and sys.argv[1] == "--check":
        return check(sys.argv[2], sys.argv[3])
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    built = open(sys.argv[1], "rb").read()
    release = open(sys.argv[2], "rb").read()
    out = bytearray(built[:8])
    for start, end, name in sections(built):
        if name is None or not name.startswith(PREFIX):
            out += built[start:end]
    grafted = [name for _, _, name in sections(release) if name and name.startswith(PREFIX)]
    if not grafted:
        raise SystemExit(f"graft-kernel: {sys.argv[2]} has no {PREFIX}* section")
    for start, end, name in sections(release):
        if name and name.startswith(PREFIX):
            out += release[start:end]
    open(sys.argv[3], "wb").write(out)
    same = bytes(out) == release
    print(f"{sys.argv[3]}: {len(out)} bytes, sha256 {hashlib.sha256(out).hexdigest()}, "
          f"sections {', '.join(grafted)} from {sys.argv[2]}; "
          f"{'the same as' if same else 'differs from'} the release asset")


if __name__ == "__main__":
    main()
