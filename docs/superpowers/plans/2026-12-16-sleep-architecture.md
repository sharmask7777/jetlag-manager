# Bounded Sleep Architecture Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace solar-night/free SLEEP with a bounded, profile-anchored sleep opportunity and hard sleep invariants across the engine, quick-turnaround comparator, plans, notifications, and UI, with regenerated goldens and regression tests proving 14–16 h sleeps are impossible.

**Architecture:** Extend `circadian_engine` with a pure `sleep_policy.dart` (4–12 h profile validation, clamped 6–9.5 h target, slot caps, opportunity predicate) and thread a `SleepBudget`/opportunity policy into `_Prepared`/`_Slot`/`_BeamNode`. The beam refuses out-of-opportunity/hard-cap SLEEP transitions, adds opportunity-wake/oversleep costs, shares effective-now horizon clamping with quick turnaround, and validates every returned plan. Post-pass, quick-turnaround M_total, block splitting, app PlanController/Timeline, rolling notifications (`WAKE`), and block-detail/onboarding UI follow. Spec, README, versions, and goldens are updated last.

**Tech Stack:** Flutter 3.50.3 / Dart 3.14.3, pure-Dart `circadian_engine`, Drift, flutter_local_notifications, Riverpod/go_router, existing `scripts/check.sh` gate chain.

**Spec:** `docs/superpowers/specs/2026-12-16-sleep-architecture-design.md`

## Global Constraints

- Engine is pure Dart, zero Flutter imports, deterministic bit-identical two-run output (NFR-07); `planEngineVersion` and `packages/circadian_engine/pubspec.yaml` bump together to `0.2.0`.
- Project gates: `scripts/check.sh` must pass (format 100 cols, `flutter analyze --fatal-infos`, root tests + >=90% coverage, `scripts/package_gate.sh` engine tests + >=95% coverage, complexity <=15 app / <=10 engine). Run it before every task commit; fix failures before review.
- NFR-02: 14-day 4-leg latency median < 250 ms; do not relax latency/coverage/complexity gates.
- Hard sleep bounds from design §5.1: profile window 4–12 h; target clamp 6–9.5 h; max continuous SLEEP `min(10 h, target + 1.5 h)`; max rolling-24 h SLEEP `min(11 h, target + 2 h)`; all floor to whole 30-min slots.
- SLEEP forbidden in transit/takeoff contexts and outside the shifted sleep opportunity except `IN_FLIGHT`; SLEEP vs dark wake (`AVOID_LIGHT`) must stay distinct. FR-10 exact string unchanged: `'If unable to sleep, remain in darkness / keep eye mask on'`.
- Fresh horizon clamps to `now`; legacy engine-version plans are never frozen/replayed (prompt fresh regeneration); notifications remain <=55 pending + 1 sentinel, exact→inexact behavior unchanged; WAKE only at end of contiguous core SLEEP runs.
- Subagents work in the isolated worktree and never dispatch subagents; every task commits its own changes and reports test evidence.

## Review Focus

1. **Old-engine saved plan or oversized frozen prefix:** opening/replanning must not preserve a 14–16 h sleep; prompt fresh solve from now, never return an invariant-violating plan. Pinned in Tasks 3, 6, 8.
2. **Invalid persisted/synced profile window (<4 h or >12 h):** generation is blocked with a typed profile-window error and edit path; no engine `ArgumentError` crash leaks to UI. Pinned in Tasks 1, 6, 8.
3. **Polar night / midnight-sun trip:** no multi-day sleep, no near-zero sleep collapse; sleep follows profile-clock opportunity, not solar elevation. Pinned in Task 3.
4. **Red-eye / in-flight rest vs hard opportunity:** in-flight sleep remains available within caps; transit/takeoff stay forbidden; no unbounded in-flight block. Pinned in Task 3.
5. **Off-grid opportunity boundaries, half-hour TZ, and quick-turnaround boundary stays:** midpoint slot membership is deterministic; Home-Anchor business hours are hard no-sleep; sleep-excess cannot make a longer-sleeping plan win. Pinned in Tasks 3–4.

---

### Task 1: Pure sleep policy, profile window validation, constants

