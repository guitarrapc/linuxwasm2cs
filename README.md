# linuxwasm2cs

The Linux kernel that [unkernel](https://github.com/pithings/unkernel) builds
for WebAssembly, translated into C# by
[wasm2cs](https://github.com/guitarrapc/wasm2cs): the NuGet package
`LinuxWasm2Cs`, which [cs-linux](https://github.com/guitarrapc/cs-linux) runs.

The package holds one assembly of the kernel (`LinuxWasm2Cs.dll`: the class
`LinuxWasm2Cs.Kernel` and the `KernelBundle` with its initramfs, command line
and wasm digest) and the `Wasm2Cs.Runtime.dll` it was generated against, so a
consumer references `LinuxWasm2Cs` alone.

## Using

The package is published to GitHub Packages
(`https://nuget.pkg.github.com/guitarrapc/index.json`), which needs a token
with `read:packages` even to restore:

```sh
dotnet nuget add source https://nuget.pkg.github.com/guitarrapc/index.json \
  --name guitarrapc --username <github user> --password <token> --store-password-in-clear-text
dotnet add package LinuxWasm2Cs
```

## Building

```sh
git submodule update --init           # wasm2cs, at the commit the kernel is translated with
scripts/gen-kernel.sh                 # download unkernel (sha256 pinned), translate into src/LinuxWasm2Cs/Generated
dotnet test tests/LinuxWasm2Cs.Tests
dotnet pack src/LinuxWasm2Cs -c Release -o artifacts
```

`WASM2CS_OUTLINE=16000 scripts/gen-kernel.sh` outlines large blocks and loops,
which is faster under the JIT and slower in a ReadyToRun build; the package is
built without it.

## Updating

- The kernel: set `UNKERNEL_RELEASE` and `UNKERNEL_SHA256` in `scripts/gen-kernel.sh`.
- The translator: move the `external/wasm2cs` submodule to the wasm2cs commit.

Then bump `<Version>` in `src/LinuxWasm2Cs/LinuxWasm2Cs.csproj`. A snapshot of
a cs-linux machine belongs to one kernel build (`KernelBundle.KernelDigest`).

## Releasing

CI generates, tests and packs on every push and pull request, and keeps the
`.nupkg` as a workflow artifact. Pushing a tag `v<Version>` publishes it to
GitHub Packages and attaches it to a GitHub release.
The workflows and how their actions are locked are described in
[docs/github-actions.md](docs/github-actions.md).

## License

GPL-2.0-only (`LICENSE`), as the Linux kernel it is translated from; the
initramfs it carries (`initrd.cpio`) holds software under the licenses listed
in unkernel's `THIRD-PARTY.md`. See `THIRD-PARTY-NOTICES.md`.
