# Jetlag Manager

Offline-first jet lag management app: a pure-Dart circadian engine, Drift-backed local data
and a local-notification plan timeline for Android and iOS. Specification:
[`jetlag-manager-specs.md`](jetlag-manager-specs.md); plan:
[`docs/superpowers/plans/2026-12-14-jetlag-manager.md`](docs/superpowers/plans/2026-12-14-jetlag-manager.md).

The repository is scaffolded: guardrails, hooks and CI are live, application features land
task by task (see the plan).

## Toolchain

| Tool | Version used by this repo |
| :--- | :--- |
| Flutter | 3.50.3 (stable) |
| Dart | 3.14.3 |
| Xcode | 27.2 (iOS 26.5 simulators) |
| Android SDK | API 26+ build tools, platform-tools on `PATH` |
| Maestro | 2.12.1 (E2E only) |

Every `flutter`/`dart`/`adb` invocation in this repo expects the toolchain on `PATH`:

```sh
export PATH="$HOME/flutter/bin:$HOME/Library/Android/sdk/platform-tools:$PATH"
```

## First run

```sh
export PATH="$HOME/flutter/bin:$HOME/Library/Android/sdk/platform-tools:$PATH"
flutter pub get
make hooks   # installs .githooks via core.hooksPath
flutter run
```

`make hooks` is required once per clone; without it the guards below only run in CI.

## Guardrails (P0)

`scripts/check.sh` is the single source of truth. Hooks, CI and humans run the exact same
script, so local and remote enforcement cannot drift. It stops at the first failing gate:

| Gate | Command | Threshold |
| :--- | :--- | :--- |
| Format | `dart format --set-exit-if-changed --line-length 100` | zero drift, 100 columns |
| Analyze | `flutter analyze --fatal-infos` | zero infos/warnings/errors (`very_good_analysis` + `strict-casts/inference/raw-types`) |
| Tests | `flutter test --coverage` | all green (the Flutter app) |
| Coverage | `scripts/coverage_gate.sh` (`LCOV_SCOPE=root`) | ≥90% lines overall |
| Packages | `scripts/package_gate.sh` | per package: `dart pub get`, `dart analyze --fatal-infos`, `dart test`, ≥95% lines from that package's own lcov report |
| Complexity | `scripts/complexity.sh` | cognitive complexity ≤15, ≤10 inside the engine |

Coverage and complexity each have their own script so they can be run in isolation:

```sh
make check        # everything, identical to CI and pre-push
make format       # format at 100 columns
make analyze      # warnings as errors
make test         # tests + coverage/lcov.info
make coverage     # evaluate coverage/lcov.info against the >=90% floor
make packages     # analyze + test packages/, enforce the >=95% engine floor
make complexity   # cognitive-complexity audit
make gate-tests   # self-tests for the coverage and package gates
```

Gate self-tests live in `scripts/tests/`: `coverage_gate_test.sh` covers the lcov parsing and
scope modes, `package_gate_test.sh` covers the per-package gate (seams plus a real fixture
package driven through `scripts/check.sh`, proving a failing package test breaks the build).
`SKIP_PACKAGE_GATE_E2E=1` skips the two slower end-to-end cases.

Notes:

- Packages live outside the Flutter app, so root `flutter test` never sees them. That is why
  `scripts/package_gate.sh` exists: it runs each package's own analyze/tests and computes the
  ≥95% engine floor from that package's own `coverage/lcov.info` (produced with
  `coverage:format_coverage`). Package `dev_dependencies` must include `test` and `coverage`.
  Until `packages/circadian_engine/` exists the gate prints `no packages directory yet` and
  exits 0; once it exists, a single failing engine test makes `check.sh` red.
- `scripts/coverage_gate.sh` takes `LCOV_SCOPE`: `root` (app report, overall floor only),
  `engine` (package report, every record counts toward the 95% floor), `all` (default, both
  when engine records are present). `check.sh` uses `root` for the app and the package gate
  uses `engine` per package.
