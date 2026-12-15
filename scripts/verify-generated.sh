#!/usr/bin/env bash
# Checks the C# that scripts/gen-kernel.sh generated (src/LinuxWasm2Cs/Generated) against the
# manifest linuxwasm2cs.sha256: every file in it has its digest, and no file is outside it.
# The translation is deterministic, so the manifest names the output of the pinned kernel and
# the wasm2cs submodule commit. --update rewrites the manifest from the generated files (after
# moving either).
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
gen="$root/src/LinuxWasm2Cs/Generated"
manifest="$root/linuxwasm2cs.sha256"

if [ ! -d "$gen" ]; then
	echo "verify-generated: $gen is missing: run scripts/gen-kernel.sh" >&2
	exit 1
fi
sha256() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
listed() { (cd "$gen" && find . -type f | sed 's|^\./||' | LC_ALL=C sort); }

if [ "${1:-}" = "--update" ]; then
	(cd "$gen" && listed | while IFS= read -r f; do sha256 "$f"; done) > "$manifest"
	echo "verify-generated: wrote $(wc -l < "$manifest" | tr -d ' ') digests to linuxwasm2cs.sha256"
	exit 0
fi

# Every file of the manifest is there, with its digest.
if ! (cd "$gen" && sha256 -c --quiet "$manifest"); then
	echo "verify-generated: the generated code differs from linuxwasm2cs.sha256" >&2
	exit 1
fi
# No file outside the manifest.
extra=$(comm -13 <(awk '{ sub(/^[^ ]+  \*?/, ""); print }' "$manifest" | LC_ALL=C sort) <(listed))
if [ -n "$extra" ]; then
	echo "verify-generated: files outside linuxwasm2cs.sha256:" >&2
	echo "$extra" >&2
	exit 1
fi
echo "verify-generated: $(wc -l < "$manifest" | tr -d ' ') files match linuxwasm2cs.sha256"
