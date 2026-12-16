namespace LinuxWasm2Cs;

/// <summary>
/// What the kernel modules carry besides their code (<see cref="Kernel"/>, and the SMP kernel
/// <see cref="KernelSmp"/>): the base initramfs, the command line, the data disk template, and
/// the digests of the wasm they were translated from. Both kernels carry the same initramfs and
/// command line; the data disk template is taken from <see cref="Kernel"/>'s module.
/// </summary>
public static partial class KernelBundle
{
    private static readonly Lazy<byte[]> s_initrd = new(() =>
    {
        // Embedded gzip-compressed (initrd.cpio.gz); decompressed once, on first use.
        using var s = typeof(KernelBundle).Assembly.GetManifestResourceStream("initrd.cpio.gz")
            ?? throw new InvalidOperationException("embedded resource initrd.cpio.gz is missing");
        // The gzip trailer's last 4 bytes are the size (mod 2^32; the initramfs is far smaller).
        Span<byte> size = stackalloc byte[4];
        s.Seek(-4, SeekOrigin.End);
        s.ReadExactly(size);
        s.Seek(0, SeekOrigin.Begin);
        var b = new byte[System.Buffers.Binary.BinaryPrimitives.ReadInt32LittleEndian(size)];
        using var z = new System.IO.Compression.GZipStream(s, System.IO.Compression.CompressionMode.Decompress);
        z.ReadExactly(b);
        return b;
    });
    private static readonly Lazy<string> s_cmdline = new(() => System.Text.Encoding.UTF8.GetString(Read("cmdline")).Trim('\0', '\n', ' '));

    /// <summary>The base initramfs (busybox and unkernel's init scripts), a cpio archive.</summary>
    public static byte[] Initrd => s_initrd.Value;

    /// <summary>The SHA-256 of the kernel's wasm: a snapshot's memory belongs to this build only.</summary>
    public static string KernelDigest => s_digest.Value;

    private static readonly Lazy<string> s_digest = new(() => System.Text.Encoding.ASCII.GetString(Read("kernel.sha256")).Trim());

    /// <summary>
    /// The template of a persistent data disk (the module's <c>unkernel.datadisk</c> section): an
    /// empty ext4 file system labelled <c>kwdata</c>, 4 GiB, as a gzip-compressed kwsparse image
    /// ("KWSPARS1", u64 size, u32 block size, u32 count, the block indices as u64, then the
    /// blocks; every block not listed is zeros). Attached as a disk, the base system mounts it at
    /// <c>/data</c> and keeps each distribution's changes in <c>/data/distros/&lt;name&gt;/</c>.
    /// </summary>
    public static byte[] DataDisk => s_datadisk.Value;

    private static readonly Lazy<byte[]> s_datadisk = new(() => Read("datadisk.kwsparse.gz"));

    /// <summary>The SHA-256 of the SMP kernel's wasm (<see cref="KernelSmp"/>), from the same release.</summary>
    public static string SmpKernelDigest => s_smpDigest.Value;

    private static readonly Lazy<string> s_smpDigest = new(() => System.Text.Encoding.ASCII.GetString(Read("kernel-smp.sha256", typeof(KernelSmp).Assembly)).Trim());

    /// <summary>The kernel command line the module was built with.</summary>
    public static string Cmdline => s_cmdline.Value;

    private static byte[] Read(string name, System.Reflection.Assembly assembly = null)
    {
        using var s = (assembly ?? typeof(KernelBundle).Assembly).GetManifestResourceStream(name)
            ?? throw new InvalidOperationException($"embedded resource {name} is missing");
        var b = new byte[s.Length];
        s.ReadExactly(b);
        return b;
    }
}
