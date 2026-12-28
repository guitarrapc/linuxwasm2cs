# The package

What the `LinuxWasm2Cs` package holds and how a host uses it. How it is
built and checked is in the [README](../README.md).

## Translation

`scripts/gen-kernel.sh` downloads the wasm64 kernel modules
(`unkernel-up-wasm64.wasm` and `unkernel-smp-wasm64.wasm`) of this
repository's prerelease `kernel-<unkernel release>-wasm64-<build>`, checks their
SHA-256, and translates them with wasm2cs at the
release (`v*` tag) the `external/wasm2cs` submodule points at
(`scripts/check-wasm2cs-tag.sh` fails CI on an untagged commit; wasm2cs
[docs/releasing.md](https://github.com/guitarrapc/wasm2cs/blob/main/docs/releasing.md)), into
`src/LinuxWasm2Cs/Generated`, which is committed so that the translated kernel
can be read and diffed in the repository. The package carries the
translated kernel (`LinuxWasm2Cs.dll`, with its initramfs and command line),
the `Wasm2Cs.Runtime.dll` it was generated against, and wasm2cs's WASI preview1
implementation, `Wasm2Cs.Wasi.dll`.

## The wasm64 kernels

unkernel's releases ship kernels lowered to a 32-bit memory and table
(`vmlinux32.wasm`, which every browser runs), so a machine could not have more
than 4 GiB. As goccy/linux-wasm v0.3.0 does for linuxwasm2go v0.3.0,
`.github/workflows/kernel.yml` builds `vmlinux` itself (memory64 and table64),
UP and SMP, from the source of the release `gen-kernel.sh` pins, with
unkernel's own build (its patched wasm-ld, clang 22, Zig 0.16, kwemu for a
baseline CPU) after this repository's own changes (below), then

1. optimizes it with the Binaryen unkernel pins, `-g -O2` as unkernel's build
   optimizes the kernel it ships, but without `--memory64-lowering` and
   `--table64-lowering`;
2. raises its memory import's maximum to 64 GiB (`scripts/memory-max.py`;
   unkernel links 16 GiB, and the kernel reads only the size it is given);
3. gives it the release's `unkernel.*` sections (initramfs, command line, data
   disk template; `scripts/graft-kernel.py`);

and publishes both kernels as the prerelease `kernel-<release>-wasm64-<build>`
(`KERNEL_BUILD` in `gen-kernel.sh`, a new number for each change under `kernel/`) with a
build-provenance attestation (on `main`, or by hand with `publish`). Two builds
of the same commit gave the same digests. The patched wasm-ld takes about an
hour to build the first time and is cached.

