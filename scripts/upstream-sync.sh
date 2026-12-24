#!/usr/bin/env bash
# Detects new commits in the upstream projects listed in docs/comparison/upstream.json
# and opens (or updates) one issue per upstream, labelled "upstream-sync", that lists
# what changed. The issue asks for a record of what upstream added and how this
# repository differs, never for a port: the maintainer decides what to implement.
#
# An upstream with "release_pin" is followed by its releases instead: the release in use
# is the one that file pins (UNKERNEL_RELEASE in scripts/gen-kernel.sh for unkernel),
# and a newer release (a tag v<ver>-<yymmdd>-<sha> whose kernel module is downloadable)
# opens an issue that records it; moving is the maintainer's decision.
#
# Usage: scripts/upstream-sync.sh [--dry-run]
# Needs: gh (GH_TOKEN or GITHUB_TOKEN with issues: write), jq.
# Env:   GITHUB_REPOSITORY (owner/name of this repository; defaults to the origin remote)
set -euo pipefail

dry_run=0
[[ "${1:-}" == "--dry-run" ]] && dry_run=1

root="$(cd "$(dirname "$0")/.." && pwd)"
config="$root/docs/comparison/upstream.json"
label="upstream-sync"
max_commits=100
max_files=60

if [[ -z "${GITHUB_REPOSITORY:-}" ]]; then
  GITHUB_REPOSITORY="$(git -C "$root" remote get-url origin | sed -E 's#(\.git)?$##; s#^.*github\.com[:/]##')"
fi
repo="$GITHUB_REPOSITORY"

ensure_label() {
  [[ $dry_run == 1 ]] && return
  gh api "repos/$repo/labels/$label" --silent 2>/dev/null ||
    gh api "repos/$repo/labels" -f name="$label" -f color="1d76db" \
      -f description="New upstream changes to record" --silent
}

# Writes the issue body for one upstream to stdout.
render_body() {
  local up="$1" branch="$2" base="$3" head="$4" cmp="$5" tags="$6"
  local ahead files_total
  ahead="$(jq '.ahead_by' <<<"$cmp")"
  files_total="$(jq '.files | length' <<<"$cmp")"

  cat <<MD
<!-- upstream-sync: $up -->
<!-- upstream-sync-head: $head -->
\`$up\` (\`$branch\`) has **$ahead new commit(s)** since the commit recorded in [\`docs/comparison/upstream.json\`](https://github.com/$repo/blob/main/docs/comparison/upstream.json).

| | Commit |
| --- | --- |
| Recorded | [\`${base:0:7}\`](https://github.com/$up/commit/$base) |
| Upstream now | [\`${head:0:7}\`](https://github.com/$up/commit/$head) |
| Diff | [\`${base:0:7}...${head:0:7}\`](https://github.com/$up/compare/$base...$head) |

MD

  if [[ -n "$tags" ]]; then
    echo "### New tags"
    echo
    echo "$tags"
    echo
  fi

  echo "### Commits"
  echo
  echo "| Commit | Date | Subject |"
  echo "| --- | --- | --- |"
  # Upstream PR numbers are shown as code so that this issue does not
  # cross-reference (and notify) the upstream repository.
  jq -r --arg up "$up" --argjson n "$max_commits" '
    .commits | reverse | .[:$n][] |
    "| [`\(.sha[0:7])`](https://github.com/\($up)/commit/\(.sha)) | \(.commit.committer.date[0:10]) | " +
    ((.commit.message | split("\n")[0]
      | gsub("\\|"; "\\|")
      | gsub("@"; "@​")
      | gsub("\\(#(?<n>[0-9]+)\\)"; "(`#\(.n)`)")
      | gsub("(?<!`)#(?<n>[0-9]+)"; "`#\(.n)`")) ) + " |"' <<<"$cmp"
  if (( ahead > max_commits )); then
    echo
    echo "Only the newest $max_commits are listed; see the diff link for the rest."
  fi
  echo

  echo "### Files changed ($files_total)"
  echo
  echo "By top-level directory (additions / deletions):"
  echo
  echo "| Path | Files | + | - |"
  echo "| --- | ---: | ---: | ---: |"
  jq -r '
    .files | group_by(.filename | if test("/") then split("/")[0] + "/" else . end)[] |
    "| `\(.[0].filename | if test("/") then split("/")[0] + "/" else . end)` | \(length) | \(map(.additions) | add) | \(map(.deletions) | add) |"' <<<"$cmp"
  echo
  echo "<details><summary>Files</summary>"
  echo
  jq -r --argjson n "$max_files" '.files | sort_by(-(.changes))[:$n][] | "- `\(.filename)` (\(.status), +\(.additions) -\(.deletions))"' <<<"$cmp"
  if (( files_total > max_files )); then
    echo "- ... and $((files_total - max_files)) more"
  fi
  echo
  echo "</details>"
  echo

  local hints
  hints="$(jq -r '
    [.files[].filename] as $f |
    [ (if any($f[]; test("^README\\.md$")) then "- Upstream `README.md` changed: note features it newly names." else empty end),
      (if any($f[]; test("^docs/")) then "- Upstream `docs/` changed: note what they newly describe." else empty end),
      (if any($f[]; test("^\\.github/")) then "- Upstream CI or release workflows changed: note a difference that matters." else empty end),
      (if any($f[]; test("_test\\.go$")) then "- Upstream tests changed: they may describe behavior that differs from ours." else empty end)
    ] | .[]' <<<"$cmp")"
  if [[ -n "$hints" ]]; then
    echo "### Hints"
    echo
    echo "$hints"
    echo
  fi

  cat <<MD
