# linuxwasm2go and linuxwasm2cs: features

What each package gives its user. How each is made is in [linuxwasm2go-linuxwasm2cs-implementation.md](linuxwasm2go-linuxwasm2cs-implementation.md). The versions compared and the symbols are in the [README](README.md).

## The package

| Item | linuxwasm2go | linuxwasm2cs |
| --- | --- | --- |
| What it is | the Go module `github.com/goccy/linuxwasm2go`: the generated source, committed | the NuGet package `LinuxWasm2Cs`: the compiled assembly; the generated source is not committed |
| Where it is fetched from | the Go module proxy (public) | nuget.org (public; a release is staged and promoted by a person) |
| Size | about 480 MB of source in the repository: p0–p6 hold 190 MB of pure Go, 140 MB of amd64 assembly and 141 MB of arm64 assembly; `base` 1.2 MB, `data.bin` 1.5 MB, `initrd.cpio` 1.6 MB | the package 5.4 MB (`LinuxWasm2Cs.dll` 15.5 MB of IL, `Wasm2Cs.Runtime.dll` 45 KB, `Wasm2Cs.Wasi.dll` (since v0.6.0), the guard helper per RID); the C# it is built from 53.7 MB |
| What a consumer builds | the module itself: on amd64 (v2) and arm64 the kernel's functions go through the Go assembler (only their declarations through the compiler); elsewhere the Go compiler compiles the pure-Go fallback | nothing of the kernel: the assembly is compiled once in this repository, with a ReadyToRun image for linux-x64 (`runtimes/linux-x64/lib`) since v0.5.0. NativeAOT (or the consumer's own ReadyToRun for another RID) compiles the IL to native code at publish time |
| What it carries besides the kernel | `Initrd`, `Cmdline`, `KernelDigest` | `KernelBundle.Initrd`, `KernelBundle.Cmdline`, `KernelBundle.KernelDigest` |
| The guest CPU's replaceable slots | constants `KWSlotsStart`, `KWRunSlot`, `KWSetPgdSlot`, `KWFlushTLBAllSlot`, `KWFlushTLBRangeSlot` (`kwslots.go`) | ✅ constants `TableCallSlotsStart`, `KwRunSlot`, `KwSetPgdSlot`, `KwFlushTlbAllSlot`, `KwFlushTlbRangeSlot` (slots 8622–8625 of table 0) |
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
| Step budget and `Interrupt()` | ✅ compiled in (`StepBudget`, `StepsOut`, `(*Module).Interrupt`) | ✅ compiled in: `Interrupt()` checked at loop headers in `Kernel`; `SetStepLimit`, `Steps`, `Interrupt()` in `KernelSmp` |
| Threads (wasm threads in the kernel) | `ThreadPool` and a memory lock are set up | ✅ v0.7.0: `KernelSmp`, the SMP kernel (`unkernel-smp`), one instance per CPU on a shared memory; `Kernel` stays single-core (`unkernel-up`) |

## Safety

| Item | linuxwasm2go | linuxwasm2cs |
| --- | --- | --- |
| Bounds checks in the kernel's code | none: the accesses go to a guarded reservation | none: the same (`--no-bounds-checks`) |
| A fault in the reservation becomes a trap | ✅ every export and constructor turns it into `memoryOutOfBounds` (`debug.SetPanicOnFault`, then `MemoryAccessTrap`) | ✅ every export turns it into `WasmTrap` (`MemoryOutOfBounds`) through wasm2cs's guard helper |
| Where that works | 64-bit Linux and macOS (the Go runtime does it; no native code) | linux-x64, linux-arm64, osx-arm64 and osx-x64, under the JIT and NativeAOT (the helper is native and the package carries it for these). Windows: the memory is guarded but a fault ends the process |
| NativeAOT / static binary | ― (Go binaries are static anyway) | ✅ `buildTransitive/LinuxWasm2Cs.targets` links `libwasm2cs_guard.a` into the binary, so `PublishAot` still gives one file |
| Other platforms | 32-bit and other Unix, Windows: an `mmap` or heap memory without guard pages: the kernel runs, but its code has no bounds checks either, so an access out of bounds is not caught | 32-bit: refused (a guarded memory needs a 64-bit process) |

## Trust in the artifact

| Item | linuxwasm2go | linuxwasm2cs |
| --- | --- | --- |
| The input kernel is pinned | ✅ (by linux-wasm, which builds the bundle) | ✅ SHA-256 in `scripts/gen-kernel.sh` |
| The output can be checked against a manifest | ✅ `make verify-release` (`linux_wasm2go.sha256`) and `make verify-complete` (no file outside the manifest) | ✅ `scripts/verify-generated.sh` checks the generated code against `linuxwasm2cs.sha256` (each file's digest, and no file outside it) in CI; the manifest is committed and attached to each release. The compiled package itself is not in the manifest |
| Build provenance | ✅ SLSA build-provenance attestation of linux-wasm's `release.yml`, checked offline per file with `gh attestation verify` (`make verify-attestation`) | ✅ input: unkernel attests only its npm package (`unkernel.tgz`), so `scripts/verify-attestation.sh` verifies that offline with `gh attestation verify --bundle` (bundle fetched once, anonymously, from the npm registry; unkernel's `release.yml`, GitHub-hosted runner, the release's version and commit) and `scripts/kernel-split.py` ties both kernels to the attested bundle (UP byte for byte, SMP by the patch header's SHA-256); CI runs it. Output: the release job attests the `.nupkg` and `linuxwasm2cs.sha256` (`actions/attest-build-provenance`), checked with `gh attestation verify` |
| The generated code can be read and diffed | ✅ in the repository | ✅ in the repository (`src/LinuxWasm2Cs/Generated`); CI generates it again with `scripts/gen-kernel.sh` (deterministic: wasm2cs at the submodule commit, the pinned wasm) and fails if it differs from the committed code |
| A test of the package | `go build ./...` | the bundle's resources and the kernel class are in the assembly (`LinuxWasm2Cs.Tests`), and the package's files are checked; the boot test is in cs-linux |

## Using it from the host project

| Item | go-linux (linuxwasm2go) | cs-linux (linuxwasm2cs) |
| --- | --- | --- |
| Adding the dependency | `go get github.com/goccy/linuxwasm2go@v0.2.0` | `dotnet add package LinuxWasm2Cs` |
| Build time of the host | the Go linker on the assembled packages (the kernel's code is already in assembly on amd64/arm64) | seconds (the assembly is compiled); ReadyToRun or NativeAOT add the kernel's native compile at publish |
| Speed without ahead-of-time compilation | ― (always native code) | on linux-x64 the package's ReadyToRun code runs from the start (v0.5.0; cs-linux boots and runs `true` in 0.30 s instead of 1.8 s under the JIT, and its tests take 1 m 39 s instead of 2 m 57 s). Elsewhere the JIT optimizes 14 of the kernel's methods with MinOpts only (over its size limits), the hottest among them; use ReadyToRun or NativeAOT |
