# Nightly auto-release design

## Intent

Automatically version and publish releases from `main` every night when there are
unreleased commits, and do nothing when `main` has no commits since the latest
GitHub Release.

## Current state

- `.github/workflows/release.yml` runs on `main` pushes (when the PR already
  bumped `pubspec.yaml`), tag pushes, and manual dispatch.
- `.github/workflows/ci.yml` fails PRs whose `pubspec.yaml` version already has a
  GitHub Release, forcing every PR to bump the version manually.

## Goals

- Scheduled nightly job (plus manual auto-bump dispatch) checks `main` against the
  latest released tag.
- No unreleased commits -> clean no-op (no commit, tag, build, or release).
- Unreleased commits -> derive next semver from conventional commits since the
  latest release (`!:` / `BREAKING CHANGE` major, `feat:` minor, otherwise patch),
  increment the build number, commit `chore(release): vX.Y.Z` to `main`, tag it,
  and reuse the existing signed release build/publish pipeline.
- If `pubspec.yaml` is already ahead of the latest release (manual bump or retry
  after a failed build), reuse that version instead of bumping twice.
- Remove the PR "must bump version" CI guard.

## Constraints / approach

- GitHub's built-in `GITHUB_TOKEN` cannot bypass protected `main` (status checks /
  PR rules), so the nightly bump commit push requires a repo-scoped
  `RELEASE_TOKEN` secret (fine-grained PAT with Contents write; the repo owner is
  an admin, and `enforce_admins` is off, so the token can push).
- Keep a single workflow: `release.yml` gains a `schedule` trigger and an
  `auto_bump` dispatch input; its `prepare` job resolves or creates the bump and
  outputs the commit/tag for the existing signed build job.
- Existing tag-push backfill/rebuild and `workflow_dispatch` dry-run behavior
  remain unchanged.

## Verification

- Local shell syntax/YAML checks and simulated version-bump cases.
- After adding `RELEASE_TOKEN`, manual auto-bump dispatch with no new commits
  must no-op; a test bump commit path should create tag + GitHub Release.