**Files:**
- Create: `packages/circadian_engine/lib/src/sleep_policy.dart`
- Modify: `packages/circadian_engine/lib/circadian_engine.dart`, `packages/circadian_engine/lib/src/beam_search_solver.dart` (`_validateProfile`)
- Test: `packages/circadian_engine/test/sleep_policy_test.dart`, existing `beam_search_solver_test.dart` validation cases, `models_test.dart` if helper export asserted

**Interfaces:**
- `const int minHabitualSleepMin = 240; const int maxHabitualSleepMin = 720;`
- `const int minTargetSleepMin = 360; const int maxTargetSleepMin = 570;`
- `const int sleepPolicySlotMs = 1800000; const int rollingSleepWindowSlots = 48;`
- `bool isValidSleepWindow(int sleepStartMin, int sleepEndMin)`
- `int habitualSleepDurationMin(int sleepStartMin, int sleepEndMin)`
- `class SleepBudget { const SleepBudget({required this.targetSleepMin, required this.maxContinuousSleepSlots, required this.maxRolling24hSleepSlots}); final int targetSleepMin; final int maxContinuousSleepSlots; final int maxRolling24hSleepSlots; int get maxContinuousSleepMs; int get maxRolling24hSleepMs; }`
- `SleepBudget sleepBudgetForWindow({required int sleepStartMin, required int sleepEndMin})` — throws `ArgumentError` unless `isValidSleepWindow`; `targetSleepMin = habitual.clamp(360, 570)`; `maxContinuousSleepSlots = (min(600, target+90) / 30).floor()`; `maxRolling24hSleepSlots = (min(660, target+120) / 30).floor()`.
- `bool isInSleepOpportunity({required int slotMidMs, required int homeOffsetMin, required int sleepStartMin, required int targetSleepMin, required double targetDeltaH})` — shifted local clock = `homeLocal + delta?` Implement exact design §5.2: target local minute = `(homeLocalMinute - targetDeltaH*60)` at slot midpoint; membership in `[sleepStartMin, sleepStartMin+targetSleepMin)` modulo 24 h at millisecond precision.

- [ ] Step 1: Write failing tests in `sleep_policy_test.dart`: 4 h and 12 h accepted; 3 h 59 m, 12 h 1 m, equal endpoints rejected; 4 h→6 h and 12 h→9.5 h target clamps; caps for 6/8/9.5 h targets; opportunity membership at shifted start/end, wrap past midnight, half-hour offsets and non-grid midpoint; update validation test expecting `ArgumentError` for 23 h 59 m profile window.
- [ ] Step 2: Run `cd packages/circadian_engine && dart test test/sleep_policy_test.dart test/beam_search_solver_test.dart` — expect FAIL (new file/missing validation).
- [ ] Step 3: Implement `sleep_policy.dart`, export in `circadian_engine.dart`, call `sleepBudgetForWindow` in `_validateProfile`; keep error types `ArgumentError` with clear messages.
- [ ] Step 4: Run package tests/analyze/coverage (`scripts/package_gate.sh`) and `scripts/check.sh` — PASS; commit `feat(engine): add validated sleep budget and opportunity policy`.

---

### Task 2: Effective-now horizon clamp shared by solver and quick turnaround

**Files:**
- Modify: `packages/circadian_engine/lib/src/beam_search_solver.dart`, `packages/circadian_engine/lib/src/quick_turnaround.dart`
- Test: `packages/circadian_engine/test/beam_search_solver_test.dart`, `quick_turnaround_test.dart`, create `packages/circadian_engine/test/short_notice_test.dart`

**Interfaces:**
- Export `int effectiveHorizonStartMs(SolverInput input)` and `int effectiveHorizonEndMs(SolverInput input)` from `beam_search_solver.dart`:
  - `shiftStart = legs.first.depUtcMs - preDays*dayMs`; `desired = floorSlot(shiftStart)`; `nowStart = ceilSlot(input.nowUtcMs)`; `effectiveHorizonStartMs = max(desired, nowStart)`; `effectiveHorizonEndMs = ceilSlot(last.arrUtcMs + 7*dayMs)`.
- `_Prepared.from` builds slots from `effectiveHorizonStartMs`; target ramp shift start = `max(originalShiftStart, effectiveHorizonStartMs)`; `spinUpCircadian` ends at effective horizon; initial prev action uses effective horizon local minute.
- `integratedMisalignmentTotal` uses `effectiveHorizonStartMs` for spin-up/`phi0` and same target preparation as solver; no solver/comparator drift.

