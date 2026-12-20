#!/usr/bin/env bash
# Checks the provenance of the kernels gen-kernel.sh translates: that the two kernels of the
# unkernel release (UNKERNEL_ASSET, UNKERNEL_SMP_ASSET) were built by unkernel's own release
# workflow on a GitHub-hosted runner (steps 1-3), and that the wasm64 kernels built from that
# release's source (KERNEL_ASSET, KERNEL_SMP_ASSET of KERNEL_TAG) were built by this repository's
# kernel.yml on a GitHub-hosted runner and carry the release's unkernel.* sections (step 4).
#
# unkernel's release.yml signs a SLSA build-provenance attestation (npm trusted publishing with
# --provenance, Sigstore) of its npm package unkernel.tgz, which it also attaches to the GitHub
# release; it attests no other asset. So the chain is:
#   1. the npm package's attestation bundle is fetched once, anonymously, from the npm registry,
#      and unkernel.tgz (from the GitHub release) is verified against it offline with
#      `gh attestation verify --bundle` (its sha512 is the attestation's subject; the signer is
#      UNKERNEL_REPO's .github/workflows/release.yml; no self-hosted runner). No GitHub token.
#   2. the attestation names this release's npm version (pkg:npm/unkernel@<version>) and a source
#      commit that starts with the release tag's commit suffix, and the package's package.json has
#      that version.
#   3. scripts/kernel-split.py checks that the kernels are the ones the attested bundle
#      (dist/unkernel.wasm in the package) makes, byte for byte (the UP kernel) and by the hashes in
#      its SMP patch's header (the SMP kernel), and the kernels have gen-kernel.sh's pinned digests.
#   4. the wasm64 kernels are verified with `gh attestation verify` against KERNEL_REPO's
#      attestations (signer .github/workflows/kernel.yml; online, so with a GitHub token while the
#      repository is private), have gen-kernel.sh's pinned digests, and their unkernel.* sections
#      (initramfs, command line, data disk template) are the release kernels', byte for byte.
# Needs curl, jq, gh, python3 and tar. The release and digests are gen-kernel.sh's, or the same
# environment variables.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
# gen-kernel.sh's UNKERNEL_* defaults (lines VAR=${VAR:-value}), unless the environment sets them.
eval "$(grep -E '^(UN)?KERNEL_[A-Z0-9_]+=\$\{(UN)?KERNEL_[A-Z0-9_]+:-.*\}$' "$root/scripts/gen-kernel.sh")"
UNKERNEL_WORKFLOW=${UNKERNEL_WORKFLOW:-$UNKERNEL_REPO/.github/workflows/release.yml}
UNKERNEL_NPM=${UNKERNEL_NPM:-unkernel}

version=${UNKERNEL_RELEASE#v}
commit=${UNKERNEL_RELEASE##*-}
dir="$root/.cache/$UNKERNEL_RELEASE"
mkdir -p "$dir"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

digest() { (command -v sha256sum >/dev/null && sha256sum "$1" || shasum -a 256 "$1") | cut -d' ' -f1; }
fetch() {
	local file="$dir/$1"
	if [ ! -f "$file" ]; then
		curl -fsSL --proto '=https' --tlsv1.2 -o "$file.download" \
			"https://github.com/$UNKERNEL_REPO/releases/download/$UNKERNEL_RELEASE/$1"
		mv "$file.download" "$file"
	fi
}
fetch unkernel.tgz
fetch "$UNKERNEL_ASSET"
fetch "$UNKERNEL_SMP_ASSET"

echo "==> fetching the attestation of $UNKERNEL_NPM@$version from the npm registry"
curl -fsSL --proto '=https' --tlsv1.2 \
	"https://registry.npmjs.org/-/npm/v1/attestations/$UNKERNEL_NPM@$version" |
	jq -c '.attestations[] | select(.predicateType == "https://slsa.dev/provenance/v1") | .bundle' > "$tmp/bundle.jsonl"
[ -s "$tmp/bundle.jsonl" ] || { echo "verify-attestation: $UNKERNEL_NPM@$version has no SLSA provenance" >&2; exit 1; }

echo "==> verifying unkernel.tgz against it (signer $UNKERNEL_WORKFLOW)"
GH_TOKEN='' GITHUB_TOKEN='' gh attestation verify "$dir/unkernel.tgz" \
	-R "$UNKERNEL_REPO" \
	--bundle "$tmp/bundle.jsonl" \
	--digest-alg sha512 \
	--signer-workflow "$UNKERNEL_WORKFLOW" \
	--deny-self-hosted-runners \
	--format json > "$tmp/verified.json"

# The verified statement: its subject must be this release's npm version, built from its commit.
subject=$(jq -r '.[0].verificationResult.statement.subject[0].name' "$tmp/verified.json")
source=$(jq -r '.[0].verificationResult.statement.predicate.buildDefinition.resolvedDependencies[0].digest.gitCommit' "$tmp/verified.json")
[ "$subject" = "pkg:npm/$UNKERNEL_NPM@$version" ] ||
	{ echo "verify-attestation: the attestation is of $subject, not pkg:npm/$UNKERNEL_NPM@$version" >&2; exit 1; }
case "$source" in
"$commit"*) ;;
*) echo "verify-attestation: the attestation's source commit $source is not $UNKERNEL_RELEASE's $commit" >&2; exit 1 ;;
esac
echo "    $subject, built from $UNKERNEL_REPO@$source"

