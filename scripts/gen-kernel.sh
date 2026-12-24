#!/usr/bin/env bash
# Downloads the wasm64 Linux kernel modules of unkernel's release UNKERNEL_RELEASE, checks their
# digests, and translates them into C# with wasm2cs into src/LinuxWasm2Cs/Generated: the UP kernel
# (class Kernel), with the initramfs and command line the module carries in its custom sections,
# and the SMP kernel of the same release (class KernelSmp: one instance per CPU on one shared
# memory). The kernels are vmlinux, memory64 and table64, as .github/workflows/kernel.yml builds
# them from the release's source and publishes them as this repository's prerelease KERNEL_TAG
# (unkernel's releases ship only copies lowered to a 32-bit memory, which cannot pass 4 GiB).
# WASM2CS_OUTLINE=16000 outlines large blocks and loops
# (faster under the JIT, e.g. `dotnet run`; slower in a published ReadyToRun build).
# overrides/cs-overrides.json gives C# bodies to runtime helpers whose wasm is slow (wasm2cs
# --cs-overrides), such as the shift-and-add __multi3.
# --no-inline-calls: inlining small functions that call out on a slow path grows the kernel's C#
# by 6% (AOT binary +2 MB) with no change in its speed.
set -euo pipefail

UNKERNEL_REPO=${UNKERNEL_REPO:-pithings/unkernel}
UNKERNEL_RELEASE=${UNKERNEL_RELEASE:-v0.3.0-261211-8c60aa6}
UNKERNEL_ASSET=${UNKERNEL_ASSET:-unkernel-up.wasm}
UNKERNEL_SHA256=${UNKERNEL_SHA256:-00c447f7a6ff672b773d002b7e917982f436cf188a5a858f680d78798e084b69}
UNKERNEL_SMP_ASSET=${UNKERNEL_SMP_ASSET:-unkernel-smp.wasm}
UNKERNEL_SMP_SHA256=${UNKERNEL_SMP_SHA256:-39989e29104ca630eeeecc370f903150cbed52e8d14d886deb19db63293f3c49}
# The wasm64 kernels kernel.yml built from UNKERNEL_RELEASE's source with this repository's kernel/
# (patches and options). KERNEL_BUILD counts the builds of one release: a change under kernel/ takes
# the next number, since a tag names one build.
KERNEL_REPO=${KERNEL_REPO:-guitarrapc/linuxwasm2cs}
KERNEL_BUILD=${KERNEL_BUILD:-3}
KERNEL_TAG=${KERNEL_TAG:-kernel-${UNKERNEL_RELEASE#v}-wasm64-${KERNEL_BUILD}}
KERNEL_ASSET=${KERNEL_ASSET:-unkernel-up-wasm64.wasm}
KERNEL_SHA256=${KERNEL_SHA256:-b829cc586b1f17a4a3afd2bba845e9119e28a16327733d1966a23212b9b39e54}
KERNEL_SMP_ASSET=${KERNEL_SMP_ASSET:-unkernel-smp-wasm64.wasm}
KERNEL_SMP_SHA256=${KERNEL_SMP_SHA256:-6b5c5e89cb4f8dab1e8ec7aa9b8afc022829301303044ba945a6ca1368515ae3}

root=$(cd "$(dirname "$0")/.." && pwd)
cache="$root/.cache"
wasm="$cache/$KERNEL_TAG/$KERNEL_ASSET"
out="$root/src/LinuxWasm2Cs/Generated"

digest() { (command -v sha256sum >/dev/null && sha256sum "$1" || shasum -a 256 "$1") | cut -d' ' -f1; }
# fetch ASSET SHA256: downloads an asset of KERNEL_TAG into the cache once and checks its digest.
# With GH_TOKEN set (CI; the repository may be private) it goes through the API.
fetch() {
	local file="$cache/$KERNEL_TAG/$1"
	if [ ! -f "$file" ]; then
		mkdir -p "$(dirname "$file")"
		if [ -n "${GH_TOKEN:-}" ]; then
			gh release download "$KERNEL_TAG" -R "$KERNEL_REPO" -p "$1" -O "$file.download" --clobber
		else
			curl -fSL --proto '=https' --tlsv1.2 -o "$file.download" \
				"https://github.com/$KERNEL_REPO/releases/download/$KERNEL_TAG/$1"
		fi
		mv "$file.download" "$file"
	fi
	local sum
	sum=$(digest "$file")
	if [ "$sum" != "$2" ]; then
		echo "gen-kernel: $file has digest $sum, expected $2" >&2
		exit 1
	fi
}
fetch "$KERNEL_ASSET" "$KERNEL_SHA256"
fetch "$KERNEL_SMP_ASSET" "$KERNEL_SMP_SHA256"
smp="$cache/$KERNEL_TAG/$KERNEL_SMP_ASSET"

wasm2cs="$root/external/wasm2cs"
if [ ! -f "$wasm2cs/src/Wasm2Cs.Cli/Wasm2Cs.Cli.csproj" ]; then
	echo "gen-kernel: wasm2cs is missing: run git submodule update --init" >&2
	exit 1
fi
# kwemu's own JIT compiles guest code to wasm modules for the host to compile (kw_host_jit_caps
# bit 0). Its two ways in from kw_run, a block that got hot (candidate, install) and a region that
# grows (install), are only taken where the host said it compiles: never under NativeAOT, which
# cannot compile code at run time (cs-linux's region JIT emits IL), and never on the SMP kernel,
# whose hosts offer no JIT. Gated, they trap; ILC drops the emitter they alone reach (~0.5 MB of
# the UP kernel's machine code), and the SMP kernel's is left out of the C# (~0.8 MB).
jit_candidate='.Lemu.jitcore.Jit(a64.jit.emit).candidate'
jit_install='.Lemu.jitcore.Jit(a64.jit.emit).install'
up_jit='System.Runtime.CompilerServices.RuntimeFeature.IsDynamicCodeSupported'
dotnet build "$wasm2cs/src/Wasm2Cs.Cli" -c Release -v quiet -nologo -o "$cache/wasm2cs" >/dev/null
rm -rf "$out"
mkdir -p "$out"
dotnet "$cache/wasm2cs/Wasm2Cs.Cli.dll" \
	-i "$wasm" -o "$out" \
	-n LinuxWasm2Cs -c Kernel \
	--no-bounds-checks --data resource-deflate --interrupt-checks --outer-loop-steps kw_run --wasi --no-inline-calls \
	--outline "${WASM2CS_OUTLINE:-0}" \
	--table-calls kw_run,kw_set_pgd,kw_flush_tlb_all,kw_flush_tlb_range \
	--gate "$jit_candidate=$up_jit" --gate "$jit_install=$up_jit" \
	--cs-overrides "$root/overrides/cs-overrides.json" \
	--custom-section unkernel.initrd="$out/initrd.cpio" \
	--custom-section unkernel.cmdline="$out/cmdline" \
	--custom-section unkernel.datadisk="$out/datadisk.kwsparse.gz"
# The package embeds the initramfs gzip-compressed (1.6 MB -> 0.9 MB); -n leaves out the name and time.
gzip -9nf "$out/initrd.cpio"
echo "$KERNEL_SHA256" > "$out/kernel.sha256"
# The SMP kernel carries the same initramfs and command line. Its build inlines kw_run into the
# kernel's user-mode loop; outline-call.py moves it back into a function of its own (and checks
# that the stretch takes only cpu and regs and gives only the event), so a host can put its own
# guest CPU in kw_run's slot as on the UP kernel.
python3 "$root/scripts/outline-call.py" "$smp" "$cache/smp-outlined.wasm" \
	--func user_mode_loop --start 0x2381c --end 0x2bc9c --params 3,0 --result 60 --name kw_run
dotnet "$cache/wasm2cs/Wasm2Cs.Cli.dll" \
	-i "$cache/smp-outlined.wasm" -o "$out" \
	-n LinuxWasm2Cs -c KernelSmp \
	--no-bounds-checks --data resource-deflate --step-budget --loop-steps-only --outer-loop-steps kw_run --no-inline-calls \
	--ordered-memory \
	--outline "${WASM2CS_OUTLINE:-0}" \
	--table-calls kw_run,kw_set_pgd,kw_flush_tlb_all,kw_flush_tlb_range \
	--gate "$jit_candidate=false" --gate "$jit_install=false" \
	--cs-overrides "$root/overrides/cs-overrides.json"
echo "$KERNEL_SMP_SHA256" > "$out/kernel-smp.sha256"
# The pages of memory each kernel image declares (the least memory a host may give it).
cat > "$out/KernelPages.cs" <<CS
// Generated by scripts/gen-kernel.sh from the kernels' memory imports.
namespace LinuxWasm2Cs;

public static partial class KernelBundle
{
    /// <summary>The 64 KiB pages of memory <see cref="Kernel"/>'s image declares: the least a host gives it.</summary>
    public const ulong ImagePages = $(python3 "$root/scripts/memory-pages.py" "$wasm");

    /// <summary>The 64 KiB pages of memory <see cref="KernelSmp"/>'s image declares: the least a host gives it.</summary>
    public const ulong SmpImagePages = $(python3 "$root/scripts/memory-pages.py" "$smp");

    /// <summary>The most 64 KiB pages the kernels' memory may have: 64 GiB (kernel.yml raises unkernel's 16).</summary>
    public const ulong MaxPages = $(python3 "$root/scripts/memory-pages.py" "$wasm" --max);

    /// <summary>Whether the kernels' memory is a memory64 (64-bit addresses): a host makes it with <c>is64: true</c>.</summary>
    public const bool Memory64 = $(python3 "$root/scripts/memory-pages.py" "$wasm" --is64);
}
CS