### How to close this issue

This issue asks for a record, not for an implementation. Upstream changes are not ported on our own: the maintainer decides which ones to implement and how.

1. Read each commit and note what it adds and how this repository differs today: something we lack, something we do differently, or nothing that concerns us.
2. Hand that list to the maintainer to decide from.
3. In one pull request without code changes, bring the rows it affects in \`docs/comparison/\` up to date (English, facts only), move \`commit\` for \`$up\` in \`docs/comparison/upstream.json\` to the upstream commit that was reviewed, update "Versions compared" in \`docs/comparison/README.md\`, and write \`Closes #<this issue>\` in its description.

If upstream moves again before this is closed, this issue is updated in place.
This issue is opened and updated by \`.github/workflows/upstream-sync.yml\`.
MD
}

# The newest release tag of $1 that carries the asset $2 (tags v<ver>-<yymmdd>-<sha>, by date).
newest_release() {
  local up="$1" asset="$2" tag
  for tag in $(git ls-remote --tags --refs "https://github.com/$up.git" |
    sed -nE 's#^[0-9a-f]+\trefs/tags/(v[0-9.]+-([0-9]{6})-[0-9a-f]+)$#\2 \1#p' | sort -r | cut -d' ' -f2); do
    if curl -fsIL -o /dev/null "https://github.com/$up/releases/download/$tag/$asset"; then
      echo "$tag"
      return
    fi
  done
}

# Writes the issue body for a new release of an upstream followed by its releases.
render_release_body() {
  local up="$1" base="$2" head="$3" cmp="$4" pin="$5"
  local ahead
  ahead="$(jq -r '.ahead_by' <<<"$cmp")"
  cat <<MD
<!-- upstream-sync: $up -->
<!-- upstream-sync-head: $head -->
\`$up\` has a **new release, [\`$head\`](https://github.com/$up/releases/tag/$head)**; this repository translates [\`$base\`](https://github.com/$up/releases/tag/$base) (pinned in [\`$pin\`](https://github.com/$repo/blob/main/$pin)). $ahead commit(s) between them: [\`$base...$head\`](https://github.com/$up/compare/$base...$head).

MD
  local hints
  hints="$(jq -r '
    [.files[].filename] as $f |
    [ (if any($f[]; test("^kernel/")) then "- `kernel/` changed: kernel config or patches; the translated kernel changes." else empty end),
      (if any($f[]; test("^src/")) then "- `src/` changed: kwemu, the guest CPU in the kernel (`kw_run`). New instructions or CPU features matter to cs-linux'"'"'s block JIT." else empty end),
      (if any($f[]; test("^include/|^build\\.zig$")) then "- `include/` or `build.zig` changed: check the kernel'"'"'s imports and exports (the host contract)." else empty end),
      (if any($f[]; test("^guest/")) then "- `guest/` changed: the base initramfs or the distro images may differ." else empty end),
      (if any($f[]; test("^\\.agents/kernel/smp\\.md$")) then "- The SMP host contract (`.agents/kernel/smp.md`) changed." else empty end)
    ] | .[]' <<<"$cmp")"
  if [[ -n "$hints" ]]; then
    echo "### What changed for us"
    echo
    echo "$hints"
    echo
  fi
  echo "### Commits"
  echo
  echo "| Commit | Date | Subject |"
  echo "| --- | --- | --- |"
  jq -r --arg up "$up" --argjson n "$max_commits" '
    .commits | reverse | .[:$n][] |
    "| [`\(.sha[0:7])`](https://github.com/\($up)/commit/\(.sha)) | \(.commit.committer.date[0:10]) | " +
    ((.commit.message | split("\n")[0]
      | gsub("\\|"; "\\|")
      | gsub("@"; "@​")
      | gsub("\\(#(?<n>[0-9]+)\\)"; "(`#\(.n)`)")
      | gsub("(?<!`)#(?<n>[0-9]+)"; "`#\(.n)`")) ) + " |"' <<<"$cmp"
  echo
  cat <<MD
