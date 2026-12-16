#!/usr/bin/env bash
# Checks the provenance of the unkernel release gen-kernel.sh translates: that its two kernels
# (UNKERNEL_ASSET, UNKERNEL_SMP_ASSET) were built by unkernel's own release workflow on a
# GitHub-hosted runner.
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
# Needs curl, jq, gh, python3 and tar. The release and digests are gen-kernel.sh's, or the same
# environment variables.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
# gen-kernel.sh's UNKERNEL_* defaults (lines VAR=${VAR:-value}), unless the environment sets them.
eval "$(grep -E '^UNKERNEL_[A-Z0-9_]+=\$\{UNKERNEL_[A-Z0-9_]+:-[^}]*\}$' "$root/scripts/gen-kernel.sh")"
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
