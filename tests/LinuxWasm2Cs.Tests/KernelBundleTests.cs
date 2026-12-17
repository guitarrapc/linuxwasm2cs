using System.Text;
using Xunit;

namespace LinuxWasm2Cs.Tests;

public class KernelBundleTests
{
    [Fact]
    public void InitrdIsNewcCpio() =>
        Assert.Equal("070701", Encoding.ASCII.GetString(KernelBundle.Initrd, 0, 6));

    [Fact]
    public void CmdlineIsSet() => Assert.False(string.IsNullOrWhiteSpace(KernelBundle.Cmdline));

    [Fact]
    public void KernelDigestIsSha256() =>
        Assert.Matches("^[0-9a-f]{64}$", KernelBundle.KernelDigest);

    [Fact]
    public void KernelTakesItsImports() =>
        Assert.NotNull(typeof(Kernel).GetConstructor([typeof(Kernel.Imports)]));

    [Fact]
    public void TableCallSlotsHaveConstants()
    {
        // Past the kernel's own table entries, which move with the kernel build (8622 before unkernel 261208, 8827 before 261211).
        Assert.True(Kernel.TableCallSlotsStart > 8000u);
        Assert.Equal(Kernel.TableCallSlotsStart, Kernel.KwRunSlot);
        Assert.Equal(Kernel.KwRunSlot + 1, Kernel.KwSetPgdSlot);
        Assert.Equal(Kernel.KwRunSlot + 2, Kernel.KwFlushTlbAllSlot);
        Assert.Equal(Kernel.KwRunSlot + 3, Kernel.KwFlushTlbRangeSlot);
    }

    [Fact]
    public void KernelCanBeSavedAndResumed()
    {
        Assert.Contains(typeof(Kernel).GetConstructors(), c => c.GetParameters() is [{ ParameterType: var a }, { ParameterType.FullName: "Wasm2Cs.Runtime.InstanceInit" }] && a == typeof(Kernel.Imports));
        Assert.NotNull(typeof(Kernel).GetMethod(nameof(Kernel.SaveGlobals)));
        Assert.NotNull(typeof(Kernel).GetMethod(nameof(Kernel.RestoreGlobals)));
        Assert.NotNull(typeof(Kernel).GetMethod(nameof(Kernel.InstallDataSegments)));
        Assert.True(Kernel.GlobalWords > 0);
    }

    [Fact]
    public void KernelChecksForInterrupts()
    {
        // The UP kernel checks for an Interrupt at its loop headers and counts no steps.
        Assert.NotNull(typeof(Kernel).GetMethod(nameof(Kernel.Interrupt)));
        Assert.Null(typeof(Kernel).GetMethod("SetStepLimit"));
    }

    [Fact]
    public void TheSmpKernelHasAStepBudget()
    {
        // Deterministic SMP runs pass control at the ends of slices of steps.
        Assert.NotNull(typeof(KernelSmp).GetMethod(nameof(KernelSmp.SetStepLimit)));
        Assert.NotNull(typeof(KernelSmp).GetProperty(nameof(KernelSmp.StepBudget)));
        Assert.NotNull(typeof(KernelSmp).GetMethod(nameof(KernelSmp.Interrupt)));
    }

    [Fact]
    public void TheSmpKernelIsAnAssemblyOfItsOwn()
    {
        Assert.Equal("LinuxWasm2Cs.Smp", typeof(KernelSmp).Assembly.GetName().Name);
        Assert.Equal("LinuxWasm2Cs", typeof(KernelSmp).Namespace);
        Assert.Matches("^[0-9a-f]{64}$", KernelBundle.SmpKernelDigest);
        Assert.NotEqual(KernelBundle.KernelDigest, KernelBundle.SmpKernelDigest);
    }

    [Fact]
    public void TheSmpKernelHasTheSameTableCallSlots()
    {
        // kw_run is outlined back out of user_mode_loop (scripts/outline-call.py).
        Assert.Equal(KernelSmp.TableCallSlotsStart, KernelSmp.KwRunSlot);
        Assert.Equal(KernelSmp.KwRunSlot + 1, KernelSmp.KwSetPgdSlot);
        Assert.Equal(KernelSmp.KwRunSlot + 2, KernelSmp.KwFlushTlbAllSlot);
        Assert.Equal(KernelSmp.KwRunSlot + 3, KernelSmp.KwFlushTlbRangeSlot);
    }

    [Fact]
    public void TheDataDiskTemplateIsKwsparse()
    {
        using var gz = new System.IO.Compression.GZipStream(new MemoryStream(KernelBundle.DataDisk), System.IO.Compression.CompressionMode.Decompress);
        var head = new byte[16];
        gz.ReadExactly(head);
        Assert.Equal("KWSPARS1"u8.ToArray(), head[..8]);
        Assert.Equal(4UL << 30, BitConverter.ToUInt64(head, 8));
    }
}
