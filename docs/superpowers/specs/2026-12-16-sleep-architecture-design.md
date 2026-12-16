# Jetlag Manager — Bounded Sleep Architecture Design

**Date:** 2026-12-16 · **Spec source:** `jetlag-manager-specs.md` (V4)
**Status:** Proposed — builder check resolved 2026-12-16, awaiting user approval
**Supersedes:** the implicit sleep model in `docs/superpowers/specs/2026-12-14-jetlag-manager-design.md` §9a / `jetlag-manager-specs.md` §2.4

## 1. Intent and why

Users are seeing planned SLEEP blocks of 14+ hours. This is not a rendering bug: the committed
golden fixtures contain a 14.5 h sleep in `blr_sfo_advance` and repeated 16.5 h sleeps in
`lhr_sfo_quick_turnaround_anchor`. The solver is optimizing the objective as written.

The root cause is that SLEEP is treated as just another zero-cost photic state:

- In `GROUND_NIGHT`, SLEEP has context penalty 0, uses 0 lux (identical to `AVOID_LIGHT` for the
  circadian oscillator), decays Process S, and the switch penalty keeps a started sleep block
  contiguous. There is no oversleep penalty, sleep-duration cap, wakefulness term, bedtime/wake
  anchor, or sleep-opportunity model in `_slotCost`.
- Solar night is the de facto sleep window. The solver sleeps from sunset to sunrise, so winter
  SFO produces ~14.5 h sleeps, winter London ~16.5 h, polar night probes produced 61–114 h blocks,
  and midnight-sun summer produced only ~2.2 h sleep/day.
- Profile `sleepStartMin` / `sleepEndMin` only anchor the 14-day spin-up phase estimate; they are
  not used as the planned sleep window or as a duration bound. A 4 h sleeper, a 12 h sleeper and a
  night-shift profile all still produced the same 14.5 h winter block.
- The spec's §2.4 objective has no sleep-duration, oversleep, wakefulness or sleep-opportunity term;
  the implementation faithfully optimized a model in which sleeping through the whole dark period
  is free.
- Tests and goldens assert exact output, coverage, minimum 60-min fragments and phase direction,
  but never a maximum sleep duration or wakefulness sanity. Goldens therefore froze the pathology.

This design makes sleep a bounded, personalized biological behavior, while keeping the existing
circadian/Process S/melatonin/caffeine physics and beam-search architecture.

## 2. Goals / non-goals / anti-goals

**Goals**

- Every plan is bounded and human-followable: no 14–16 h sleeps, no multi-day sleeps, no sleeping
  through an entire polar night, and no sleep starvation in midnight sun.
- Use the user's habitual sleep window as the basis for a target sleep opportunity and sleep budget,
  shifted along the trip's target phase trajectory (including pre-travel and return).
- Keep sleep placement, duration, wakefulness and quick-turnaround selection driven by explicit,
  tested invariants rather than accidental zero-cost behavior.
- Fix adjacent correctness gaps that directly undermine the new sleep model: fresh horizons starting
  in the past, invalid profile windows, plan-level validation, home-anchor business-hours
  enforcement, block context metadata, sleep explanation/wake alerts.
- Update the spec, tests, golden fixtures, CLI and engine/app version stamps so the fix is visible
  and regression-protected.

**Non-goals**

- Do not redesign the circadian oscillator, Process S equations, melatonin PK/PD, or caffeine PK
  equations in this change.
- Do not add calendar/work/school availability, medical diagnosis, or sleep-disorder screening.
- Do not preserve the current goldens as ground truth; they are snapshots of the flawed solver and
  must be regenerated after the new invariants pass.
- Deferred follow-ups (explicitly out of scope; see §7): caffeine simulation in the beam and
  multi-dose cutoff arithmetic, melatonin simulated-vs-emitted dose synchronization,
  adherence-conditioned replanning, full DST-transition modeling inside stays/spin-up, multi-stop
  target trajectories, age/sex physiological personalization, and in-flight sleep-quality modeling.

