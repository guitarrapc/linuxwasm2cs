# Third-party notices

## unkernel and the Linux kernel

`scripts/gen-kernel.sh` translates the Linux kernel module (`unkernel-up.wasm`) of an
[unkernel](https://github.com/pithings/unkernel) release, pinned by its SHA-256. The kernel is
GPL-2.0-only; the base initramfs the module carries (`initrd.cpio`) holds software under the
licenses listed in unkernel's `THIRD-PARTY.md`, with its notices in `/usr/share/licenses/unkernel`
in the guest.

## wasm2cs

The package ships `Wasm2Cs.Runtime`, built from the wasm2cs commit the `external/wasm2cs`
submodule points at.
