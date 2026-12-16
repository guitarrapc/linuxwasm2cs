#!/usr/bin/env bash
# Downloads unkernel's Linux kernel modules (WebAssembly), checks their digests, and translates
# them into C# with wasm2cs into src/LinuxWasm2Cs/Generated: the UP kernel (class Kernel), with
# the initramfs and command line the module carries in its custom sections, and the SMP kernel of
# the same release (class KernelSmp: one instance per CPU on one shared memory).
# WASM2CS_OUTLINE=16000 outlines large blocks and loops
# (faster under the JIT, e.g. `dotnet run`; slower in a published ReadyToRun build).
# overrides/cs-overrides.json gives C# bodies to runtime helpers whose wasm is slow (wasm2cs
# --cs-overrides), such as the shift-and-add __multi3.
set -euo pipefail

UNKERNEL_REPO=${UNKERNEL_REPO:-pithings/unkernel}
UNKERNEL_RELEASE=${UNKERNEL_RELEASE:-v0.3.0-261207-8a09fc1}
UNKERNEL_ASSET=${UNKERNEL_ASSET:-unkernel-up.wasm}
UNKERNEL_SHA256=${UNKERNEL_SHA256:-74d63419e054458a1a7934b220f74afa78958db161644be58e8f6fed4da418e9}
UNKERNEL_SMP_ASSET=${UNKERNEL_SMP_ASSET:-unkernel-smp.wasm}
UNKERNEL_SMP_SHA256=${UNKERNEL_SMP_SHA256:-5a7bdf1689c61ebce6d48ebcb56bc5c91b8a63f7035690cfb870ae89bb0ccd48}

root=$(cd "$(dirname "$0")/.." && pwd)
cache="$root/.cache"
wasm="$cache/$UNKERNEL_RELEASE/$UNKERNEL_ASSET"
out="$root/src/LinuxWasm2Cs/Generated"

digest() { (command -v sha256sum >/dev/null && sha256sum "$1" || shasum -a 256 "$1") | cut -d' ' -f1; }
# fetch ASSET SHA256: downloads a release asset into the cache once and checks its digest.
fetch() {
	local file="$cache/$UNKERNEL_RELEASE/$1"
	if [ ! -f "$file" ]; then
		mkdir -p "$(dirname "$file")"
		curl -fSL --proto '=https' --tlsv1.2 -o "$file.download" \
			"https://github.com/$UNKERNEL_REPO/releases/download/$UNKERNEL_RELEASE/$1"
		mv "$file.download" "$file"
	fi
	local sum
	sum=$(digest "$file")
	if [ "$sum" != "$2" ]; then
		echo "gen-kernel: $file has digest $sum, expected $2" >&2
		exit 1
	fi
}
fetch "$UNKERNEL_ASSET" "$UNKERNEL_SHA256"
fetch "$UNKERNEL_SMP_ASSET" "$UNKERNEL_SMP_SHA256"
smp="$cache/$UNKERNEL_RELEASE/$UNKERNEL_SMP_ASSET"

wasm2cs="$root/external/wasm2cs"
if [ ! -f "$wasm2cs/src/Wasm2Cs.Cli/Wasm2Cs.Cli.csproj" ]; then
	echo "gen-kernel: wasm2cs is missing: run git submodule update --init" >&2
	exit 1
fi
dotnet build "$wasm2cs/src/Wasm2Cs.Cli" -c Release -v quiet -nologo -o "$cache/wasm2cs" >/dev/null
rm -rf "$out"
mkdir -p "$out"
dotnet "$cache/wasm2cs/Wasm2Cs.Cli.dll" \
	-i "$wasm" -o "$out" \
	-n LinuxWasm2Cs -c Kernel \
	--no-bounds-checks --data resource-deflate --step-budget --outer-loop-steps kw_run --wasi \
	--outline "${WASM2CS_OUTLINE:-0}" \
	--table-calls kw_run,kw_set_pgd,kw_flush_tlb_all,kw_flush_tlb_range \
	--cs-overrides "$root/overrides/cs-overrides.json" \
	--custom-section unkernel.initrd="$out/initrd.cpio" \
	--custom-section unkernel.cmdline="$out/cmdline" \
	--custom-section unkernel.datadisk="$out/datadisk.kwsparse.gz"
# The package embeds the initramfs gzip-compressed (1.6 MB -> 0.9 MB); -n leaves out the name and time.
gzip -9nf "$out/initrd.cpio"
echo "$UNKERNEL_SHA256" > "$out/kernel.sha256"
# The SMP kernel carries the same initramfs and command line. Its build inlines kw_run into the
# kernel's user-mode loop; outline-call.py moves it back into a function of its own (and checks
# that the stretch takes only cpu and regs and gives only the event), so a host can put its own
# guest CPU in kw_run's slot as on the UP kernel.
python3 "$root/scripts/outline-call.py" "$smp" "$cache/smp-outlined.wasm" \
	--func user_mode_loop --start 0x206d0 --end 0x2909b --params 3,0 --result 61 --name kw_run
dotnet "$cache/wasm2cs/Wasm2Cs.Cli.dll" \
	-i "$cache/smp-outlined.wasm" -o "$out" \
	-n LinuxWasm2Cs -c KernelSmp \
	--no-bounds-checks --data resource-deflate --step-budget --outer-loop-steps kw_run \
	--outline "${WASM2CS_OUTLINE:-0}" \
	--table-calls kw_run,kw_set_pgd,kw_flush_tlb_all,kw_flush_tlb_range \
	--cs-overrides "$root/overrides/cs-overrides.json"
echo "$UNKERNEL_SMP_SHA256" > "$out/kernel-smp.sha256"
