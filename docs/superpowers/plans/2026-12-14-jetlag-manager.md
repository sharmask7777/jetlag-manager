# Jetlag Manager Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the offline-first Timeshifter-equivalent Flutter app from `jetlag-manager-specs.md` V4 — pure-Dart circadian engine, Drift persistence, full UI, local notifications — with P0 lint/coverage/complexity gates and integration + Maestro E2E in pre-push/PR CI, pushed to `sharmask7777/jetlag-manager`.

**Architecture:** Flutter app (Riverpod + go_router) over a pure-Dart `packages/circadian_engine` package (zero Flutter imports, executed via `Isolate.run`); two Drift SQLite DBs (writable user DB + read-only airport reference DB); bundled IANA tzdata; rolling local-notification scheduler; §4 sync/flight-lookup as client interfaces only (no server).

**Tech Stack:** Flutter 3.50.3 / Dart 3.14.3, drift, sqlite3_flutter_libs, timezone, flutter_riverpod, go_router, flutter_local_notifications, workmanager, dio, uuid; dev: very_good_analysis, integration_test; Maestro 2.12.1; GitHub Actions.

**Spec:** `jetlag-manager-specs.md` (V4) + `docs/superpowers/specs/2026-12-14-jetlag-manager-design.md`

## Global Constraints

- All timestamps internally UTC epoch ms (`int64`); wall clocks are projections onto IANA zones.
- `sleep_start_min`/`sleep_end_min` 0–1439; `age_years` 18–100 (under 18 blocked with medical notice); chronotype ∊ {EXTREME_MORNING, MODERATE_MORNING, INTERMEDIATE, MODERATE_EVENING, EXTREME_EVENING}.
- Trips: 1–12 ordered legs; reject `arr_utc_ms <= dep_utc_ms`, duration <20 min or >22 h; layover >36 h splits segment (OUTBOUND/STOPOVER/HOMEBOUND).
- Solver: JFK RK4 Δt=0.1 h, μ=0.23, τx=24.2 h (±0.15 h extreme chronotypes), k=0.55, α0=0.05 min⁻¹, β=0.0075 min⁻¹, I0=9500 lux, p=0.5, G=33.75; beam width W=32, hourly decisions, amplitude guard r≥0.75.
- Melatonin: ≤1 dose/24 h, 0.5–3.0 mg IR only, forbidden in AIRPORT_TRANSIT and TAKEOFF_LANDING, ≤0.5 mg if >2 h before SLEEP, first enable requires contraindication acknowledgment.
- Caffeine: cutoff such that plasma at next core SLEEP ≤15% of peak, ≥6 h prior (half-life 3.5 h FAST / 5.0 NORMAL / 7.0 SLOW).
- Naps: 20–30 min or 90 min only when S(t)>0.65 and ending ≥4 h before next core SLEEP.
- Notifications: ≤55 pending + 1 sentinel (never exceed iOS 64). Clock guard warns on >5 min tamper.
- Latency <250 ms (p95) for 14-day 4-leg trip; bundled data <4 MB added; Android API 26+, iOS 15.0+; `flutter pub get && flutter run` zero-setup (NFR-08).
- Toolchain on this machine: `export PATH="$HOME/flutter/bin:$HOME/Library/Android/sdk/platform-tools:$PATH"` prefix for every flutter/dart/adb command; `maestro` and `gh` already on PATH.
- Guardrails (design §6): very_good_analysis + strict-casts/inference/raw-types, `flutter analyze --fatal-infos` zero warnings, format 100 cols `--set-exit-if-changed`, cognitive complexity fail >15 (>10 in engine), coverage ≥90% overall / ≥95% engine.

## Review Focus

1. **Unknown/corrupt airport or IATA not in reference DB** — reasonable expectation: leg builder shows a validation error, never crashes or silently accepts. Pinned in Task 7/9 tests.
2. **DST gap (spring-forward nonexistent) and overlap (fall-back ambiguous) wall times** — reasonable expectation: gap rejected, overlap prompts disambiguation. Pinned in Task 6 tests.
3. **Polar day/night + extreme chronotype solver runs** — reasonable expectation: no NaN/divergence, plan still produced. Pinned in Task 3/5 tests.
4. **Manual OS clock change >5 min mid-trip** — reasonable expectation: warning banner, no notifications fired at corrupted UTC. Pinned in Task 12 tests.
5. **Melatonin toggled without consent, or a dose landing in a transit window** — reasonable expectation: blocked/forbidden regardless of optimizer preference. Pinned in Task 4/8 tests.

