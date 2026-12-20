# linuxwasm2cs

The Linux kernel that [unkernel](https://github.com/pithings/unkernel) builds
for WebAssembly, translated into C# by
[wasm2cs](https://github.com/guitarrapc/wasm2cs): the NuGet package
`LinuxWasm2Cs`.

`scripts/gen-kernel.sh` downloads the wasm64 kernel modules (UP and SMP) that
`.github/workflows/kernel.yml` builds from the source of an unkernel release,
checks their SHA-256 and their build provenance, and translates them with
wasm2cs at the commit the `external/wasm2cs` submodule points at. The generated code
(`src/LinuxWasm2Cs/Generated`) is committed, and `linuxwasm2cs.sha256` is the
manifest of those files. What the package holds and how a host uses it (WASI,
`KernelBundle`, guarded memory, snapshots, the SMP kernel) is in
[docs/package.md](docs/package.md). Where the kernel's time goes in cs-linux, per C
function, and why `overrides/` replaces the functions it does:
[docs/kernel-profile.md](docs/kernel-profile.md).

## Updating

Set `UNKERNEL_RELEASE` and `UNKERNEL_SHA256` in `scripts/gen-kernel.sh` to the
unkernel release, run `kernel.yml` (on `main`, or by hand with `publish`) and
set `KERNEL_SHA256` and `KERNEL_SMP_SHA256` to the digests it publishes (or
move the `external/wasm2cs` submodule to a wasm2cs release tag,
`git -C external/wasm2cs checkout vX.Y.Z`), bump `<Version>` in
`src/LinuxWasm2Cs/LinuxWasm2Cs.csproj`, then:

```sh
git submodule update --init                          # fetch wasm2cs
scripts/verify-attestation.sh                        # check the release's build provenance (needs gh, jq)
scripts/gen-kernel.sh                                # download the kernel, verify it, and translate it
scripts/verify-generated.sh --update                 # record the generated code's digests in linuxwasm2cs.sha256
scripts/build-guard.sh                               # the guard helper per RID: Linux RIDs on Linux (linux-arm64 needs aarch64-linux-gnu-gcc), osx RIDs on macOS
for rid in linux-x64 linux-arm64; do dotnet publish src/LinuxWasm2Cs -c Release -r $rid --self-contained false -p:PublishReadyToRun=true -o .cache/r2r/$rid; done
dotnet pack src/LinuxWasm2Cs -c Release -o artifacts -p:ReadyToRunDir=$PWD/.cache/r2r # build the package
```

Commit `src/LinuxWasm2Cs/Generated` and `linuxwasm2cs.sha256` with the change
that moved the kernel or the submodule.

## Verifying

```sh
scripts/verify-attestation.sh && scripts/gen-kernel.sh && scripts/verify-generated.sh
dotnet test tests/LinuxWasm2Cs.Tests
```

- `verify-attestation.sh` — the release's kernels come from unkernel's npm
  package, whose SLSA build-provenance attestation, signed by unkernel's
  `release.yml` on a GitHub-hosted runner, is checked offline with
  `gh attestation verify --bundle`; the wasm64 kernels carry the release's
  initramfs and command line, and their attestation is signed by `kernel.yml`
  on a GitHub-hosted runner.
- `gen-kernel.sh` — the kernel modules match their pinned SHA-256.
- `verify-generated.sh` — the generated code matches `linuxwasm2cs.sha256`,
  file by file, and nothing else is there.
- `LinuxWasm2Cs.Tests` — what the package carries is in the assembly, and the
  kernel's WASI gives nothing by default.

CI runs these, checks that `gen-kernel.sh` gives the committed code byte for
byte, and packs the package on every push and pull request. Details, releases
and their attestations: [docs/package.md](docs/package.md).

## License

GPL-2.0-only (`LICENSE`), as the Linux kernel it is translated from; the
initramfs it carries (`initrd.cpio.gz`) holds software under the licenses listed
in unkernel's `THIRD-PARTY.md`. [THIRD-PARTY.md](THIRD-PARTY.md) names what the
package holds and where its complete source is, at the revisions built; the
package carries it with the license texts (`LICENSE`, `licenses/`).
