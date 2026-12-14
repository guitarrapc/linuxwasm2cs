#!/usr/bin/env bash
# Builds wasm2cs's guard helper (external/wasm2cs/src/Wasm2Cs.Runtime/native/wasm2cs_guard.c), which
# turns faults in the kernel's guarded memory into traps, for each Linux RID the package carries:
# .cache/guard/<rid>/libwasm2cs_guard.so for the JIT, and libwasm2cs_guard.a that NativeAOT links
# into the binary (buildTransitive/LinuxWasm2Cs.targets).
#
#   scripts/build-guard.sh        linux-x64 with cc, linux-arm64 with aarch64-linux-gnu-gcc
#   GUARD_RIDS="linux-x64" scripts/build-guard.sh
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
src="$root/external/wasm2cs/src/Wasm2Cs.Runtime/native/wasm2cs_guard.c"
[ -f "$src" ] || { echo "build-guard: $src is missing: run git submodule update --init" >&2; exit 1; }

for rid in ${GUARD_RIDS:-linux-x64 linux-arm64}; do
	case "$rid" in
		linux-x64) cc=${CC_LINUX_X64:-x86_64-linux-gnu-gcc}; ar=${AR_LINUX_X64:-x86_64-linux-gnu-ar} ;;
		linux-arm64) cc=${CC_LINUX_ARM64:-aarch64-linux-gnu-gcc}; ar=${AR_LINUX_ARM64:-aarch64-linux-gnu-ar} ;;
		*) echo "build-guard: unknown rid $rid" >&2; exit 1 ;;
	esac
	# The host's own compiler builds for the host.
	if ! command -v "$cc" >/dev/null && [ "$rid" = "linux-$(uname -m | sed 's/x86_64/x64/;s/aarch64/arm64/')" ]; then
		cc=cc; ar=ar
	fi
	command -v "$cc" >/dev/null || { echo "build-guard: $cc not found (for $rid)" >&2; exit 1; }
	out="$root/.cache/guard/$rid"
	mkdir -p "$out"
	"$cc" -O2 -shared -fPIC -o "$out/libwasm2cs_guard.so" "$src"
	"$cc" -O2 -fPIC -c -o "$out/wasm2cs_guard.o" "$src"
	rm -f "$out/libwasm2cs_guard.a"
	"$ar" rcs "$out/libwasm2cs_guard.a" "$out/wasm2cs_guard.o"
	rm "$out/wasm2cs_guard.o"
	echo "build-guard: $rid -> $out"
done