---

### Task 1: Repo scaffold, guardrails, hooks/CI skeletons

**Files:**
- Create: `pubspec.yaml` (via `flutter create`), `analysis_options.yaml`, `.githooks/pre-commit`, `.githooks/pre-push`, `scripts/check.sh`, `scripts/coverage_gate.sh`, `scripts/complexity.sh`, `Makefile`, `.github/workflows/ci.yml`, `.github/workflows/e2e.yml`, `README.md`
- Modify: `pubspec.yaml` deps (spec §5.3 majors: riverpod ^2.6.0, go_router ^14.6.0, drift ^2.22.0, sqlite3_flutter_libs ^0.5.28, path_provider ^2.1.5, timezone ^0.10.0, flutter_local_notifications ^18.0.0, workmanager ^0.5.2, uuid ^4.5.1, dio ^5.7.0; dev: very_good_analysis, drift_dev, build_runner)

**Interfaces:**
- Produces: `make hooks` installs `.githooks/`; `scripts/check.sh` runs format+analyze+tests+coverage+complexity and exits non-zero on any failure (used by hooks and CI identically).

- [ ] **Step 1:** Scaffold in place (dir already holds spec/design): `flutter create --project-name jetlag_manager --org com.jetlagmanager .` then git-init, branch `main`.
- [ ] **Step 2:** Write failing gate: `scripts/check.sh` with `set -euo pipefail` calling the four gates; run it — expect FAIL (template app violates very_good_analysis / coverage).
- [ ] **Step 3:** Pin deps, write `analysis_options.yaml` (very_good_analysis include; analyzer strict-* true; exclude `**/*.g.dart`, build), hooks (pre-commit: format+analyze on staged; pre-push: full `scripts/check.sh`, then Maestro smoke if device present unless `JETLAG_SKIP_MAESTRO=1`), CI workflows (PR: check.sh + builds; nightly: e2e full).
- [ ] **Step 4:** `flutter pub get && dart format . && flutter analyze --fatal-infos` — expect: analyze clean on template code.
- [ ] **Step 5:** Commit `chore: scaffold flutter app with P0 guardrails, hooks, CI`.

### Task 2: Engine models + physics (JFK, Process S/caffeine, melatonin PK)

**Files:**
- Create: `packages/circadian_engine/pubspec.yaml`, `lib/circadian_engine.dart`, `lib/src/models.dart` (Chronotype, Sex, CaffeineMetabolism, ProfileSnapshot, FlightLegUtc, ActionType, ActionBlock, PlanResult, EngineState), `lib/src/jfk_oscillator.dart`, `lib/src/sleep_caffeine.dart`, `lib/src/melatonin_pk.dart`
- Test: `packages/circadian_engine/test/jfk_oscillator_test.dart`, `sleep_caffeine_test.dart`, `melatonin_pk_test.dart`

**Interfaces:**
- Produces: `JfkOscillator({required double tauXh})` with `EngineState step(EngineState s, double lightLux, double dtH, double melatoninEffect)`; `SleepCaffeine.advanceS(double s, bool asleep, double dtH)`; `MelatoninPk` 3-compartment step + `effect(H2)`. Constants exactly per spec §2.1–2.3.

- [ ] **Step 1:** Write failing tests: 14-day habitual spin-up settles on limit cycle (r≥0.75, CBTmin phase π within tolerance); S rises in wake (τw=18.2) and decays in sleep (τs=4.2); caffeine 80 mg dose decays to ≤15% by 6 h (NORMAL); melatonin oral dose peaks 45–60 min.
- [ ] **Step 2:** Run `dart test` in package — expect FAIL (files missing).
- [ ] **Step 3:** Implement RK4 Δt=0.1 h with Process L (`dn/dt`, α(I)=α0(I/I0)^p, α=0 in SLEEP), B=G·α(1−n)(1−0.4x)(1−0.4xc); Process S; caffeine 1-compartment ka=2.0, ke=ln2/t½; melatonin H1/H2/H3 with light suppression (1−mB).
- [ ] **Step 4:** Run tests — expect PASS; run format/analyze in package — clean.
- [ ] **Step 5:** Commit `feat(engine): JFK oscillator, Process S/caffeine, melatonin PK`.

