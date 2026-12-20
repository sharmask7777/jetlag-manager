# Jetlag Manager

Offline-first jet lag management app: a pure-Dart circadian engine, Drift-backed local data
and a local-notification plan timeline for Android and iOS. Specification:
[`jetlag-manager-specs.md`](jetlag-manager-specs.md) (V4.1 bounded sleep architecture); bounded
sleep design: [`docs/superpowers/specs/2026-12-16-sleep-architecture-design.md`](docs/superpowers/specs/2026-12-16-sleep-architecture-design.md);
plan: [`docs/superpowers/plans/2026-12-14-jetlag-manager.md`](docs/superpowers/plans/2026-12-14-jetlag-manager.md).

Guardrails, hooks and CI are live and the full feature set (Tasks 1–14) is implemented;
the Timeshifter-inspired v1 engine ships as engine `0.3.0` and user-DB schema version 4. Device
E2E status is tracked under "Device testing (Task 14)" below.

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

### Formal Verification (Kani)

Install Kani locally once:

```sh
cargo install --locked kani-verifier && cargo kani setup
```

Inner-loop commands:

```sh
cd packages/circadian_engine_rs && cargo kani -p ce-verify --harness <name>
cli-anything-jetlag-manager --json verify run kani
```

## Bounded sleep architecture + Timeshifter-inspired v1 engine (engine 0.3.0 / schema v4)

Sleep is modeled as a bounded, profile-personalized behavior rather than a zero-cost dark state
(design: `docs/superpowers/specs/2026-12-16-sleep-architecture-design.md`; spec V4.1 §2.4/§2.5).

### Timeshifter-inspired v1 engine (v0.3.0)

- **Phase & safety**: MCTQ work/free sleep windows, optional MEQ, `MSF_sc` social-jetlag
  sigma, modular DLMO/CBTmin regression (canonical 15:00 branch cut keeps it continuous across midnight and 02:00), `tau_c` sex/MEQ
  priors, age-adjusted ocular transmittance, and clinical gates (blind/non-24 referral,
  bipolar phase-advance restriction, retinal/photosensitivity 500-lux cap, melatonin
  contraindications/pregnancy/nursing, 200 mg caffeine cap, age >=60 duration multiplier).
- **Coupled physics & solver**: 15-minute control grid with exact-n phototransduction
  (`I1 = 100` lux), melanopic EDI lens/context gating, RK4 JFK oscillator, 3-compartment
  melatonin PK/PD, CPSS sleep inertia + alertness, and caffeine PK/PD wired into solver
  trajectories. The causal JFK/emergent solver is production-behind-`solveTrip`; a 14-day
  4-leg solve is ~100 ms median and validated `<250 ms` budget.
- **Practicality & safety**: anti-phase >12 h branches rejected; target slew capped at
  `1 h/day` pre-departure and `1.5 h/day` post-departure; Cartesian amplitude barrier
  `r_safe = 0.6` with hard abort `r_min = 0.45`; melatonin is awake-only with chronobiotic
  (`0.5 mg` at DLMO − 3.5 h), combined (30–60 min pre-bed) and westward soporific-only modes;
  naps tiered into 15-minute power vs 75-minute recovery with a 30–45 min wake buffer; caffeine
  cutoff uses the actual 0.6 mg/kg dose, CYP1A2/pregnancy 12 h floor, and eastward DLMO − 5 h
  guard; PEAK_FATIGUE flags effective (caffeine-masked) alertness. Replays route frozen
  overlay/clinical conflicts to typed `PriorPlanMismatchError` so the app can regenerate fresh.
- **Schema v4 & UI**: `user_profiles.pregnant_or_nursing` and `action_blocks`
  `eyewear_mode` / `melatonin_mode` / `nap_tier` are persisted and rendered (Category 3
  driving vs amber indoor lenses, blackout mask, melatonin mode, nap tier + wake-buffer
  guidance); onboarding captures explicit pregnancy/nursing and melatonin-contraindication
  toggles, validates body weight/habitual caffeine, and exposes work/free sleep + MEQ inputs.
  Clinical warning codes render as actionable referral/consult copy, and retinal/photosensitive
  users get a light-restriction guidance card instead of "leave sunglasses off" advice.

- **Profile validation and sleep budget**
  (`packages/circadian_engine/lib/src/sleep_policy.dart`): a habitual window must be 4–12 h
  (`isValidSleepWindow`, endpoints 0–1439, duration modulo 24 h; equal endpoints rejected).
  Onboarding/profile edit show inline `sleepWindowErrorText` and block save; engine input
  validation throws `ArgumentError`; persisted (including synced) profiles outside 4–12 h fail
  closed before solving in `PlanController` with typed `InvalidProfileSleepWindowError`, and the
  timeline routes the user to profile edit. `sleepBudgetForWindow` clamps the daily target to
  6–9.5 h and derives hard caps: continuous core `SLEEP` `min(10 h, target + 1.5 h)` and rolling
  24 h `SLEEP`/`NAP` `min(11 h, target + 2 h)`, each floored to whole 15-min slots.
