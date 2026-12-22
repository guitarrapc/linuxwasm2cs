#!/usr/bin/env bash
# patch-unkernel.sh DIR: puts this repository's changes into a checkout of unkernel, before its
# build: kernel/patches/linux on Linux (after unkernel's own series), kernel/patches/kwemu on kwemu,
# and kernel/android.config as a config fragment of the SMP kernel. Android needs several CPUs to be
# usable, and the one-CPU kernel stays as small as it is. It also moves the Binaryen build.sh pins to
# 134.a: wasm-opt up to 133 deletes every atomic.fence at -O2, and with them all of the SMP kernel's
# memory barriers (pithings/unkernel a7fd3fa; needless once the pinned release has it).
set -euo pipefail

unkernel=$(cd "$1" && pwd)
kernel=$(cd "$(dirname "$0")/../kernel" && pwd)
series="$unkernel/kernel/patches/linux"

for p in "$kernel"/patches/linux/*.patch; do
	cp "$p" "$series/"
	basename "$p" >> "$series/series"
done
git -C "$unkernel" apply "$kernel"/patches/kwemu/*.patch

# The fragment comes as a patch too, since the build takes Linux's tree from the series. Dates and
# names are fixed: the same input makes the same tree.
tree=$(mktemp -d)
trap 'rm -rf "$tree"' EXIT
mkdir -p "$tree/arch/wasm/configs"
cp "$kernel/android.config" "$tree/arch/wasm/configs/"
export GIT_AUTHOR_NAME=linuxwasm2cs GIT_AUTHOR_EMAIL=linuxwasm2cs@localhost GIT_AUTHOR_DATE='2026-12-22T00:00:00Z'
export GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL GIT_COMMITTER_DATE=$GIT_AUTHOR_DATE
git -C "$tree" init -q
git -C "$tree" commit -q --allow-empty -m base
git -C "$tree" add -A
git -C "$tree" commit -q -m 'wasm: add the options Android needs'
git -C "$tree" format-patch -1 --stdout > "$series/zz-android-config.patch"
echo zz-android-config.patch >> "$series/series"

# build.sh merges the fragments of a variant just before it checks for the linker.
sed -i 's/^\t\[ -x "$toolchain\/wasm-ld" \] && .*/\t[ "$variant" != smp ] || frags+=(android.config)\n&/' "$unkernel/kernel/build.sh"
[ "$(grep -c 'frags+=(android.config)' "$unkernel/kernel/build.sh")" = 1 ] || {
	echo "patch-unkernel: kernel/build.sh has no line to add the fragment before" >&2
	exit 1
}

sed -i \
	-e 's/^BINARYEN_VERSION=133$/BINARYEN_VERSION=134.a/' \
	-e 's/^\(BINARYEN_SHA256_x86_64\)=2dc9c7813f5375db93d96ead4b78222fcc3e2677bbb832297af4797782a37489$/\1=1d36402f83ccef82f7d53ed5cc4a1f55b73b4e9e141e469397cdcdc33d46f6dd/' \
	-e 's/^\(BINARYEN_SHA256_aarch64\)=89c07ea56faf38d0fbecf36ca8ec0721756716185f265b568e133d427f299bf8$/\1=9dee1c7735f4aaff2a18bd62b6087147f49dff66e709de436ffa7560a208c4df/' \
	"$unkernel/kernel/build.sh"
binaryen=$(sed -n 's/^BINARYEN_VERSION=\([0-9]*\).*/\1/p' "$unkernel/kernel/build.sh")
[ "${binaryen:-0}" -ge 134 ] || {
	echo "patch-unkernel: kernel/build.sh pins Binaryen ${binaryen:-?}, which deletes atomic.fence; 134 or later is needed" >&2
	exit 1
}
