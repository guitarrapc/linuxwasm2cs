# linuxwasm2go and linuxwasm2cs: implementation

How each is made and what the generated code looks like, in short. What each gives its user is in [linuxwasm2go-linuxwasm2cs-features.md](linuxwasm2go-linuxwasm2cs-features.md); the versions compared are in the [README](README.md). How the kernel is generated is in [docs/package.md](../package.md).

## Making the package

| | linuxwasm2go | linuxwasm2cs |
| --- | --- | --- |
| Where the kernel is translated | in goccy/linux-wasm's CI; this repository vendors the result | here: `scripts/gen-kernel.sh`, output committed and regenerated in CI to check it |
| Converter | wasm2go, chosen by linux-wasm | wasm2cs, from the `external/wasm2cs` submodule |
| Kernels | unkernel SMP, wasm64, built from source by linux-wasm (v0.4.0; UP before), since v0.5.0 with the x86-64 front end of unkernel's branch `x86-exp` | unkernel UP and SMP, wasm64, built from source by `kernel.yml` with the changes under `kernel/` (`scripts/patch-unkernel.sh`: tagged user addresses, Android's options on SMP, #73; a terminal's last output, #74; Binaryen 134.a and wasm's own atomics for acquire and release, so that SMP keeps its fences, #75) |
| JIT hook slots | linux-wasm's `kwslots` rewrites the wasm | wasm2cs's `--table-calls` while translating (no rewrite) |
| Main options | gcasm (amd64/arm64 assembly + pure Go), step budget, guarded memory | guarded memory, `--wasi`, `--table-calls`, C# overrides (`__multi3`; `crc32c` with the CRC32 instructions on x64 and arm64, #65), `--gate` on kwemu's own JIT (UP: runs only where the runtime has dynamic code, so NativeAOT drops it; SMP: left out, its hosts offer no JIT); UP: `--interrupt-checks`; SMP: step budget at loop headers, `--ordered-memory` |
| Compiled by | the consumer's `go build` | here, by Roslyn without analyzers or source generators (#52), functions in nested classes compiled in parallel (#53); consumers get IL and ReadyToRun images |
| Release | a commit and a module tag | a `v*` tag: CI packs, stages it on nuget.org (a person promotes it) and attests it |
| Provenance | the release's attestation is verified | unkernel's attestation verified on input, and `kernel.yml`'s on the wasm64 kernels it builds from that release's source; each release attests its own `.nupkg` |

## The generated code

| | linuxwasm2go | linuxwasm2cs |
| --- | --- | --- |
| Functions | 15,398 | 15,395; v0.22.0: 15,738 (UP), 20,322 (SMP) |
| Layout | root package + `base` + `p0`–`p138` (v0.5.0; `p115` in v0.4.0; since v0.3.1 a package holds at most 64 KiB of wasm function bodies), one Go module again | one class per kernel (`Kernel`, `KernelSmp`) with its functions in nested classes of ~64 KiB of wasm (`F_0`, `F_1`, …), split over files of ~4 MiB |
| Per architecture | pure Go, amd64 assembly, arm64 assembly | one IL assembly for every platform |
| Size | 426 MiB of Go and assembly (SMP, v0.4.0; the UP kernel ~480 MiB in v0.3.1, 679 MiB before wasm2go v0.8.1) | C# 67 MB (UP) + 90 MB (SMP); IL ~18 + 24 MB (v0.22.0) |
| Calls between parts | `//go:linkname` aliases | ordinary static calls |
| Function shape | `FnN(m *base.Module, l0 int64, …)` | `static F{index}_{name}(Kernel m, long l0, …)`; memory accesses through `W.Ea64G` (wasm64) |
| Control flow | if/else where possible, `goto` otherwise | labels and `goto`, `switch` for `br_table` |
| Memory access | `unsafe.Add` on a base re-read after calls | `*(T*)(M + addr)`; base loaded once (the reservation never moves) |
| Wrap-around arithmetic | identity helpers stop Go's constant folding | `unchecked` C# operators |
| Steps | counted in every function | UP: interrupt flag at loop headers only; SMP: steps at loop headers |
| Table 0 | 39 `InitElemSeg_*` functions | constant data; an entry's reference is made on its first use (wasm2cs's `Table.InitLazy`, #58) |
| Data segments | `data.bin` via `//go:embed` | deflate-compressed embedded resource (UP 1.6 → 0.24 MB, SMP 2.4 → 0.31 MB in v0.22.0) |
| Faults in exports | `SetPanicOnFault` + `recover` | the guard helper's `NullReferenceException` → `WasmTrap` |

## Platform-specific code

| | linuxwasm2go (build tags) | linuxwasm2cs |
| --- | --- | --- |
| Guarded memory | Linux and macOS; heap memory elsewhere | `LinearMemory` (mmap / VirtualAlloc) on any 64-bit OS |
| Fault → trap | the Go runtime | `wasm2cs_guard` native helper (Linux, macOS; linked into NativeAOT) and a vectored handler on Windows |
| Copy-on-write images | memfd on Linux, variants elsewhere | `MemoryImage`: memfd `MAP_PRIVATE` on Linux, a copy elsewhere |
| WASI | generated per OS | `Wasm2Cs.Wasi` library; generated glue forwards the 13 functions the kernel imports |
| Native code | assembly per architecture | ReadyToRun images for linux-x64 and linux-arm64 in the package, the four assemblies in one version bubble (#67); IL elsewhere (NativeAOT compiles it) |

## Gaps that come from wasm2cs

Where linuxwasm2cs had less than linuxwasm2go because of wasm2cs. wasm2cs's [wasm2go-parity-plan.md](https://github.com/guitarrapc/wasm2cs/blob/main/docs/comparison/wasm2go-parity-plan.md) tracks the converter's side.

| Gap | Status |
| --- | --- |
| Step budget and `Interrupt()` | ✅ v0.3.0 |
| Copy-on-write images, fork, restore of globals | ✅ v0.3.0 (`MemoryImage`, `LinearMemory.Fork()`, `SaveGlobals`/`RestoreGlobals`) |
| Optimization at translation time | ✅ wasm2cs tree passes (CSE left to RyuJIT/ILC); under the plain JIT the largest methods still get MinOpts |
| Native code in the package | 🟡 ReadyToRun for linux-x64 (v0.5.0) and linux-arm64 (v0.18.0; the package grows from 53 to 92 MB; 107 MB with the wasm64 kernels, 120 MB in v0.22.0); osx and Windows use the IL under the JIT, NativeAOT everywhere |
| Fault → trap beyond Linux | ✅ v0.4.0: macOS and Windows |
| Pre-sized memory, data-segment installer | ✅ v0.3.0 |
| Constants for the table-call slots | ✅ v0.3.0 |
| Table 0 in one huge method | ✅ v0.3.0: constant data |
| WASI implementation | ✅ v0.6.0: `Wasm2Cs.Wasi`, deny-by-default |

Ahead because of wasm2cs: one assembly for every platform, a far smaller output for the same kernel, and a single-file NativeAOT binary with the guard helper linked in.