- **Sleep opportunity and beam state**: solar elevation only chooses light availability and lux
  bounds. Core `SLEEP` is allowed only inside the profile's habitual sleep opportunity shifted
  along the active `φ_target` ramp (evaluated at the 15-min slot midpoint by
  `isInSleepOpportunity`) or in the `IN_FLIGHT` exception; transit/takeoff still forbid sleep.
  `_BeamNode` tracks `sleepRunSlots` and a 96-slot `rollingSleepSlots` history, and pruning bucket
  keys add coarse run/rolling buckets. Hard transitions reject opportunity/context/cap/anchor
  violations. The objective replaces the old `GROUND_DAY` sleep ramp with a wake-in-opportunity
  penalty (`wakeInOpportunity`) and an oversleep penalty (`oversleep`), while `AVOID_LIGHT`
  remains penalty-free dark wakefulness.
- **Quick turnaround and horizon**: Home-Anchor hard-forbids `SLEEP`/`NAP` during 09:00–18:00
  destination-local business hours in beam, post-pass and validator. `integratedMisalignmentTotal`
  adds the sleep-excess term (`quickTurnaroundSleepExcessWeight = π/12` rad per rolling hour above
  target, capped at `maxRolling24hSleepMs`). `effectiveHorizonStartMs` clamps fresh solves to
  `max(floorSlot(firstDep - preTravelDays), ceilSlot(nowUtcMs))` and restarts the target ramp at
  the clamped start; solver and comparator share it.
- **Context-uniform blocks and pipeline**: primary blocks split on action type or `ContextEnv`
  change (plus frozen boundaries), keeping contiguous 15-min tiling and per-block lux aggregation.
  Post-pass smoothing/naps are sleep-policy-aware, and naps count toward rolling 24 h sleep.
  The invariant validator (`validatePlanResult`, exported) runs before returning and throws
  typed `PlanInvariantError` on tiling, context/opportunity, cap, metadata or overlay violations
  (fresh solve fails closed; replan with a violating prior prefix takes the fresh path).
- **UI, legacy plans and version**: `SLEEP` detail sheets show
  `Scheduled sleep · <duration> h · <when>`, bounded-window framing and early-wake tips; the exact
  FR-10 fallback string is unchanged. Engine package and `planEngineVersion` are `0.3.0`
  (`circadian_engine-0.4.0`). Plans stamped by any older engine remain viewable with the
  `legacy_plan_notice` + `legacy_plan_regenerate` action; their prefix is never frozen/replayed
  on replan — the fresh-regeneration confirmation solves fresh from `now`.
- **WAKE alerts and schema v2**: `RollingScheduler` coalesces adjacent primary `SLEEP` blocks into
  core runs (split only by context or a frozen boundary) and emits one `SLEEP` START/pre-alert and
  one `WAKE` at run end (even before `NEUTRAL`; `NAP` never emits `WAKE`). `WAKE` competes for the
  ≤55-slot budget like other kinds, keys to the run's first block, and cancels/reschedules with
  plan regeneration. `AppDatabase.schemaVersion` is `4`; the Drift migration rebuilds
  `scheduled_notifications` to add `WAKE` to `notif_kind` while preserving existing rows/index.
- **Tests and goldens**: golden fixtures were regenerated deliberately for the bounded solver
  (the old fixtures froze 14.5–16.5 h sleeps and are not preserved as truth). `golden_trips_test`
  asserts `validatePlanResult` plus continuous/rolling caps; CLI `golden` reports
  `max_sleep_hours`, `sleep_ok`, `validator_ok`; scenario tests cover polar night/midnight sun,
  red-eye/in-flight rest, short-notice horizon clamps, profile boundaries, quick turnaround and
  legacy-plan paths.

## Git hooks

`make hooks` sets `git config core.hooksPath .githooks`:

- **pre-commit** — formats staged Dart files at 100 columns, re-stages them, then runs
  `flutter analyze --fatal-infos`.
- **pre-push** — runs the full `scripts/check.sh`, then the Maestro smoke flows matching
  the attached platform when a device or emulator is attached: `.maestro/*.yaml` (Android
  appId) for a connected Android device, `.maestro/ios/*.yaml` (iOS bundle id) for a booted
  iOS simulator. Skip the device leg deliberately with
  `JETLAG_SKIP_MAESTRO=1 git push` (CI still runs it).

Emergency bypass: `git commit --no-verify` / `git push --no-verify` (CI still enforces).

## CI

| Workflow | Trigger | Jobs |
| :--- | :--- | :--- |
| `.github/workflows/ci.yml` | PR, push to `main` | gate self-tests + `scripts/check.sh` (ubuntu, engine goldens split out), engine goldens (macos-15), Android debug APK, iOS simulator build (macos-latest), **Maestro smoke (android emulator)** |
| `.github/workflows/e2e.yml` | nightly 06:00 UTC, manual | Android emulator: `integration_test` + Maestro smoke/full; iOS simulator on manual dispatch: `integration_test` + Maestro smoke/full |
| `.github/workflows/release.yml` | push to `main` (every merge), nightly 02:00 UTC, push tag `v*.*.*`, manual dispatch | auto-version bump on every `main` merge with unreleased commits (nightly/manual `auto_bump=true` share the same path), auto-tag + signed Android AAB + APK, signature verification, checksums, GitHub Release (see "Release signing & publishing") |

