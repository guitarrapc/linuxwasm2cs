# linuxwasm2go and linuxwasm2cs: implementation

How each is made, and what the generated code looks like. What each gives its user is in [linuxwasm2go-linuxwasm2cs-features.md](linuxwasm2go-linuxwasm2cs-features.md). The versions compared are in the [README](README.md).
The numbers were measured at linuxwasm2cs v0.2.0 (`scripts/gen-kernel.sh` and `dotnet build -c Release`) unless a row names a later version.

## Making the package

| Step | linuxwasm2go | linuxwasm2cs |
| --- | --- | --- |
| Where the kernel is translated | in goccy/linux-wasm's CI (`release.yml` on a `v*` tag); this repository only vendors the result | in this repository: `scripts/gen-kernel.sh`, run locally, its output committed (`src/LinuxWasm2Cs/Generated`), and run again in CI to check the committed code |
| The converter | wasm2go v0.7.0, chosen by linux-wasm | wasm2cs at the commit of the `external/wasm2cs` submodule, built from source by `gen-kernel.sh` |
| Preprocessing the wasm | linux-wasm's `kwslots` rewrites the module so that `kw_run` and the TLB flushes go through table slots 8622–8625, and writes `kwslots.go` | none: wasm2cs's `--table-calls kw_run,kw_set_pgd,kw_flush_tlb_all,kw_flush_tlb_range` does the same while translating (the slots follow table 0's own entries, so they differ with the kernel build: 8829–8832 for unkernel's UP kernel, 9377–9380 for its SMP kernel); for the SMP kernel, whose build inlines `kw_run`, `scripts/outline-call.py` first moves it back into a function |
| Translation options | the gcasm backend (assembly for amd64 v2 and arm64 next to a pure-Go fallback), a step budget, guarded memory | v0.16.0, UP: `--no-bounds-checks --data resource-deflate --interrupt-checks --outer-loop-steps kw_run --wasi --no-inline-calls --outline 0 --table-calls … --cs-overrides …`, three custom sections extracted (initrd, command line, data disk). SMP: the same with `--step-budget --loop-steps-only` instead of `--interrupt-checks`, and `--ordered-memory`. `--no-inline-calls` keeps the C# 6% smaller at the same speed; the C# overrides replace compiler helpers such as `__multi3` |
| `KernelDigest` | `6be539a3…` (the module linux-wasm translated) | `74d63419…` (the unkernel release asset as downloaded). The digests differ, and so do the data segments (1,544,604 bytes against 1,544,396), so a memory saved by one cannot be resumed by the other |
| Compiling | by the consumer's `go build` | here, by Roslyn: `dotnet build` of the kernel took 1 min 42 s (cs-linux noted about 75 s) |
| Packing | `make bundle`: download the release's tarball and manifest, replace the bundle in place, verify, commit | `scripts/build-guard.sh` (the guard helper for linux-x64 and linux-arm64, and on a macOS runner for osx-arm64 and osx-x64), then `dotnet pack`, with `Wasm2Cs.Runtime.dll` bundled inside |
| Release | a commit of the new bundle and a module tag (`v0.2.0`) | a `v*` tag runs CI, which packs, stages it on nuget.org (trusted publishing; a person promotes it) and makes a GitHub release with the `.nupkg`. The tag is pushed by the maintainer |
| CI | `make verify` (manifest, completeness, attestation), then `go build ./...` | fetch the wasm2cs submodule, `build-guard.sh` for the osx RIDs on macOS, `verify-attestation.sh` (unkernel's provenance), `gen-kernel.sh`, `verify-generated.sh` (manifest, completeness), the generated code against the committed code (`git status`), `build-guard.sh`, `dotnet test`, `dotnet pack`, check the package's files |

## The generated code

| Item | linuxwasm2go | linuxwasm2cs |
| --- | --- | --- |
| Functions | 15,398 | 15,395 (wasm2cs found no dead function: `gc-sections` already removed them) |
| Layout | a root package (constructors, exports, `alias.go`), `base` (runtime, WASI, memory, steps), and seven packages `p0`–`p6` chained because a Go package over 1 MiB of body is split | v0.16.0: one class per kernel. `Kernel` in 16 files: `Kernel.cs` (imports, state, constructor, exports, 1.4 MB) and `Kernel.Functions0`–`14.cs` (about 4 MiB each); `KernelSmp` in 18 files, in its own assembly `LinuxWasm2Cs.Smp` |
| Per package / file, per architecture | `pN.go`, `pN_pure*.go` (pure Go, `//go:build !arm64 && (!amd64 \|\| !amd64.v2)`), `amd64.s` + `decls_amd64.go` (`amd64 && amd64.v2`), `arm64.s` + `decls_arm64.go` (`arm64`), `alias_pure.go` | one IL assembly for every platform |
| Size | pure Go 190 MB, amd64 assembly 140 MB (15,794 `TEXT` symbols), arm64 assembly 141 MB, declarations 6 MB | v0.16.0: C# 61 MB (UP) and 72 MB (SMP); IL 14.8 MB and 17.2 MB (at v0.2.0: C# 53.7 MB, IL 15.5 MB) |
| Calls between parts | `//go:linkname` aliases (about 10,800 in the pure-Go build) so that a function in one package calls one in another | ordinary static calls inside one class |
| Function shape | `FnN(m *base.Module, l0 int64, …) (r0 int32)` | `static F{index}_{name}(Kernel m, long l0, …)` (names from the name section) |
| Locals | every SSA value is a declared `vN` (`var v7 int32; _ = v7` at the top of the function) | `l{n}` for wasm locals, `i{d}` `j{d}` for stack slots that must be kept |
| Control flow | `if`/`else` where the CFG allows it, `goto` otherwise (59,051 `goto` in `p0_pure.go`) | labels and `goto` (17,159 in `Kernel.Functions0.cs`), `switch` for `br_table` |
| Memory access | `*(*int64)(unsafe.Add(mBase, uint32(base.I32_wrap_i64(l0))))` | `*(long*)(M + (uint)(int)l0)` |
| The memory's base | `mBase := m.M`, read again after every call (a heap memory can move when it grows) | `byte* M = m.Mem0.Base` once per function (a guarded reservation never moves) |
| Constant addresses | gathered into a per-package table `_consts` (1,567 in `p0`) and read as `_consts[8]` | written in place (`M + (uint)1638512`) |
| Identity helpers | `base.I`, `base.Ui`, `base.B` around values (about 52,000 in `p0_pure.go`) so that the Go compiler keeps wasm's wrap-around semantics and does not fold them | `unchecked` C# operators; `W.DivZero32` and the like only where a constant would fold to a compile-time error |
| Step counting | in every function: `__steps := m.StepsLeft`, decremented at each call and loop head, `base.StepsOut` when a slice is spent (2,432 in `p0_pure.go`) | since v0.3.0: the instance field `__stepsLeft`, decremented at each function entry and loop header, `StepBudget.Out` when a slice of 65536 is spent. Since v0.13.0 the UP kernel counts none: its loop headers read an interrupt flag (`--interrupt-checks`), 14% faster on a fork loop under cs-linux `--jit=block`; the SMP kernel keeps the count for deterministic runs, and since v0.14.0 counts at loop headers only (`--loop-steps-only`: no step at function entries, no local count synced around calls): 2 to 14% faster under cs-linux `--cpus 2` |
| Element segments (table 0) | 39 `InitElemSeg_*` functions spread over the packages | since v0.3.0: one `int` collection literal (assembly data) that `Refs` turns into entries in a loop; the constructor is 1.6 KB of IL (156 KB before) |
| Data segments | `data.bin` by `//go:embed`, copied by `initData_0` | `Kernel.data.deflate` (deflate-compressed, 1.5 MB -> 0.23 MB) as an embedded resource, decompressed and copied by the constructor of a fresh instance (a resumed one does not read it) |
| Exports | each wraps the call in `SetPanicOnFault(true)` and a `recover` that turns a fault in the reservation into `memoryOutOfBounds` | each catches the `NullReferenceException` the guard helper turns the fault into (`when (GuardTraps.Take())`) and throws `WasmTrap.MemoryOutOfBounds` |
| Keeping imports alive | `keepalive_*.go` pins every import method, which assembly calls hide from the linker | ― (the IL calls the interface directly) |

## Platform-specific code

| Concern | linuxwasm2go (build tags in `base`) | linuxwasm2cs |
| --- | --- | --- |
| Guarded memory | `linearmem_guard.go` (`linux \|\| darwin`), with `_race` / `_norace` variants | `LinearMemory` in Wasm2Cs.Runtime: `mmap` or `VirtualAlloc`, guarded on any 64-bit OS |
| Fault to trap | the Go runtime (`debug.SetPanicOnFault`) | `native/wasm2cs_guard.c`: a SIGSEGV/SIGBUS handler chained before .NET's, and on macOS under the JIT a Mach exception port in front of CoreCLR's that relays to it; built per RID by `scripts/build-guard.sh` (`.so`/`.dylib` for the JIT, `.a` linked by NativeAOT); on Windows x64 and arm64 a vectored exception handler that Wasm2Cs.Runtime installs itself |
| Other Unix / no Unix | `linearmem_mmap.go` (`unix && !linux && !darwin`), `linearmem_other.go` (`!unix`, heap) | one code path; the guard helper is shipped for linux-x64, linux-arm64, osx-arm64 and osx-x64 |
| Copy-on-write images | `sharedimage_cow_linux.go` (64-bit Linux), `sharedimage_mmap.go`, `_nommap`, `_noreserve_*` | `MemoryImage` in Wasm2Cs.Runtime: a memfd mapped `MAP_PRIVATE` on Linux, a copy elsewhere |
| WASI | `wasip1_native_*` for Linux, Darwin and others (descriptors, sockets, terminal, IPC) | v0.6.0: `Wasm2Cs.Wasi.dll` (wasm2cs's library; Linux confines host directories with `openat`-style calls), with `Kernel.Wasi.cs` generated by `--wasi`: `WasiImports` forwards each of the 13 preview1 functions the kernel imports with `m.Mem0` |
| Native code | assembly per architecture, generated with the Go compiler at translation time | a ReadyToRun image of both kernels for linux-x64 in `runtimes/linux-x64/lib/net11.0`, the IL in `lib/net11.0` for every other platform; NativeAOT compiles the IL |

## Gaps that come from wasm2cs

Where linuxwasm2cs gives less than linuxwasm2go because of what wasm2cs generates or ships, as of the versions compared. [wasm2go-parity-plan.md](https://github.com/guitarrapc/wasm2cs/blob/main/docs/comparison/wasm2go-parity-plan.md) in wasm2cs tracks the converter's side.

| # | Gap | linuxwasm2go has | Where it would be closed |
| --- | --- | --- | --- |
| 1 | No step budget or `Interrupt()` in the package | steps counted in every function; `Interrupt` stops a runaway kernel | ✅ v0.3.0: `gen-kernel.sh` passes `--step-budget`. Measured in cs-linux (NativeAOT): a shell loop of 100,000 +8% interpreted, +3% with `--jit=block`; `sha256sum` of 16 MB unchanged |
| 2 | No copy-on-write images, fork, or restore of globals | `SharedImage`, `ForkMemory`, `NewFromSnapshot` | ✅ v0.3.0: `Kernel.SaveGlobals()` / `RestoreGlobals(words)`, `new Kernel(imports, InstanceInit.Resume)`, and Wasm2Cs.Runtime's `MemoryImage` (memfd, `MAP_PRIVATE`) and `LinearMemory.Fork()` |
| 3 | No optimization at translation time; the JIT gives the 14 largest methods MinOpts | SSA passes (ConstProp, CSE, MemOpt, DCE, leaf inlining) before Go code is written | ✅ wasm2cs plan step 5: tree passes (leaf inlining, constant and copy propagation, folding, branch folding, dead code, local sharing), MemOpt within straight-line code and branch-free selects on loop data, all on by default in `gen-kernel.sh`. CSE is left to RyuJIT/ILC. Under the JIT the largest methods still get MinOpts: use the ReadyToRun image or NativeAOT |
| 4 | No native code in the package: without ReadyToRun or NativeAOT the kernel runs on the JIT | assembly for amd64 and arm64 in the module | 🟡 v0.5.0: a ReadyToRun image for linux-x64 in `runtimes/linux-x64/lib/net11.0` (24 MB package instead of 5 MB). A linux-x64 app picks it, a RID-less one too (its `deps.json` lists the asset and the host picks it by RID): cs-linux boots under the JIT in 0.30 s instead of 1.8 s, and its tests take 1 m 39 s instead of 2 m 57 s. Other platforms keep the IL in `lib/net11.0` (CoreCLR refuses a linux-x64 image on another OS or architecture; checked on osx-arm64). One image per further RID would add about 13 MB each |
| 5 | Faults become traps only on linux-x64 and linux-arm64 | 64-bit Linux and macOS through the Go runtime, no native code | ✅ v0.4.0: the guard helper for osx-arm64 and osx-x64 in the package, for the JIT (a Mach exception relay in wasm2cs) and NativeAOT; Windows x64 and arm64 through wasm2cs's vectored exception handler (no file in the package) |
| 6 | The memory must be made by the host and imported; no pre-sized reservation or data-segment installer | `NewWithWASIReserve`, `NewWithMemory`, `InstallDataSegments` | ✅ v0.3.0: `Kernel.InstallDataSegments(memory)` and `InstanceInit.DataInstalled`; the host sizes the reservation with `LinearMemory`'s `reservePages` |
| 7 | No constants for the table-call slots | `kwslots.go` (`KWRunSlot` and the rest) | ✅ v0.3.0: `Kernel.TableCallSlotsStart`, `KwRunSlot`, `KwSetPgdSlot`, `KwFlushTlbAllSlot`, `KwFlushTlbRangeSlot` |
| 8 | Table 0 is filled by one array literal of about 8,600 entries in the constructor: one large method run once | split into 39 functions | ✅ v0.3.0: constant data instead of calls (see Element segments above) |
| 9 | No WASI implementation to use | `base`'s WASI preview1, deny-by-default | ✅ v0.6.0: `gen-kernel.sh` passes `--wasi` and the package carries Wasm2Cs.Wasi (deny-by-default `WasiConfig`, `WasiConfig.FromHost`), with `KernelWasi.Config()` / `HostConfig()` for the kernel's arguments and initramfs |

Where linuxwasm2cs is ahead because of wasm2cs: a single assembly for every platform (no per-architecture source, no linkname aliases), 61 MB of C# for the same single-CPU kernel against 480 MB of Go and assembly (133 MB with the SMP kernel, which linuxwasm2go does not carry), the memory's base loaded once per function, a refusal to run unchecked code on an unguarded memory instead of running it, and a single-file NativeAOT binary with the guard helper linked in.

Gaps that do not come from wasm2cs but from how linuxwasm2cs is published: none left for provenance. The input is checked against unkernel's attestation (`scripts/verify-attestation.sh`), and each release attests its own `.nupkg` and `linuxwasm2cs.sha256`.
