#!/usr/bin/env bash
# Builds wasm2cs's guard helper (external/wasm2cs/src/Wasm2Cs.Runtime/native/wasm2cs_guard.c), which
# turns faults in the kernel's guarded memory into traps, for each RID the package carries:
# .cache/guard/<rid>/libwasm2cs_guard.so (Linux) or libwasm2cs_guard.dylib (macOS) for the JIT, and
# libwasm2cs_guard.a that NativeAOT links into the binary (buildTransitive/LinuxWasm2Cs.targets).
#
#   scripts/build-guard.sh        on Linux: linux-x64 and linux-arm64 (aarch64-linux-gnu-gcc)
#                                 on macOS: osx-arm64 and osx-x64 (Apple clang, -arch)
#   GUARD_RIDS="linux-x64" scripts/build-guard.sh
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
src="$root/external/wasm2cs/src/Wasm2Cs.Runtime/native/wasm2cs_guard.c"
[ -f "$src" ] || { echo "build-guard: $src is missing: run git submodule update --init" >&2; exit 1; }

case "$(uname -s)" in
	Darwin) default_rids="osx-arm64 osx-x64" ;;
	*) default_rids="linux-x64 linux-arm64" ;;
esac

for rid in ${GUARD_RIDS:-$default_rids}; do
	flags=()
	lib=libwasm2cs_guard.so
	case "$rid" in
		linux-x64) cc=${CC_LINUX_X64:-x86_64-linux-gnu-gcc}; ar=${AR_LINUX_X64:-x86_64-linux-gnu-ar} ;;
		linux-arm64) cc=${CC_LINUX_ARM64:-aarch64-linux-gnu-gcc}; ar=${AR_LINUX_ARM64:-aarch64-linux-gnu-ar} ;;
		# Apple clang builds both architectures; the minimum versions are those .NET 11 supports.
		osx-arm64) cc=cc; ar=ar; lib=libwasm2cs_guard.dylib; flags=(-arch arm64 -mmacosx-version-min=12.0) ;;
		osx-x64) cc=cc; ar=ar; lib=libwasm2cs_guard.dylib; flags=(-arch x86_64 -mmacosx-version-min=12.0) ;;
		*) echo "build-guard: unknown rid $rid" >&2; exit 1 ;;
	esac
	# The host's own compiler builds for the host.
	if ! command -v "$cc" >/dev/null && [ "$rid" = "linux-$(uname -m | sed 's/x86_64/x64/;s/aarch64/arm64/')" ]; then
		cc=cc; ar=ar
	fi
	command -v "$cc" >/dev/null || { echo "build-guard: $cc not found (for $rid)" >&2; exit 1; }
	out="$root/.cache/guard/$rid"
	mkdir -p "$out"
	"$cc" "${flags[@]}" -O2 -shared -fPIC -o "$out/$lib" "$src"
	"$cc" "${flags[@]}" -O2 -fPIC -c -o "$out/wasm2cs_guard.o" "$src"
	rm -f "$out/libwasm2cs_guard.a"
	"$ar" rcs "$out/libwasm2cs_guard.a" "$out/wasm2cs_guard.o"
	rm "$out/wasm2cs_guard.o"
	echo "build-guard: $rid -> $out"
done
