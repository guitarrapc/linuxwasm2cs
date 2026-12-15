namespace LinuxWasm2Cs;

/// <summary>
/// What the kernel modules carry besides their code (<see cref="Kernel"/>, and the SMP kernel
/// <see cref="KernelSmp"/>): the base initramfs, the command line, and the digests of the wasm
/// they were translated from. Both kernels carry the same initramfs and command line.
/// </summary>
public static class KernelBundle
{
    private static readonly Lazy<byte[]> s_initrd = new(() => Read("initrd.cpio"));
    private static readonly Lazy<string> s_cmdline = new(() => System.Text.Encoding.UTF8.GetString(Read("cmdline")).Trim('\0', '\n', ' '));

    /// <summary>The base initramfs (busybox and unkernel's init scripts), a cpio archive.</summary>
    public static byte[] Initrd => s_initrd.Value;

    /// <summary>The SHA-256 of the kernel's wasm: a snapshot's memory belongs to this build only.</summary>
    public static string KernelDigest => s_digest.Value;

    private static readonly Lazy<string> s_digest = new(() => System.Text.Encoding.ASCII.GetString(Read("kernel.sha256")).Trim());

    /// <summary>The SHA-256 of the SMP kernel's wasm (<see cref="KernelSmp"/>), from the same release.</summary>
    public static string SmpKernelDigest => s_smpDigest.Value;

    private static readonly Lazy<string> s_smpDigest = new(() => System.Text.Encoding.ASCII.GetString(Read("kernel-smp.sha256")).Trim());

    /// <summary>The kernel command line the module was built with.</summary>
    public static string Cmdline => s_cmdline.Value;

    private static byte[] Read(string name)
    {
        using var s = typeof(KernelBundle).Assembly.GetManifestResourceStream(name)
            ?? throw new InvalidOperationException($"embedded resource {name} is missing");
        var b = new byte[s.Length];
        s.ReadExactly(b);
        return b;
    }
}
