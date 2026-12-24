# Third-party software

What the `LinuxWasm2Cs` package carries, under which license, and where
its source is. The package is licensed GPL-2.0-only as a whole
([LICENSE](LICENSE)), as the Linux kernel it is translated from.

## The kernel and its initramfs

The package is the Linux kernel and initramfs that
[unkernel](https://github.com/pithings/unkernel) builds for WebAssembly,
translated into C# by [wasm2cs](https://github.com/guitarrapc/wasm2cs).
unkernel's own notices for what it carries are
[licenses/unkernel/THIRD-PARTY.md](licenses/unkernel/THIRD-PARTY.md).

It holds two kernels, the uniprocessor one (`Kernel`) and the SMP one
(`KernelSmp`), of the same build, and the initramfs they share:

- **Linux** v7.3.8 with unkernel's patches and its `arch/wasm`, and
  unkernel's own code of the kernel, its emulator of the guest's CPU
  (kwemu) included (GPL-2.0).
- **BusyBox** 1.37.0, Alpine Linux's `busybox-static-1.37.0-r32` package,
  in the initramfs (GPL-2.0), linked statically with Alpine's **musl**.
- **unkernel's own programs** of the initramfs, its `kw` layer (`kwbox`,
  `kw-overlay`, `/usr/lib/kw/`, `libvulkan_kw.so`, `kw_drv_video.so` and
  their scripts), GPL-2.0-or-later; the initramfs carries their notice
  (`/usr/share/licenses/unkernel` of its layer). `kwbox` is built with
  Zig 0.16.0 and linked statically with its C library: **musl** 1.2.5
  and **Zig**'s own libc and compiler_rt, which stand in for part of
  musl.
- **musl** is MIT licensed
  ([licenses/musl/COPYRIGHT](licenses/musl/COPYRIGHT), musl 1.2.5's; the
  later releases' differ in a contributor's name), and so is **Zig**
  ([licenses/zig/LICENSE](licenses/zig/LICENSE), Zig 0.16.0's).

Its complete source, at the revisions built:

- unkernel's release
  [v0.3.0-261211-8c60aa6](https://github.com/pithings/unkernel/releases/tag/v0.3.0-261211-8c60aa6)
  (commit
  [8c60aa6](https://github.com/pithings/unkernel/tree/8c60aa603a3e57e385b2abc7217702faf9a6cf81)),
  whose source `.github/workflows/kernel.yml` builds the kernels translated
  (`vmlinux`, wasm64, UP and SMP; this repository's prerelease
  `kernel-0.3.0-261211-8c60aa6-wasm64-3`: `unkernel-up-wasm64.wasm`, SHA-256
  `e2ad7714c558ce9d6f656ac8c345539dec4f84679de5941d7380da6a023954d3`, and
  `unkernel-smp-wasm64.wasm`, SHA-256
  `d30afe1e12fd402fc570fd53ab3afd705fca64ef600e6b5f2df4f41f70afc361`), with
  the initramfs and command line of its assets `unkernel-up.wasm` (SHA-256
  `00c447f7a6ff672b773d002b7e917982f436cf188a5a858f680d78798e084b69`) and
  `unkernel-smp.wasm` (SHA-256
  `39989e29104ca630eeeecc370f903150cbed52e8d14d886deb19db63293f3c49`). Its tree has the kernel's patches
  (`kernel/patches/linux`), unkernel's own code, and how the kernel and
  its initramfs are built (`kernel/build.sh`, `guest/base/pins.sh`).
- This repository's changes to that source, GPL-2.0 as what they change:
  `kernel/patches/linux` and `kernel/patches/kwemu` (both kernels) and
  `kernel/android.config` (the SMP kernel's options), applied by
  `scripts/patch-unkernel.sh`.
- Linux at the stable commit
  [5c986616994475d0e5f56f22dfddd2fadcd2c07b](https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/commit/?id=5c986616994475d0e5f56f22dfddd2fadcd2c07b)
  (v7.3.8), from kernel.org, which unkernel's build patches.
- BusyBox 1.37.0: <https://busybox.net>, and Alpine's aports at
  [b52cea3a](https://gitlab.alpinelinux.org/alpine/aports/-/tree/b52cea3aa8201f39769a614bd1a3d422eafc8a1c/main/busybox),
  the package's build of `1.37.0-r32`.
- The translation: this repository, `scripts/gen-kernel.sh` with
  `overrides/` (C# bodies for a few of the kernel's runtime helpers) and
  wasm2cs at the commit of `external/wasm2cs`.

## wasm2cs

`Wasm2Cs.Runtime.dll` and `Wasm2Cs.Wasi.dll`, which the package carries,
are [wasm2cs](https://github.com/guitarrapc/wasm2cs)'s runtime, MIT
licensed (Copyright (c) 2026 Ikiru Yoshizaki), as is the guard helper
(`libwasm2cs_guard`).
