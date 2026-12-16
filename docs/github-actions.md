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

## macOS while the repository is private

macOS runner minutes count ten times against a private repository's Actions
quota, so `guard-osx` runs on pushes and pull requests only when the
repository is public; a `v*` tag always runs it, so a release carries every
RID. Until then, check the osx guard helper on a Mac with
`scripts/build-guard.sh`.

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