Branch protection on `main` requires all five CI checks by exact name
(`format / analyze / tests / coverage / complexity`, `engine goldens (macos)`,
`android debug build`, `ios simulator build`, `maestro smoke (android)`),
strict/up-to-date, zero required approvals (solo repo), force-pushes and
deletions off. The engine goldens run on a dedicated macos-15 job because they
are frozen under Apple libm (see Known limitations); the main quality gate
sets `JETLAG_SKIP_UI_GOLDENS=1` on ubuntu so UI PNG goldens run on macOS
runner. Local `scripts/check.sh` runs everything, goldens included.

## Release signing & publishing

Android releases are signed with a dedicated upload keystore (alias
`jetlagmanager`, RSA-2048, 10,000-day validity). Certificate SHA-256
fingerprint (public; safe to publish and useful for verifying a download
against the signer):

```
F1:35:5C:22:99:AD:95:DD:EE:A7:CF:35:31:36:39:0E:3C:61:C4:28:F3:78:03:4C:C0:3D:02:0A:E6:A8:97:04
```

Signer DN: `CN=Jetlag Manager, OU=Release, O=Shaleen Sharma, L=Bengaluru, ST=Karnataka, C=IN`.
Verify any release APK with
`$ANDROID_HOME/build-tools/*/apksigner verify --print-certs app-release.apk` —
the V2 signer DN and SHA-256 digest must match the fingerprint above.

How signing is wired:

- `android/app/build.gradle.kts` defines a `release` signing config that reads
  `android/key.properties` (`storeFile` relative to `android/`, i.e.
  `storeFile=app/upload-keystore.jks`, plus `storePassword` / `keyAlias` /
  `keyPassword`) when that file and the keystore are present, per the Flutter
  docs convention. Without `key.properties` the release build type falls back
  to the debug signing config, so local debug development is unaffected.
- `android/key.properties` and `**/*.jks` / `**/*.keystore` are gitignored
  (root `.gitignore` and `android/.gitignore`). Never commit the keystore or
  passwords.

How a release is cut:

1. Merge PRs to `main`; no manual version bump is required. `version:` in
   `pubspec.yaml` tracks the latest release (`X.Y.Z+<build>`), and the tag
   mapping is `vX.Y.Z` — the build number does not appear in the tag. If a PR
   does bump `version:` ahead of the latest release, the `main` push publishes
   that version immediately.
2. Every push to `main` (each merged PR) runs the same auto-bump path in
   `.github/workflows/release.yml`; the nightly 02:00 UTC schedule and a manual
   dispatch with `auto_bump=true` are fallback/retry triggers for that path. It
   compares `main` with the latest GitHub Release tag. With no unreleased
   commits it is a clean no-op (no bump, tag, build or release). With new
   commits it derives the next semver from conventional commit messages since
   that tag (`!:`/`BREAKING CHANGE:` major, `feat:` minor, otherwise patch),
   increments the build number, commits `chore(release): vX.Y.Z` to `main`, and
   publishes that version. The release bump commit itself is a no-op because
   the new tag points at it. If `pubspec.yaml` is already ahead of the latest
   release (for example after a failed build retry), the existing version is
   reused without bumping twice.
3. The workflow (ubuntu, JDK 17, Flutter stable) checks out the prepared
   commit, decodes the keystore secret, writes `key.properties`, builds
   `appbundle --release` + `apk --release`, verifies the APK signature with
   `apksigner`, computes `SHA256SUMS.txt`, and creates the missing tag plus a
   GitHub Release attaching the `.aab`, `.apk` and `SHA256SUMS.txt`. Pushing a
   matching `v*.*.*` tag manually still works as an explicit rebuild/backfill
   (it fails fast if the tag does not match the pubspec version name). A manual
   `workflow_dispatch` with `dry_run=true` builds and verifies the same signed
   artifacts but only uploads them as workflow artifacts — no tag or GitHub
   Release is created.

GitHub's built-in `GITHUB_TOKEN` cannot bypass protected `main`, so the nightly
auto-bump commit requires a `RELEASE_TOKEN` secret: a fine-grained PAT owned by
the repo admin with Contents read/write for this repository. The workflow uses
it only to push the version bump commit/tag; if no bump commit is needed the
secret is not required.

GitHub Secrets (names only; values live in the backup below, never in the
repo): `KEYSTORE_BASE64` (base64 of the `.jks`), `KEYSTORE_PASSWORD`,
`KEY_ALIAS`, `KEY_PASSWORD`, `RELEASE_TOKEN`.

Backup duties (critical): the upload keystore and its passwords are backed up
outside the repo in `~/jetlag-manager-release/` on the maintainer's machine
(`upload-keystore.jks` + `credentials.txt`, both `chmod 600`, directory
`chmod 700`). `credentials.txt` records the keystore paths, alias and both
passwords — it is a local file only and must never be printed into logs,
committed, or pasted into issues. Keep an encrypted/offline copy of that
directory as well; if the machine is lost without a backup, the upload key
is gone (see the rotation warning below).

Restore procedure (new machine / CI secret rotation):

1. Restore `~/jetlag-manager-release/` from backup; confirm
   `credentials.txt` and `upload-keystore.jks` are present and `chmod 600`.
2. Copy the keystore to `android/app/upload-keystore.jks` and write
   `android/key.properties` (`storeFile=app/upload-keystore.jks`) from
   `credentials.txt` for local release builds.