**Anti-goals**

- Do not "fix" the symptom by hiding long sleeps in the UI, clamping only display duration, or
  truncating after solving without respecting the trajectory.
- Do not introduce a soft weight that a large phase error can override to produce a 20 h sleep.
- Do not silently reject legitimate travel sleep (red-eyes, in-flight rest) in the name of a cap.
- Do not break FR-10's exact dark-fallback string or the existing 30-minute primary-slot tiling.

## 3. Constraints

- Engine remains pure Dart with zero Flutter imports; chemistry/math stays deterministic (NFR-07).
- NFR-02 latency remains a hard budget: 14-day 4-leg trip median < 250 ms on host. New beam state
  must be compact and bucket keys must preserve feasibility diversity without an unacceptable
  blow-up.
- Engine coverage >= 95%, app >= 90%, analyzer `--fatal-infos`, 100-column formatting, cognitive
  complexity <= 10 inside `circadian_engine`.
- Two-DB Drift architecture; adding a `WAKE` notification kind requires a schema migration and
  update to the DB check constraint/spec §3.2.
- Offline-only behavior is unchanged; notifications still use the rolling <= 55-slot scheduler.

## 4. Approaches considered

| # | Approach | Trade-off | Verdict |
|---|----------|-----------|---------|
| A | **Bounded, personalized sleep architecture inside the optimizer** — explicit sleep budget/opportunity, rolling sleep state, hard bounds and objective terms, updated spec/tests/goldens, UI/notification support | Largest change and some beam-state/latency risk; weights need calibration. Removes the root cause and makes sleep guarantees testable. | **Picked (user-approved 2026-12-16)** |
| B | Post-pass truncation/capping only — keep the beam, shorten/split SLEEP after solving | Quickest stopgap, but checkpoints/Process S/phase trajectory become inconsistent with emitted blocks and the optimizer still solves for pathological sleep; masks the root cause. | Rejected |
| C | Precompute an explicit sleep-wake skeleton, then restrict the beam to it | Clear guarantees and UI explainability, but a fixed skeleton can conflict with flights/red-eyes/quick turnarounds and phase adaptation needs a feasibility iteration layer. | Rejected as standalone; its hard sleep-window invariants are adopted inside A |

## 5. Design (Approach A)

### 5.1 Sleep budget and profile validation

- Validate the profile's habitual sleep window duration `habitualSleepMin = (sleepEndMin - sleepStartMin) mod 1440`:
  - Hard reject `< 4 h` or `> 12 h` (including the current 23 h 59 min acceptance gap) in engine
    input validation with `ArgumentError`, and inline in onboarding/profile UI before save.
  - Existing zero-length rejection stays.
- Compute the planner's daily sleep target:
  - `targetSleepMin = clamp(habitualSleepMin, 6 h, 9.5 h)`.
- Hard bounds (also exported as constants for tests/validation):
  - `maxContinuousSleepMs = min(10 h, targetSleepMin + 1.5 h)`.
  - `maxRolling24hSleepMs = min(11 h, targetSleepMin + 2 h)`.
  - All SLEEP/NAP slots count toward rolling 24 h sleep; continuous core SLEEP is measured across
    adjacent SLEEP slots.
- Target windows remain in the 30-minute slot grid; durations are converted to whole slots by
  rounding toward the stricter bound (cap values floor to slots). A slot is not split.

### 5.2 Target sleep opportunity trajectory

- Replace "solar night = sleep window" as the sleep-placement rule. Solar elevation continues to
  choose `GROUND_DAY`/`GROUND_NIGHT` for light availability and lux bounds, but no longer decides
  whether SLEEP is appropriate.
