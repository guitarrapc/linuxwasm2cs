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
        Assert.Equal(8622u, Kernel.TableCallSlotsStart);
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
    public void KernelHasAStepBudget()
    {
        Assert.NotNull(typeof(Kernel).GetMethod(nameof(Kernel.SetStepLimit)));
        Assert.NotNull(typeof(Kernel).GetMethod(nameof(Kernel.Interrupt)));
    }
}
