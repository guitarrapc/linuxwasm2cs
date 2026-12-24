# linuxwasm2go and linuxwasm2cs: features

What each package gives its user. How each is made is in [linuxwasm2go-linuxwasm2cs-implementation.md](linuxwasm2go-linuxwasm2cs-implementation.md). The versions compared and the symbols are in the [README](README.md).

## The package

| Item | linuxwasm2go | linuxwasm2cs |
| --- | --- | --- |
| What it is | the Go module `github.com/goccy/linuxwasm2go`: the generated source, committed | the NuGet package `LinuxWasm2Cs`: the compiled assemblies (`LinuxWasm2Cs.dll` with the single-CPU kernel, `LinuxWasm2Cs.Smp.dll` with the SMP kernel); the generated C# is committed too (`src/LinuxWasm2Cs/Generated`), so it can be read and diffed |
| Where it is fetched from | the Go module proxy (public) | nuget.org (public; a release is staged and promoted by a person) |
| Size | v0.4.0: 426 MiB of source. v0.2.0: about 480 MB in the repository: p0–p6 hold 190 MB of pure Go, 140 MB of amd64 assembly and 141 MB of arm64 assembly; `base` 1.2 MB, `data.bin` 1.5 MB, `initrd.cpio` 1.6 MB | v0.22.0: the package 120 MB (107 MB in v0.21.1, before Android's options on the SMP kernel, #73) (IL: `LinuxWasm2Cs.dll` 17.7 MB, `LinuxWasm2Cs.Smp.dll` 23.5 MB; ReadyToRun images for linux-x64: 45.2 MB and 61.9 MB, for linux-arm64: 44.7 MB and 80.0 MB; `Wasm2Cs.Runtime.dll` 69 KB, `Wasm2Cs.Wasi.dll` 203 KB, the guard helper per RID); the C# it is built from 67 MB (UP) and 90 MB (SMP) |
| What a consumer builds | the module itself: on amd64 (every `GOAMD64` since v0.4.0; v2 before) and arm64, on Linux and macOS, the kernel's functions go through the Go assembler (only their declarations through the compiler); elsewhere the Go compiler compiles the pure-Go fallback | nothing of the kernel: the assembly is compiled once in this repository, with ReadyToRun images for linux-x64 (`runtimes/linux-x64/lib`, since v0.5.0) and linux-arm64 (since v0.18.0). NativeAOT (or the consumer's own ReadyToRun for another RID) compiles the IL to native code at publish time |
| What it carries besides the kernel | `Initrd`, `Cmdline`, `KernelDigest` | `KernelBundle.Initrd`, `KernelBundle.Cmdline`, `KernelBundle.KernelDigest`, `KernelBundle.SmpKernelDigest`, `KernelBundle.DataDisk` (unkernel's data disk image) |
| The guest CPU's replaceable slots | constants `KWSlotsStart`, `KWRunSlot`, `KWSetPgdSlot`, `KWFlushTLBAllSlot`, `KWFlushTLBRangeSlot` (`kwslots.go`) | ✅ constants `TableCallSlotsStart`, `KwRunSlot`, `KwSetPgdSlot`, `KwFlushTlbAllSlot`, `KwFlushTlbRangeSlot` (slots 8829–8832 of table 0 in `Kernel`, 11324–11327 in `KernelSmp` since v0.22.0, whose SMP kernel has Android's options (#73); 9377–9380 before, as in linuxwasm2go v0.4.0) |
| A WASI implementation | ✅ in `base` (preview1, host access denied unless configured: `NewWASI(WASIConfig{})`, `HostWASIConfig()`) | ✅ v0.6.0: Wasm2Cs.Wasi's `WasiPreview1` in the package, which `Kernel.WasiImports` forwards to (preview1, host access denied unless configured: `new WasiPreview1(new WasiConfig())`, `WasiConfig.FromHost(args)`); `KernelWasi.Config()` and `KernelWasi.HostConfig()` add what the kernel boots from (`vmlinux` and the command line as its arguments, the initramfs as the file `initrd` of a preopened `/`). A host can still implement `IWasiSnapshotPreview1` itself (cs-linux does, to deliver its devices' interrupts) |
| License | GPL-2.0-only | GPL-2.0-only |

## Instantiating and running

| Item | linuxwasm2go | linuxwasm2cs |
| --- | --- | --- |
| Constructor | `New`, `NewWithWASI`, `NewWithWASIReserve` (pre-sized reservation) | `new Kernel(Imports)`; with the built-in WASI, `Imports.WasiSnapshotPreview1 = new Kernel.WasiImports(wasi)` |
| Who owns the memory | the module: the constructor reserves and maps it (or takes one: `NewWithMemory`) | the host: it passes a guarded `LinearMemory` as the import `env.memory`; the constructor refuses one that is not guarded |
| Data segments into a memory of one's own | ✅ `InstallDataSegments(memory)` | ✅ `Kernel.InstallDataSegments(memory)`, then `new Kernel(imports, InstanceInit.DataInstalled)` |
| Resuming from a saved memory | ✅ `NewFromSnapshot(…, memory, memSize, globals)` restores the globals too | ✅ `new Kernel(imports, InstanceInit.Resume)` on the saved memory, then `RestoreGlobals(words)` (`SaveGlobals()` gives them) |
| Copy-on-write images and fork | ✅ `SharedImage` (`NewSharedImage`, `NewSharedSnapshot`, `…InPlace`), `ForkMemory`, `MapMemory`, `UnmapMemory` (64-bit Linux uses memfd and `MAP_PRIVATE`) | ✅ Wasm2Cs.Runtime's `MemoryImage.Capture`, `NewMemory`, `LinearMemory.Fork()` (64-bit Linux uses memfd and `MAP_PRIVATE`; a copy elsewhere) |
| Growing and releasing the memory from the host | ✅ `GrowMemory`, `ReleaseMemory`, `Memory` | ✅ through `LinearMemory` (`Grow`, `Dispose`, `Base`) |
| Exports | `KwResume`, `RetFromFork`, `Start`, `WasmHostIrqs` and the other exported globals | `kw_resume()`, `ret_from_fork()`, `_start()`, `kw_abi_version()`, properties for the exported globals, `ExportedFunction(name)` / `ExportedGlobal(name)` |
| Step budget and `Interrupt()` | ✅ compiled in (`StepBudget`, `StepsOut`, `(*Module).Interrupt`) | ✅ compiled in: `Kernel` checks `Interrupt()` at loop headers and counts no steps (v0.13.0, `--interrupt-checks`); `KernelSmp` has `SetStepLimit`, `Steps`, `Interrupt()`, with steps counted at loop headers only (v0.14.0, `--loop-steps-only`) for deterministic multi-CPU runs |
| Several CPUs (wasm threads in the kernel) | ✅ v0.4.0: the SMP kernel is the only one, up to 16 CPUs, an instance per CPU joined to CPU 0's memory (`base.JoinAgent`, `WaitNotify`, `EndAgents`); one CPU runs it too, and go-linux reports writing and reading files in the guest's memory at about 1.4 times the time of the single-CPU kernel | ✅ v0.7.0: `KernelSmp`, the SMP kernel (`unkernel-smp`), one instance per CPU on a shared memory; `Kernel` stays single-core (`unkernel-up`). v0.16.0: `KernelSmp` is translated with `--ordered-memory`, so its plain loads and stores are acquire/release on arm64 hosts (the kernel's barriers are compiler barriers around plain accesses; without this, arm64 hosts saw corruption and hangs with several CPUs). x64 code is unchanged |

## Safety

| Item | linuxwasm2go | linuxwasm2cs |
| --- | --- | --- |
| Bounds checks in the kernel's code | none: the accesses go to a guarded reservation | none: the same (`--no-bounds-checks`) |
| A fault in the reservation becomes a trap | ✅ every export and constructor turns it into `memoryOutOfBounds` (`debug.SetPanicOnFault`, then `MemoryAccessTrap`) | ✅ every export turns it into `WasmTrap` (`MemoryOutOfBounds`) through wasm2cs's guard helper |
| Where that works | 64-bit Linux and macOS (the Go runtime does it; no native code) | linux-x64, linux-arm64, osx-arm64 and osx-x64, under the JIT and NativeAOT (the helper is native and the package carries it for these); Windows x64 and arm64 through Wasm2Cs.Runtime's vectored exception handler, with no native helper |
| NativeAOT / static binary | ― (Go binaries are static anyway) | ✅ `buildTransitive/LinuxWasm2Cs.targets` links `libwasm2cs_guard.a` into the binary, so `PublishAot` still gives one file, and passes `JitMaxLocalsToTrack=16384` so ILC inlines into the SMP `kw_run` to its end (v0.20.0; `-p:LinuxWasm2CsJitMaxLocalsToTrack=false` opts out) |
| Other platforms | 32-bit and other Unix, Windows: an `mmap` or heap memory without guard pages: the kernel runs, but its code has no bounds checks either, so an access out of bounds is not caught | 32-bit: refused (a guarded memory needs a 64-bit process) |

## Trust in the artifact

| Item | linuxwasm2go | linuxwasm2cs |
| --- | --- | --- |
| The input kernel is pinned | ✅ (by linux-wasm, which builds the bundle) | ✅ SHA-256 in `scripts/gen-kernel.sh` |
| The kernel is built from source | ✅ linux-wasm v0.3.0 (v0.3.1: the same kernel, translated by wasm2go v0.8.1): unkernel's `vmlinux` (wasm64), UP only; v0.4.0: SMP only, its memory maximum raised to 64 GiB | ✅ v0.20.0: `kernel.yml` builds unkernel's `vmlinux` (wasm64), UP and SMP, the same way (-g -O2 without the 32-bit lowering, 64 GiB maximum) and grafts the release's initramfs and command line onto it. v0.22.0 adds the changes under `kernel/`: tagged user addresses on both kernels, and Android's options on the SMP kernel ([package.md](../package.md)). v0.23.0 keeps the SMP kernel's memory fences, which wasm-opt before Binaryen 134 deleted (#75), and hands a terminal's last output to its reader before the end of file (#74) |
| More than 4 GiB of memory | ✅ (`-memory64-instance-limit`: each machine reserves only its own memory and a guard) | ✅ v0.20.0: a memory64 `LinearMemory` (`KernelBundle.Memory64`, `MaxPages`), checked against its own reservation |
| The output can be checked against a manifest | ✅ `make verify-release` (`linux_wasm2go.sha256`) and `make verify-complete` (no file outside the manifest) | ✅ `scripts/verify-generated.sh` checks the generated code against `linuxwasm2cs.sha256` (each file's digest, and no file outside it) in CI; the manifest is committed and attached to each release. The compiled package itself is not in the manifest |
| Build provenance | ✅ SLSA build-provenance attestation of linux-wasm's `release.yml`, checked offline per file with `gh attestation verify` (`make verify-attestation`) | ✅ input: unkernel attests only its npm package (`unkernel.tgz`), so `scripts/verify-attestation.sh` verifies that offline with `gh attestation verify --bundle` (bundle fetched once, anonymously, from the npm registry; unkernel's `release.yml`, GitHub-hosted runner, the release's version and commit) and `scripts/kernel-split.py` ties both kernels to the attested bundle (UP byte for byte, SMP by the patch header's SHA-256); the wasm64 kernels built from that release's source are attested by `kernel.yml` (`gh attestation verify`) and carry the release's `unkernel.*` sections byte for byte; CI runs it. Output: the release job attests the `.nupkg` and `linuxwasm2cs.sha256` (`actions/attest-build-provenance`), checked with `gh attestation verify` |
| The generated code can be read and diffed | ✅ in the repository | ✅ in the repository (`src/LinuxWasm2Cs/Generated`); CI generates it again with `scripts/gen-kernel.sh` (deterministic: wasm2cs at the submodule commit, the pinned wasm) and fails if it differs from the committed code |
| A test of the package | `go build ./...` | the bundle's resources and the kernel class are in the assembly (`LinuxWasm2Cs.Tests`, on x64 and arm64 runners since #65), the C# overrides match the translated bodies, and the package's files are checked; CI fails when a method past the JIT's MinOpts limits gains calls to helpers it will not inline (`scripts/minopts-calls`, #66); the boot test is in cs-linux |

## Using it from the host project

| Item | go-linux (linuxwasm2go) | cs-linux (linuxwasm2cs) |
| --- | --- | --- |
| Adding the dependency | `go get github.com/goccy/linuxwasm2go@v0.4.0` (one module again since v0.3.1: wasm2go v0.8.1 brought the bundle under the go command's 500 MiB; v0.3.0 made each package a module) | `dotnet add package LinuxWasm2Cs` |
| Build time of the host | the Go linker on the assembled packages (the kernel's code is already in assembly on amd64/arm64) | seconds (the assembly is compiled); ReadyToRun or NativeAOT add the kernel's native compile at publish |
| Speed without ahead-of-time compilation | ― (always native code) | on linux-x64 (v0.5.0) and linux-arm64 (v0.18.0) the package's ReadyToRun code runs from the start (cs-linux boots and runs `true` in 0.30 s instead of 1.8 s under the JIT, and its tests take 1 m 39 s instead of 2 m 57 s). v0.21.1 compiles the four assemblies as one version bubble, so the wasm64 kernel's memory-access helpers are inlined (#67: a guest C# hello 1.27 -> 0.58 s under the JIT). Elsewhere the JIT optimizes the kernel's largest methods (17 in `LinuxWasm2Cs.dll`, `kw_run` among them) with MinOpts only, without inlining; use ReadyToRun or NativeAOT |