- Define the **target sleep opportunity** for each UTC instant from the profile's baseline local
  sleep window and the active target mode:
  - Baseline home local window `[sleepStartMin, sleepEndMin)` has width `targetSleepMin` (not the
    raw validated width; for a short baseline the window extends from the same start by the clamped
    target duration; for a long baseline it shortens from the end).
  - At time `t`, let `deltaH(t)` be the signed target shift in hours corresponding to the existing
    `_targetDeltaAt` ramp for the active `SolverTargetMode` (`finalDestination`, `homeAnchor`,
    `shiftExcursion`).
  - Target local clock minute = `(homeLocalMinute(t) - deltaH(t) * 60) mod 1440`; the slot is inside
    the sleep opportunity iff it lies in the shifted window `[sleepStartMin, sleepStartMin+targetSleepMin)`.
  - Equivalently, the UTC window shifts by `deltaH(t)` along the same ramp used for
    `φ_target`; pre-travel starts at the home window, long-stay trips shift to destination, and
    `shiftExcursion`/`homeAnchor` return/stay on their respective targets.
- Sleep eligibility policy per slot (used by both beam and post-pass):
  - Inside the target sleep opportunity: SLEEP is allowed where `ContextMask` allows sleep.
  - Outside the target sleep opportunity: core SLEEP is **hard-forbidden** except in `IN_FLIGHT`
    slots (where red-eye/long-haul rest is permitted subject to the hard caps); transit/takeoff
    sleep prohibitions are unchanged.
  - NAP post-pass rules remain (S > 0.65, >= 4 h before next core sleep, context allows sleep) and
    naps count toward the rolling 24 h budget.
- Boundary rule (slot-grid deterministic): membership is evaluated at the slot midpoint in
  continuous UTC against the shifted window `[shiftedStart, shiftedStart + targetSleepMin)`;
  durations/caps convert to whole slots by flooring to the stricter bound. A slot is never split.
- Onboarding/profile UI should explain that the habitual window drives the plan's sleep target;
  users see validation errors for implausible windows instead of silently getting a plan.
- Persisted-profile policy: no silent data repair. Existing profiles with a window outside 4–12 h
  fail pre-solve validation with a typed profile-window error; the app routes the user to edit the
  profile before generating. Onboarding, profile edit, sync ingress and direct engine calls all use
  the same 4–12 h validation.

### 5.3 Beam state and hard constraints

Add compact sleep-accounting state to `_BeamNode` and preserve it across expansion/pruning:

- `sleepRunSlots` — current consecutive SLEEP slot count (reset to 0 on wake; NAP is not a core
  SLEEP run for the continuous-SLEEP cap, but still contributes to daily sleep total).
- `rollingSleepSlots` — number of SLEEP/NAP slots in the trailing 48 slots (24 h at 30-min steps),
  maintained with a 48-bit history mask or equivalent O(1) update; the oldest slot exits the window
  as each new slot is appended.
- `_Slot` gains sleep-policy metadata: `inSleepOpportunity`, `sleepAllowed`, `napAllowed`/reason,
  and target/opportunity identity needed for costs and post-pass.
- Transition rules (hard, not weights):
  - Reject SLEEP if `!sleepAllowed` (outside opportunity and not IN_FLIGHT), if context forbids
    sleep, if `sleepRunSlots + 1 > maxContinuousSleepSlots`, or if
    `rollingSleepSlots + 1 > maxRolling24hSleepSlots`.
  - Reject moves that would make the emitted core SLEEP spans exceed these bounds; any candidate
    rejected cannot re-enter via a later beam branch.
- Pruning bucket key adds coarse `sleepRunBucket` and `rollingSleepBucket` dimensions so feasible
  sleep strategies are not pruned away by near-identical phase/radius/S states. Bucket granularity
  is a builder call constrained by NFR-02 latency.
- Initial state at horizon start computes sleep run/rolling history from the initial previous action
  as needed; with a clamped horizon there is no pre-horizon sleep to count.

### 5.4 Objective changes

Update `SolverWeights` / `_slotCost` and the spec §2.4 objective:

- Replace the solar-daytime SLEEP context penalty with sleep-opportunity terms:
  - Add `wakeInOpportunity` penalty for wake actions (SEEK/AVOID/NEUTRAL) during a sleep-opportunity
    slot where sleep is allowed, so the optimizer actively schedules sleep in the target window
    instead of relying on ties. Zero where sleep is context-forbidden.
  - Keep a mild `IN_FLIGHT` sleep discomfort penalty and context penalties for other actions.
  - Remove/replace the old `groundDay` SLEEP ramp that made daytime sleep free at S >= 1; shifted
    sleep inside the opportunity is legitimate, while sleep outside it is hard-forbidden.
- Add `oversleep` protection in cost as well as hard caps: penalty on
  `max(0, rollingSleepH - targetSleepH)` (or equivalent) so the objective never prefers extra sleep
  once the target is met. Keep `sleepDebt` for high-pressure wakefulness.
- Do not add a penalty for dark wake (`AVOID_LIGHT`) itself; it must remain a valid non-sleep way to
  sit in darkness for circadian phase control. The distinction is now explicit: SLEEP is bounded
  sleep, AVOID_LIGHT is dark wakefulness.
- Calibrate new weights against the existing qualitative adaptation anchors (BLR→SFO advance band,
  LHR→JFK delay band, quick-turnaround ratios), then regenerate goldens. Calibration notes and
  defaults live next to `SolverWeights` as today.

### 5.5 Post-pass integration

`PostPass.smoothPrimary`, `insertNaps`, and all post-pass transforms must be sleep-policy-aware:

- Smoothing never flips a fragment to SLEEP outside sleep opportunity or where context forbids it,
  and never extends SLEEP past the continuous or rolling-24h caps. If the preferred neighbour is
  infeasible, use another neighbour or NEUTRAL.
- NAP insertion respects the same daily budget and existing >= 4 h/next-core spacing; existing
  nap behavior outside opportunity remains available only through NAP rules.
- Run the plan invariant validator (§5.6) on the final assembled plan after overlays and post-pass;
  a solver must never return a plan that violates hard sleep bounds.
- Error posture: if `validatePlanResult` throws `PlanInvariantError` on a fresh solve, the solver
  fails closed (no unsafe plan is persisted); the app surfaces a generation failure and the CLI
  exits non-zero. During a replan, a prior-prefix violation is handled by the legacy-plan policy in
  §5.8 (fresh solve from `now` after the appropriate user confirmation), not by grandfathering an
  unsafe prefix.

### 5.6 Plan invariant validator (defense in depth)

Add an engine-level `validatePlanResult(plan, input)` (exported for tests/CLI/app) and call it from
the solver facade before returning. It throws a typed `PlanInvariantError` rather than returning an
unsafe plan. Checks:

- Primary blocks tile the full horizon contiguously with 30-min slots, no gaps/overlaps.
- Every SLEEP/NAP slot is in a context where sleep is allowed and every SLEEP is in the sleep
  opportunity or IN_FLIGHT exception.
- No continuous core SLEEP exceeds `maxContinuousSleepMs`; no trailing-24h window exceeds
  `maxRolling24hSleepMs`.
- Each emitted primary block has a single `contextEnv` (see §5.9) and valid lux/dose fields.
- No fresh-generation primary block starts before the effective horizon/now clamp (§5.8).
- Overlay markers obey existing rules (FR-12/13) and only reference valid slots.
- Every golden fixture and CLI golden scenario asserts this validator passes.

### 5.7 Quick-turnaround comparator and home-anchor

- Home-Anchor destination business-hours wakefulness (09:00–18:00 destination local, while at the
  destination) becomes a **hard exclusion** of SLEEP/NAP in `_allowedActions` and post-pass, not
  only a soft `anchorBusinessWake` penalty. Update the comments/docs that currently claim a hard
  post-pass block while implementing mostly a weight.
- Extend `integratedMisalignmentTotal` to include a sleep-excess term (calibrated like the existing
  `λ * DaytimeSleepiness` term, e.g. weight 1 h of rolling sleep above target as a phase-error
  penalty) and ensure it uses the same effective horizon/target preparation as the solver. The
  Home-Anchor plan must not win merely by sleeping more hours than the Shift plan.