- [ ] Step 1: Write failing tests in `short_notice_test.dart`: fresh solve with `now = dep - 12 h`/`now = dep + 2 h` has no primary start before `now`, horizon starts at exact ceil slot, target ramp starts at effective horizon rather than treating omitted pre-travel as complete; normal future `now` fixture unchanged; `replanFromNow=true` with no prior same; quick-turnaround `phi0`/ratio uses effective horizon (compare direct prepared behavior qualitatively).
- [ ] Step 2: Run `dart test test/short_notice_test.dart test/beam_search_solver_test.dart test/quick_turnaround_test.dart` — expect FAIL.
- [ ] Step 3: Implement shared effective horizon helpers and replace private horizon/now calculations in solver, `_targetSpec`, and `quick_turnaround.dart`; keep past-horizon validation semantics documented (`now > horizonEnd` still clamps/throws as currently appropriate; test).
- [ ] Step 4: Run package gate + `scripts/check.sh` — PASS; commit `fix(engine): clamp fresh horizons to now and share effective timeline`.

---

### Task 3: Sleep-aware beam, post-pass, invariant validator, goldens + scenario suite

**Files:**
- Modify: `packages/circadian_engine/lib/src/beam_search_solver.dart`, `post_pass.dart`
- Test: create `packages/circadian_engine/test/sleep_architecture_test.dart`; update `beam_search_solver_test.dart`, `post_pass`/`solver_facade_test.dart`, `golden_trips_test.dart`; regenerate `packages/circadian_engine/test/fixtures/*.json`
- Create: `packages/circadian_engine/tool/generate_goldens.dart` unchanged; run it

**Interfaces:**
- `SolverWeights` adds `final double wakeInOpportunity` (default 0.5) and `final double oversleep` (default 4.0), validated finite >=0.
- `_Slot` adds `final bool inSleepOpportunity; final bool sleepAllowed;` where `sleepAllowed = inSleepOpportunity || env == ContextEnv.inFlight`, excluding existing `ContextMask.sleepForbidden(env)`. Opportunity computed as in design §5.2 using `_targetDeltaAt(target, startMs)` converted rad→h (`rad * 12 / pi`) and `SleepBudget` from `_Prepared.from`.
- `_BeamNode` adds `final int sleepRunSlots; final int rollingSleepSlots; final int recentSleepMask;` (48-bit int mask of SLEEP slots; update `((mask << 1) | sleepBit) & ((1<<48)-1)`; rolling count = popcount or maintained count after shift).
- `_expand` computes next sleep history and returns `PriorPlanMismatchError` when a frozen prior action would violate hard sleep bounds/opportunity (legacy prefix falls to fresh confirm), otherwise null/skips infeasible candidates; reject SLEEP when `!sleepAllowed`, forbidden context, `sleepRunSlots+1 > maxContinuousSleepSlots`, or `rollingSleepSlots+1 > maxRolling24hSleepSlots`.
- `_bucketKey` includes coarse `sleepRunBucket` and `rollingSleepBucket` derived from slot caps; keep width 32.
- `_slotCost` replaces old solar-daytime sleep context ramp with: wake action during permitted sleep-opportunity slot costs `w.wakeInOpportunity`; oversleep cost `w.oversleep * max(0, rollingSleepH - targetSleepH)` (use slot count × 0.5 h; for NAP later validator uses actual). Keep in-flight sleep discomfort, switch penalty, phase/amplitude/sleepDebt. `ContextMask` solar env still selects lux bounds only.
- `PostPass.smoothPrimary` and `PostPass.insertNaps` gain `required List<bool> sleepAllowed`, `required List<bool> inSleepOpportunity`, `required SleepBudget sleepBudget` (or an equivalent `List<SlotSleepPolicy>`); smoothing never flips to SLEEP where forbidden/out of opportunity or beyond continuous/rolling caps; naps count in rolling 24 h cap. Update existing direct PostPass tests with permissive slot lists where testing unrelated behavior.
- Export `class PlanInvariantError extends StateError { new(super.message); }` and `void validatePlanResult(PlanResult plan, SolverInput input)` from `beam_search_solver.dart`; `solve()` calls it before returning. Validate: contiguous full-horizon primary tiling; single context per primary block; all SLEEP/NAP allowed and within opportunity/in-flight; continuous/rolling caps; no fresh block before effective horizon; overlay forbidden/spacing/dose checks mirrored from existing contract; throw descriptive `PlanInvariantError`.
- First-run goldens: `dart run tool/generate_goldens.dart` after tests pass; review diff for bounded durations.