3. Re-set the GitHub Secrets without echoing values, e.g.
   `base64 -i ~/jetlag-manager-release/upload-keystore.jks | tr -d '\n' | gh secret set KEYSTORE_BASE64 --repo sharmask7777/jetlag-manager`
   and pipe each password from `credentials.txt` into
   `gh secret set KEYSTORE_PASSWORD` / `KEY_PASSWORD` /
   `KEY_ALIAS`. Verify with `gh secret list` (names/dates only).
4. Prove the restore with a dry-run release dispatch (or a local
   `flutter build apk --release` + `apksigner verify --print-certs`)
   and confirm the fingerprint above.

Keystore rotation warning: an Android upload key cannot be rotated casually.
Losing the keystore or its passwords means no further updates can be signed
for installs carrying this certificate (Play would require an app reset /
new application identity; sideloaded installs cannot update in place).
Treat `~/jetlag-manager-release/` as irreplaceable: back it up, keep it
offline/encrypted, and never regenerate a replacement key for the same
applicationId expecting updates to carry over.

## Device testing (Task 14)

Two device layers sit on top of the host unit/widget suites:

- **`integration_test/app_flow_test.dart`** — one full journey on a real app:
  onboarding (age/sleep/chronotype/sex + melatonin consent) → 2-leg
  BLR↔SFO trip via UI → plan generation (real engine isolate) → timeline +
  Now view → adherence log → +3 h disruption replan → survey-due flow.
  Dates are computed relative to the run date; the injectable clock is
  pinned/advanced by the harness only. Run with
  `flutter test integration_test -d <device>`.
- **Maestro flows** (`.maestro/`, iOS variants in `.maestro/ios/`) driving the
  installed app by `Semantics(identifier:)` ids (exposed as accessibility
  resource-ids): `smoke_onboarding_to_plan.yaml` (tagged `smoke`, PR-blocking
  in CI), `full_timeline_tz.yaml` (nightly; HOME↔DESTINATION label toggle),
  and `visual_plan.yaml` (nightly; visual grid → segment tap → detail sheet
  → tz toggle). The plan opens in Visual mode by default (v1.0.1), so the
  smoke/full flows switch to List view before asserting `timeline_list` ids.
- **`integration_test/notification_delivery_test.dart`** — device-only proof
  that scheduled notifications actually fire: seeds near-future blocks,
  reconciles against the real gateway/clock, polls the OS pending list until
  each id fires, then drives the production tap path in-process. Skips
  cleanly on host VMs. `scripts/verify_notifications.sh` (Android) wraps it
  with `dumpsys notification` posted-state evidence in
  `build/notification-evidence/`.

Scripts wrap both: `scripts/e2e_android.sh` / `scripts/e2e_ios.sh` with
`E2E_SUITE=smoke|full|all` (iOS also accepts `visual`) and `E2E_INTEGRATION=0|1`;
artifacts (JUnit + Maestro output) land in `build/e2e/`.

Finder note (verified on device): in `integration_test`,
`find.bySemanticsLabel(id)` does **not** match `Semantics(identifier:)` ids
(probe prints 0 matches); widgets are matched with a `byWidgetPredicate` on
the Semantics widget's `identifier` property — the same helper the widget
tests use. Maestro sees the same ids natively in the accessibility tree.

Device matrix at Task 14 (all rows executed, not aspirational):

| Leg | Environment | Result |
| :--- | :--- | :--- |
| integration journey | Android emulator `Medium_Phone_API_37.0` (API 37, emulator-5554) | PASS (~43 s) |
| Maestro smoke + full | same emulator | PASS (2m08s / 2m12s) |
| integration journey | iPhone 17 sim (iOS 26.5, UDID `9F4BEC50-…`) | PASS (~2m08s) |
| Maestro smoke + full (iOS flows) | same sim | PASS (1m34s / 1m43s) |
| Forced 12 h workmanager top-up (T12 checklist 1–2) | emulator, real APK | PASS: `cmd jobscheduler run -f -n androidx.work.systemjobscheduler` + WM schedule override → `BackgroundWorker` executed, `Worker result SUCCESS`; no MissingPlugin/SQLCipher errors in logcat; `user_app.sqlite` header is ciphertext (not `SQLite format 3`), no plaintext sibling; data intact on relaunch |
| iOS BGTask delivery (T12 checklist 3) | iPhone 17 sim | Registration verified (see below); forced delivery NOT exercised — no simulator API can trigger BGAppRefreshTask on demand |
| Exact-alarm fallback (T12 checklist 5) | emulator | Banner observed on timeline (emulator lacks the grant → inexact path) |
| Clock guard (T12 checklist 4) | — | Not device-exercised in T14 (needs manual device-clock changes); covered by host tests |

Device matrix at v1.0.1 (Task 4 — notification delivery + visual plan; all
rows executed locally, evidence in `build/notification-evidence/`):