- Keep the single-destination eligibility scope unchanged for this design; out-of-scope multi-stop
  ephemeral fallback behavior stays documented as a deferred follow-up.

### 5.8 Horizon clamping, now, and replan

- Add one shared effective-timeline helper for the solver and quick-turnaround comparator:
  - `desiredHorizonStart = floorSlot(firstDep - preTravelDays)` as today.
  - `horizonStart = max(desiredHorizonStart, ceilSlot(nowUtcMs))` so a fresh generation never emits
    blocks in the past when the user books/generates inside the pre-travel window.
  - Effective ramp start = `max(originalShiftStart, horizonStart)`; if the remaining planning window
    is shorter, `φ_target` ramps over the actual remaining time rather than assuming unexecuted
    pre-travel already happened.
  - Horizon end stays `ceilSlot(lastArrival + 7 days)`.
- Apply the same effective horizon/`phi0` in `integratedMisalignmentTotal`; no drift between solver
  and comparator.
- Replan-from-now keeps the existing prior-plan freeze semantics for plans generated by the
  current engine version, with the new bounds applying to frozen and future slots. Prior-plan
  provenance/no-op stability and adherence-conditioned state are explicit follow-ups (§7), not
  silently claimed as fixed.
- Legacy-plan policy (user-approved 2026-12-16): plans persisted by an older engine version are
  **not auto-regenerated**. They remain viewable, but the plan screen shows a notice that the plan
  came from an older engine and may contain unrealistic sleep lengths, with a regenerate action.
  When such a plan is replanned, its prefix is not frozen/replayed: route through the existing
  fresh-regeneration confirmation and solve fresh from `now`. The plan invariant validator is
  applied to newly solved plans, not retroactively to stored read-only rows.
- Tests cover fresh generation at `now = shiftStart`, `now > shiftStart`, `now > departure`, and
  `replanFromNow` with/without prior, plus stale-engine-version notice/regeneration behavior.

### 5.9 Block metadata fix

- Split primary blocks when either action type or `ContextEnv` changes (in addition to the existing
  frozen-boundary split), so every emitted block has the single context it is labeled with. Lux
  aggregation remains over the block's own slots. This updates goldens and ensures UI/guidance
  cards see the correct context for multi-context wake blocks.
- Keep the existing 30-minute slot invariant and post-pass smoothing behavior after splitting.

### 5.10 UI, guidance, notifications

