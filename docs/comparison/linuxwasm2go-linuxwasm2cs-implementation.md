# linuxwasm2go and linuxwasm2cs: implementation

How each is made and what the generated code looks like, in short. What each gives its user is in [linuxwasm2go-linuxwasm2cs-features.md](linuxwasm2go-linuxwasm2cs-features.md); the versions compared are in the [README](README.md). How the kernel is generated is in [docs/package.md](../package.md).

## Making the package

| | linuxwasm2go | linuxwasm2cs |
| --- | --- | --- |
| Where the kernel is translated | in goccy/linux-wasm's CI; this repository vendors the result | here: `scripts/gen-kernel.sh`, output committed and regenerated in CI to check it |
| Converter | wasm2go, chosen by linux-wasm | wasm2cs, from the `external/wasm2cs` submodule |
| Kernels | unkernel UP, wasm64, built from source by linux-wasm | unkernel UP and SMP, wasm64, built from source by `kernel.yml` |
| JIT hook slots | linux-wasm's `kwslots` rewrites the wasm | wasm2cs's `--table-calls` while translating (no rewrite) |
| Main options | gcasm (amd64/arm64 assembly + pure Go), step budget, guarded memory | guarded memory, `--wasi`, `--table-calls`, C# overrides, `--gate` on kwemu's own JIT (UP: runs only where the runtime has dynamic code, so NativeAOT drops it; SMP: left out, its hosts offer no JIT); UP: `--interrupt-checks`; SMP: step budget at loop headers, `--ordered-memory` |
| Compiled by | the consumer's `go build` | here, by Roslyn (under 2 min); consumers get IL |
| Release | a commit and a module tag | a `v*` tag: CI packs, stages it on nuget.org (a person promotes it) and attests it |
| Provenance | the release's attestation is verified | unkernel's attestation verified on input, and `kernel.yml`'s on the wasm64 kernels it builds from that release's source; each release attests its own `.nupkg` |

## The generated code

| | linuxwasm2go | linuxwasm2cs |
| --- | --- | --- |
| Functions | 15,398 | 15,395 |
| Layout | root package + `base` + `p0`–`p6` (Go packages are split at 1 MiB) | one class per kernel (`Kernel`, `KernelSmp`), split over files of ~4 MiB |
| Per architecture | pure Go, amd64 assembly, arm64 assembly | one IL assembly for every platform |
| Size | ~480 MB of Go and assembly (UP) | C# 61 MB (UP) + 68 MB (SMP); IL ~15 + 17 MB |
| Calls between parts | `//go:linkname` aliases | ordinary static calls |
| Function shape | `FnN(m *base.Module, l0 int64, …)` | `static F{index}_{name}(Kernel m, long l0, …)` |
| Control flow | if/else where possible, `goto` otherwise | labels and `goto`, `switch` for `br_table` |
| Memory access | `unsafe.Add` on a base re-read after calls | `*(T*)(M + addr)`; base loaded once (the reservation never moves) |
| Wrap-around arithmetic | identity helpers stop Go's constant folding | `unchecked` C# operators |
| Steps | counted in every function | UP: interrupt flag at loop headers only; SMP: steps at loop headers |
| Table 0 | 39 `InitElemSeg_*` functions | constant data turned into entries in a loop |
| Data segments | `data.bin` via `//go:embed` | deflate-compressed embedded resource (1.5 → 0.23 MB) |
| Faults in exports | `SetPanicOnFault` + `recover` | the guard helper's `NullReferenceException` → `WasmTrap` |

## Platform-specific code

| | linuxwasm2go (build tags) | linuxwasm2cs |
| --- | --- | --- |
| Guarded memory | Linux and macOS; heap memory elsewhere | `LinearMemory` (mmap / VirtualAlloc) on any 64-bit OS |
| Fault → trap | the Go runtime | `wasm2cs_guard` native helper (Linux, macOS; linked into NativeAOT) and a vectored handler on Windows |
| Copy-on-write images | memfd on Linux, variants elsewhere | `MemoryImage`: memfd `MAP_PRIVATE` on Linux, a copy elsewhere |
| WASI | generated per OS | `Wasm2Cs.Wasi` library; generated glue forwards the 13 functions the kernel imports |
| Native code | assembly per architecture | ReadyToRun images for linux-x64 and linux-arm64 in the package; IL elsewhere (NativeAOT compiles it) |

## Gaps that come from wasm2cs

Where linuxwasm2cs had less than linuxwasm2go because of wasm2cs. wasm2cs's [wasm2go-parity-plan.md](https://github.com/guitarrapc/wasm2cs/blob/main/docs/comparison/wasm2go-parity-plan.md) tracks the converter's side.

| Gap | Status |
| --- | --- |
| Step budget and `Interrupt()` | ✅ v0.3.0 |
| Copy-on-write images, fork, restore of globals | ✅ v0.3.0 (`MemoryImage`, `LinearMemory.Fork()`, `SaveGlobals`/`RestoreGlobals`) |
| Optimization at translation time | ✅ wasm2cs tree passes (CSE left to RyuJIT/ILC); under the plain JIT the largest methods still get MinOpts |
| Native code in the package | 🟡 ReadyToRun for linux-x64 (v0.5.0) and linux-arm64 (v0.18.0; the package grows from 53 to 92 MB); osx and Windows use the IL under the JIT, NativeAOT everywhere |
| Fault → trap beyond Linux | ✅ v0.4.0: macOS and Windows |
| Pre-sized memory, data-segment installer | ✅ v0.3.0 |
| Constants for the table-call slots | ✅ v0.3.0 |
| Table 0 in one huge method | ✅ v0.3.0: constant data |
| WASI implementation | ✅ v0.6.0: `Wasm2Cs.Wasi`, deny-by-default |

Ahead because of wasm2cs: one assembly for every platform, a far smaller output for the same kernel, and a single-file NativeAOT binary with the guard helper linked in.