### If the maintainer decides to move

Nothing is moved on our own: the maintainer decides whether and when. Until then this issue stays open as the record. Then:

1. In \`$pin\`, set \`UNKERNEL_RELEASE\` to \`$head\` and \`UNKERNEL_SHA256\` / \`UNKERNEL_SMP_SHA256\` to the new modules' digests.
2. Compare the modules' imports and exports with the old ones (\`wasm-objdump -x\`); memory pages are generated into \`KernelBundle.ImagePages\`.
3. Find the SMP kernel's inlined \`kw_run\` in \`user_mode_loop\` again and update \`--start\`/\`--end\`/\`--result\` of \`outline-call.py\` (the stretch begins after \`global.set kw_irq_flags\` = 1 and ends before the epilogue that restores \`__stack_pointer\` by 80; its liveness check must pass).
4. Run \`scripts/gen-kernel.sh\` and \`scripts/verify-generated.sh --update\`, run the tests, bump the version, and write \`Closes #<this issue>\` in the pull request. After the release, move cs-linux to it (its distro images come from the same unkernel release).

If a newer release comes before this is closed, this issue is updated in place.
This issue is opened and updated by \`.github/workflows/upstream-sync.yml\`.
MD
}

# The release a file pins: the default of UNKERNEL_RELEASE in it.
pinned_release() {
  sed -nE 's/^UNKERNEL_RELEASE=\$\{UNKERNEL_RELEASE:-([^}]+)\}$/\1/p' "$root/$1"
}

# Opens or updates the issue of upstream $1 (marker head $2) with title $3 and body $4.
publish_issue() {
  local up="$1" head="$2" title="$3" body="$4" marker existing number issue_head url
  marker="<!-- upstream-sync: $up -->"
  # Open issues are listed without the labels filter, which was seen to leave out an issue
  # that has the label (cs-linux #215, opened a second time as #222); the label is checked here.
  existing="$(gh api "repos/$repo/issues?state=open&per_page=100" |
    jq -r --arg m "$marker" --arg l "$label" '[.[] | select(.pull_request | not) | select(any(.labels[]; .name == $l)) | select((.body // "") | contains($m))][0] | if . then "\(.number) \(.body | capture("upstream-sync-head: (?<h>[0-9A-Za-z._-]+)").h // "")" else "" end')"
  number="${existing%% *}"
  issue_head="${existing#* }"
  if [[ -n "$number" && "$issue_head" == "$head" ]]; then
    echo "  issue #$number already lists $head"
    return
  fi
  if (( ${#body} > 60000 )); then
    body="${body:0:60000}"$'\n\n(truncated)'
  fi
  if [[ $dry_run == 1 ]]; then
    echo "  [dry run] would ${number:+update #$number}${number:-open an issue}: $title"
    echo "----- body -----"
    echo "$body"
    echo "----------------"
  elif [[ -n "$number" ]]; then
    gh api -X PATCH "repos/$repo/issues/$number" -f title="$title" -f body="$body" --silent
    echo "  updated #$number"
  else
    url="$(gh api "repos/$repo/issues" -f title="$title" -f body="$body" -f "labels[]=$label" --jq .html_url)"
    echo "  opened $url"
  fi
}

ensure_label
count="$(jq '.upstreams | length' "$config")"
for ((i = 0; i < count; i++)); do
  up="$(jq -r ".upstreams[$i].repository" "$config")"
  pin="$(jq -r ".upstreams[$i].release_pin // empty" "$config")"
  if [[ -n "$pin" ]]; then
    asset="$(jq -r ".upstreams[$i].release_asset // empty" "$config")"
    base="$(pinned_release "$pin")"
    [[ -n "$base" ]] || { echo "$up: no release pinned in $pin" >&2; exit 1; }
    head="$(newest_release "$up" "$asset")"
    echo "$up releases: pinned $base, newest ${head:-(none)}"
    if [[ -z "$head" || "$head" == "$base" ]] || [[ "$(printf '%s\n%s\n' "$base" "$head" | sort -t- -k2 | tail -1)" == "$base" ]]; then
      echo "  up to date"
      continue
    fi
    if ! cmp="$(gh api "repos/$up/compare/$base...$head")"; then
      echo "  compare failed" >&2
      cmp='{"ahead_by":"?","commits":[],"files":[]}'
    fi
    publish_issue "$up" "$head" "Move the kernel to $up $head (from $base)" "$(render_release_body "$up" "$base" "$head" "$cmp" "$pin")"
    continue
  fi
  base="$(jq -r ".upstreams[$i].commit" "$config")"
  branch="$(jq -r ".upstreams[$i].branch // empty" "$config")"
  [[ -z "$branch" ]] && branch="$(gh api "repos/$up" --jq .default_branch)"

  head="$(gh api "repos/$up/commits/$branch" --jq .sha)"
  echo "$up@$branch: recorded ${base:0:7}, upstream ${head:0:7}"

  marker="<!-- upstream-sync: $up -->"
  # Open issues are listed without the labels filter, which was seen to leave out an issue
  # that has the label (cs-linux #215, opened a second time as #222); the label is checked here.
  existing="$(gh api "repos/$repo/issues?state=open&per_page=100" |
    jq -r --arg m "$marker" --arg l "$label" '[.[] | select(.pull_request | not) | select(any(.labels[]; .name == $l)) | select((.body // "") | contains($m))][0] | if . then "\(.number) \(.body | capture("upstream-sync-head: (?<h>[0-9a-f]+)").h // "")" else "" end')"
  number="${existing%% *}"
  issue_head="${existing#* }"

  if [[ "$head" == "$base" ]]; then
    echo "  up to date"
    continue
  fi
  if [[ -n "$number" && "$issue_head" == "$head" ]]; then
    echo "  issue #$number already lists ${head:0:7}"
    continue
  fi

  if ! cmp="$(gh api "repos/$up/compare/$base...$head")"; then
    echo "  compare failed (was the recorded commit rewritten upstream, or is the diff too large?)" >&2
    cmp='{"ahead_by":"?","commits":[],"files":[]}'
    # A diff too large to compare (a vendored bundle, goccy/linuxwasm2go eac3c37) still has its
    # commits: list them from head back to the recorded one, without files.
    if log="$(gh api "repos/$up/commits?sha=$head&per_page=100")" &&
       listed="$(jq -c --arg b "$base" 'map(.sha) | index($b) as $i | if $i then {ahead_by: $i, commits: (.[:$i] | reverse | map({sha: .})), files: []} else empty end' <<<"$log")" &&
       [[ -n "$listed" ]]; then
      cmp="$(jq -c --argjson log "$log" '.commits |= map(.sha as $s | ($log[] | select(.sha == $s)))' <<<"$listed")"
    fi
  fi
  ahead="$(jq -r '.ahead_by' <<<"$cmp")"
  status="$(jq -r '.status // "ahead"' <<<"$cmp")"
  if [[ "$status" == "behind" || "$status" == "identical" ]]; then
    echo "  recorded commit is not behind upstream ($status)"
    continue
  fi

  shas="$(jq -c '[.commits[].sha]' <<<"$cmp")"
  tags="$(gh api "repos/$up/tags?per_page=100" |
    jq -r --argjson s "$shas" --arg up "$up" '.[] | select(.commit.sha as $c | $s | index($c)) | "- [`\(.name)`](https://github.com/\($up)/releases/tag/\(.name))"')"

  title="Record changes in $up: $ahead new commit(s) (${base:0:7}..${head:0:7})"
  body="$(render_body "$up" "$branch" "$base" "$head" "$cmp" "$tags")"
  if (( ${#body} > 60000 )); then
    body="${body:0:60000}"$'\n\n(truncated)'
  fi

  if [[ $dry_run == 1 ]]; then
    echo "  [dry run] would ${number:+update #$number}${number:-open an issue}: $title"
    echo "----- body -----"
    echo "$body"
    echo "----------------"
  elif [[ -n "$number" ]]; then
    gh api -X PATCH "repos/$repo/issues/$number" -f title="$title" -f body="$body" --silent
    echo "  updated #$number"
  else
    url="$(gh api "repos/$repo/issues" -f title="$title" -f body="$body" -f "labels[]=$label" --jq .html_url)"
    echo "  opened $url"
  fi
done
