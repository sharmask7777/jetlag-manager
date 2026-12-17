# Nightly Auto-Release Implementation Plan

> **For agentic workers:** Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a nightly scheduled release path that bumps `pubspec.yaml` from unreleased `main` commits, tags/publishes through the existing signed release pipeline, and no-ops when there are no new commits since the latest GitHub Release.

**Architecture:** Extend `.github/workflows/release.yml` with a `schedule` trigger and an `auto_bump` dispatch input. Its `prepare` job compares `main` to the latest released tag, derives/reuses the target version, pushes a `chore(release): vX.Y.Z` bump commit via `RELEASE_TOKEN` when needed, and passes the target commit/tag to the existing signed-release job. Remove the PR version-bump guard from `.github/workflows/ci.yml` and update README release docs.

**Tech Stack:** GitHub Actions YAML, Bash, git, GitHub CLI, Flutter release workflow.

**Spec:** `docs/superpowers/specs/2026-12-17-nightly-auto-release-design.md`

## Global Constraints

- Built-in `GITHUB_TOKEN` cannot bypass protected `main`; auto-bump commit push requires `RELEASE_TOKEN` secret (fine-grained PAT, Contents: write).
- No unreleased commits since latest GitHub Release -> skip without commit/tag/build/release.
- Conventional bump: `!:` or `BREAKING CHANGE:` major, `feat:` minor, otherwise patch; increment build number.
- If `pubspec.yaml` version is already ahead of latest release, reuse it without double-bumping.
- Preserve existing tag-push and `workflow_dispatch` (including `dry_run`) behavior.

## Review Focus

- Non-conventional/merge-only commit ranges must default to patch, never fail.
- Retry after a failed build when `pubspec.yaml` is already bumped must not bump again.
- A missing `RELEASE_TOKEN` must fail with a clear message only when a bump push is needed.
- Latest release tag lookup failure must fail closed rather than silently bumping from `v0.0.0`.
- Release job must check out and tag the exact commit produced by the prepare job, not the original event SHA.

---

### Task 1: Auto-bump in release workflow

**Files:**
- Modify: `.github/workflows/release.yml`

**Interfaces:**
- Prepares outputs `tag`, `skip`, `checkout_ref`, `commit`.
- Release job consumes those outputs to build and tag/publish.

- [ ] Add `schedule` cron (`0 2 * * *`) and `workflow_dispatch` boolean `auto_bump` input.
- [ ] In `prepare`, handle auto-bump events: query latest GitHub Release tag, count commits `latest..origin/main`, skip on zero, reuse ahead pubspec version, otherwise compute semver from commits, increment build, commit `chore(release): vX.Y.Z` using `RELEASE_TOKEN`, and output new commit SHA/ref.
- [ ] In `release`, check out `checkout_ref` and create missing tag at `commit` (not `GITHUB_SHA`).
- [ ] Validate YAML + embedded shell syntax and simulate no-op/ahead/bump cases.

### Task 2: Remove PR bump guard and update docs

**Files:**
- Modify: `.github/workflows/ci.yml`
- Modify: `README.md`

- [ ] Remove `Require unreleased pubspec version` PR step from `ci.yml`.
- [ ] Update README CI/release sections for nightly schedule, conventional bump behavior, no-op rule, and `RELEASE_TOKEN` secret requirement.
- [ ] Re-run syntax checks and `git diff --check`; commit changes.