- [ ] Step 1: Write failing tests in `sleep_architecture_test.dart`:
  - `validatePlanResult` rejects synthetic out-of-opportunity SLEEP, max-continuous overflow (e.g. >9.5 h for 8 h target), rolling-24h overflow, sleep in transit, gap/overlap, and non-uniform context block; accepts current valid plans.
  - Canonical `BLR→SFO` and `LHR→SFO` fixtures no longer contain > hard cap SLEEP, every SLEEP within opportunity or in-flight, total rolling sleep <= cap, validator passes; golden fixtures regenerated and `golden_trips_test` exact match passes.
  - Polar night `LHR→TOS` (Dec) and midnight sun `LHR→LYR` (Jun, custom locations in test): no multi-day SLEEP, max block <= cap, daily rolling sleep within bounds and not near-zero; validator passes.
  - Profile variants: 4 h sleeper, 12 h sleeper, night-shift 09:00–17:00 sleeper, extreme morning/evening: sleep windows follow shifted profile opportunity; caps hold; invalid windows throw `ArgumentError`.
  - Red-eye `JFK→LHR` overnight and `BLR→SFO` overnight: in-flight SLEEP allowed within caps, no transit/takeoff sleep, no block outside allowed policy, validator passes; canonical overnight fixture has some in-flight rest or documented opportunity placement.
  - Existing fragment/phase/direction/caffeine/melatonin assertions updated only where golden/behavior legitimately changed; FR-10 string test stays exact.
- [ ] Step 2: Run `dart test test/sleep_architecture_test.dart test/beam_search_solver_test.dart test/post_pass*` — expect FAIL at new state/validator; then expect golden comparison failures after implementation before regeneration.
- [ ] Step 3: Implement sleep-aware `_Prepared`/`_Slot`/`_BeamNode`/expansion/cost/pruning, PostPass policy enforcement, `PlanInvariantError`/`validatePlanResult`; tune opportunity-wake/oversleep defaults only within qualitative adaptation bands and latency budget; update callers/tests.
- [ ] Step 4: Run package tests (without goldens first if needed), then regenerate goldens via `dart run tool/generate_goldens.dart`; inspect every diff for bounded sleep; run `scripts/package_gate.sh` + `scripts/check.sh` including latency/determinism/complexity — PASS.
- [ ] Step 5: Commit `feat(engine): bounded sleep opportunity, hard caps, and plan invariant validator`.

---

### Task 4: Quick-turnaround M_total sleep excess and hard Home-Anchor business wake

**Files:**
- Modify: `packages/circadian_engine/lib/src/beam_search_solver.dart`, `quick_turnaround.dart`
- Test: `packages/circadian_engine/test/quick_turnaround_test.dart`, `sleep_architecture_test.dart`, regenerate goldens

**Interfaces:**
- Export `const double quickTurnaroundSleepExcessWeight = math.pi / 12;` (1 h rolling excess = 1 h phase error; builder may adjust within test-pinned behavior, document in code).
- `integratedMisalignmentTotal` adds `+ quickTurnaroundSleepExcessWeight * max(0, rollingSleepHAtCheckpoint - targetSleepH)` where `rollingSleepHAtCheckpoint` is computed from the candidate plan's primary SLEEP/NAP blocks overlapping `(ts - 24 h, ts]`, capped from `sleepBudgetForWindow(profile)`; `targetSleepH = budget.targetSleepMin/60`.
- Home-anchor `anchorBusinessWake` slots are removed from SLEEP eligibility in `_allowedActions`/slot policy even if inside sleep opportunity (hard no SLEEP/NAP in destination 09:00–18:00); update misleading comments claiming only post-pass/pens.
- Tests confirm both Shift and Anchor candidates pass `validatePlanResult` and no SLEEP/NAP in destination business hours; synthetic plan with more total sleep has higher M (cannot win solely from oversleep); regenerate goldens if comparator winner/ratios change.

