#!/usr/bin/env python3
"""Checks that unkernel's UP and SMP kernels are the ones its bundle makes.

unkernel's release attests only its npm package (unkernel.tgz), whose dist/unkernel.wasm is the
bundle: the UP kernel with its initramfs, command line and data disk template in unkernel.*
custom sections, plus the custom section unkernel.kernel.smp.kwpatch, a patch from that kernel to
the SMP kernel. The release's unkernel-up.wasm and unkernel-smp.wasm, which gen-kernel.sh
translates, are split from that bundle by unkernel's js/core/kpatch.ts:

  unkernel-up.wasm   the bundle without the patch section (every other section as it is)
  unkernel-smp.wasm  the patched kernel, followed by the bundle's other unkernel.* sections

  kernel-split.py BUNDLE UP SMP

checks UP byte for byte, and checks SMP against the patch's header, which names the SHA-256 of the
module the patch is made from and of the module it makes. So both kernels are bound to the
attested bundle without applying the patch here. Any mismatch is an error.
"""
import hashlib
import sys

PATCH = "unkernel.kernel.smp.kwpatch"
PREFIX = "unkernel."


def uleb(b, p):
    r = s = 0
    while True:
        x = b[p]; p += 1
        r |= (x & 0x7f) << s; s += 7
        if x < 0x80:
            return r, p


def sections(b):
    """(id, start, payload, end, custom name or None) of each section, as kremap.ts moduleSections()."""
    if b[:4] != b"\0asm":
        raise SystemExit("kernel-split: not a wasm module")
    p, out = 8, []
    while p < len(b):
        start, sid = p, b[p]
        size, payload = uleb(b, p + 1)
        end = payload + size
        if end > len(b):
            raise SystemExit("kernel-split: truncated section")
        name = None
        if sid == 0:
            n, q = uleb(b, payload)
            name = b[q:q + n].decode("latin-1")
        out.append((sid, start, payload, end, name))
        p = end
    return out


def sha(b):
    return hashlib.sha256(b).digest()


def fail(msg):
    print(f"kernel-split: {msg}", file=sys.stderr)
    sys.exit(1)


def main():
    if len(sys.argv) != 4:
        fail("usage: kernel-split.py BUNDLE UP SMP")
    bundle, up, smp = (open(f, "rb").read() for f in sys.argv[1:])

    keep, kernel, extra, patch = [bundle[:8]], [bundle[:8]], [], None
    for sid, start, payload, end, name in sections(bundle):
        if name == PATCH:
            n, q = uleb(bundle, payload)
            patch = bundle[q + n:end]
            continue
        keep.append(bundle[start:end])
        if name is not None and name.startswith(PREFIX):
            extra.append(bundle[start:end])
        else:
            kernel.append(bundle[start:end])
    if patch is None:
        fail("the bundle has no SMP patch section")

    if b"".join(keep) != up:
        fail(f"{sys.argv[2]} is not the bundle without its SMP patch section")
    print(f"kernel-split: {sys.argv[2]} is the bundle without its SMP patch section")

    # The patch header (KWP1): magic, flags, base length, target length, base and target SHA-256.
    if patch[:4] != b"KWP1":
        fail("the SMP patch is not a KWP1 patch")
    p = 4
    _, p = uleb(patch, p)
    base_len, p = uleb(patch, p)
    target_len, p = uleb(patch, p)
    base_sha, target_sha = patch[p:p + 32], patch[p + 32:p + 64]
    base = b"".join(kernel)
    if len(base) != base_len or sha(base) != base_sha:
        fail("the bundle's kernel is not the module its SMP patch is made from")
    tail = b"".join(extra)
    if len(smp) != target_len + len(tail) or not smp.endswith(tail):
        fail(f"{sys.argv[3]} is not a {target_len}-byte module followed by the bundle's unkernel.* sections")
    if sha(smp[:target_len]) != target_sha:
        fail(f"{sys.argv[3]}'s kernel is not the module the bundle's SMP patch makes (SHA-256 differs)")
    print(f"kernel-split: {sys.argv[3]} is the module the bundle's SMP patch makes, with the bundle's unkernel.* sections")


if __name__ == "__main__":
    main()
