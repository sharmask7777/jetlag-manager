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
  When `packages/` is absent the gate prints `no packages directory yet` and exits 0; once a
  package exists, a single failing engine test makes `check.sh` red.
- `scripts/coverage_gate.sh` takes `LCOV_SCOPE`: `root` (app report, overall floor only),
  `engine` (package report, every record counts toward the 95% floor), `all` (default, both
  when engine records are present). `check.sh` uses `root` for the app and the package gate
  uses `engine` per package.
- Coverage counts hand-written code only: generated files (`*.g.dart` etc., the same suffixes
  the analyzer excludes) are skipped by `coverage_gate.sh`, and declarative Drift schema
  declarations use `// coverage:ignore-start/end` (their executable logic stays counted).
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
| `circadian_engine` | (in-repo package) | path dep `packages/circadian_engine` | Wired in Task 10: the root app now depends on the pure-Dart engine package by path, and `PlanController` calls its isolate facade (`computeTripPlanOffline`). |
| `flutter_local_notifications` | `^18.0.0` | `^18.0.0` (18.0.1) | Unchanged, but Android needs Java 8+ API desugaring: `isCoreLibraryDesugaringEnabled = true` plus `coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")` in `android/app/build.gradle.kts`. |
| `sqlcipher_flutter_libs` | spec §5 / design §9a | `sqlite3` hooks `source: sqlcipher` | `sqlcipher_flutter_libs` is end-of-life (0.7.0+eol is a stub pointing at `package:sqlite3` 3.x). The supported setup selects SQLCipher NFR-06 encryption through pubspec `hooks.user_defines.sqlite3.source: sqlcipher`; verified on this host: `PRAGMA cipher_version` non-empty, keyed DB header is not `SQLite format 3`, wrong/no key fails to read, debug APK bundles `libsqlcipher.so` for all ABIs. |

Android debug build is verified locally (`flutter build apk --debug`) because the CI
`android-build` job would otherwise be red on the first PR.

## Data layer (Task 7)

Two Drift databases, per spec §3: the writable user DB (`lib/data/db/app_database.dart`,
§3.2 tables, WAL, UUIDv7 PKs, FK cascades) and the read-only airport reference DB
(`lib/data/db/airport_database.dart`, §3.1, opened with SQLite `mode=ro` after copying the
bundled asset to a writable path). Repositories (`lib/data/repositories/`) own all writes:
trip/profile/plan mutations bump `revision`, replace legs/plans inside one transaction and
enqueue `sync_outbox` rows atomically.

Always open the user DB through `AppDatabase.forFile` / `AppDatabase.memory` / `AppDatabase.open`,
never a bare `NativeDatabase`: `PRAGMA foreign_keys` is a no-op inside drift's migration
transaction, so the factories apply pragmas in the executor `setup` callback where they take
effect (the test suite asserts `foreign_keys = 1` and cascade deletes).

The airport seed is generated, not hand-maintained as a binary:

```sh
dart run tool/build_airports_db.dart   # tool/airports_seed.json -> assets/db/airports_ref_v1.sqlite
```

328 curated major airports (61,440 bytes, well under the 4 MB NFR-03 budget), validated at
build time for IATA uniqueness, coordinate ranges and IANA zones resolvable by the bundled
tzdata. Zone names follow the bundled tzdata exactly (e.g. `America/Godthab`, `Asia/Rangoon`).
A full-world import is a documented follow-up. Guidance copy lives in
`assets/copy/guidance_cards_en.json` and is **DRAFT pending user clinical review**.

### NFR-06 status (encryption at rest)

