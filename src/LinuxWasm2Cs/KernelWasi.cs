#nullable enable

using Wasm2Cs.Wasi;

namespace LinuxWasm2Cs;

/// <summary>
/// Configurations of the WASI preview1 implementation the package carries (<see cref="WasiPreview1"/>
/// of Wasm2Cs.Wasi) for the kernel's <c>wasi_snapshot_preview1</c> imports, which
/// <see cref="Kernel.WasiImports"/> forwards to it.
/// </summary>
/// <remarks>
/// The guest gets nothing of the host unless the configuration names it: <c>new WasiPreview1(new WasiConfig())</c>
/// gives no arguments, no files, an empty stdin and a stdout and stderr that discard what is written.
/// <see cref="Config"/> adds only what the kernel boots from (its arguments and the initramfs as a
/// file); <see cref="HostConfig"/> adds the host process's standard streams and environment too.
/// <code>
/// using var wasi = new WasiPreview1(KernelWasi.HostConfig());
/// var kernel = new Kernel(new Kernel.Imports
/// {
///     WasiSnapshotPreview1 = new Kernel.WasiImports(wasi),
///     Unkernel = unkernel,
///     Env_Memory = memory,
/// });
/// </code>
/// </remarks>
public static class KernelWasi
{
    /// <summary>The name of the initramfs in the preopened directory, which the kernel opens at boot.</summary>
    public const string InitrdName = "initrd";

    /// <summary>
    /// The arguments the kernel reads its command line from: <c>vmlinux</c> and
    /// <paramref name="cmdline"/> (<see cref="KernelBundle.Cmdline"/> when null).
    /// </summary>
    public static IReadOnlyList<string> Args(string? cmdline = null) => ["vmlinux", cmdline ?? KernelBundle.Cmdline];

    /// <summary>
    /// A preopened directory <c>/</c> that holds one file, <see cref="InitrdName"/>:
    /// <paramref name="initrd"/> (<see cref="KernelBundle.Initrd"/> when null), in memory.
    /// </summary>
    public static WasiPreopen InitrdPreopen(byte[]? initrd = null)
    {
        var fs = new MemoryFileSystem();
        fs.AddFile(InitrdName, initrd ?? KernelBundle.Initrd);
        return new WasiPreopen("/", fs);
    }

    /// <summary>
    /// What the kernel boots from and nothing of the host: <see cref="Args"/> and
    /// <see cref="InitrdPreopen"/>. Its console output is discarded and its stdin is empty; set
    /// <see cref="WasiConfig.Stdout"/> and the others with <c>with</c> to give it streams.
    /// </summary>
    public static WasiConfig Config(string? cmdline = null, byte[]? initrd = null) => new()
    {
        Args = Args(cmdline),
        Preopens = [InitrdPreopen(initrd)],
    };

    /// <summary>
    /// <see cref="Config"/> with the host process's standard streams (the kernel's console) and
    /// environment (<see cref="WasiConfig.FromHost"/>). No host file, socket or command is given.
    /// </summary>
    public static WasiConfig HostConfig(string? cmdline = null, byte[]? initrd = null) =>
        WasiConfig.FromHost(Args(cmdline), InitrdPreopen(initrd));
}