- [ ] Step 1: Write failing tests in `quick_turnaround_test.dart`: synthetic plan M_total increases with extra sleep excess; anchor candidate day-window sleep hard excluded incl. phase-error stress case; existing eligibility/ratio tests re-evaluated; golden regeneration diff reviewed for bounded sleeps and winner.
- [ ] Step 2: Run relevant tests — FAIL expected.
- [ ] Step 3: Implement hard business exclusion + M_total excess term + update comments/docs; regenerate goldens and update tests.
- [ ] Step 4: Run package gate + `scripts/check.sh` — PASS; commit `fix(engine): penalize oversleep in turnaround comparator and hard-block anchor business sleep`.

---

### Task 5: Context-uniform primary block emission

**Files:**
- Modify: `packages/circadian_engine/lib/src/beam_search_solver.dart` (`_primaryBlocks`)
- Test: `packages/circadian_engine/test/beam_search_solver_test.dart`, `sleep_architecture_test.dart`, regenerate goldens

**Interfaces:**
- `_primaryBlocks` splits a run when `specs.contexts[j] != specs.contexts[i]` (in addition to action change and frozen boundary), so every emitted `ActionBlock.contextEnv` equals every slot's context in its span; `_primaryBlock` lux aggregation stays over its own slots; slot tiling/coverage preserved.

- [ ] Step 1: Write failing test: a plan/action sequence crossing context must emit separate blocks each context-uniform; assert all fixture blocks uniform over their slots and `contextEnv` matches `ContextMask` at every contained slot; fragment invariant still holds.
- [ ] Step 2: Run test — FAIL; Step 3: implement split + regenerate goldens; Step 4: full package gate + `scripts/check.sh` — PASS; commit `fix(engine): split primary blocks on context changes`.

---

### Task 6: App PlanController invalid-profile error, legacy stale-plan policy, version/CLI sanity

**Files:**
- Modify: `lib/core/plan_controller.dart`, `lib/features/timeline/timeline_screen.dart` (error catch only; notice UI in Task 8), `tool/jetlag_engine_cli.dart`, `packages/circadian_engine/pubspec.yaml`
- Test: `test/timeline_test.dart`, `test/disruption_test.dart`, `test/tool/jetlag_engine_cli_test.dart`, `test/sync_service_test.dart` version expectation updates

**Interfaces:**
- `const String planEngineVersion = 'circadian_engine-0.2.0';` and package version `0.2.0`.
- New `final class InvalidProfileSleepWindowError implements Exception { const new(); ... }` thrown by `PlanController.generate` before solving when `!eng.isValidSleepWindow(profile.sleepStartMin, profile.sleepEndMin)` (and any persisted profile pre-solve); timeline `_generate` catches it and surfaces an actionable edit-profile prompt/action (route `/onboarding`).
- Legacy plan policy: when existing current plans have any `engineVersion != planEngineVersion`, controller does not build/freeze `priorPlan`; if generation is not explicitly `freshSolveOnMismatch: true` (and existing non-empty) throw `eng.PriorPlanMismatchError` so existing confirm-fresh flow runs; on retry with `freshSolveOnMismatch: true` solve fresh from now and persist new version. Engine frozen-prefix hard-bound violation also maps to fresh path (Task 3).
- `_freshInput` resets prior, replan false; ensure current-plan history/rows preserved per existing behavior; snapshot stores new version.
- CLI `golden` scenario runs `validatePlanResult`, prints `max_sleep_hours`/`sleep_ok`, exits nonzero if invalid; tests assert output fields; latency unchanged.

- [ ] Step 1: Write failing tests: controller blocks invalid 23.5h/3h profile with typed error; timeline shows edit-profile path; legacy plan `engineVersion: old` throws mismatch then `freshSolveOnMismatch` regenerates from now with 0.2.0; fresh normal plan and same-version replan preserve prior behavior; CLI golden JSON has max sleep <= cap and validator status; snapshot version 0.2.0.
- [ ] Step 2: Run `flutter test test/timeline_test.dart test/disruption_test.dart test/tool/jetlag_engine_cli_test.dart` — FAIL.
- [ ] Step 3: Implement controller/CLI/version changes and error handling; update version-dependent tests.
- [ ] Step 4: Run `scripts/check.sh` — PASS; commit `feat(app): typed profile sleep error, legacy plan fresh-regeneration, engine 0.2.0`.