- Android + iOS (Task 12 wired): app bootstrap (`lib/main.dart`) opens the user DB through
  `PlatformDbKeyProvider` (`jetlag_manager/db_key` channel) with `sqlCipher: true`. Android
  generates a per-install random passphrase once, wraps it with an AndroidKeyStore AES-GCM key
  (`DbKeyChannel.kt`), and stores only the wrapped blob in SharedPreferences; iOS holds the same
  passphrase in the Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`,
  `JetlagPlatformChannels.swift`). The passphrase crosses into Dart only at DB-open time. Tests
  assert the keyed DB is unreadable with a wrong/missing key and that `PRAGMA cipher_version`
  is non-empty (no silent plain-SQLite fallback).
- iOS files: bootstrap applies `NSFileProtectionCompleteUntilFirstUserAuthentication` to the DB
  and its `-wal`/`-shm` sidecars after first open (`applyIosFileProtection` +
  `jetlag_manager/file_protection` channel); where no handler exists (desktop/tests) the hook
  still throws loudly.
- Loud gaps that remain: (1) no plaintext→encrypted migration — pre-Task-12 dev installs hold a
  plaintext file a keyed open cannot read (the app has not shipped, so this is a reinstall, not
  a migration); (2) desktop/test builds intentionally use the plaintext `NoDbKeyProvider` seam
  when the native channel is absent; (3) on-device verification of key custody lands with the
  Task 14 smoke. Passing a key without the SQLCipher assertion still throws instead of silently
  storing plaintext.

## App shell + onboarding (Task 8)

`lib/main.dart` initializes the bundled tzdata, opens both databases under the
documents directory (`openDatabases`, plaintext seam — see NFR-06 above) and mounts
`JetlagManagerApp` (`lib/app.dart`, Material 3) inside a `ProviderScope` that overrides
`appDatabaseProvider`/`airportDatabaseProvider` (`lib/core/providers.dart`, which also wires
the repositories and the injectable `nowUtcMsProvider`). `lib/core/router.dart` defines
go_router routes `/` (redirects to `/onboarding` with no profile, else `/trips`), `/onboarding`
(real screen: sleep baseline, chronotype, age gate, sex, caffeine metabolism, display mode,
intervention toggles, melatonin consent sheet), `/trips` (Task 9 trips list), `/trips/new` and
`/trips/:id` (Task 9 trip builder: 1–12 offline legs, IATA autocomplete, DST validation with
ambiguous-time chooser, >36 h layover segment preview), `/trips/:id/plan` (Task 10 plan screen:
Now view + full timeline + generation), and `/survey/:planId` (inert placeholder for Task 13).
The `clockGuardProvider` is wired to the native monotonic source in Task 12 (below). No golden
screenshot is committed for onboarding: `flutter test` renders with the
Ahem test font and host-dependent rasterization, so a golden would be flaky across machines
(see task-8 report); widget tests pin layout-relevant semantics and copy instead.

Maestro `Semantics(identifier:)` contract from Task 8 (Task 14 consumes these):
`onboarding_age`, `onboarding_save`, `onboarding_sleep_start`, `onboarding_sleep_end`,
`onboarding_sleep_start_picker`, `onboarding_sleep_end_picker`, `onboarding_under18_notice`,
`melatonin_toggle`, `caffeine_toggle`, `pre_travel_toggle`, `naps_toggle`,
`chronotype_extreme_morning`, `chronotype_moderate_morning`, `chronotype_intermediate`,
`chronotype_moderate_evening`, `chronotype_extreme_evening`, `sex_female`, `sex_male`,
`sex_other_unspecified`, `caffeine_metabolism_fast`, `caffeine_metabolism_normal`,
`caffeine_metabolism_slow`, `display_tz_home`, `display_tz_destination`, `display_tz_auto`,
`consent_acknowledge`, `consent_decline`.

Maestro `Semantics(identifier:)` contract from Task 9 (Task 14 consumes these):
`trips_create`, `trip_title`, `trip_home_tz`, `trip_add_leg`, `leg_origin`, `leg_dest`,
`leg_dep_wall`, `leg_arr_wall`, `leg_dep_picker`, `leg_arr_picker`, `leg_save`, `leg_cancel`,
`trip_save`, `trip_generate_plan` (navigates to the Task 10 plan route, which presents the
generate sheet when no current plan exists; disabled until the trip is saved), `lookup_carrier`,
`lookup_number`, `lookup_date`, `lookup_button`, `ambiguous_choice_<i>` (DST fall-back
candidate chooser). The flight-lookup seam is
`lib/data/sync/flight_lookup_service.dart` (Task 13 adds the Dio implementation; the default
provider is the offline fake).

## Plan generation + timeline (Task 10)

`lib/core/plan_controller.dart` (`PlanController.generate`, wired through
`planControllerProvider`) loads trip + legs + profile, gates on melatonin consent (FR-12) and
the FR-02 lock, builds the engine `SolverInput` (profile snapshot, dual-store UTC legs,
`AirportRepository` locations per distinct IATA — a missing airport is a typed
`MissingAirportError` thrown before solving, so no partial plan persists), solves via the
engine isolate facade, and persists the whole generation through
`PlanRepository.saveGeneration`: one transaction demotes every previous current (including
stale segments absent from the new set) and inserts all segment rows, so a mid-generation
failure rolls back with previous currents intact. Every segment row of one generation stores
the same immutable snapshot JSON (profile fields, toggles, engine/tzdata versions, generation
instant); `settings_locked` is stamped 1 only for ACTIVE trips, and the regeneration gate
locks on trip status ACTIVE **or** any locked current row (a plan generated while UPCOMING
locks once its trip goes ACTIVE), requiring the "Regenerate from now?" confirmation. Checkpoints are assigned from the stitched trajectory to
the segment covering their timestamp (none dropped). Regeneration rebuilds the prior
trajectory as an engine prior plan (fresh-solve fallback when it no longer covers the new
horizon). Minimal trip-status rule: generation leaves status unchanged except DRAFT →
UPCOMING on the first generated plan (full lifecycle lands in Tasks 11/13). The bundled
airport DB has no elevation column and the engine uses elevation only as a validation gate,
so locations pass elevation 0 explicitly until the seed gains elevations.

`lib/features/timeline/` renders `/trips/:id/plan`: a Now view (current + next primary
action at the injected clock; completion state when finished), the full stitched timeline,
and the HOME / DESTINATION / AUTO clock-label toggle (FR-15 — AUTO interpolates the offset
in flight by leg progress and uses the traveller's current ground-local offset otherwise;
labels only, block UTC never changes). Tapping a block opens the FR-16 detail sheet resolving
guidance per the asset `_meta` contract (composite `ACTION_CONTEXT` → engine guidance code →
action key), with the FR-10 fallback on every SLEEP card. With no current plan the screen
presents the generate-confirm sheet (per-plan toggles from profile defaults; melatonin routes
through the Task 8 consent sheet and is blocked by the controller without consent).

Maestro `Semantics(identifier:)` contract from Task 10:
`generate_confirm`, `generate_cancel`, `generate_error`, `generate_consent_blocked`,
`settings_melatonin_toggle`, `settings_caffeine_toggle`, `settings_pre_travel_toggle`,
`settings_naps_toggle`, `now_current_action`, `now_next_action`, `timeline_list`,
`timeline_block_<i>`, `timeline_generate_plan`, `regenerate_plan`, `regenerate_confirm`,
`regenerate_cancel`, `tz_toggle`, `block_detail_sheet`.

## Notifications + platform channels (Task 12)

`lib/core/notifications/rolling_scheduler.dart` keeps the OS pending queue at ≤55 alerts + 1
sentinel (NFR-04): every future START transition for SEEK_LIGHT/AVOID_LIGHT/SLEEP/NAP/
MELATONIN/CAFFEINE_CUTOFF and every 15-min PRE_ALERT for AVOID_LIGHT/SLEEP competes for the
55 slots (earliest trigger first; pre-alerts count against the same cap). When a 56th
candidate exists, slot 56 is a sentinel at `candidate[55].trigger − 30 min` ("Open app to
load your next jet lag alerts") owned by that candidate's plan. Rows persist in
`scheduled_notifications` (`PRE_ALERT`/`START`/`SENTINEL`); `os_notif_id`s are allocated
monotonically past the ledger max and matched rows keep their id across reconciles, while
superseded rows (e.g. after plan regeneration demotes the old plan) are canceled at the OS
and marked `CANCELED` (rows whose trigger already passed are marked `FIRED`). The plugin
sits behind `NotificationGateway` (`notification_gateway.dart`, faked in tests); Android
uses `exactAllowWhileIdle` when `canScheduleExactNotifications()` holds and falls back to
`inexactAllowWhileIdle` with the timeline `exact_alarm_banner`. Reconcile triggers: plan
generation completion (`PlanController.onPlanGenerated`), timeline load, app resume
(`app.dart`), and a 12 h workmanager periodic top-up (`background_tasks.dart` —
`Workmanager().initialize(callbackDispatcher)` + `registerPeriodicTask`, 0.10.x API; the
top-level `@pragma('vm:entry-point') callbackDispatcher` lives there). Failures at the
non-critical triggers (generation/resume/load) are swallowed and converge on the next pass.

Clock guard (NFR-05): `jetlag_manager/clock` returns `{uptimeMs, bootSessionId}` from
`SystemClock.elapsedRealtime` + `boot_count` (Android, API 28+) / `ProcessInfo.systemUptime`
+ `kern.boottime` (iOS). `ClockSkewService` compares against the persisted `clock_anchors`
row (Task 6 pure logic; an empty boot id always resets) and `clockGuardProvider` feeds the
timeline `clock_skew_banner` on tampering. The verdict is rechecked on every app resume
(before the notification reconcile). No channel (desktop/tests) yields
`ClockGuardUnavailable` — no banner, nothing persisted. The scheduler serializes passes
(overlapping calls coalesce onto one follow-up), treats exact/inexact mode as part of a
row's match identity (flips reschedule matched rows), and diffs the ledger against
`pendingNotificationRequests()` each pass: OS orphans are canceled, PENDING rows missing
OS-side are rescheduled in place (ledger is the source of truth).

Platform setup: the clock/db_key/file_protection channels live in the local plugin package
`packages/jetlag_platform_plugin`, so GeneratedPluginRegistrant registers them on **every**
engine — the main engine and workmanager background isolates (the background top-up probes
the db_key channel first and refuses to open the DB writable if the key is unavailable, so
it can never create a plaintext file beside the encrypted one). iOS `AppDelegate` sets
`WorkmanagerPlugin.setPluginRegistrantCallback` (registers all plugins on the background
engine) and calls `registerLaunchHandlers()` for the UIScene lifecycle. `AndroidManifest.xml`
declares `POST_NOTIFICATIONS` + `SCHEDULE_EXACT_ALARM` (chosen over `USE_EXACT_ALARM` so
users can grant exact timing in Settings; denied → inexact + banner) +
`RECEIVE_BOOT_COMPLETED` and the plugin's two scheduled-notification receivers; permission
is requested once at first launch (`PluginNotificationGateway.requestNotificationsPermission`
from `main()`). iOS `Info.plist` carries `BGTaskSchedulerPermittedIdentifiers`
(`jetlag.rolling_top_up`) + `UIBackgroundModes` (fetch/processing) for the top-up; the
`UNUserNotificationCenter` delegate is set in `AppDelegate`. Local notifications need no
plist usage-description key (runtime authorization). Minimum iOS target is 15.0
(`Podfile` platform + `IPHONEOS_DEPLOYMENT_TARGET`, NFR-08).

Verify the native builds (Task 14 re-runs them on device):

```sh
flutter build apk --debug
flutter build ios --simulator --debug --no-codesign
```

Maestro `Semantics(identifier:)` contract from Task 12:
`clock_skew_banner`, `exact_alarm_banner`.

## Repository layout

```text
lib/                 Flutter app: main.dart bootstrap + app.dart shell + core/ (router, providers,
                     plan_controller, time layer) + data layer + features/onboarding (Task 8) +
                     features/trip_builder (Task 9) + features/timeline (Task 10) +
                     features/survey (Task 13); data/sync holds the optional §4 Dio clients
                     (sync/flight-lookup/reference-manifest, typed-offline by default)
packages/            circadian_engine: pure-Dart JFK/melatonin/sleep solver, isolate facade +
                     jetlag_platform_plugin: clock/db_key/file-protection channels on every engine
test/                widget/unit tests, including test/onboarding_test.dart, test/timeline_test.dart,
                     test/tool for the gate tooling and test/data
tool/                cognitive-complexity gate (analyzer-based, no runtime deps) + airport seed generator
                     + jetlag_engine_cli (engine golden/latency/scenario harness: dart run tool/jetlag_engine_cli.dart golden)
assets/              bundled airport seed DB + DRAFT guidance cards (en)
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
