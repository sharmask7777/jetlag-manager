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
| Tests | `flutter test --coverage` | all green |
| Coverage | `scripts/coverage_gate.sh` | ≥90% lines overall, ≥95% in `packages/circadian_engine` |
| Complexity | `scripts/complexity.sh` | cognitive complexity ≤15, ≤10 inside the engine |

Coverage and complexity each have their own script so they can be run in isolation:

```sh
make check        # everything, identical to CI and pre-push
make format       # format at 100 columns
make analyze      # warnings as errors
make test         # tests + coverage/lcov.info
make coverage     # evaluate coverage/lcov.info against the floors
make complexity   # cognitive-complexity audit
bash scripts/tests/coverage_gate_test.sh   # self-test for the coverage gate
```

Notes:

- The engine coverage floor activates as soon as `packages/circadian_engine/` exists. While
  the repo is still a scaffold the gate prints `engine gate skipped (package not present)`
  rather than silently claiming engine coverage.
- `public_member_api_docs` is off because this is an app, not a published package;
  `lines_longer_than_80_chars` is off because the formatter standard here is 100 columns.
- Generated files (`*.g.dart`, `*.freezed.dart`, `*.gr.dart`, `*.pb.dart`, `*.mapper.dart`,
  `build/`) are analyzer-excluded.
- The complexity audit covers shipping and tooling sources (`lib/`, `tool/`, and
  `packages/`/`integration_test/` once present). `test/` is excluded because linear
  arrange-act-assert bodies are not where the readability risk lives.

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