### Task 3: Solar ephemeris + context mask

**Files:**
- Create: `lib/src/solar_ephemeris.dart`, `lib/src/context_mask.dart`
- Test: `test/solar_context_test.dart`

**Interfaces:**
- Consumes: Task 2 models. Produces: `double solarElevationDeg({required double latDeg, required double lonDeg, required int utcMs})`; `ContextMask.forSlot({required DateTime slotUtc, required List<FlightLegUtc> legs, required double lat, required double lon}) -> ContextEnv` (+ lux bounds per spec §2.4).

- [ ] **Step 1:** Failing tests: Tromsø (69.6°N) June solstice noon elevation >0 (midnight sun, no NaN), December solstice <0 (polar night); mask classifies dep−120m…dep as AIRPORT_TRANSIT, dep+30m…arr−30m IN_FLIGHT, first/last 30 min TAKEOFF_LANDING.
- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3:** Implement NOAA declination/hour-angle elevation (no acos sunrise formulas); `clamp(10000·sinθ,500,10000)` day lux, transit avoid-light floor 50 lux, sleep/melatonin forbidden sets per context.
- [ ] **Step 4:** Run — PASS, incl. polar cases.
- [ ] **Step 5:** Commit `feat(engine): polar-safe solar elevation + context mask`.

### Task 4: Beam-search solver (practicality filter)

**Files:**
- Create: `lib/src/beam_search_solver.dart`, `lib/src/post_pass.dart` (smoothing, naps, caffeine markers, melatonin placement)
- Test: `test/beam_search_solver_test.dart`

**Interfaces:**
- Consumes: Tasks 2–3. Produces: `class CircadianBeamSolver { PlanResult solve(SolverInput input); }` where `SolverInput{ProfileSnapshot profile, List<FlightLegUtc> legs, int nowUtcMs, bool replanFromNow}`; `PlanResult{List<ActionBlock> blocks, List<StateCheckpoint> checkpoints, Strategy strategy}`. Every 30-min slot gets exactly one primary photic state (FR-09); SLEEP blocks carry dark-fallback guidance (FR-10).

- [ ] **Step 1:** Failing tests on a BLR→SFO fixture: no MELATONIN in transit/takeoff; dose ≤0.5 mg when >2 h before SLEEP; ≤1 dose/24 h; CAFFEINE_OK only in high-S wake blocks and CUTOFF ≥6 h before core sleep with ≤15% residual; NAP only when S>0.65 and ≥4 h before core sleep; blocks consolidate (no <60 min fragments post-smoothing); replan mode preserves blocks before `nowUtcMs` bit-identically (FR-07).
- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3:** Implement: 14-day spin-up, hourly beam W=32 over {SEEK_LIGHT, AVOID_LIGHT, SLEEP, NEUTRAL} (+MELATONIN when allowed), cost J exactly per spec §2.4 (phase dist, amplitude guard, sleep debt, context penalty, switch penalty); post-pass merges <60 min, layers naps/caffeine/melatonin per rules above.
- [ ] **Step 4:** Run — PASS.
- [ ] **Step 5:** Commit `feat(engine): constrained beam-search solver + post-pass rules`.

### Task 5: Quick turnaround + Isolate facade + golden/latency tests

**Files:**
- Create: `lib/src/quick_turnaround.dart`, `lib/src/solver_facade.dart` (`Future<PlanResult> computePlanOffline(SolverInput)` via `Isolate.run`)
- Test: `test/quick_turnaround_test.dart`, `test/golden_trips_test.dart`, `test/latency_test.dart`

