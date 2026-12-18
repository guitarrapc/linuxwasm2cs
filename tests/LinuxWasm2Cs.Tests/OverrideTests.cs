using System.Reflection;
using Xunit;

namespace LinuxWasm2Cs.Tests;

/// <summary>The C# bodies of overrides/cs-overrides.json against what the helpers compute.</summary>
public class OverrideTests
{
    public static TheoryData<Type> Kernels => [typeof(Kernel), typeof(KernelSmp)];

    [Theory]
    [MemberData(nameof(Kernels))]
    public unsafe void Multi3IsThe128BitProduct(Type kernel)
    {
        // __multi3(ret, a_lo, a_hi, b_lo, b_hi) stores the low 128 bits of a * b at ret.
        // The function's methods are in one of the kernel's nested classes (wasm2cs --nested-class-size).
        var body = kernel.GetNestedTypes(BindingFlags.NonPublic).Prepend(kernel)
            .SelectMany(t => t.GetMethods(BindingFlags.NonPublic | BindingFlags.Static))
            .Single(m => m.Name.EndsWith("___multi3__any", StringComparison.Ordinal));
        var rng = new Random(1);
        byte[] mem = new byte[64];
        fixed (byte* p = mem)
        {
            for (int i = 0; i < 1000; i++)
            {
                var a = new UInt128((ulong)rng.NextInt64() * 3, (ulong)rng.NextInt64() * 5);
                var b = new UInt128(i % 7 == 0 ? 0 : (ulong)rng.NextInt64(), (ulong)rng.NextInt64() * 7);
                body.Invoke(null, [Pointer.Box(p, typeof(byte*)), (ulong)mem.Length, 16L,
                    (long)(ulong)a, (long)(ulong)(a >> 64), (long)(ulong)b, (long)(ulong)(b >> 64)]);
                var got = new UInt128(BitConverter.ToUInt64(mem, 24), BitConverter.ToUInt64(mem, 16));
                Assert.Equal(a * b, got);
            }
            // A result that would not fit in memory traps.
            object boxed = Pointer.Box(p, typeof(byte*));
            var e = Assert.Throws<TargetInvocationException>(() => body.Invoke(null, [boxed, (ulong)mem.Length, 56L, 1L, 0L, 1L, 0L]));
            Assert.Equal("Wasm2Cs.Runtime.WasmTrap", e.InnerException!.GetType().FullName);
        }
    }
}