tar -xzf "$dir/unkernel.tgz" -C "$tmp" package/package.json package/dist/unkernel.wasm
got=$(jq -r .version "$tmp/package/package.json")
[ "$got" = "$version" ] || { echo "verify-attestation: unkernel.tgz is version $got, not $version" >&2; exit 1; }

echo "==> checking the kernels against the attested bundle (dist/unkernel.wasm)"
python3 "$root/scripts/kernel-split.py" "$tmp/package/dist/unkernel.wasm" "$dir/$UNKERNEL_ASSET" "$dir/$UNKERNEL_SMP_ASSET"
for pin in "$UNKERNEL_ASSET:$UNKERNEL_SHA256" "$UNKERNEL_SMP_ASSET:$UNKERNEL_SMP_SHA256"; do
	sum=$(digest "$dir/${pin%%:*}")
	[ "$sum" = "${pin#*:}" ] || { echo "verify-attestation: ${pin%%:*} has digest $sum, gen-kernel.sh pins ${pin#*:}" >&2; exit 1; }
done
echo "==> $UNKERNEL_ASSET and $UNKERNEL_SMP_ASSET come from the attested $UNKERNEL_RELEASE build"

kdir="$root/.cache/$KERNEL_TAG"
mkdir -p "$kdir"
for asset in "$KERNEL_ASSET" "$KERNEL_SMP_ASSET"; do
	if [ ! -f "$kdir/$asset" ]; then
		if [ -n "${GH_TOKEN:-}" ]; then
			gh release download "$KERNEL_TAG" -R "$KERNEL_REPO" -p "$asset" -O "$kdir/$asset.download" --clobber
		else
			curl -fsSL --proto '=https' --tlsv1.2 -o "$kdir/$asset.download" \
				"https://github.com/$KERNEL_REPO/releases/download/$KERNEL_TAG/$asset"
		fi
		mv "$kdir/$asset.download" "$kdir/$asset"
	fi
done
echo "==> verifying the wasm64 kernels of $KERNEL_TAG (signer $KERNEL_REPO/.github/workflows/kernel.yml)"
for asset in "$KERNEL_ASSET" "$KERNEL_SMP_ASSET"; do
	gh attestation verify "$kdir/$asset" -R "$KERNEL_REPO" \
		--signer-workflow "$KERNEL_REPO/.github/workflows/kernel.yml" \
		--deny-self-hosted-runners >/dev/null
	echo "    $asset"
done
for pin in "$KERNEL_ASSET:$KERNEL_SHA256" "$KERNEL_SMP_ASSET:$KERNEL_SMP_SHA256"; do
	sum=$(digest "$kdir/${pin%%:*}")
	[ "$sum" = "${pin#*:}" ] || { echo "verify-attestation: ${pin%%:*} has digest $sum, gen-kernel.sh pins ${pin#*:}" >&2; exit 1; }
done
python3 "$root/scripts/graft-kernel.py" --check "$kdir/$KERNEL_ASSET" "$dir/$UNKERNEL_ASSET"
python3 "$root/scripts/graft-kernel.py" --check "$kdir/$KERNEL_SMP_ASSET" "$dir/$UNKERNEL_SMP_ASSET"
echo "==> $KERNEL_ASSET and $KERNEL_SMP_ASSET come from the attested kernel.yml build of $UNKERNEL_RELEASE's source"
