# linuxwasm2cs

The Linux kernel that [unkernel](https://github.com/pithings/unkernel) builds
for WebAssembly, translated into C# by
[wasm2cs](https://github.com/guitarrapc/wasm2cs): the NuGet package
`LinuxWasm2Cs`.

`scripts/gen-kernel.sh` downloads the kernel modules (`unkernel-up.wasm` and
`unkernel-smp.wasm`) of an unkernel release, checks their SHA-256, and
translates them with wasm2cs at the
commit the `external/wasm2cs` submodule points at, into
`src/LinuxWasm2Cs/Generated`, which is committed so that the translated kernel
can be read and diffed in the repository. The package carries the
translated kernel (`LinuxWasm2Cs.dll`, with its initramfs and command line),
the `Wasm2Cs.Runtime.dll` it was generated against, and wasm2cs's WASI preview1
implementation, `Wasm2Cs.Wasi.dll`.

The kernel's `wasi_snapshot_preview1` imports can be given by the package's WASI
(`Kernel.WasiImports`, which forwards to a `WasiPreview1`) or implemented by the
host. The guest gets nothing of the host unless the configuration names it:

```csharp
using Wasm2Cs.Wasi;

// new WasiConfig(): nothing of the host. KernelWasi.Config(): the kernel's arguments and
// initramfs only. KernelWasi.HostConfig(): those and the host's stdio and environment.
using var wasi = new WasiPreview1(KernelWasi.HostConfig());
var kernel = new Kernel(new Kernel.Imports
{
    WasiSnapshotPreview1 = new Kernel.WasiImports(wasi),
    Unkernel = unkernel,   // the host's IUnkernel
    Env_Memory = memory,   // a guarded LinearMemory
});
```

`KernelWasi.Config(cmdline, initrd)` gives the kernel `vmlinux` and the command
line as its arguments and the initramfs as the file `initrd` of a preopened `/`,
in memory; `HostConfig` adds the host process's standard streams (the console)
and environment through `WasiConfig.FromHost`, and still no host file, socket
or command. The rest of `WasiConfig` is in wasm2cs's
[docs/wasi.md](https://github.com/guitarrapc/wasm2cs/blob/main/docs/wasi.md).

`KernelBundle` holds what the module carries besides its code: `Initrd`, `Cmdline`,
`KernelDigest`, and `DataDisk`, the template of a persistent data disk (an empty
4 GiB ext4 file system labelled `kwdata`, as a gzip-compressed kwsparse image).
Written out as a disk and attached, the base system keeps each distribution's
changes on it.

The kernel's memory is a guarded reservation, so its accesses carry no bounds
check. wasm2cs's guard helper, which turns a fault there into a trap, is in the
package for linux-x64, linux-arm64, osx-arm64 and osx-x64:
`runtimes/<rid>/native/libwasm2cs_guard.so` (Linux) or `libwasm2cs_guard.dylib`
(macOS) for the JIT, and `libwasm2cs_guard.a`, which
`buildTransitive/LinuxWasm2Cs.targets` links into a NativeAOT binary, so that
`PublishAot` gives one file. On Windows (win-x64, win-arm64) the trap needs
no helper: Wasm2Cs.Runtime installs a vectored exception handler of its own.

For linux-x64 the package also carries the assemblies ReadyToRun-compiled
(`runtimes/linux-x64/lib/net11.0`), so the kernel runs from native code under
the JIT too (`dotnet run`, `dotnet test`, with or without a RID). Every other
platform uses the IL in `lib/net11.0`, and NativeAOT compiles the IL.

The kernel checks for `Interrupt()` at its loop headers (wasm2cs
`--interrupt-checks`), which stops a runaway kernel from another thread at less
cost than counting steps; `KernelSmp` is translated with a step budget
(`SetStepLimit`, `Steps`, `Interrupt()`, `StepBudget.SliceEnd` for deterministic
runs). It can be saved and resumed (`SaveGlobals`,
`RestoreGlobals`, `new Kernel(imports, InstanceInit.Resume)`,
`InstallDataSegments`), and its memory can be shared copy-on-write between
instances with Wasm2Cs.Runtime's `MemoryImage` and `LinearMemory.Fork()`. The
table-call slots have constants (`KwRunSlot` and the rest).

`KernelSmp` is the SMP kernel of the same release (`CONFIG_SMP`, up to 16
CPUs): one instance per CPU, each on threads of its own, on one shared
`LinearMemory` (`shared: true`). CPU 0's instance initialises the memory and
boots; the kernel starts each other CPU through the import `wasm_cpu_start`,
whose host makes a new instance on that memory and calls `kw_secondary_entry`.
The CPUs signal each other with wasm's atomic wait and notify, which
Wasm2Cs.Runtime's `Atomics` implements across threads. Its build inlines
kwemu's run loop (`kw_run`) into the kernel's user-mode loop;
`scripts/outline-call.py` moves it back into a function of its own before
translating, after checking by liveness that the stretch takes only `cpu` and
`regs` and gives only the event, so `KernelSmp` has the same four table-call
slots as `Kernel` (`KernelSmp.KwRunSlot` and the rest, at other numbers).
`KernelBundle.SmpKernelDigest` is the released wasm's SHA-256. The host contract is unkernel's
`.agents/kernel/smp.md`. It is compiled into an assembly of its own,
`LinuxWasm2Cs.Smp.dll`, in the same package and namespace, so that neither
compilation needs the memory of both kernels at once.

## Updating

Set `UNKERNEL_RELEASE` and `UNKERNEL_SHA256` in `scripts/gen-kernel.sh` to the
unkernel release (or move the `external/wasm2cs` submodule), bump `<Version>`
in `src/LinuxWasm2Cs/LinuxWasm2Cs.csproj`, then:

```sh
git submodule update --init                          # fetch wasm2cs
scripts/verify-attestation.sh                        # check the release's build provenance (needs gh, jq)
scripts/gen-kernel.sh                                # download the kernel, verify it, and translate it
scripts/verify-generated.sh --update                 # record the generated code's digests in linuxwasm2cs.sha256
scripts/build-guard.sh                               # the guard helper per RID: Linux RIDs on Linux (linux-arm64 needs aarch64-linux-gnu-gcc), osx RIDs on macOS
dotnet publish src/LinuxWasm2Cs -c Release -r linux-x64 --self-contained false -p:PublishReadyToRun=true -o .cache/r2r
dotnet pack src/LinuxWasm2Cs -c Release -o artifacts -p:ReadyToRunDir=$PWD/.cache/r2r # build the package
```

Commit `src/LinuxWasm2Cs/Generated` and `linuxwasm2cs.sha256` with the change
that moved the kernel or the submodule.

Pushing the tag `v<Version>` stages the package on nuget.org (trusted
publishing; a person promotes it there) and publishes a GitHub release, which also carries `linuxwasm2cs.sha256`.
The release job signs a SLSA build-provenance attestation of the `.nupkg` and
`linuxwasm2cs.sha256`; check a downloaded release asset with

```sh
gh attestation verify LinuxWasm2Cs.<version>.nupkg -R guitarrapc/linuxwasm2cs \
  --signer-workflow guitarrapc/linuxwasm2cs/.github/workflows/ci.yml --source-ref refs/tags/v<version>
```

nuget.org adds its repository signature to the package it serves, which changes
the file, so verify the GitHub release's copy.

## Verifying

```sh
dotnet test tests/LinuxWasm2Cs.Tests
```

- `scripts/verify-attestation.sh` — the unkernel release's kernels were built by
  unkernel's `release.yml` on a GitHub-hosted runner. unkernel attests only its
  npm package (`unkernel.tgz`, also a release asset), whose `dist/unkernel.wasm`
  is the bundle both kernels are split from. The script fetches that
  attestation once, anonymously, from the npm registry, verifies `unkernel.tgz`
  against it offline with `gh attestation verify --bundle` (signer workflow,
  no self-hosted runner, the release's version and commit; no GitHub token),
  then `scripts/kernel-split.py` checks that `unkernel-up.wasm` is the bundle
  without its SMP patch section, byte for byte, and that `unkernel-smp.wasm` is
  the module the patch makes (by the SHA-256 in the patch's header). CI runs it
  before generating the kernel.
- `scripts/gen-kernel.sh` — the kernel module matches its pinned SHA-256.
- `scripts/verify-generated.sh` — the generated code matches
  `linuxwasm2cs.sha256`, file by file, and no file is outside it (the
  translation is deterministic, so the manifest names the output of the pinned
  kernel and wasm2cs commit).
- CI also checks that `scripts/gen-kernel.sh` gives the committed
  `src/LinuxWasm2Cs/Generated`, byte for byte.
- `LinuxWasm2Cs.Tests` — the initramfs, command line, wasm digest and kernel
  class are in the assembly, and the kernel's WASI imports, called on an
  instance, give nothing by default and the arguments and initramfs with
  `KernelWasi.Config()`.

CI builds the guard helper for the osx RIDs on a macOS runner, then runs
`scripts/gen-kernel.sh`, `scripts/verify-generated.sh`, the check against the
committed code, the tests and
`dotnet pack` on every push and
pull request, and checks that the package holds both assemblies (IL in
`lib/`, ReadyToRun for linux-x64, and Wasm2Cs.Wasi), the guard helper for each RID and its
targets.
The workflows and how their actions are locked: [docs/github-actions.md](docs/github-actions.md).
How the package compares with linuxwasm2go, feature by feature and in its generated code:
[docs/comparison](docs/comparison/README.md).

## License

GPL-2.0-only (`LICENSE`), as the Linux kernel it is translated from; the
initramfs it carries (`initrd.cpio.gz`) holds software under the licenses listed
in unkernel's `THIRD-PARTY.md`. [THIRD-PARTY.md](THIRD-PARTY.md) names what the
package holds and where its complete source is, at the revisions built; the
package carries it with the license texts (`LICENSE`, `licenses/`).
