# Jetlag Manager — Design

**Date:** 2026-12-14 · **Spec source:** `jetlag-manager-specs.md` (V4, hardened)
**Remote:** https://github.com/sharmask7777/jetlag-manager (empty at design time; local dir is not yet a git repo)
**Status:** Approved by user 2026-12-14 (Approach A, phased spec-faithful)

## 1. Intent and why

Ship a Timeshifter-equivalent, offline-first Flutter app (Android API 26+, iOS 15+) that
plans light/sleep/melatonin/caffeine interventions from an open-science circadian engine,
works 100% offline after install (NFR-01), computes plans deterministically (NFR-07)
in <250 ms for a 14-day 4-leg trip (NFR-02), and never requires a backend.

## 2. Goals / non-goals / anti-goals

**Goals:** FR-01…FR-18 and NFR-01…NFR-08 from the V4 spec; pure-Dart engine testable on
CLI; two-DB Drift persistence; P0 static guardrails + integration/Maestro E2E wired into
pre-push hooks and PR CI from the first push.

**Non-goals (this build):** a hosted sync/flight-lookup *server* (§4 defines client
contracts only — app MUST run with zero API calls); medical certification claims;
extended-release melatonin; cloud accounts.

**Anti-goals:** silently writing §§ that can't be verified; network-dependent core flows;
a solver whose output differs across platforms; guardrails that exist on paper but don't
block pushes/PRs.

## 3. Constraints (verified 2026-12-14 on this machine)

- Flutter 3.50.3 / Dart 3.14.3 at `~/flutter/bin` (not on PATH).
- Android SDK at `~/Library/Android/sdk` (`adb` 37.0.3 works); `cmdline-tools` missing
  and licenses unaccepted per `flutter doctor` — APK build may need
  `flutter doctor --android-licenses` or SDK install before Maestro-on-emulator runs.
- Xcode 27.2; iOS 26.5 simulators listed, iOS 27.2 runtime not installed — iOS E2E must
  target an available runtime or document the gap.
- Maestro 2.12.1 installed; `gh` logged in as `sharmask7777` with `repo`+`workflow` scopes.
- CLI-Anything (HKUDS) generates agent-native CLI harnesses around GUI apps. It is not a
  Flutter test runner. **Decision:** borrow its harness pattern — a small Dart CLI
  (`tool/jetlag_engine_cli.dart`) wrapping the pure-Dart engine for agent/integration
  checks — while Maestro + `integration_test` remain the E2E runners. *(My call, reversible.)*

## 4. Approaches considered

| # | Approach | Trade-off | Verdict |
|---|----------|-----------|---------|
| A | **Phased, spec-faithful** — engine → DB/tz → UI → notifications/clock/survey/disruption → lookup/sync interfaces; gates green per phase | Slower to a full demo; each phase independently verifiable | **Picked (user-approved)** |
| B | Big-bang full V4 in one pass | Fastest on paper; highest risk of silent engine/latency/coverage failures | Rejected |
| C | Engine + minimal UI first, defer platform services | Quick demo; violates NFR-01 acceptance until follow-ups land | Rejected |

## 5. The build (spec §5, unchanged)

- **Presentation:** Material 3, `flutter_riverpod`, `go_router`; onboarding, trip builder,
  3-Hour Now view + full timeline, tap-to-learn sheets, clock-skew banner.
- **Domain:** `packages/circadian_engine` — pure Dart, zero Flutter imports, run via
  `Isolate.run`. JFK (1999) RK4 at Δt=0.1 h; St. Hilaire 3-compartment melatonin;
  Borbély Process S + caffeine PK; polar-safe NOAA solar elevation (no `acos` sunrise
  formulas); context-masked receding-horizon beam search (W=32, hourly steps, amplitude
  guard r≥0.75, switch hysteresis); dual-simulation quick-turnaround comparator.
- **Data:** Drift; `user_app.sqlite` (WAL, UUIDv7 PKs, §3.2 schema) separate from
  read-only `airports_ref.sqlite` (§3.1) so reference data swaps atomically.
  **NFR-06 (builder-check resolution, user-approved):** iOS applies
  `NSFileProtectionCompleteUntilFirstUserAuthentication` to DB files; Android uses
  SQLCipher (`sqlcipher_flutter_libs`, Keystore-held key) **iff** footprint/build stay
  within NFR-03/NFR-08, else ship the iOS protection + a key-seam and document the gap
  loudly. An NFR-06 test asserts the DB is unreadable without the key.
  Bundled datasets <4 MB added size (NFR-03). Airport seed: generated SQLite from a
  curated major-airport dataset covering spec examples (BLR, SFO, NRT, …) via
  `tool/build_airports_db` — full-world IATA import is a documented follow-up, not a
  silent stub. *(My call.)*
- **Platform services:** `timezone` (bundled IANA), DST gap/overlap validation in
  `tz_resolver` (FR-04), `flutter_local_notifications` rolling scheduler ≤55 + 1 sentinel
  (NFR-04), exact-alarm graceful degradation, monotonic clock-skew guard >5 min (NFR-05),
  §4 client interfaces (`FlightLookupService`, `SyncService` over Dio) with offline fakes.

## 6. Guardrails — P0, tuned as tight as tooling allows

Researched 2026-12-14 (Dart/Flutter analysis docs, very_good_analysis, Very Good
Workflows, Lazebny effective-CI):