**Interfaces:**
- Consumes: Task 4. Produces: `Strategy evaluateQuickTurnaround(...)` returning QUICK_TURNAROUND_ANCHOR when anchor cost <0.85×shift (§2.5), else SHIFT_ADVANCE/SHIFT_DELAY.

- [ ] **Step 1:** Failing tests: 48 h round trip within ±1 tz picks Anchor at ≥15% advantage; 5-day stay picks Shift; golden fixtures (3 named trips incl. DST-crossing) bit-identical across two runs (NFR-07); 14-day 4-leg solve <250 ms on host (NFR-02 proxy, marked with generous CI factor documented in test).
- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3:** Implement dual-simulation comparator (target-phase home-locked vs destination-shifted; wakefulness enforcement 09:00–18:00 destination for Anchor); facade isolates execution; freeze golden files.
- [ ] **Step 4:** Run full package tests + engine coverage ≥95% — PASS.
- [ ] **Step 5:** Commit `feat(engine): quick-turnaround comparator, isolate facade, golden tests`.

### Task 6: Time layer — tz resolver + DST validation

**Files:**
- Create: `lib/core/time/tz_resolver.dart`, `lib/core/time/clock_skew_guard.dart` (pure logic part; platform channel in Task 12), `lib/core/time/dst_validation.dart`
- Test: `test/core/tz_resolver_test.dart`, `test/core/clock_skew_guard_test.dart`

**Interfaces:**
- Produces: `TzResolution resolveWall({required String ianaTz, required String wallIso, tzdataVersion})` returning sealed result: `Resolved(utcMs, offsetMin)` | `NonexistentTime` | `AmbiguousTime(List<int> candidatesUtcMs)`; `validateLeg(...)` enforcing FR-04 (>20 min, <22 h, arr>dep). Consumed by trip builder (Task 9) and repositories (Task 7).

- [ ] **Step 1:** Failing tests: Asia/Kolkata wall → correct UTC; America/New_York 2026-03-08T02:30 → NonexistentTime; 2026-11-01T01:30 → AmbiguousTime(2); 10-min flight rejected; clock guard: 6-min wall jump vs monotonic delta → tamper=true, 3-min → false.
- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3:** Implement with `timezone` pkg bundled tzdata (never OS tables); dual-store wall+UTC+offset+tzdata_version per leg.
- [ ] **Step 4:** Run — PASS.
- [ ] **Step 5:** Commit `feat(core): tz resolver with DST gap/overlap validation + clock guard logic`.

### Task 7: Drift databases + repositories + airport seed DB

**Files:**
- Create: `lib/data/db/app_database.dart` (§3.2 tables verbatim), `lib/data/db/airport_database.dart` (§3.1), `lib/data/repositories/{trip,plan,airport,profile}_repository.dart`, `tool/build_airports_db.dart`, `assets/db/airports_ref_v1.sqlite`, `assets/copy/guidance_cards_en.json`
- Test: `test/data/repositories_test.dart`, `test/data/airport_seed_test.dart`

**Interfaces:**
- Consumes: Task 6 (leg UTC resolution), Task 2 models. Produces: `TripRepository` CRUD with soft-delete + revision bumps + outbox enqueue (Task 13); `AirportRepository.byIata(String) -> Airport?`; both DBs open via Drift with schemas generated by build_runner.

- [ ] **Step 1:** Failing tests: in-memory DB round-trips profile/trip/legs/plan/blocks/checkpoints; FK cascade deletes blocks with plan; unknown IATA returns null (Review Focus 1); seed DB opens read-only, contains BLR/SFO/NRT with tz+lat/lon, file <4 MB.
- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3:** Implement tables/checks/indexes exactly per §3; seed generator writes SQLite via tool (curated major-airport dataset in-repo JSON; documented follow-up for full-world import); guidance cards JSON keyed by `guidance_code`.
- [ ] **Step 4:** Run — PASS; `flutter pub run build_runner build` committed `.g.dart`.
- [ ] **Step 5:** Commit `feat(data): drift user+airport DBs, repositories, airport seed`.

### Task 8: App shell + onboarding

**Files:**
- Create: `lib/main.dart`, `lib/app.dart`, `lib/core/router.dart`, `lib/features/onboarding/onboarding_screen.dart`, `lib/features/onboarding/melatonin_consent.dart`, `lib/core/providers.dart` (Riverpod: db, repositories, clock guard)
- Test: `test/onboarding_test.dart`

