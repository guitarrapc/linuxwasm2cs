using System.Buffers.Binary;
using System.Reflection;
using System.Text;
using Wasm2Cs.Runtime;
using Wasm2Cs.Wasi;
using Xunit;

namespace LinuxWasm2Cs.Tests;

/// <summary>
/// The WASI preview1 implementation the package carries, called the way the kernel calls it:
/// through <see cref="Kernel.WasiImports"/> on an instance's memory.
/// </summary>
public sealed unsafe class KernelWasiTests : IDisposable
{
    private const int ErrnoSuccess = 0, ErrnoBadf = 8;
    private const int Scratch = 0x1000;

    private readonly LinearMemory _memory = new(KernelBundle.ImagePages, KernelBundle.MaxPages, reservePages: 4096, guarded: true, is64: KernelBundle.Memory64);

    public void Dispose() => _memory.Dispose();

    [Fact]
    public void ImagePagesIsTheLeastMemoryTheKernelTakes()
    {
        using var small = new LinearMemory(KernelBundle.ImagePages - 1, KernelBundle.MaxPages, reservePages: 4096, guarded: true, is64: KernelBundle.Memory64);
        using var wasi = new WasiPreview1(new WasiConfig());
        var e = Assert.Throws<ArgumentException>(() => new Kernel(new Kernel.Imports
        {
            WasiSnapshotPreview1 = new Kernel.WasiImports(wasi),
            Unkernel = DispatchProxy.Create<Kernel.IUnkernel, Unused>(),
            Env_Memory = small,
        }));
        Assert.Contains("env.memory", e.Message);
        Assert.True(KernelBundle.SmpImagePages > KernelBundle.ImagePages);
    }

    private (Kernel Kernel, Kernel.WasiImports Wasi) Instantiate(WasiPreview1 wasi)
    {
        var imports = new Kernel.WasiImports(wasi);
        var kernel = new Kernel(new Kernel.Imports
        {
            WasiSnapshotPreview1 = imports,
            Unkernel = DispatchProxy.Create<Kernel.IUnkernel, Unused>(),
            Env_Memory = _memory,
        });
        return (kernel, imports);
    }

    private uint U32(int addr) => BinaryPrimitives.ReadUInt32LittleEndian(new ReadOnlySpan<byte>(_memory.Base + addr, 4));

    private ulong U64(int addr) => BinaryPrimitives.ReadUInt64LittleEndian(new ReadOnlySpan<byte>(_memory.Base + addr, 8));

    [Fact]
    public void ImportsAreGenerated() =>
        Assert.True(typeof(Kernel.IWasiSnapshotPreview1).IsAssignableFrom(typeof(Kernel.WasiImports)));

    [Fact]
    public void DefaultGivesNothing()
    {
        using var wasi = new WasiPreview1(new WasiConfig());
        var (k, w) = Instantiate(wasi);
        Assert.Equal(ErrnoSuccess, w.args_sizes_get(k, Scratch, Scratch + 4));
        Assert.Equal(0u, U32(Scratch));
        Assert.Equal(ErrnoBadf, w.fd_prestat_get(k, 3, Scratch));
    }

    [Fact]
    public void ConfigGivesTheArgumentsAndTheInitrd()
    {
        using var wasi = new WasiPreview1(KernelWasi.Config());
        var (k, w) = Instantiate(wasi);

        Assert.Equal(ErrnoSuccess, w.args_sizes_get(k, Scratch, Scratch + 4));
        Assert.Equal(2u, U32(Scratch));
        Assert.Equal(ErrnoSuccess, w.args_get(k, Scratch, Scratch + 64));
        var cmdline = Encoding.UTF8.GetString(new ReadOnlySpan<byte>(_memory.Base + U32(Scratch + 4), KernelBundle.Cmdline.Length));
        Assert.Equal(KernelBundle.Cmdline, cmdline);

        Assert.Equal(ErrnoSuccess, w.fd_prestat_get(k, 3, Scratch));
        Assert.Equal(ErrnoBadf, w.fd_prestat_get(k, 4, Scratch));

        var name = "initrd"u8;
        name.CopyTo(new Span<byte>(_memory.Base + Scratch, name.Length));
        Assert.Equal(ErrnoSuccess, w.path_open(k, 3, 0, Scratch, name.Length, 0, -1, -1, 0, Scratch + 16));
        int fd = (int)U32(Scratch + 16);
        Assert.Equal(ErrnoSuccess, w.fd_filestat_get(k, fd, Scratch + 32));
        Assert.Equal((ulong)KernelBundle.Initrd.Length, U64(Scratch + 32 + 32));

        // One iovec of 6 bytes at Scratch + 128: the cpio magic.
        BinaryPrimitives.WriteUInt32LittleEndian(new Span<byte>(_memory.Base + Scratch + 96, 4), Scratch + 128);
        BinaryPrimitives.WriteUInt32LittleEndian(new Span<byte>(_memory.Base + Scratch + 100, 4), 6);
        Assert.Equal(ErrnoSuccess, w.fd_read(k, fd, Scratch + 96, 1, Scratch + 104));
        Assert.Equal(6u, U32(Scratch + 104));
        Assert.Equal("070701", Encoding.ASCII.GetString(new ReadOnlySpan<byte>(_memory.Base + Scratch + 128, 6)));
        Assert.Equal(ErrnoSuccess, w.fd_close(k, fd));
    }

    [Fact]
    public void ConfigTakesACommandLine()
    {
        using var wasi = new WasiPreview1(KernelWasi.Config("console=hvc0 quiet"));
        var (k, w) = Instantiate(wasi);
        Assert.Equal(ErrnoSuccess, w.args_sizes_get(k, Scratch, Scratch + 4));
        Assert.Equal((uint)("vmlinux".Length + 1 + "console=hvc0 quiet".Length + 1), U32(Scratch + 4));
    }

    [Fact]
    public void HostConfigGivesNoHostFiles()
    {
        var config = KernelWasi.HostConfig();
        Assert.NotNull(config.Stdout);
        Assert.Single(config.Preopens);
        Assert.IsType<MemoryFileSystem>(config.Preopens[0].FileSystem);
        Assert.Null(config.AllowConnect);
        Assert.Null(config.AllowCommand);
    }

    public class Unused : DispatchProxy
    {
        protected override object? Invoke(MethodInfo? targetMethod, object?[]? args) =>
            throw new NotSupportedException(targetMethod?.Name);
    }
}