| Leg | Environment | Result |
| :--- | :--- | :--- |
| Notification delivery (seek-light START, avoid-light START, 15-min pre-alert) | Android emulator `Medium_Phone_API_37.0` (API 37, emulator-5554), `scripts/verify_notifications.sh` | PASS: all three ids left the OS pending list at their triggers **and** posted `NotificationRecord`s for those ids (package + id + `channel=jetlag_alerts` + exact title lengths 10/18/20 — API 37 dumpsys redacts title text to `android.title=String [length=N]`) were captured in dumpsys polls. Timing is sampled at the test's 2 s poll after pending-disappearance. Dedicated exact-grant runs are the timing evidence (poll-sampled lags +232/−627/+476 ms on the fix-round-1 rerun; −82 ms on an earlier run = ledger/alarm sampling offset — all well inside the design ±60 s window). The delivery test is deliberately EXCLUDED from wholesale `integration_test` legs (per-file reinstall resets appops/exact-alarm grants; the one wholesale inclusion observed an inexact batch with seek lag 67.6 s — **outside** the ±60 s design window, inside only the test's 200 s bounded poll — with exact alarms denied). Wholesale legs therefore make no delivery-timing claim; `scripts/verify_notifications.sh` (or the env-gated dedicated step) is the proof path. Tap path: in-process gateway dispatch opened `block_detail_sheet` on the plan; back-to-back duplicate dispatch measured 0–1 ms apart (inside the 2 s dedup window) opened exactly one sheet, and a re-tap after the window routed again |
| Notification delivery | iPhone 17 sim (iOS 26.5) | PASS at presentation level: with the app authorized (signed app driven once through generate → explainer Allow → system Allow via Maestro; no simctl/TCC grant mechanism exists), the post-guard rerun passed in full (`build/notification-evidence-ios/final-postguard.log`: all three ids left `pendingNotificationRequests()` at their triggers — poll-sampled lags +441/+1659/+810 ms within the same ±60 s window — in-process tap opened the block sheet, back-to-back dedup delta 2 ms, post-window re-tap routed). Banner *presentation* specifically is retained from the earlier authorized run's screenshot (`sim-mid2.png`: "Light avoidance soon — In 15 minutes: dim the lights or put on sunglasses."). A run with a never-authorized app (`notDetermined`) failed at the OS-pending assert (nothing scheduled without permission) and is **not** counted as delivery evidence |
| Maestro visual plan | same emulator, `E2E_SUITE=visual` | PASS (2m21s): `plan_visual_grid` visible, segment tap → `block_detail_sheet`, back, `tz_toggle` → destination label; screenshots in `build/e2e/maestro-visual-android/` |
| Maestro smoke + full (regression) | same emulator | PASS (2m16s / 2m57s) after the List-view switch above; e2e scripts pre-grant `POST_NOTIFICATIONS` so the v1.0.1 explainer does not intercept generate on fresh installs (flows also tolerate it via optional taps) |

Known flake watch: during development the live test binding's `pump()`
hung twice after a heads-up notification fired (frame idle starved). The
delivery test now polls without pumping and the verify script wakes the
device each poll; the final Android + iOS runs were clean. If it recurs,
check screen/vsync state first.

Two real iOS bugs were found and fixed by this device pass:

1. **BGTask first-launch SIGABRT**: `workmanager_apple` submits the
   `BGAppRefreshTaskRequest` before registering its launch handler, and iOS
   aborts submissions with no in-process handler
   (`_handleSubmissionWithoutRegistrationForTaskRequest`). `AppDelegate` now
   pre-registers `jetlag.rolling_top_up` via
   `WorkmanagerPlugin.registerPeriodicTask(withIdentifier:earliestBeginInSeconds:)`.
2. **Unsigned simulator builds cannot use the Keychain**: a `--no-codesign`
   build has no application-identifier entitlement, so `SecItemAdd` fails
   with `errSecMissingEntitlement` (-34018) and the encrypted-DB open blocks
   launch (blank screen — `main()` surfaces the platform exception). Device
   E2E therefore builds **signed** (ad-hoc) simulator apps:
   `scripts/e2e_ios.sh` never passes `--no-codesign`. CI's `ios-build` job
   keeps `--no-codesign` because it only proves compilation. On signed
   builds (simulator `flutter run`, TestFlight, App Store) the keychain
   path works — verified above. The Swift error now includes the OSStatus
   so this class of failure is diagnosable from logs alone.

Also found by the integration run: the timeline header action row overflowed
by 28 px at 411 dp once the survey button appeared — now a `Wrap` (see
`timeline_screen.dart`).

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
effect (the test suite asserts `foreign_keys = 1` and cascade deletes). `schemaVersion` is `4`:
the `from < 2` migration rebuilds `scheduled_notifications` via `TableMigration` so
`notif_kind` accepts `WAKE` while preserving existing ledger rows and the trigger index
(`test/data/app_database_migration_test.dart`).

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
  is non-empty (no silent plain-SQLite fallback). Foreground bootstrap now mirrors the
  background key probe (I1): on Android/iOS with `sqlCipher: true` asserted, `openDatabases`
  probes the key BEFORE opening anything writable and a missing channel (null key) fails
  loud with a `StateError` instead of silently creating a plaintext file; desktop/test
  hosts keep the plaintext seam. Keyed opens also assert `PRAGMA cipher_version` is
  non-empty in the open setup callback.
- iOS files: bootstrap applies `NSFileProtectionCompleteUntilFirstUserAuthentication` to the DB
  and its `-wal`/`-shm` sidecars after first open (`applyIosFileProtection` +
  `jetlag_manager/file_protection` channel); where no handler exists (desktop/tests) the hook
  still throws loudly.