A host makes the kernel's memory a memory64: `new LinearMemory(...,
KernelBundle.MaxPages, ..., is64: KernelBundle.Memory64)`. The translated code
compares each address with the memory's reservation (one compare per access;
the guard after it covers offset and width), so a machine reserves only the
memory it is given, whatever the maximum. The kernel's imports and exports
are unchanged: they already passed pointers as i64.

### Changes to unkernel's source

`scripts/patch-unkernel.sh` applies what is under `kernel/` before the build:

- `wasm-take-tagged-user-addresses.patch` (`kernel/patches/linux`) and
  `kernel/patches/kwemu`, on both kernels: user
  code may use addresses with a tag in the top byte, as on arm64 (TBI0), and
  system calls take them after `prctl(PR_SET_TAGGED_ADDR_CTRL)`. Android's
  allocator tags every heap pointer. kwemu takes the tag off only where an
  access misses its TLB, so other programs do not pay for it. A host with a
  CPU engine of its own in `kw_run`'s slot has to do the same for its data
  accesses.
- `0001-n_tty-deliver-committed-tail-before-eio.patch`, on both kernels: a
  terminal's reader gets what a program wrote just before it exited, and only
  then the end of file (since 0.23.0).
- `wasm-native-acquire-release.patch`: `smp_load_acquire()` and
  `smp_store_release()` are wasm's own atomic loads and stores, which takes
  fewer fences. The script also moves the build to Binaryen 134.a, as earlier
  versions delete every fence (since 0.23.0).
- `kernel/android.config`, on the SMP kernel only: Binder and binderfs, dma-buf
  heaps, BPF system calls, cgroup controllers, IPv6, IPsec, traffic control,
  legacy iptables and uinput, which AOSP's init, netd and framework ask for.
  It adds 2.0 MB to the SMP kernel's wasm (11.94 to 13.99 MB); the one-CPU
  kernel, which is what most machines run, grows by 20 KB for the patches.

## The kernel's WASI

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

## KernelBundle

`KernelBundle` holds what the module carries besides its code: `Initrd`, `Cmdline`,
`KernelDigest`, and `DataDisk`, the template of a persistent data disk (an empty
4 GiB ext4 file system labelled `kwdata`, as a gzip-compressed kwsparse image).
Written out as a disk and attached, the base system keeps each distribution's
changes on it.

## Guarded memory and native code

The kernel's memory is a guarded reservation, so its accesses carry no bounds
check. wasm2cs's guard helper, which turns a fault there into a trap, is in the
package for linux-x64, linux-arm64, osx-arm64 and osx-x64:
`runtimes/<rid>/native/libwasm2cs_guard.so` (Linux) or `libwasm2cs_guard.dylib`
(macOS) for the JIT, and `libwasm2cs_guard.a`, which
`buildTransitive/LinuxWasm2Cs.targets` links into a NativeAOT binary, so that
`PublishAot` gives one file. On Windows (win-x64, win-arm64) the trap needs
no helper: Wasm2Cs.Runtime installs a vectored exception handler of its own.

For linux-x64 and linux-arm64 the package also carries the assemblies
ReadyToRun-compiled (`runtimes/<rid>/lib/net11.0`), so the kernel runs from
native code under the JIT too (`dotnet run`, `dotnet test`, an app hosted on
AWS Lambda's Graviton, with or without a RID). Without it the JIT compiles
some 1,500 of the kernel's methods before an embedded machine answers its
first command (about 0.45 s from a cs-linux boot template, 1.2 s booting).
Every other platform (osx, Windows) uses the IL in `lib/net11.0`, and
NativeAOT compiles the IL everywhere.

The same targets raise the code generator's `JitMaxLocalsToTrack` to 16384
for NativeAOT (`--codegenopt`), and the ReadyToRun images are compiled with it.
The code generator stops inlining into a method once the method holds 90% of
that many locals (1024 by default), counting the ones its inlined calls bring.
kwemu's interpreter loop in `KernelSmp` reaches it, and its later memory
accesses stayed calls to `W.Ea64G` and `Ordered.Load`/`Store`. With two vCPUs
the interpreter ran 2-4x slower than with one. With the setting, two vCPUs run
as fast as one (cs-linux `--jit=none --cpus 2` on x64: loop 36.1 s to 10.9 s,
gzip 44.7 s to 8.2 s). `-p:LinuxWasm2CsJitMaxLocalsToTrack=false` leaves the
default. Under the JIT, the code generator reads the setting only from the
environment (`DOTNET_JitMaxLocalsToTrack=16384`).

## Interrupts, snapshots and copy-on-write

The kernel checks for `Interrupt()` at its loop headers (wasm2cs
`--interrupt-checks`), which stops a runaway kernel from another thread at less
cost than counting steps; `KernelSmp` is translated with a step budget
(`SetStepLimit`, `Steps`, `Interrupt()`, `StepBudget.SliceEnd` for deterministic
runs) that counts passes of loop headers only (`--loop-steps-only`): function
entries take no step. It can be saved and resumed (`SaveGlobals`,
`RestoreGlobals`, `new Kernel(imports, InstanceInit.Resume)`,
`InstallDataSegments`), and its memory can be shared copy-on-write between
instances with Wasm2Cs.Runtime's `MemoryImage` and `LinearMemory.Fork()`. The
table-call slots have constants (`KwRunSlot` and the rest).

## The SMP kernel

`KernelSmp` is the SMP kernel of the same release (`CONFIG_SMP`, up to 16
CPUs): one instance per CPU, each on threads of its own, on one shared
`LinearMemory` (`shared: true`). CPU 0's instance initialises the memory and
boots; the kernel starts each other CPU through the import `wasm_cpu_start`,
whose host makes a new instance on that memory and calls `kw_secondary_entry`.
The CPUs signal each other with wasm's atomic wait and notify, which
Wasm2Cs.Runtime's `Atomics` implements across threads. The kernel's barriers
(`smp_mb`, `smp_wmb` and the like) are wasm `atomic.fence`s, which become full
fences of the host (since 0.23.0: up to 0.22.0 wasm-opt had deleted every
fence, and the barriers held back only the compiler). `KernelSmp` is also
translated with wasm2cs `--ordered-memory`, so on arm64 its plain loads are
acquire loads and its plain stores release stores (on x86 they stay plain).
Its build inlines kwemu's run loop (`kw_run`) into the kernel's user-mode loop;
`scripts/outline-call.py` moves it back into a function of its own before
translating, after checking by liveness that the stretch takes only `cpu` and
`regs` and gives only the event, so `KernelSmp` has the same four table-call
slots as `Kernel` (`KernelSmp.KwRunSlot` and the rest, at other numbers).
`KernelBundle.SmpKernelDigest` is the translated wasm's SHA-256. The host contract is unkernel's
`.agents/kernel/smp.md`. It is compiled into an assembly of its own,
`LinuxWasm2Cs.Smp.dll`, in the same package and namespace, so that neither
compilation needs the memory of both kernels at once.

## Under the JIT

NativeAOT compiles the kernel ahead of time with full optimization, and so does ReadyToRun, but
under the JIT two things can turn the `[AggressiveInlining]` helpers the kernel's code calls on
every memory access (`W.Ea64G`, `Ordered.Load`, ... in Wasm2Cs.Runtime) back into real calls:

- ReadyToRun (linux-x64, linux-arm64): crossgen2 inlines across assemblies only inside one
  version bubble. 0.20.0's images had none, so the wasm64 kernel's `kw_run` called `W.Ea64G`
  1,260 times, and cs-linux's interpreter ran 3 times slower under the JIT while NativeAOT did
  not change (cs-linux #271). The tiered JIT does not replace that code for the largest
  methods: their tier-1 recompile switches to MinOpts and is dropped.
- IL only (every other RID): a method past any of the JIT's MinOpts limits (60,000 bytes of IL,
  20,000 IL instructions, 2,000 basic blocks, 2,000 locals, 8,000 local references) is compiled
  without optimization or inlining.

cs-linux's `scripts/bench/regress.sh` (its workflow `perf.yml`) measures the first as time, under
the JIT and NativeAOT. For the second, `scripts/minopts-calls` lists the methods past the limits
and their helper calls from the built IL; CI fails when a method has more of them than
`scripts/minopts-calls.baseline` says, or a new method joins the list with any:

```sh
dotnet run -c Release --project scripts/minopts-calls -- --baseline scripts/minopts-calls.baseline \
  src/LinuxWasm2Cs/bin/Release/net11.0/LinuxWasm2Cs.dll src/LinuxWasm2Cs/bin/Release/net11.0/LinuxWasm2Cs.Smp.dll
# after a change that lowers the counts (or an intended rise): add --update and commit the file
```

## Releases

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

## Verifying in detail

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
  the module the patch makes (by the SHA-256 in the patch's header). Then the
  wasm64 kernels: `gh attestation verify` against this repository's
  attestations (signer `kernel.yml`, no self-hosted runner; online, with a
  token while the repository is private), their pinned SHA-256, and
  `scripts/graft-kernel.py --check`: their `unkernel.*` sections are the
  release kernels', byte for byte. CI runs it before generating the kernel.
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
`lib/`, ReadyToRun for linux-x64 and linux-arm64, and Wasm2Cs.Wasi), the guard helper for each RID and its
targets.
The workflows and how their actions are locked: [docs/github-actions.md](github-actions.md).
How the package compares with linuxwasm2go, feature by feature and in its generated code:
[docs/comparison](comparison/README.md).

[Back to the README](../README.md)