---

### Task 7: WAKE notification kind, core-run coalescing, DB migration

**Files:**
- Modify: `lib/data/db/app_database.dart` (+ regenerate `app_database.g.dart` via build_runner), `lib/core/notifications/rolling_scheduler.dart`, `jetlag-manager-specs.md` schema section can follow Task 9 but code must match
- Test: `test/notifications/rolling_scheduler_test.dart`, `test/notifications/notification_deeplink_test.dart`, new migration/schema test in `test/data/`

**Interfaces:**
- AppDatabase `schemaVersion => 2`; `scheduledNotifications.notifKind` check adds `'WAKE'`; `MigrationStrategy.onUpgrade` for from<2 rebuilds/migrates ledger with `TableMigration` (or custom SQL preserving rows) so old rows survive; drift generated file regenerated.
- `_notifiedTypes` keeps start types; new core SLEEP run detection coalesces consecutive persisted `SLEEP` primary blocks with no gap (same plan) across context/frozen boundaries; candidate generation emits START, PRE_ALERT (SLEEP), and WAKE at run end (if run end > now) using the run's first block id; no WAKE for NAP; no duplicate START/pre/WAKE for internal split boundaries.
- WAKE copy exact: title `'Time to wake'`, body `'Your planned sleep block has ended. Get up and start the next block of your plan.'`; `_kindRank`: PRE_ALERT=0, START=1, WAKE=2; same 55-slot cap/sentinel/ledger identity/payload/deep link path.
- Tests: one core run split across two stored blocks => one START/pre + one WAKE; SLEEP followed by NEUTRAL yields WAKE; NAP no WAKE; <=55 cap includes WAKE and sentinel stays 56th; reconcile idempotence/regeneration cancels/moves WAKE; migration preserves existing START/PRE rows and accepts WAKE.

- [ ] Step 1: Write failing tests (schema/migration + scheduler cases).
- [ ] Step 2: Run `flutter test test/notifications/... test/data/...` — FAIL.
- [ ] Step 3: Implement schema/migration/build_runner generate + coalesced candidates/WAKE copy/ranking; update affected count/order tests.
- [ ] Step 4: Run `scripts/check.sh` — PASS; commit `feat(notifications): wake alert at core sleep end with coalesced sleep runs`.

---

### Task 8: Sleep-detail copy, onboarding validation, legacy notice UI

**Files:**
- Modify: `lib/features/timeline/block_detail_sheet.dart`, `lib/features/timeline/timeline_screen.dart`, `lib/features/onboarding/onboarding_screen.dart`, `assets/copy/guidance_cards_en.json`
- Test: `test/timeline_test.dart`, `test/onboarding_test.dart`, `test/widget_test.dart` as needed

**Interfaces:**
- `BlockDetailSheet({required block, String? whenLabel})` / `showBlockDetail(context, block, {String? whenLabel})`: for SLEEP blocks render dynamic `Scheduled sleep · <duration h> · <whenLabel/local end>` line (semantics id `sleep_duration_line`), framed as bounded plan window; keep instruction/whyNow/FR-10 exact fallback + early-wake tips. Timeline passes existing `_labelFor(block)` as `whenLabel`.
- Guidance JSON: add early-wake escape tips to SLEEP cards (`If you wake early, get up and continue the next plan block; don't force extra sleep`), update `SLEEP_GROUND_DAY` why-now to explain bounded shifted-window sleep; preserve FR-10 string and card resolution structure; tests assert exact fallback and new copy keys.
- Onboarding: reject sleep window outside 4–12 h before save with inline Semantics `onboarding_sleep_window_error` and no DB write; keep existing picker/text behavior and other validators.
- Timeline legacy notice: if any current plan `engineVersion != planEngineVersion` show Semantics `legacy_plan_notice` message (`This plan was generated by an older engine and may include unrealistic sleep lengths. Regenerate for a bounded plan.`) with button Semantics `legacy_plan_regenerate` triggering `_onRegenerateTap`; notice disappears after fresh regeneration.
- Timeline `_generate` catches `InvalidProfileSleepWindowError` (from Task 6) showing a visible message/action to edit profile (`/onboarding`).