**Interfaces:**
- Consumes: Tasks 6–7. Produces: go_router routes `/onboarding`, `/trips`, `/trips/:id`, `/trips/:id/plan`, `/survey/:planId`; onboarding writes `user_profiles`, blocks age<18 with medical notice, requires consent timestamp before melatonin toggle persists (FR-01/02/12).

- [ ] **Step 1:** Failing widget tests: age 17 → blocked message; valid baseline saves; melatonin enable without consent → consent sheet required and `melatonin_consent_utc` set on acknowledge; ACTIVE plan settings locked until regenerate confirm (FR-02).
- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3:** Implement Material 3 screens with `Semantics(identifier:)` on all Maestro-targeted controls (`onboarding_age`, `onboarding_save`, `melatonin_toggle`, `consent_acknowledge`, …) — identifiers are the Maestro contract (Task 14).
- [ ] **Step 4:** Run — PASS + golden screenshot test for onboarding.
- [ ] **Step 5:** Commit `feat(ui): app shell, router, onboarding with consent gate`.

### Task 9: Trip builder

**Files:**
- Create: `lib/features/trip_builder/trip_builder_screen.dart`, `lib/features/trip_builder/leg_form.dart`, `lib/features/trip_builder/flight_lookup_field.dart`
- Test: `test/trip_builder_test.dart`

**Interfaces:**
- Consumes: Tasks 6–7, 13's `FlightLookupService` interface (defined here as abstract with fake; Task 13 provides Dio impl). Produces: 1–12 legs offline, IATA autocomplete from airport DB, wall-clock pickers validated via `TzResolver`, disambiguation dialog on AmbiguousTime, >36 h layover segment split (FR-03/04/05), lookup timeout>4 s/offline → manual fallback preserving form state (FR-06).

- [ ] **Step 1:** Failing tests: add 2 legs persists wall+UTC; DST-gap leg shows rejection; ambiguous shows picker and stores chosen offset; 40 h layover creates STOPOVER segment; fake lookup timeout keeps entered origin.
- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3:** Implement builder UI + validation wiring; `Semantics` ids: `trip_add_leg`, `leg_origin`, `leg_dest`, `leg_save`, `trip_generate_plan`.
- [ ] **Step 4:** Run — PASS.
- [ ] **Step 5:** Commit `feat(ui): offline trip builder with DST validation + segment splitting`.

### Task 10: Plan generation wiring + timeline (Now view, full timeline, education cards)

**Files:**
- Create: `lib/features/timeline/now_view.dart`, `lib/features/timeline/timeline_screen.dart`, `lib/features/timeline/block_detail_sheet.dart`, `lib/core/plan_controller.dart`
- Test: `test/timeline_test.dart`

**Interfaces:**
- Consumes: Tasks 4–5 facade, 7 plan repo. Produces: `PlanController.generate(tripId)` → isolate solve → persist plan/blocks/checkpoints atomically, snapshot settings immutable (FR-02); timeline renders all blocks, TZ toggle HOME/DESTINATION/AUTO re-labels only (FR-15); tap block → detail sheet with instructions+rationale+tips from guidance JSON (FR-16); SLEEP cards show dark fallback text (FR-10).

- [ ] **Step 1:** Failing tests: generate on fixture trip persists current plan with locked snapshot; Now view shows current+next action for fake clock; TZ toggle changes labels not block UTC; detail sheet contains guidance_code text.
- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3:** Implement controller + both views; Semantics ids `now_current_action`, `tz_toggle`, `timeline_list`.
- [ ] **Step 4:** Run — PASS.
- [ ] **Step 5:** Commit `feat(ui): plan generation + Now view/full timeline + education cards`.

### Task 11: Disruption replanning + adherence logging

**Files:**
- Create: `lib/features/disruption/disruption_modal.dart`, `lib/features/timeline/adherence_controls.dart`
- Test: `test/disruption_test.dart`