- Loud gaps that remain: (1) no plaintext→encrypted migration — pre-Task-12 dev installs hold a
  plaintext file a keyed open cannot read (the app has not shipped, so this is a reinstall, not
  a migration); (2) desktop/test builds intentionally use the plaintext `NoDbKeyProvider` seam
  when the native channel is absent; (3) iOS `--no-codesign` simulator builds cannot write
  the Keychain (`errSecMissingEntitlement`) — see "Device testing (Task 14)".
  Passing a key without the SQLCipher assertion still throws instead of silently
  storing plaintext. On-device custody was verified in Task 14 (forced
  workmanager run against the same encrypted DB; header inspected).

## App shell + onboarding (Task 8)

`lib/main.dart` initializes the bundled tzdata, opens both databases under the
documents directory (`openDatabases`, plaintext seam — see NFR-06 above) and mounts
`JetlagManagerApp` (`lib/app.dart`, Material 3) inside a `ProviderScope` that overrides
`appDatabaseProvider`/`airportDatabaseProvider` (`lib/core/providers.dart`, which also wires
the repositories and the injectable `nowUtcMsProvider`). `lib/core/router.dart` defines
go_router routes `/` (redirects to `/onboarding` with no profile, else `/trips`), `/onboarding`
(real screen: sleep baseline, chronotype, age gate, sex, caffeine metabolism, display mode,
intervention toggles, melatonin consent sheet; sleep windows outside 4–12 h show the inline
`onboarding_sleep_window_error` and block save, and the helper explains the habitual window
drives the daily sleep target), `/trips` (Task 9 trips list), `/trips/new` and
`/trips/:id` (Task 9 trip builder: 1–12 offline legs, IATA autocomplete, DST validation with
ambiguous-time chooser, >36 h layover segment preview), `/trips/:id/plan` (Task 10 plan screen:
Now view + full timeline + generation), and `/survey/:planId` (inert placeholder for Task 13).
The `clockGuardProvider` is wired to the native monotonic source in Task 12 (below). No golden
screenshot is committed for onboarding: `flutter test` renders with the
Ahem test font and host-dependent rasterization, so a golden would be flaky across machines
(see task-8 report); widget tests pin layout-relevant semantics and copy instead.

Maestro `Semantics(identifier:)` contract from Task 8 (Task 14 consumes these):
`onboarding_age`, `onboarding_save`, `onboarding_sleep_start`, `onboarding_sleep_end`,
`onboarding_sleep_start_picker`, `onboarding_sleep_end_picker`,
`onboarding_sleep_window_error`, `onboarding_under18_notice`,
`melatonin_toggle`, `caffeine_toggle`, `pre_travel_toggle`, `naps_toggle`,
`chronotype_extreme_morning`, `chronotype_moderate_morning`, `chronotype_intermediate`,
`chronotype_moderate_evening`, `chronotype_extreme_evening`, `sex_female`, `sex_male`,
`sex_other_unspecified`, `caffeine_metabolism_fast`, `caffeine_metabolism_normal`,
`caffeine_metabolism_slow`, `display_tz_home`, `display_tz_destination`, `display_tz_auto`,
`consent_acknowledge`, `consent_decline`, `onboarding_profile_loading`,
`onboarding_profile_load_failed`, `onboarding_profile_load_retry` (the C1
preload loaded-gate: save stays inert until the profile preload settles or a
retry succeeds).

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
the FR-02 lock, validates the persisted profile sleep window (4–12 h) before solving (typed
`InvalidProfileSleepWindowError`; the timeline routes the user to profile edit), builds the
engine `SolverInput` (profile snapshot, dual-store UTC legs, `AirportRepository` locations per
distinct IATA — a missing airport is a typed `MissingAirportError` thrown before solving, so no
partial plan persists), solves via the engine isolate facade (now-clamped effective horizon,
bounded sleep policy and `validatePlanResult` fail-closed), and persists the whole generation
through `PlanRepository.saveGeneration`: one transaction demotes every previous current
(including stale segments absent from the new set) and inserts all segment rows, so a
mid-generation failure rolls back with previous currents intact. Every segment row of one
generation stores the same immutable snapshot JSON (profile fields, toggles, engine/tzdata
versions, generation instant); `settings_locked` is stamped 1 only for ACTIVE trips, and the
regeneration gate locks on trip status ACTIVE **or** any locked current row (a plan generated
while UPCOMING locks once its trip goes ACTIVE), requiring the "Regenerate from now?"
confirmation. Checkpoints are assigned from the stitched trajectory to the segment covering
their timestamp (none dropped). Regeneration rebuilds the prior trajectory as an engine prior
plan when it was stamped by the current engine (`circadian_engine-0.4.0`) and covers the new
horizon; a legacy older-engine plan is never frozen/replayed — without `freshSolveOnMismatch`
generation throws `PriorPlanMismatchError` so the existing fresh-regeneration confirmation
runs, and with it solves fresh from `now` and stamps the current version (`circadian_engine-0.4.0`). Minimal trip-status
rule: generation leaves status unchanged except DRAFT → UPCOMING on the first generated plan
(full lifecycle lands in Tasks 11/13). The bundled airport DB has no elevation column and the
engine uses elevation only as a validation gate, so locations pass elevation 0 explicitly until
the seed gains elevations.

