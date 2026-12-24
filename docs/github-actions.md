# GitHub Actions

The workflows live in `.github/workflows/`. Every action is referenced by an
exact release tag (for example `actions/checkout@v7.0.1`), and the commit each
tag resolved to is recorded in `.github/workflows/actions.lock`, GitHub's
[workflow dependency lockfile](https://docs.github.com/en/actions/concepts/security/workflow-dependency-lockfiles).
The runner executes the locked commits, so a moved or rewritten tag upstream
cannot change what runs here.

| Workflow | Runs on | Does |
|---|---|---|
| `ci.yml` | push, pull request | Verifies the unkernel release's build provenance (`scripts/verify-attestation.sh`), generates the kernel, runs the tests and packs the `.nupkg`; a `v*` tag also stages it on nuget.org (trusted publishing with OIDC and the `SYNCED_NUGET_USER` secret; a person promotes it there) and publishes a GitHub release with a SLSA build-provenance attestation of the `.nupkg` and `linuxwasm2cs.sha256`. While the repository is private, the macOS job (the osx guard helper) runs only for a `v*` tag, and other runs pack without the osx RIDs |
| `actions-lock.yml` | push to main, pull request | `gh actions-lock --verify`: fails when `actions.lock` is stale or does not match upstream |
| `upstream-sync.yml` | every 6 hours, `workflow_dispatch`; pull request changing it, `scripts/upstream-sync.sh`, `docs/comparison/upstream.json` or `scripts/gen-kernel.sh` (dry run) | `scripts/upstream-sync.sh`: compares the upstream commits recorded in `docs/comparison/upstream.json` with upstream's branch and, when upstream has moved, opens or updates one issue per upstream labelled `upstream-sync` listing the new commits, tags and changed files; for pithings/unkernel it follows releases against the one `scripts/gen-kernel.sh` pins (see [Following upstream](#following-upstream)). It uses no actions, so its `actions.lock` entry is empty; it needs only `GITHUB_TOKEN` (`issues: write`) |

## macOS while the repository is private

macOS runner minutes count ten times against a private repository's Actions
quota, so `guard-osx` runs on pushes and pull requests only when the
repository is public; a `v*` tag always runs it, so a release carries every
RID. Until then, check the osx guard helper on a Mac with
`scripts/build-guard.sh`.

## Following upstream

Each repository follows a goccy project: wasm2cs follows
[goccy/wasm2go](https://github.com/goccy/wasm2go), linuxwasm2cs follows
[goccy/linuxwasm2go](https://github.com/goccy/linuxwasm2go), and cs-linux
follows [goccy/go-linux](https://github.com/goccy/go-linux).
`docs/comparison/upstream.json` records the upstream commit the comparison
documents were last checked against. `upstream-sync.yml` checks upstream every
6 hours; when it has new commits, it opens an issue labelled `upstream-sync`
(or updates the open one in place) that lists them.

Upstream changes are not implemented on our own. The issue asks for a record:
what upstream added and how this repository differs, for the maintainer to decide
what to implement and how. The pull request that closes it changes no code: it
updates the rows in `docs/comparison/` the commits affect, `commit` in
`upstream.json` and "Versions compared" in `docs/comparison/README.md`.

The kernel source, [pithings/unkernel](https://github.com/pithings/unkernel), is
followed by its releases instead (its `upstream.json` entry has `release_pin`):
the release in use is the `UNKERNEL_RELEASE` default in `scripts/gen-kernel.sh`,
and when a newer release (tag `v<version>-<yymmdd>-<commit>` whose
`unkernel-up.wasm` is downloadable) appears, the workflow opens an issue that
records it, with the commits in between, what they touch (kernel config,
kwemu, host contract, guest) and the steps to regenerate. Whether and when to
move is the maintainer's decision; the pull request that does bumps the pin and closes it; there is nothing to edit in `upstream.json`.

To check by hand without touching issues: `scripts/upstream-sync.sh --dry-run`
(needs `gh` signed in and `jq`).

## Linting workflows

The workflows are checked with [seiton](https://github.com/guitarrapc/seiton),
configured by `.github/seiton.yaml`: each job sets its own `permissions:` and
`timeout-minutes`, `runs-on:` labels are versioned (`ubuntu-26.04`, `macos-26`; not
`-latest`), and `if:` conditions are wrapped in `${{ }}`. `uses:` refs stay
exact tags: seiton leaves the refs that `actions.lock` pins alone.

```sh
seiton --include-actions        # lint
seiton --fix --include-actions  # apply the safe fixes
```

A `# seiton: disable-step <rule>` comment marks an intentional exception, with
the reason above it.

## Updating an action

Dependabot (`.github/dependabot.yml`) opens a weekly pull request for new
action releases and regenerates the matching `actions.lock` entries in it.

To change a `uses:` by hand, or after adding a workflow:

```sh
gh extension install github/gh-actions-lock   # once
gh actions-lock                               # pin and rewrite actions.lock
gh actions-lock --verify                      # the same check CI runs
git add .github/workflows/
```

`actions.lock` is machine-generated; do not edit it by hand. Commit it together
with the workflow change. `gh actions-lock --verify-local` is an offline
coverage check for use before committing.
