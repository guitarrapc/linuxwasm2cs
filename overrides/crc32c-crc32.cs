// crc32c(crc, p, len) with arm64's CRC32C instructions: see crc32c-sse42.cs.
ulong p = (ulong)l1, n = (ulong)l2;
if (n != 0 && (p > size || size - p < n)) goto ovr_oob;
byte* s = mem + p;
uint r = (uint)l0;
for (; n >= 8; n -= 8, s += 8)
    r = System.Runtime.Intrinsics.Arm.Crc32.Arm64.ComputeCrc32C(r, System.Runtime.CompilerServices.Unsafe.ReadUnaligned<ulong>(s));
if (n >= 4)
{
    r = System.Runtime.Intrinsics.Arm.Crc32.ComputeCrc32C(r, System.Runtime.CompilerServices.Unsafe.ReadUnaligned<uint>(s));
    s += 4;
    n -= 4;
}
for (; n > 0; n--, s++)
    r = System.Runtime.Intrinsics.Arm.Crc32.ComputeCrc32C(r, *s);
return (int)r;
