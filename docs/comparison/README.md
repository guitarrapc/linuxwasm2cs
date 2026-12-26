# Comparison documents

Tables comparing linuxwasm2cs with [goccy/linuxwasm2go](https://github.com/goccy/linuxwasm2go), the project it follows.
Both repositories carry the same kernel translated by a converter, so these tables are also where the
difference between wasm2cs's output and wasm2go's output shows as an artifact. The comparison of the
converters themselves is in [wasm2cs's docs/comparison](https://github.com/guitarrapc/wasm2cs/tree/main/docs/comparison),
and that of go-linux and cs-linux in [cs-linux's docs/comparison](https://github.com/guitarrapc/cs-linux/tree/main/docs/comparison).
They are updated together with the code.

| Document | Covers |
| --- | --- |
| [linuxwasm2go-linuxwasm2cs-features.md](linuxwasm2go-linuxwasm2cs-features.md) | linuxwasm2go and linuxwasm2cs, feature by feature (what each package gives its user) |
| [linuxwasm2go-linuxwasm2cs-implementation.md](linuxwasm2go-linuxwasm2cs-implementation.md) | linuxwasm2go and linuxwasm2cs, implementation by implementation (how each is made, and what the generated code looks like), with the gaps that come from wasm2cs |

## Versions compared

| Project | Version |
| --- | --- |
| goccy/linuxwasm2go | v0.5.0 (6f80d43, 2026-12-26): the bundle of goccy/linux-wasm v0.5.1. Rows that name an older version were measured on it |
| linuxwasm2cs | v0.23.0 (`LinuxWasm2Cs` 0.23.0): wasm2cs v0.23.2. Measured numbers are from v0.2.0 (wasm2cs 8b7e4ae) unless a row names a later version |
| The kernel | unkernel v0.3.0-261211-8c60aa6's kernel, wasm64 (memory64 and table64, up to 64 GiB), built from source. linuxwasm2go: the SMP kernel as goccy/linux-wasm builds it, since v0.5.0 from unkernel 09fd645 of the branch `x86-exp` (v0.4.0: from the release above; v0.3.0 and v0.3.1: the single-CPU kernel). linuxwasm2cs (v0.20.0 on): the UP and SMP kernels as `.github/workflows/kernel.yml` builds them (v0.23.0: the prerelease `kernel-0.3.0-261211-8c60aa6-wasm64-3`, with the changes under `kernel/`); before, the 32-bit release assets `unkernel-up.wasm` and `unkernel-smp.wasm` |

## Symbols

- ✅ supported
- 🟡 partly supported, or implemented but not tested
- ❌ not supported
- ― not applicable

## How they are kept up to date

- A change that adds or changes a feature updates its rows in the same PR.
- A new release of either package, or a move of the `external/wasm2cs` submodule, updates "Versions compared" above and the measured numbers.
- A scheduled review, twice a week, reads the pull requests merged into this repository since `reviewed.commit` in `upstream.json`, fixes the rows they made stale (and rows for features no table has yet) in one pull request, and moves `reviewed` on to the commit it checked.
- `upstream.json` records the upstream commit these documents were last checked against. When upstream moves, the `upstream-sync` workflow opens an issue labelled `upstream-sync` with the new commits; the pull request that closes it updates the rows they affect, `upstream.json` and "Versions compared" (see [docs/github-actions.md](../github-actions.md#following-upstream)). The issue asks for a record only: no upstream change is implemented unless the maintainer decides so.