- Block detail sheet (`block_detail_sheet.dart`):
  - For SLEEP blocks, render a dynamic duration/local wake-time line from the persisted block
    start/end (e.g. `Scheduled sleep · 7.5 h · ends 07:00`).
  - Add early-wake/escape guidance to SLEEP tips (resume the next plan block if you wake early;
    don't force extra sleep to fill a longer block), while preserving the exact FR-10 fallback
    string and existing tests asserting it.
  - Update guidance copy for ground-day sleep to explain bounded daytime sleep after a shift
    rather than implying long daytime core sleep is normal.
- Notifications:
  - A **core SLEEP run** for notifications is a maximal contiguous run of SLEEP slots, not an
    emitted storage block split only by a `ContextEnv` change or frozen boundary. Coalesce adjacent
    SLEEP primaries into one run so a single night's sleep produces one SLEEP START/pre-alert and
    one WAKE, never internal duplicate start/pre-alert/WAKE alerts.
  - Add a `WAKE` notification kind scheduled at the end of each core SLEEP run (even when the
    following primary is NEUTRAL, which currently produces no alert). Extend the DB check constraint
    and schema spec; add a Drift migration and update ledger/reconcile behavior.
  - `WAKE` competes for the existing rolling <= 55-slot budget and is deduplicated/keyed like other
    kinds; pre-alert/start rules are unchanged.
  - Tests cover: pending WAKE at a SLEEP end, no duplicate/incorrect wake after plan regeneration,
    ledger/OS reconciliation, and schema migration.
- Onboarding/profile form: reject sleep windows outside 4–12 h with an inline error (FR-01/FR-02
  behavior); snapshot continues persisting the profile fields.

### 5.11 Spec, test, golden, version updates

- Update `jetlag-manager-specs.md`:
  - FR-01/FR-02: validate habitual sleep window duration 4–12 h; describe target sleep budget.
  - FR-09/FR-10: bounded core SLEEP policy, sleep opportunity, exact fallback unchanged, early-wake
    guidance.
  - FR-11: naps count toward daily sleep budget and remain constrained.
  - FR-14/§2.5: hard business-hours wakefulness in Home-Anchor; integrated misalignment includes
    sleep-excess term.
  - FR-17/§3.2: add `WAKE` notification kind and wake alert at core SLEEP end; rolling slot rule.
  - §2.4: document sleep opportunity, hard bounds, rolling sleep state, opportunity/wake/oversleep
    objective terms, horizon now clamp, and context-uniform block emission.
- Update `packages/circadian_engine` version and `lib/core/plan_controller.dart`
  `planEngineVersion` together for the solver behavior change.
- Regenerate all golden fixture JSON files deliberately with `tool/generate_goldens.dart` only
  after adding sleep-sanity infrastructure; add sanity assertions to `golden_trips_test` and the CLI
  golden output. Review golden diffs for bounded sleep windows and no multi-day sleeps.
- Update README/spec references to the new behavior and wake-alert semantics.

## 6. Testing and acceptance criteria

**Engine/unit invariants**

- Invalid profile windows (< 4 h, > 12 h, equal endpoints) rejected; valid short/long windows clamp
  target and opportunity as specified.
- Target sleep opportunity trajectory matches the profile window and target ramp in all three
  solver modes; pre-travel and post-return both align.
- Beam transition checks reject: sleep outside opportunity, sleep in transit/takeoff, continuous
  SLEEP over cap, rolling-24h sleep over cap; valid in-flight sleeps remain possible within caps.
- `validatePlanResult` accepts valid plans and rejects synthetic violations (oversized sleep,
  out-of-opportunity sleep, gaps/overlaps, non-context-uniform block).
- Post-pass smoothing/naps never violate the new invariants.

**Scenario/property tests (must pass with `validatePlanResult` and human-sanity assertions)**

- Existing flagship fixtures: `blr_sfo_advance` has no SLEEP > cap (no 14.5 h), sleeps within
  shifted opportunity, total daily sleep bounded; `lhr_sfo_quick_turnaround_anchor` has no 16.5 h
  sleep and anchor business-hours at destination contain no SLEEP/NAP; both Shift and Anchor
  candidates pass.
- Polar night (`LHR→TOS` December) and midnight sun (`LHR→LYR` June): no multi-day SLEEP blocks,
  no sleep starvation; sleep remains within the profile-clock target window; plans complete within
  NFR-02.
- Short notice: fresh generation at `now` during/before pre-travel and after departure emits no
  primary blocks before now and ramps target phase over remaining time.
- Red-eye/long-haul: in-flight SLEEP is permitted where appropriate, bounded by caps; no 0 h
  in-flight plan failure on canonical overnight fixtures; no blocks violating transit/takeoff.
- Profiles: short sleeper, night-shift/daytime sleeper, extreme chronotypes, 4 h/12 h boundaries;
  schedules follow the user's shifted window rather than solar night; 23.5 h/30 min windows
  rejected at validation.
- Quick-turnaround: comparator includes sleep-excess; auto selection tests re-baseline after
  regeneration; a plan that sleeps more total hours cannot win solely by that excess.
- Replan from now: frozen prefix + future stay bounded; no new >cap sleeps; existing mismatch
  behavior retained.
- Goldens/CLI: all regenerated fixtures pass exact golden comparison, determinism (two-run
  bit-identical), and sleep sanity; CLI golden overview includes sleep max/bounds status.

**App/UI/notification tests**

- Block detail shows duration and local wake time for SLEEP, preserves FR-10 exact string, and
  guidance copy tests pass; timeline/Now fixtures updated where block lengths changed.
- WAKE notifications are scheduled at core SLEEP ends, survive reconcile/regeneration correctly,
  count toward the 55-slot cap, and DB migration/schema tests pass.
- Onboarding validation rejects invalid sleep windows; existing E2E flows still pass after golden
  updates.

**Performance/determinism**

- NFR-02 latency test remains median < 250 ms for the 14-day 4-leg trip and CLI latency passes;
  if the added state exceeds budget, optimize representation/pruning rather than relax the gate.
- Two-run determinism and cross-platform golden exactness remain required.

## 7. Deferred follow-ups (explicitly out of scope for this design)

These were confirmed by the devil's-advocate review and must not be silently treated as fixed:

- Caffeine PK is not simulated in the beam (`caffeineMgL` stays 0 in checkpoints) and FR-13's
  single-80 mg 15%-of-peak rule yields a ~15.6 h cutoff that conflicts with the spec's "~6–7 h"
  prose; revisit the PK/objective integration and cutoff arithmetic in a separate design.
- Melatonin beam-simulated doses can differ from post-pass capped/dropped doses; synchronize
  emitted dose with simulated trajectory in a follow-up.
- Adherence-conditioned replanning (logged SKIPPED/PARTIAL does not alter engine state) and
  prior-plan provenance/no-op stability.
- Full DST-transition modeling within stays/spin-up (the engine currently consumes static per-leg
  offsets).
- Multi-stop target trajectories / generalizing quick-turnaround scope; clinical direction
  preference for >12 h shortest-path shifts.
- Age/sex physiological personalization beyond the profile sleep window, and in-flight sleep
  quality/seating/rest modeling.

## 8. Builder's discretion (settled calls, stated so they can be corrected)

- Exact bucket granularity for sleep-run/rolling-24h state and the replacement of the old
  `groundDay` penalty with opportunity/wake weights, subject to NFR-02 latency and existing
  qualitative adaptation anchors.
- Exact wording of new guidance tips and `WAKE` notification copy, subject to preserving FR-10's
  exact fallback string and guidance-loader resolution contract.
- How the 48-slot rolling history is represented internally (bitmask/circular count) as long as it
  is deterministic, compact, and bucket-safe.
- Schema migration version/name mechanics for `WAKE`, following existing Drift migration patterns.

## 9. Builder-check resolutions (2026-12-16)

1. **Legacy saved plans and frozen prefixes (user choice, option 1):** do not auto-regenerate
   existing stored plans. Show an older-engine notice with a regenerate action when a legacy plan
   is opened. A legacy plan's prefix is not trusted for freeze/replay during replan: require the
   existing fresh-regeneration confirmation and solve fresh from `now`. `PlanInvariantError` on a
   fresh solve fails closed; during replan a prior-prefix violation takes the legacy/fresh path,
   never grandfathering an unsafe prefix.
2. **Core SLEEP run for notifications:** a maximal contiguous run of SLEEP slots, coalescing
   adjacent stored SLEEP blocks split only by `ContextEnv` or a frozen boundary; one SLEEP
   START/pre-alert and one `WAKE` per run.
3. **Invalid persisted profiles:** no silent repair. Engine, onboarding, profile edit and sync
   ingress share the 4–12 h validation; an existing invalid profile fails pre-solve with a typed
   profile-window error and the app routes the user to edit it.
4. **Off-grid opportunity boundaries:** evaluate membership at the slot midpoint in continuous UTC
   against the shifted window; floor durations/caps to whole slots. Deterministic shared rule for
   beam, post-pass and validator.
5. **`PlanInvariantError` handling:** fail closed on fresh solve (no unsafe plan persisted; app
   surfaces generation failure; CLI exits non-zero); replan with a violating prior prefix follows
   the legacy/fresh solve path above.