**Interfaces:**
- Consumes: Tasks 4 (replanFromNow + checkpoints), 7. Produces: edit/cancel/insert leg → re-solve from latest checkpoint ≤ now (FR-07, past preserved); adherence FOLLOWED/PARTIAL/SKIPPED writes block + outbox row (FR-18).

- [ ] **Step 1:** Failing tests: delay leg 3 h → blocks before now unchanged, later blocks recomputed; canceled leg excluded; adherence writes status+timestamp.
- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3:** Implement modal + replan call with checkpoint resume; adherence UI on blocks.
- [ ] **Step 4:** Run — PASS.
- [ ] **Step 5:** Commit `feat(ui): disruption replanning from checkpoints + adherence logging`.

### Task 12: Notifications + platform channels (clock guard native side)

**Files:**
- Create: `lib/core/notifications/rolling_scheduler.dart`, `android/.../ClockChannel.kt` (or MainActivity method channel), `ios/Runner/AppDelegate.swift` monotonic bridge; modify `AndroidManifest.xml` (POST_NOTIFICATIONS, SCHEDULE_EXACT_ALARM), `Info.plist` notification usage
- Test: `test/notifications/rolling_scheduler_test.dart` (fake plugin)

**Interfaces:**
- Produces: `RollingScheduler.reconcileQueue()` — earliest 55 transitions + sentinel at slot55−30 min, `notif_kind` PRE_ALERT(−15 min for AVOID_LIGHT/SLEEP)/START/SENTINEL persisted in `scheduled_notifications` (NFR-04, FR-17); exact→inexact fallback banner; `ClockSkewGuard.checkNow()` via MethodChannel (`SystemClock.elapsedRealtime` / `ProcessInfo.systemUptime`) feeding Task 6 logic (NFR-05). Reconcile on resume, plan edits, workmanager 12 h.

