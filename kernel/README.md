# kernel/

Patches that linuxwasm2cs carries on top of unkernel's Linux patch series
(`kernel/patches/linux/series` in [pithings/unkernel](https://github.com/pithings/unkernel)), and that
the [kernel workflow](../.github/workflows/kernel.yml) applies when it builds the kernels from the
commit of the release `scripts/gen-kernel.sh` pins.

| Patch | Why |
| --- | --- |
| `wasm-free-page-reporting-through-virtio_balloon.patch` | `CONFIG_VIRTIO_BALLOON=y` (selects `CONFIG_PAGE_REPORTING`): the guest reports blocks of free pages to a host that offers a virtio balloon with `VIRTIO_BALLOON_F_REPORTING`, and the host gives their memory back to its operating system while the guest runs. A host without a balloon (unkernel's JavaScript host) sees no change. The same change as mayuki/Rulidot's kernel patch 0008; nwtgck/kakuji does the same with its own arm64 kernel. |

`series` lists the patches in the order they are appended to unkernel's series. Each one is a
`git format-patch` of the patched kernel tree (`git am` applies it).

## The kernel workflow

- `toolchain` builds unkernel's patched wasm-ld (`kernel/build.sh toolchain`, about an hour) once per
  LLVM commit and LLVM patch set, and caches it.
- `kernel` builds the UP and SMP kernels twice, as unkernel's release workflow does: `release` without
  these patches, which should give the release's kernels byte for byte (the summary says whether it
  did; apt.llvm.org's clang 22 can move between point releases), and `patched` with them.
  `scripts/graft-kernel.py` appends the release's `unkernel.*` sections (initramfs, command line, data
  disk template) to each built kernel, so the result has the release assets' shape.
- On a push (or by hand) the `patched` kernels get a build-provenance attestation and are published as
  a prerelease `kernel-<release>-p<digest>`, where the digest covers `series` and the patches.