`lib/features/timeline/` renders `/trips/:id/plan`: a Now view (current + next primary
action at the injected clock; completion state when finished), the full stitched timeline,
and the HOME / DESTINATION / AUTO clock-label toggle (FR-15 — AUTO interpolates the offset
in flight by leg progress and uses the traveller's current ground-local offset otherwise;
labels only, block UTC never changes). Tapping a block opens the FR-16 detail sheet resolving
guidance per the asset `_meta` contract (composite `ACTION_CONTEXT` → engine guidance code →
action key), with the exact FR-10 fallback string preserved on every SLEEP card. SLEEP detail
sheets also render the bounded `sleep_duration_line` (`Scheduled sleep · <duration> h · <when>`),
bounded-window framing and early-wake tips (resume the next plan block; do not force extra
sleep). A plan whose current row carries an older engine version shows `legacy_plan_notice`
with `legacy_plan_regenerate`; it stays viewable until regenerated fresh. With no current plan
the screen presents the generate-confirm sheet (per-plan toggles from profile defaults; melatonin
routes through the Task 8 consent sheet and is blocked by the controller without consent).

Maestro `Semantics(identifier:)` contract from Task 10:
`generate_confirm`, `generate_cancel`, `generate_error`, `generate_consent_blocked`,
`settings_melatonin_toggle`, `settings_caffeine_toggle`, `settings_pre_travel_toggle`,
`settings_naps_toggle`, `settings_quick_turnaround_override` (FR-14 Auto /
Force shift / Force anchor segmented control; always visible, engine ignores
it when the trip is not quick-turnaround eligible),
`now_current_action`, `now_next_action`, `timeline_list`,
`timeline_block_<i>`, `timeline_generate_plan`, `regenerate_plan`, `regenerate_confirm`,
`regenerate_cancel`, `tz_toggle`, `block_detail_sheet`, `sleep_duration_line`,
`legacy_plan_notice`, `legacy_plan_regenerate`, `invalid_profile_edit_profile`,
`invalid_profile_edit_cancel`.

## Notifications + platform channels (Task 12)