- [ ] **Step 1:** Failing tests (fake notifications plugin + fake channel): 80 future transitions → exactly 56 pending (55+sentinel); pre-alerts generated for SLEEP/AVOID_LIGHT only; denied exact alarm → inexact mode flag; skew 6 min → banner state.
- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3:** Implement scheduler + channels + permissions + workmanager callback.
- [ ] **Step 4:** Run — PASS; `flutter build apk --debug` succeeds (needs Android licenses/cmdline-tools — if doctor blocks, record exact commands in README, don't fake it).
- [ ] **Step 5:** Commit `feat(platform): rolling notification scheduler + clock-skew channel`.

### Task 13: Survey + sync/flight-lookup clients + CLI harness

**Files:**
- Create: `lib/features/survey/survey_screen.dart`, `lib/data/sync/sync_service.dart`, `lib/data/sync/flight_lookup_service.dart`, `tool/jetlag_engine_cli.dart`
- Test: `test/survey_test.dart`, `test/sync_service_test.dart`, `tool/jetlag_engine_cli_test.dart` (or integration via `dart run`)

**Interfaces:**
- Produces: survey (1–5 Likert, adherence %, melatonin used) queued to outbox (FR-18); `SyncService.pushOutbox()/pullChanges(cursor)` implementing §4.2 shapes with Idempotency-Key=outbox UUIDv7, revision conflicts per spec resolution; `FlightLookupService.lookup(carrier, number, depDate)` §4.1 with 4 s timeout; CLI: `dart run tool/jetlag_engine_cli.dart golden|latency|scenario <name>` prints PASS/FAIL + JSON (CLI-Anything-pattern harness, design §3).

- [ ] **Step 1:** Failing tests: survey persists + enqueues; sync fake server applies mutation, conflict returns server revision; lookup timeout surfaces typed fallback exception; CLI `golden` exits 0.
- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3:** Implement Dio clients behind interfaces (fakes in tests; no server shipped), survey UI (`survey_severity`, `survey_submit` ids), CLI harness.
- [ ] **Step 4:** Run — PASS.
- [ ] **Step 5:** Commit `feat: survey, sync/flight-lookup clients, engine CLI harness`.

### Task 14: Integration tests, Maestro flows, full gate wiring, push

**Files:**
- Create: `integration_test/app_flow_test.dart`, `.maestro/smoke_onboarding.yaml`, `.maestro/smoke_trip_to_plan.yaml`, `.maestro/full_timeline_tz.yaml`, `scripts/e2e_android.sh`, `scripts/e2e_ios.sh`; modify `.github/workflows/{ci,e2e}.yml`, `.githooks/pre-push`, `README.md`
- Test: the integration/Maestro suites themselves.

**Interfaces:**
- Consumes: all prior tasks. Produces: `integration_test` full journey (onboarding→2-leg trip→plan→Now→disruption→survey, no network); Maestro smoke (Android PR-blocking, iOS nightly/manual, full nightly) using `Semantics.identifier` ids from Tasks 8–13; pre-push runs check.sh + Maestro smoke when device available; CI uploads Maestro artifacts `if: always()`.

- [ ] **Step 1:** Write `integration_test` first — expect FAIL on any missing Semantics id/flow gap.
- [ ] **Step 2:** Run on available device/emulator: `flutter test integration_test -d <device>` — fix until PASS. Boot Android emulator via `adb`/emulator (create AVD if none; document). iOS: boot available sim (`xcrun simctl boot 9F4BEC50-…` iPhone 17) or document runtime gap honestly.
- [ ] **Step 3:** Author Maestro flows (`launchApp clearState`, `tapOn id:`, `assertVisible`); run `maestro test .maestro --include-tags=smoke` locally — PASS required.
- [ ] **Step 4:** Verify P0 enforcement negatively: introduce a deliberate lint error + a deliberately failing Maestro assertion on a scratch branch — pre-push MUST block, CI MUST go red; revert both. Then run full `scripts/check.sh` green; coverage ≥90/≥95 confirmed from lcov summary.
- [ ] **Step 5:**Enable branch protection via `gh api` (required checks: analyze/format/unit/coverage/android-build/maestro-smoke) if token scope permits, else document exact settings in README. Push `main` to `sharmask7777/jetlag-manager`; open PR from a `dev` snapshot branch? No — single `main` push + verify CI green on remote; report URLs. Commit `test: integration + Maestro E2E, gated hooks/CI`.

---

## Self-Review (writing-plans checklist)

1. **Spec coverage:** FR-01→T8, FR-02→T8/T10, FR-03/04→T6/T9, FR-05→T9, FR-06→T9/T13, FR-07→T11, FR-08→T4/T5, FR-09/10→T4/T10, FR-11→T4, FR-12→T4/T8, FR-13→T4/T2, FR-14→T5, FR-15/16→T10, FR-17→T12, FR-18→T11/T13. NFR-01→T14 (airplane-mode journey), NFR-02→T5, NFR-03→T7, NFR-04/05→T12, NFR-06→T7 (file-level encryption documented; SQLCipher deferred — see note), NFR-07→T5, NFR-08→T1/T12 build checks.
2. **Step scan:** each step one action; code steps give signatures/constants, bodies left to implementer where tests determine behavior. No TBD lines.
3. **Type consistency:** `SolverInput/PlanResult/ActionBlock` (T4) consumed unchanged in T5/T10/T11; `TzResolution` (T6) consumed in T9; Semantics ids defined at creation tasks, consumed in T14.
4. **Review Focus:** 5 items listed; tests pinned in T3/T4/T5 (polar), T6 (DST/skew), T7/T9 (unknown IATA), T8/T4 (melatonin), T12 (skew/scheduler cap).
5. **Proportion:** plan is directives + signatures, not code transcripts.

**Known deferrals (explicit, not silent):** full-world airport dataset — seed covers major airports, generator documented; iOS Maestro in PR CI — nightly/manual per design §7.4 cost rationale.

**Builder-check resolutions (design §9a, user-approved 2026-12-14 — binding on all tasks):** goldens calibrated to published anchors with stated tolerances (gap constants from JFK99/St.Hilaire07/Serkh&Forger14), NFR-07 = exact schedule + 1e-9 floats; solver decisions at 30-min steps, NFR-02 hard gate; `solve(trip)` per-segment plans with chained state; NFR-06 minimal form in Task 7/12 (iOS file protection, Android SQLCipher iff NFR-03/08 hold, unreadable-without-key test); guidance copy authored DRAFT in Task 7/10.