- `public_member_api_docs` is off because this is an app, not a published package;
  `lines_longer_than_80_chars` is off because the formatter standard here is 100 columns.
- Generated files (`*.g.dart`, `*.freezed.dart`, `*.gr.dart`, `*.pb.dart`, `*.mapper.dart`,
  `build/`) are analyzer-excluded.
- The complexity audit covers shipping and tooling sources (`lib/`, `tool/`, and
  `packages/`/`integration_test/` once present). `test/` is excluded because linear
  arrange-act-assert bodies are not where the readability risk lives. Named functions,
  methods, constructors (reported as `Class` / `Class.named`) and anonymous closures
  (reported as `<closure>`) are each scored as their own unit, so a heavy closure or
  constructor cannot hide inside a simple-looking declaration.

## Git hooks

`make hooks` sets `git config core.hooksPath .githooks`:

- **pre-commit** — formats staged Dart files at 100 columns, re-stages them, then runs
  `flutter analyze --fatal-infos`.
- **pre-push** — runs the full `scripts/check.sh`, then Maestro smoke flows when a device or
  emulator is attached and `.maestro/` exists. Skip the device leg deliberately with
  `JETLAG_SKIP_MAESTRO=1 git push`.

Emergency bypass: `git commit --no-verify` / `git push --no-verify` (CI still enforces).

## CI

| Workflow | Trigger | Jobs |
| :--- | :--- | :--- |
| `.github/workflows/ci.yml` | PR, push to `main` | gate self-test, `scripts/check.sh`, Android debug APK, iOS simulator build |
| `.github/workflows/e2e.yml` | nightly 06:00 UTC, manual | Android emulator + `integration_test` + Maestro smoke; iOS simulator on manual dispatch |

The nightly device legs stay dormant and say so until Task 14 adds `integration_test/` and
`.maestro/` — a green nightly does not claim E2E coverage yet.

## Dependency notes

Two deliberate deviations from spec §5.3, both required for a buildable scaffold on the
pinned toolchain (Flutter 3.50.3 / Dart 3.14.3) — i.e. for NFR-08 `flutter pub get && flutter
run` to stay true:

| Dependency | Spec | Used here | Why |
| :--- | :--- | :--- | :--- |
| `workmanager` | `^0.5.2` | `^0.10.10` | 0.5.2 does not compile on Flutter 3.50: `WorkmanagerPlugin.kt` references `PluginRegistrantCallback`, removed from the engine (`flutter build apk --debug` fails). Same background-top-up capability, current API. |
| `flutter_local_notifications` | `^18.0.0` | `^18.0.0` (18.0.1) | Unchanged, but Android needs Java 8+ API desugaring: `isCoreLibraryDesugaringEnabled = true` plus `coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")` in `android/app/build.gradle.kts`. |

Android debug build is verified locally (`flutter build apk --debug`) because the CI
`android-build` job would otherwise be red on the first PR.

## Repository layout

```text
lib/                 Flutter app (main.dart placeholder until the UI tasks land)
test/                widget/unit tests, including test/tool for the gate tooling
tool/                cognitive-complexity gate (analyzer-based, no runtime deps)
scripts/             check.sh, coverage_gate.sh, complexity.sh, gate self-tests
.githooks/           pre-commit, pre-push (installed by make hooks)
.github/workflows/   ci.yml, e2e.yml
docs/                design + implementation plan
android/ ios/        platform shells
```

## Troubleshooting

- `flutter analyze` reports `Target of URI doesn't exist` after pulling: run
  `flutter pub get`.
- Pre-push is slow by design (it is the CI gate). For a quick local loop use
  `make analyze` / `make test`.
- Android build needs accepted SDK licences (`flutter doctor --android-licenses`) and a
  JDK 17 on `PATH`; the CI job pins Temurin 17.
