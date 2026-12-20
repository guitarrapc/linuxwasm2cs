using System.Reflection;
using System.Runtime.Intrinsics.Arm;
using System.Runtime.Intrinsics.X86;
using Wasm2Cs.Runtime;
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

    private static MethodInfo Method(Type kernel, string suffix) =>
        kernel.GetNestedTypes(BindingFlags.NonPublic).Prepend(kernel)
            .SelectMany(t => t.GetMethods(BindingFlags.NonPublic | BindingFlags.Static))
            .Single(m => m.Name.EndsWith(suffix, StringComparison.Ordinal));

    /// <summary>CRC-32C bit by bit: reflected polynomial 0x82F63B78, no inversion (the kernel's crc32c).</summary>
    private static uint Crc32C(uint crc, ReadOnlySpan<byte> data)
    {
        foreach (byte b in data)
        {
            crc ^= b;
            for (int k = 0; k < 8; k++) crc = (crc >> 1) ^ (0x82F63B78u & (uint)-(int)(crc & 1));
        }
        return crc;
    }

    public static TheoryData<Type, string> Crc32CBodies => new()
    {
        { typeof(Kernel), "_crc32c__sse42" }, { typeof(Kernel), "_crc32c__crc32" },
        { typeof(KernelSmp), "_crc32c__sse42" }, { typeof(KernelSmp), "_crc32c__crc32" },
    };

    [Theory]
    [MemberData(nameof(Crc32CBodies))]
    public unsafe void Crc32CBodyIsTheKernelsCrc32C(Type kernel, string suffix)
    {
        // crc32c(crc, p, len) with the CPU's CRC-32C instruction, on every length class
        // (8-byte steps, a 4-byte step, single bytes) and alignment.
        bool supported = suffix.EndsWith("sse42", StringComparison.Ordinal) ? Sse42.X64.IsSupported : Crc32.Arm64.IsSupported;
        if (!supported) return; // the dispatcher never calls it on this CPU
        var body = Method(kernel, suffix);
        var rng = new Random(2);
        byte[] mem = new byte[8192];
        rng.NextBytes(mem);
        fixed (byte* p = mem)
        {
            object boxed = Pointer.Box(p, typeof(byte*));
            foreach (int start in (int[])[0, 1, 3, 4, 7, 8, 100])
            {
                for (int n = 0; n <= 70; n++)
                {
                    uint seed = (uint)rng.Next();
                    Assert.Equal(Crc32C(seed, mem.AsSpan(start, n)), (uint)(int)body.Invoke(null, [boxed, (ulong)mem.Length, (int)seed, (long)start, (long)n])!);
                }
            }
            Assert.Equal(Crc32C(~0u, mem.AsSpan(5, 4096)), (uint)(int)body.Invoke(null, [boxed, (ulong)mem.Length, -1, 5L, 4096L])!);
            // Zero bytes read nothing, wherever they are.
            Assert.Equal(1234, (int)body.Invoke(null, [boxed, (ulong)mem.Length, 1234, 1L << 40, 0L])!);
            // A range past the end traps, as the translated body's loads do.
            foreach (var (at, n) in (ReadOnlySpan<(long, long)>)[(8190L, 3L), (1L << 40, 1L), (8L, -8L)])
            {
                var e = Assert.Throws<TargetInvocationException>(() => body.Invoke(null, [boxed, (ulong)mem.Length, 0, at, n]));
                Assert.Equal("Wasm2Cs.Runtime.WasmTrap", e.InnerException!.GetType().FullName);
            }
        }
    }

    [Fact]
    public unsafe void Crc32CTranslatedBodyAgrees()
    {
        // The reference above against the kernel's own crc32c as translated from the wasm (its
        // slice-by-8 and byte loops, on the tables of its data segments), so the reference is the
        // function the override replaces.
        using var memory = new LinearMemory(KernelBundle.ImagePages, KernelBundle.MaxPages, reservePages: 4096, guarded: true, is64: KernelBundle.Memory64);
        using var wasi = new Wasm2Cs.Wasi.WasiPreview1(new Wasm2Cs.Wasi.WasiConfig());
        var kernel = new Kernel(new Kernel.Imports
        {
            WasiSnapshotPreview1 = new Kernel.WasiImports(wasi),
            Unkernel = DispatchProxy.Create<Kernel.IUnkernel, KernelWasiTests.Unused>(),
            Env_Memory = memory,
        });
        var wasm = Method(typeof(Kernel), "_crc32c__Wasm");
        const int At = 0x1000;
        var data = new Span<byte>(memory.Base + At, 8192);
        new Random(3).NextBytes(data);
        foreach (int start in (int[])[0, 1, 5, 8])
        {
            foreach (int n in (int[])[0, 1, 2, 3, 4, 7, 8, 9, 15, 16, 17, 31, 64, 100, 1024, 4096])
            {
                uint seed = (uint)(start * 7919 + n);
                Assert.Equal(Crc32C(seed, data.Slice(start, n)), (uint)(int)wasm.Invoke(null, [kernel, (int)seed, (long)(At + start), (long)n])!);
            }
        }
    }
}
