#!/usr/bin/env bash
# Checks that the external/wasm2cs submodule points at a wasm2cs release: a v* tag of
# guitarrapc/wasm2cs (wasm2cs docs/releasing.md). Prints the tag. Needs only git.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
sha=$(git -C "$root" ls-tree HEAD external/wasm2cs | awk '{print $3}')
url=$(git -C "$root" config -f .gitmodules submodule.external/wasm2cs.url)
[ -n "$sha" ] || { echo "check-wasm2cs-tag: no external/wasm2cs submodule in HEAD" >&2; exit 1; }

# A lightweight tag lists the commit; an annotated one lists it on its ^{} line.
tags=$(git ls-remote --tags "$url" 'v*' | awk -v sha="$sha" '$1 == sha { sub("^refs/tags/", "", $2); sub("\\^\\{\\}$", "", $2); print $2 }' | sort -u -V)
if [ -z "$tags" ]; then
	echo "check-wasm2cs-tag: external/wasm2cs is at $sha, which is not a wasm2cs v* tag." >&2
	echo "Move it to a release: git -C external/wasm2cs fetch --tags origin && git -C external/wasm2cs checkout vX.Y.Z" >&2
	exit 1
fi
echo "check-wasm2cs-tag: external/wasm2cs is at $(echo "$tags" | tail -n 1) ($sha)"