`lib/core/notifications/rolling_scheduler.dart` keeps the OS pending queue at ≤55 alerts + 1
sentinel (NFR-04): every future START transition for SEEK_LIGHT/AVOID_LIGHT/SLEEP/NAP/
MELATONIN/CAFFEINE_CUTOFF, every 15-min PRE_ALERT for AVOID_LIGHT/SLEEP, and a `WAKE` alert at
the end of each core `SLEEP` run compete for the 55 slots (earliest trigger first; pre-alerts
count against the same cap). Adjacent primary `SLEEP` blocks split only by a context change or
frozen boundary are coalesced into one core run: one START/pre-alert at run start and one
`WAKE` at run end (even when the following primary is `NEUTRAL`; `NAP` never emits `WAKE`),
keyed by the run's first block id. When a 56th
candidate exists, slot 56 is a sentinel at `candidate[55].trigger − 30 min` ("Open app to
load your next jet lag alerts") owned by that candidate's plan. Rows persist in
`scheduled_notifications` (`PRE_ALERT`/`START`/`WAKE`/`SENTINEL`; `WAKE` was introduced by the schema-v2
CHECK migration and is preserved through current schema v4); `os_notif_id`s are allocated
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

Platform setup: the clock/db_key/file_protection/notification_settings channels live in the local plugin package
`packages/jetlag_platform_plugin`, so GeneratedPluginRegistrant registers them on **every**
engine — the main engine and workmanager background isolates (the background top-up probes
the db_key channel first and refuses to open the DB writable if the key is unavailable, so
it can never create a plaintext file beside the encrypted one). iOS `AppDelegate` sets
`WorkmanagerPlugin.setPluginRegistrantCallback` (registers all plugins on the background
engine) and calls `registerLaunchHandlers()` for the UIScene lifecycle. `AndroidManifest.xml`
declares `POST_NOTIFICATIONS` + `SCHEDULE_EXACT_ALARM` (chosen over `USE_EXACT_ALARM` so
users can grant exact timing in Settings; denied → inexact + banner) +
`RECEIVE_BOOT_COMPLETED` and the plugin's two scheduled-notification receivers; notification permission is
requested at first plan generation — a one-time explainer sheet at generate-confirm
(`NotificationPermissionService.ensurePermissionForGeneration`, asked-flag persisted in
shared_preferences key `notif_permission_asked_v1`), never at cold launch — and denial
surfaces as the timeline `notification_permission_banner` with an Open-settings action
(Android app-notification-settings intent / iOS settings URL via the plugin's
`notification_settings` channel), re-checked on resume. iOS `Info.plist` carries `BGTaskSchedulerPermittedIdentifiers`
(`jetlag.rolling_top_up`) + `UIBackgroundModes` (fetch/processing) for the top-up; the
`UNUserNotificationCenter` delegate is set in `AppDelegate`. Local notifications need no
plist usage-description key (runtime authorization). Minimum iOS target is 15.0
(`Podfile` platform + `IPHONEOS_DEPLOYMENT_TARGET`, NFR-08).

Native builds verified on device in Task 14 (below); re-verify with:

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
packages/            circadian_engine: pure-Dart JFK/melatonin/bounded-sleep solver (sleep_policy,
                     post_pass, plan invariant validator), isolate facade +
                     jetlag_platform_plugin: clock/db_key/file-protection channels on every engine
test/                widget/unit tests, including test/onboarding_test.dart, test/timeline_test.dart,
                     test/tool for the gate tooling and test/data
tool/                cognitive-complexity gate (analyzer-based, no runtime deps) + airport seed generator
                     + jetlag_engine_cli (engine golden/latency/scenario harness: dart run tool/jetlag_engine_cli.dart golden)
assets/              bundled airport seed DB + DRAFT guidance cards (en)
scripts/             check.sh, coverage_gate.sh, complexity.sh, gate self-tests
.githooks/           pre-commit, pre-push (installed by make hooks)
.github/workflows/   ci.yml, e2e.yml, release.yml (signed Android releases)
docs/                design + implementation plan
android/ ios/        platform shells
```

## Known limitations

- **Release signing**: signed with the upload keystore described in
  "Release signing & publishing" (fingerprint and backup duties there). The
  keystore/passwords are never in the repo; without `android/key.properties`
  local release builds fall back to the debug key and must not be shipped.
- **Engine goldens are libm-pinned**: the frozen schedules in
  `packages/circadian_engine` were generated under Apple libm (macOS arm64)
  after the bounded sleep architecture + v1 engine change (engine `0.3.0`); the old
  fixtures that froze 14.5–16.5 h sleeps were deliberately regenerated and are
  not preserved as ground truth. On Linux x86_64 a last-ulp trig difference
  flips one horizon slot by an hour. CI therefore runs goldens on macos-15
  while the rest of the gate runs on ubuntu (`JETLAG_SKIP_UI_GOLDENS=1`). Local
  macOS-arm64 `scripts/check.sh` runs the full suite unchanged. The NFR-07
  determinism claim is downgraded accordingly: Apple-libm-pinned goldens plus
  on-device verification — cross-libm bit-identity is **not** claimed until
  quantization.
- **iOS/macOS CI legs are optional while runner capacity is unreliable**
  (user directive 2026-12-15): the macos-15 `engine goldens` job repeatedly
  failed to acquire a runner in the v1.0.1 CI runs, so it is
  `continue-on-error` and removed from branch-protection required contexts;
  the manual `ios-e2e` workflow job is likewise optional. The `ios simulator
  build` compile check passes promptly when acquired and **stays required**.
  Android proof remains required. Re-enable per
  [issue #2](https://github.com/sharmask7777/jetlag-manager/issues/2).
- **NFR-02 latency is host-measured only**: device latency is unmeasured; the
  cited figure is the host median (~127–129 ms across the Task 9 CLI sweeps,
  budget <250 ms), not an on-device guarantee.
- **Legacy plans are not auto-regenerated**: plans stamped by an engine older
  than `circadian_engine-0.4.0` stay viewable with an older-engine notice and
  regenerate action (they may contain unrealistic sleep lengths); replanning
  never freezes their prefix and requires the fresh-regeneration confirmation.
- **Sync cursor is in-memory**: `InMemorySyncCursorStore` loses the sync
  position on restart (replay is idempotent by design, but a persistent
  cursor store is a follow-up).
- **FR-13 caffeine cutoff is product-pending**: the normative ≤15% residual
  rule with the v0.3.0 4.5 h NORMAL half-life implies a ~14.2 h caffeine cutoff (~08:48 for a 23:00 bedtime),
  so `CAFFEINE_OK` windows are small. No code change in v1; user sign-off on
  this trade-off is pending (decision point, not a bug).
- **Pre-travel days are fixed**: the generate sheet (and onboarding) expose
  pre-travel adjustment on/off only; `PlanSettings.preTravelDays` is fixed
  at 3 with no UI control in v1.
- **Reference-data delta download is not implemented (§4.3)**: the manifest
  client parses/checks the manifest only; delta download plus atomic swap of
  the airport/tzdata reference DB are NOT implemented (there is no server in
  v1). The bundled seed is always used meanwhile.
- **Airport seed scope**: 328 curated major airports (`tool/airports_seed.json`
  → generated DB). Full-world import is a documented follow-up; unknown IATA
  codes surface typed errors, never fabricated locations.
- **SQLCipher migration gap**: installs created before the Task 12 key wiring
  hold a plaintext DB a keyed open cannot read. The app has not shipped, so
  the remedy is reinstall; a plaintext→encrypted migration is deferred.
- **NFR-06 device status**: Android Keystore custody and iOS Keychain +
  file-protection are wired and device-verified (forced workmanager run
  opened the same encrypted DB from the background engine; header inspected
  on-device). Desktop/test builds intentionally use the plaintext
  `NoDbKeyProvider` seam where no native channel exists.
- **Guidance copy is DRAFT** (`assets/copy/guidance_cards_en.json`):
  authored in-repo, pending user clinical review before release.
- **Cosmetic**: the timeline `Destination time` segment label wraps to two
  lines at 411 dp width. Readable and tap-correct; a shorter label is a
  copy change deferred to clinical review.

## Troubleshooting

- `flutter analyze` reports `Target of URI doesn't exist` after pulling: run
  `flutter pub get`.
- Pre-push is slow by design (it is the CI gate). For a quick local loop use
  `make analyze` / `make test`.
- Android build needs accepted SDK licences (`flutter doctor --android-licenses`) and a
  JDK 17 on `PATH`; the CI job pins Temurin 17.
