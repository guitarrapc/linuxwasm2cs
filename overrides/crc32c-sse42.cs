// crc32c(crc, p, len): the kernel's CRC-32C (Castagnoli, reflected, no pre- or post-inversion:
// callers pass ~0 and invert themselves), used by ext4 and jbd2 metadata checksums on every
// inode, directory block, bitmap and journal block they write or read. unkernel's build
// computes it with the generic slice-by-8 tables; x64 has the CRC32 instruction for it.
ulong p = (ulong)l1, n = (ulong)l2;
if (n != 0 && (p > size || size - p < n)) goto ovr_oob;
byte* s = mem + p;
ulong c = (uint)l0;
for (; n >= 8; n -= 8, s += 8)
    c = System.Runtime.Intrinsics.X86.Sse42.X64.Crc32(c, System.Runtime.CompilerServices.Unsafe.ReadUnaligned<ulong>(s));
uint r = (uint)c;
if (n >= 4)
{
    r = System.Runtime.Intrinsics.X86.Sse42.Crc32(r, System.Runtime.CompilerServices.Unsafe.ReadUnaligned<uint>(s));
    s += 4;
    n -= 4;
}
for (; n > 0; n--, s++)
    r = System.Runtime.Intrinsics.X86.Sse42.Crc32(r, *s);
return (int)r;