- [ ] Step 1: Write failing widget tests: SLEEP sheet shows duration/when line and FR-10 exact string + early-wake guidance; non-SLEEP sheet unchanged; onboarding <4h/>12h error blocks save; legacy plan notice/button regenerates via confirm; invalid profile error shows edit path.
- [ ] Step 2: Run `flutter test test/timeline_test.dart test/onboarding_test.dart` — FAIL.
- [ ] Step 3: Implement sheet/whenLabel wiring, JSON tips, onboarding validator/error, legacy notice, invalid-profile edit action.
- [ ] Step 4: Run `scripts/check.sh` — PASS; commit `feat(ui): bounded sleep detail, onboarding window validation, legacy plan notice`.

---

### Task 9: Spec/README updates, CLI golden output finalization, full validation sweep

**Files:**
- Modify: `jetlag-manager-specs.md`, `README.md`, `tool/jetlag_engine_cli.dart` if any final fields/tests, `packages/circadian_engine/test/golden_fixtures.dart` descriptions if needed (fixtures already regenerated)
- Test: full `scripts/check.sh`, `scripts/gates`/CLI, golden/determinism

**Interfaces / content:**
- Spec updates: FR-01/02 4–12h profile validation + sleep target; FR-09/10 bounded SLEEP opportunity, early-wake guidance, exact FR-10 unchanged; FR-11 naps count in daily budget; FR-14/§2.5 hard Home-Anchor business wake + sleep-excess `M_total`; FR-17/§3.2 `WAKE` kind and wake alert at core SLEEP run end; §2.4 objective/hard bounds/rolling state/now-clamped horizon/context-uniform blocks.
- README: solver pipeline, sleep bounds/opportunity, `WAKE` alert, legacy plan behavior, schema version/WAKE migration, updated test/golden notes; remove stale claim that goldens include old sleep semantics.
- Final CLI/golden check: `dart run tool/jetlag_engine_cli.dart golden` and `latency` pass; `scripts/check.sh` green; `git status` clean; report exact test/coverage/latency/CLI evidence.

- [ ] Step 1: Update spec and README sections to match implemented behavior; run formatting.
- [ ] Step 2: Run `cd packages/circadian_engine && dart run tool/jetlag_engine_cli.dart golden && dart run tool/jetlag_engine_cli.dart latency` — PASS.
- [ ] Step 3: Run `scripts/check.sh` — PASS (format, analyze, root tests/coverage >=90%, package gate engine >=95%, complexity).
- [ ] Step 4: Run `git diff --stat` review and commit `docs: document bounded sleep architecture and wake alerts`.

---

## Self-Review

1. **Spec coverage:** Design §5.1/5.2 policy+opportunity → T1/T3; §5.3 beam state/hard caps → T3; §5.4 objective → T3; §5.5 post-pass → T3; §5.6 validator/error posture → T3/T6; §5.7 quick turnaround/hard anchor → T4; §5.8 horizon/legacy → T2/T6; §5.9 block metadata → T5; §5.10 UI/WAKE → T7/T8; §5.11 spec/version/goldens → T3/T6/T9; §6 scenarios/performance → T1–T9; §7 deferred explicitly out of scope; §9 builder resolutions → T1/T2/T3/T6/T7/T8.
2. **Step scan:** each task starts with failing tests, then implementation, regeneration/gate, commit; bodies left to implementer where tests determine behavior.
3. **Type consistency:** `SleepBudget`/`sleepBudgetForWindow`/`isInSleepOpportunity` (T1) consumed by T3/T4/T7; `effectiveHorizonStartMs` (T2) consumed by T2/T4/T6; `PlanInvariantError`/`validatePlanResult` (T3) consumed by T4/T6/T9; `planEngineVersion` (T6) consumed by T8; `WAKE` (T7) consumed by T8/T9; `whenLabel` (T8) matches BlockDetailSheet caller wiring in T8.
4. **Review Focus:** each of five input classes has owning task tests (legacy/invalid T3/T6/T8; polar T3; red-eye T3; off-grid/quick-turnaround T3/T4).
5. **Proportion:** plan specifies interfaces/constants/tests without transcribing all implementation bodies.
