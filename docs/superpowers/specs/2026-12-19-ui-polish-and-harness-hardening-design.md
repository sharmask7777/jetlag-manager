# UI Polish + Harness Hardening — Design

**Date:** 2026-12-19
**Branch:** `fix/ci-maestro-flakiness`
**Status:** awaiting approval

## 1. Intent

A multimodal pass over the real UI (fresh iPhone 17 Pro Max simulator, iOS 26.5,
Maestro-driven screenshots of onboarding, trips, trip builder, generate sheet,
visual plan, block detail, list mode and tz toggle) plus a read of every UI
surface and both device harnesses found two connected problems:

1. **The UI leaks implementation detail and contradicts itself.** The Now card
   says "Nothing scheduled right now" twice and shows the *next* block's
   countdown under the Now heading; countdowns have no days unit ("starts in
   8809 h"); raw enums (`NEUTRAL`, `GROUND_NIGHT`, `CAFFEINE_CUTOFF`) are
   rendered as user copy; the caffeine-cutoff point block is listed as
   "18:30 → 18:30"; the tz toggle wraps its labels ("Destination\ntime"); the
   detail sheet never says *when* the block is; and the generate/consent sheets
   are non-scrollable Columns that can overflow.
2. **The device harness is not trustworthy cross-platform.** On a fresh iOS
   simulator the PR-shaped iOS smoke flow fails: after `generate_confirm` the
   notification-permission explainer appears and the iOS flow never dismisses
   it, so `plan_visual_grid` never shows. Android flows handle it; both iOS
   flows don't. The pre-push hook also runs the *Android* flows whenever any
   device is attached, including a booted iOS simulator. The four flows
   duplicate the entire onboarding + trip journey, and `.maestro/ios/` has no
   visual flow at all.

The goal is to fix the user-visible presentation issues and make the harness
honest and reusable, without changing plan math, persisted data or the Semantics
ids the flows depend on.

## 2. Goals / non-goals / anti-goals

**Goals**

- Every user-facing plan string is human copy: friendly action labels,
  humanized context, day-aware countdowns, no raw enums.
- The Now view says exactly one thing per card: what is now, what is next, and
  the countdown that belongs to each.
- Time-range labels never wrap mid-word; sheets never overflow at large text.
- A block's detail sheet always states its time span and display zone.
- Maestro flows: iOS handles the permission explainer, flows share subflows,
  pre-push picks flows matching the attached platform, `.maestro/ios/` gains
  the visual flow, and the no-op CI pre-grant is gone.
- The repaired iOS smoke + visual flows actually pass on the simulator.

**Non-goals (deliberate, this pass)**

- Adding a Flutter web target or a Playwright harness. `lib/main.dart` imports
  `dart:io` and the plugin set is native-only; there is nothing for Playwright
  to drive without a separate web-port project. The Playwright-equivalent
  (visual regression) is covered by golden tests instead.
- Pixel-diff gating of device screenshots (OS-version-dependent baselines).
- Dark theme (the app currently ships light-only; enabling it is a separate
  product decision).
- Redesigning onboarding or the plan-generation UX.
- Lazy day building in `PlanVisual` (assessed: a 14-day plan is ~14 day
  sections; eager building is not a demonstrated problem).
- Changing the fixed December-2027 dates in Maestro flows (they keep CI
  DST-free and future-proof; the day-aware countdown makes the horizon read
  sanely).

**Anti-goals**

- Making flows pass by weakening assertions (e.g. dropping
  `plan_visual_grid`).
- Fixing wrapping by shrinking text arbitrarily or truncating words.
- Renaming/removing Semantics ids the integration tests and Maestro flows use.
- Breaking the ≥90% app coverage gate or the cognitive-complexity gate.

## 3. Constraints

- Flutter 3.50.3 / Dart 3.14.3, `very_good_analysis`, 100-column format.
- `scripts/check.sh` is the single gate: format, analyze `--fatal-infos`,
  `flutter test --coverage`, ≥90% line coverage, package gate, complexity ≤15.
- All UI state comes from injected clocks/providers; no new dependencies unless
  justified (this design adds none).
- iOS flows cannot pre-grant notifications (`simctl privacy` has no
  notifications service) - they must tolerate the explainer.
- Maestro 2.12.1; `runFlow.when.platform` conditionals are supported.

## 4. Approaches considered

**A. UI polish + harness hardening (chosen).** Fix the presentation layer and
the harness together, because the harness is how the UI was inspected and it
is currently failing on iOS. Trade-off: the largest diff of the three.

**B. Harness only.** Repair Maestro/CI/hooks. Trade-off: leaves the duplicated
empty state, raw enums and wrapping in the product; the "multimodal analysis"
half of the request would produce no change.

**C. UI only.** Polish the screens and tests, leave the harness untouched.
Trade-off: the iOS smoke flow stays red on fresh simulators, which is exactly
the kind of unverified UI this pass is trying to avoid.

A was approved by the user on 2026-12-19.

## 5. Workstream UI - presentation fixes

### UI-1. Human-readable plan copy (shared)

New pure helpers in `lib/features/timeline/plan_visual.dart` (next to the
existing `planActionLabel`/`planActionIcon`) or a small new
`plan_copy.dart` if it keeps `plan_visual.dart` under the complexity budget:

- `planContextLabel(String contextEnv)`: `GROUND_DAY` → "On the ground",
  `GROUND_NIGHT` → "On the ground · night", `IN_FLIGHT` → "In flight",
  `TAKEOFF_LANDING` → "Takeoff/landing"; unknown values fall back to the raw
  value (same honesty rule as `planActionLabel`).
- `isPointBlock(ActionBlock)`: strictly `startUtcMs == endUtcMs`, so point
  markers never render a bogus range. `_isMarkerBlock` is NOT reused here:
  it also covers interval blocks (`CAFFEINE_OK`, `PEAK_FATIGUE`), which must
  keep their spans.

### UI-2. Day-aware countdown

`formatDurationCountdown` in `now_view.dart` gains a days unit:

- `≥ 24 h` → `starts in 367 d 1 h` (days + remaining hours; minutes dropped
  when a day component exists),
- else the current `h`/`min` forms,
- zero/negative → `now` instead of `ends in 0 min`.

Existing tests in `test/timeline/now_view_visual_test.dart` are updated.

### UI-3. NowView card structure

- Now card: `block == null` renders heading "Now", title "No current action"
  and no subtitle/countdown duplication; `block != null` renders the friendly
  label, `"<context> · <range>"`, and `ends in …`.
- Next card: friendly label, context/range, `starts in …`; empty state
  "No further actions" with no countdown.
- The raw `block.actionType` line is removed. The next block's countdown never
  renders under the Now heading.
- Semantics ids `now_current_action` / `now_next_action` / `now_progress`
  unchanged.
- Tests: update `now_view_visual_test.dart` (it currently asserts
  `textContaining('SEEK_LIGHT')` and the next-countdown fallback) and add an
  explicit empty-plan regression test asserting each empty string appears
  once.

### UI-4. Timezone toggle never wraps

`_tzToggle()` in `timeline_screen.dart`:

- `showSelectedIcon: false` (the check icon currently steals the width that
  forces the wrap),
- each segment label is `Text(mode.label, maxLines: 1, overflow:
  TextOverflow.ellipsis)`.
- Visible labels stay "Home time" / "Destination time" / "Auto" so all
  existing `find.text`/Maestro selectors keep working.
- Regression test at 320 dp width asserting no `RenderFlex` overflow and that
  the three labels are single-line.

### UI-5. List-mode tiles

`_blockTile` in `timeline_screen.dart`:

- leading icon: `planActionIcon` inside a small colored avatar using
  `planActionColor` (outline for transparent types),
- title: `planActionLabel(actionType)`,
- subtitle: compact range + context, e.g. `22:15 → 05:45 · In flight`; point
  blocks render `<HH:mm> · <context>` (e.g. `18:30 · On the ground`) - a
  single instant, no arrow, and the friendly title already names the action,
- keep `timeline_block_<i>` semantics and `AdherenceControls` unchanged;
  the Semantics *label* is humanized (`Seek light, Upcoming`) - only the
  identifier is frozen, the label is user-facing accessibility copy,
- add a compact display-zone range formatter (same offset helpers as
  `_labelFor`; dates shown only when the day changes).

### UI-6. Detail sheet context

`block_detail_sheet.dart`:

- title becomes `planActionLabel(_current.actionType)` (fallback to the raw
  value for unknown types),
- a context line under the title: `"<context label> · <whenLabel>"` whenever a
  `whenLabel` was supplied (not only for SLEEP); the SLEEP duration line keeps
  its own when text,
- the zone is named, not implied: a new optional `zoneLabel` parameter on
  `BlockDetailSheet`/`showBlockDetail` is appended to that context line
  (`Auto`, `Home time`, `Destination time`); the timeline passes its active
  mode at all four call sites, direct callers may omit it,
- point blocks show one instant, not `→` the same instant,
- clinical metadata, guidance, tips, FR-10 fallback and adherence controls
  unchanged.

### UI-7. Sheet scroll safety

- `GeneratePlanSheet` and `MelatoninConsentSheet` content is wrapped in
  `SafeArea` + `SingleChildScrollView` (the generate sheet already uses
  `isScrollControlled: true`).
- Widget tests render both at 320×568 with `textScaler: 1.5` and assert no
  overflow exception.

### UI-8. Plan header date range

A compact caption between the AppBar and the tz toggle: the plan's displayed
date span in the active zone, e.g. `19 Dec – 22 Dec · Auto`, semantics id
`plan_date_range`. It uses the first block start and last block end through the
same display-offset helpers, so HOME/DESTINATION/AUTO stay consistent, and it
is hidden when there are no blocks.

### UI-9. Trips list humanization

`TripsListScreen`:

- subtitle becomes `"Upcoming · Home Asia/Kolkata"`-style humanized status
  (`DRAFT`→"Draft", `UPCOMING`→"Upcoming", `ACTIVE`→"Active",
  `COMPLETED`→"Completed"), never the raw CHECK value,
- empty state gains one explanatory line ("Create a trip to generate your
  first plan.").

### UI-10. Trip-builder home timezone

On iOS `DateTime.now().timeZoneName` is not IANA, so the home field defaults to
`UTC` (observed on device). Fix: track whether the user edited the field; when
the first leg is saved and the field is untouched, set it from the origin
airport's IANA zone (the airport repository already exposes it). Falls back to
the current value when the airport is unknown.

### UI-11. PlanVisual legibility & accessibility

- Day header uses a display label (`Auto`, `Home`, `Destination`) instead of
  `mode.dbValue` (`AUTO`).
- Minimum touch extent: a portion rendered below 24 dp keeps its true painted
  height but gets an interactive area of at least 24 dp (clamped to the track
  and to the gap before the next portion), so inverted AUTO segments and thin
  markers are tappable.
- Fixed-height marker/header text clamps (`maxLines: 1`, ellipsis,
  `FittedBox.scaleDown` where a fixed height would clip at large text scale).
- Golden `test/timeline/goldens/plan_visual_day.png` is regenerated for the
  header-label change (tolerant comparator stays).

## 6. Workstream H - harness hardening

### H-1. Shared Maestro subflows

Extract the repeated journey into `subflows/`:

- `subflows/onboarding.yaml` - age, chips, save; platform-specific tactics
  guarded with `runFlow.when.platform` (iOS taps chips before typing and uses
  `pressKey: Enter` instead of `hideKeyboard`; Android keeps
  `scrollUntilVisible`/`hideKeyboard`).
- `subflows/create_trip.yaml` - title + two legs, asserting `saved_leg_<n>`
  (not the weaker `trip_add_leg`) after each save.
- `subflows/generate_plan.yaml` - open plan, generate, then the permission
  handling below, and wait for `plan_visual_grid`.

Parents (`smoke_onboarding_to_plan.yaml`, `full_timeline_tz.yaml`,
`visual_plan.yaml`, and the `.maestro/ios/` variants) keep their appId, tags
and flow-specific tail. Fixed December-2027 dates stay.

### H-2. Permission explainer handling

`subflows/dismiss_notification_permission.yaml`:

```yaml
- tapOn: { id: notification_explainer_allow, optional: true }
- tapOn: { text: "Allow", optional: true }
```

run after `generate_confirm` in every flow (a no-op when Android pre-granted).
This is the root cause of today's iOS failure.

### H-3. Platform-aware pre-push

`.githooks/pre-push`: when an Android device is attached run
`.maestro/*.yaml`; when only an iOS simulator is booted run
`.maestro/ios/*.yaml` (both with `--include-tags=smoke`). Today it runs the
Android-appId flows against iOS.

### H-4. iOS visual flow + script support

Add `.maestro/ios/visual_plan.yaml` (iOS appId, iOS keyboard tactics, and the
scrim-tap sheet dismissal below) and a `visual` case in `scripts/e2e_ios.sh`
so `E2E_SUITE=visual` works on both platforms. `E2E_SUITE=all` on iOS includes
it too, matching Android (nightly iOS runs `all`; the leg is manual-dispatch
only, so the extra ~2.5 min is acceptable).

The visual flows close the block-detail sheet through a shared
`subflows/close_sheet.yaml`: `pressKey: BACK` on Android, a scrim tap
(`point: 50%,8%` - far above any sheet) on iOS, selected with
`runFlow.when.platform`. BACK is not assumed to work on iOS.

### H-5. CI pre-grant cleanup

`.github/workflows/ci.yml` pre-grants `POST_NOTIFICATIONS` before the APK is
installed (always a no-op). Remove it; `scripts/e2e_android.sh` grants after
install, which is the effective grant.

### H-6. Visual regression mechanism (Playwright-equivalent)

- Keep/extend Flutter golden tests as the deterministic visual gate (the
  existing tolerant comparator in `plan_visual_test.dart`), adding NowView
  and detail-sheet goldens whose test names contain `golden`. The macOS CI
  golden step widens from
  `flutter test test/timeline/plan_visual_test.dart --name golden` to
  `flutter test test/timeline --name golden`, so the new baselines are
  actually gated (the Ubuntu quality job still skips goldens via
  `JETLAG_SKIP_GOLDENS=1`; baselines are committed from macOS).
- Maestro continues to emit screenshots at each surface as review artifacts;
  device-pixel diffing against committed baselines is documented as a
  deliberate non-goal (OS-version variance) rather than silently absent.

## 7. Verification

- `flutter analyze --fatal-infos`, `flutter test --coverage` +
  `scripts/coverage_gate.sh`, `scripts/complexity.sh` (via `make check`).
- Widget tests for every UI-* item, including the 320 dp / 1.5 text-scale
  overflow regressions and the empty-Now-card duplication.
- Golden updates reviewed visually before committing.
- Device proof on the iPhone 17 Pro Max simulator: repaired iOS smoke flow
  passes, and the new iOS visual flow passes; artifacts under `build/e2e/`.
- Independent review of the full diff by a review subagent on DeepSeek V4.1
  Flash (max effort) before merge.

## 8. Decided vs left to the builder

**Decided here:** scope A; no web/Playwright target; no dark theme; fixed flow
dates stay; Semantics ids are frozen; labels keep their full text; golden tests
are the visual gate.

**Left to the builder:** exact widget structure of the Now card, exact
subflow split and env parameterization, whether `plan_copy.dart` is a separate
file, the precise clamping algorithm for minimum touch extents, and the
ordering of the subflow refactor so each intermediate state stays runnable.

## 9. Builder-check resolutions (controller calls, 2026-12-19)

A fresh reviewer read the design cold; every question was settled here rather
than reopened with the user:

1. **Zone in the detail sheet:** show it - optional `zoneLabel` on the sheet,
   appended to the context line (see UI-6).
2. **`isPointBlock`:** strictly zero-length; `_isMarkerBlock` conflates
   interval blocks (see UI-1).
3. **New goldens are CI-gated:** widen the macOS golden step to
   `flutter test test/timeline --name golden` (see H-6).
4. **Point-block subtitle:** `<HH:mm> · <context>`, no duplicated action name
   (see UI-5).
5. **iOS sheet dismissal:** platform-conditional subflow - BACK on Android,
   scrim tap on iOS (see H-4).
6. **`E2E_SUITE=all` on iOS includes visual:** yes, matching Android (H-4).
7. **List Semantics label humanized:** yes; the identifier stays frozen, the
   label does not (see UI-5).
