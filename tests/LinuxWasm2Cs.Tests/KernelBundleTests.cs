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
}