- `very_good_analysis` include + analyzer `strict-casts`, `strict-inference`,
  `strict-raw-types`; CI runs `flutter analyze --fatal-infos` (zero warnings tolerated).
- Format gate: `dart format --set-exit-if-changed` at 100-col width.
- Complexity: cognitive-complexity audit fails any function >15 (≤10 inside
  `circadian_engine` — the math core must stay small and readable). *(My call on split.)*
- Coverage: `flutter test --coverage` + `lcov` gates — **≥90% lines overall, ≥95% in
  `packages/circadian_engine`**, enforced in CI and pre-push. Below gate = red.
- Determinism: golden fixtures must be bit-identical across runs/platforms (NFR-07);
  latency benchmark test asserts the 14-day/4-leg budget on the host (NFR-02 proxy).

## 7. Testing strategy

1. **Engine unit + golden tests** (pure Dart, CLI-runnable): oscillator limit cycle,
   solar elevation at polar latitudes (no NaN), DST spring-forward/fall-back, melatonin
   forbids in transit/takeoff windows, caffeine cutoff ≤15% at sleep onset, naps only
   when S>0.65 and ≥4 h before core sleep, quick-turnaround picks Anchor when ≥15% better.
2. **Widget tests:** onboarding validation (18+ gate, FR-01), trip builder (FR-03/04),
   timeline TZ toggle (FR-15), consent gate (FR-12).
3. **`integration_test`:** onboarding → build 2-leg trip → generate plan → Now view →
   disruption replan from `now_utc` → survey capture, all in airplane-mode semantics
   (no network calls asserted).
4. **Maestro E2E** (`Semantics.identifier` on key controls — Maestro cannot see widget
   `Key`s): `smoke`-tagged flows on every PR (Android emulator, KVM/CI) and pre-push
   locally; iOS-simulator + full suite nightly/manual (macOS minutes cost more; most
   flow logic is shared). Failure artifacts (screenshots, hierarchy, JUnit) uploaded always.
5. **CLI harness:** `tool/jetlag_engine_cli.dart` runs named golden scenarios and prints
   verdicts — the CLI-Anything-pattern surface for agents/CI smoke checks.

## 8. Hooks & CI wiring

- **Pre-push (`.githooks/pre-push`, installed via `make hooks` / setup script):** format
  check → analyze → unit/widget tests → coverage gate → `integration_test` where a device
  exists → Maestro `smoke` when an emulator/simulator is available. Any failure blocks the
  push. `JETLAG_SKIP_MAESTRO=1` is the documented local escape hatch; CI has no opt-out.
- **PR CI (GitHub Actions):** format + analyze + complexity + unit/widget/coverage gates
  (blocking), build Android APK + iOS (no-sign) compile check, Maestro smoke on Android
  emulator (blocking), iOS Maestro on schedule/manual. Nightly: full Maestro suite both
  platforms. Branch protection must require these checks (documented in README; `gh`
  applied where token scope allows).

## 9. Delivery order (each step gated; next starts only when prior is green)

1. Repo init + `flutter create` + engine package skeleton + guardrails/hooks/CI skeletons.
2. Circadian engine (physics → context mask → beam search → quick turnaround) + golden tests.
3. Time layer (tz resolver, DST validation) + Drift DBs + repositories + airport seed DB.
4. UI features (onboarding → trip builder → timeline/Now → detail sheets).
5. Platform services (notifications, clock guard, disruption, survey, adherence).
6. Lookup/sync client interfaces + fakes; CLI harness.
7. Integration tests + Maestro flows; verify hooks end-to-end (a deliberately failing
   push must be blocked); enable branch protection; push.

## 9a. Builder-check resolutions (2026-12-14, user-approved)

1. **Engine oracle:** goldens are *calibrated*, not circular — spec constants plus
   gap-fillers (η/ξ, melatonin PD `M_max/H_sat/σ/β_IP/β_CP/m/A(φ)`, caffeine `g_max/IC_50/V_d`,
   cost weights, λ, φ_target definition, middle-chronotype τx) taken from the cited papers
   (JFK 1999, St. Hilaire 2007/Breslow 2013, Serkh & Forger 2014); tests assert qualitative
   anchors (morning light advances / evening light delays phase; melatonin PRC zones;
   amplitude stays ≥0.75) with stated tolerances, then goldens freeze from the calibrated
   impl. NFR-07 exactness = exact equality on emitted schedule (action+UTC ms), 1e-9 on
   trajectory floats.
2. **Granularity:** 30-minute decision steps (FR-09 + mask win over §2.4's hourly steps;
   TAKEOFF_LANDING is a 30-min window). NFR-02 <250 ms remains a hard gate; miss ⇒
   optimize/prune, never silently re-baseline.
3. **Segments:** `solve(trip)` emits one plan per segment; circadian state chains
   segment→segment; timeline/Now stitch segments; notifications/adherence key to owning
   plan; latency budget is per-trip. AUTO display tz = linear interpolation of
   origin→destination offset by flight-progress fraction.
4. **Guidance copy:** authored from §§1–2 of the spec, marked DRAFT pending user clinical
   review; tests assert structure + exact FR-10 string.

## 10. Builder's discretion (settled calls, stated so they can be corrected)

- Airport seed scope (§5), complexity split threshold (§6), iOS E2E scheduling (§7.4),
  CLI harness shape (§3) — sensible defaults; changing any does not change what ships.
- Dependency versions pinned to spec §5.3 majors unless `pub` resolution forces a bump,
  recorded in the plan.
