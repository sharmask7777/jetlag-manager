# FROZEN: Dart reference oracle. Do not edit.

This directory is an exact copy of `packages/circadian_engine/` at commit
`c70a68c0da220748e2e9f041f92508253930b7ff` (engine `0.3.0`), frozen on
2026-12-19. It is the differential reference oracle for the Rust migration in
`packages/circadian_engine_rs/`.

## What differs from the original

Only three things:

1. `pubspec.yaml` names the package `circadian_engine_dart_ref` instead of
   `circadian_engine`.
2. The 63 `import 'package:circadian_engine/...'` lines in 29 `.dart` files now
   import `package:circadian_engine_dart_ref/...`.
3. This `FROZEN.md` file was added.

Nothing else was changed: not formatting, not tests, not the golden fixtures
under `test/fixtures/`. To confirm, run from the repository root:

```bash
diff -r packages/circadian_engine tools/diff_harness/dart_ref
```

The output must contain only the two kinds of rewritten lines listed above.

## Rules

- **Never edit anything here.** No refactors, no bug fixes, no reformatting, no
  new tests, no regenerated golden fixtures. A change to this directory silently
  invalidates every parity result measured against it.
- Bug fixes and features for the live engine go to `packages/circadian_engine/`
  until the cutover. If the live engine changes in a way the oracle must track,
  the controller re-freezes the whole directory from the new commit and records
  the new commit hash here.
- Do not add this package to the root `pubspec.yaml`, and do not reference it
  from `lib/`. It lives under `tools/` on purpose, so that `scripts/package_gate.sh`,
  `scripts/check.sh` and `scripts/complexity.sh` never scan it.
- This directory is temporary. It is deleted at cutover, once every exit gate in
  the design document has passed.

## Using the oracle

Run `dart pub get` in this directory once, then import
`package:circadian_engine_dart_ref/...` from the differential harness scripts in
`tools/diff_harness/` (see `export_vectors.dart`). Its own test suite still runs
with `dart test` from this directory and is a useful smoke check that the copy
is intact.
