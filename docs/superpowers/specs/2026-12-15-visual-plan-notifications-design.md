# Visual Plan + Notification Hardening — Design

**Date:** 2026-12-15 · **Base:** v1.0.0 (`a1e7eeb`+) on `main`, remote `sharmask7777/jetlag-manager`
**Status:** Approach A user-approved 2026-12-15; awaiting this doc's approval.

## 1. Intent

Two user-reported gaps in v1.0.0:
1. **Notifications unverified end-to-end.** Scheduling exists (rolling ≤55+sentinel, START + 15-min PRE_ALERT, reconcile on generate/resume/timeline/12 h) but: tap handler is a no-op (no deep-link to block, contra spec §5.1), permission denial is silent (requested bluntly in `main()`, no explainer/banner), and on-device delivery timing was never observed.
2. **Plan is text-only.** Timeshifter's proven visual language (researched 2026-12-15): glanceable now/next icons + per-day color-bar timelines (yellow=seek light, slashed/orange=avoid, blue=sleep, coffee/pill overlays, tap-for-details).

## 2. Workstream 1 — Notifications: close gaps, prove delivery

- **Permission UX:** request at first plan generation (with brief explainer sheet: what/when alerts fire), not cold launch. If denied → persistent non-blocking banner on timeline (`notification_permission_banner`, Semantics id) with "Open settings" (Android app-settings intent / iOS `App-Prefs:` — implement Android intent + iOS URL via platform channel or `url_launcher` if already available; document choice). Re-check permission state on resume; banner clears when granted. Exact-alarm denial banner (existing) stays.
- **Tap deep-link:** payload becomes JSON `{planId, blockId}` (sentinel keeps its body-only behavior). `onDidReceiveNotificationResponse` → parse → go_router to `/trips/:tripId/plan` resolving tripId from plan row, then open BlockDetailSheet for blockId (or scroll+highlight if sheet plumbing is awkward — sheet preferred). Cold-start tap (app terminated) handled via `getNotificationAppLaunchDetails`.
- **Device verification (the proof):** scripted run on Android emulator + iOS simulator: create trip whose first block starts within ~3 minutes of generation (relative wall times computed at runtime), generate plan, assert OS-pending notification exists (`pendingNotificationRequests` via existing gateway debug/test hook or `adb shell dumpsys notification`), wait real-time until trigger ±60 s window, assert posted (Android: `dumpsys notification` / logcat from plugin; iOS: simulator NotificationCenter via `simctl` spawn log or screenshot evidence), tap it → app opens at correct block detail. Record evidence in report; add `scripts/verify_notifications.sh` capturing the Android half for reruns. Document iOS limits honestly if sim can't assert.
- Fix any scheduling defects found (e.g. triggers in past on late generation, PRE_ALERT slot accounting already verified).

## 3. Workstream 2 — Visual day-bar plan (Approach A)

New widget `lib/features/timeline/plan_visual.dart`, shown on `/trips/:id/plan` in place of the text list when Visual mode selected (toggle Visual/List persisted only in-memory session state, default Visual; Semantics `plan_view_toggle`, `plan_visual_grid`):

- **Rows = local days in current display zone** (existing HOME/DESTINATION/AUTO toggle governs labels; AUTO ground/in-flight rules unchanged, reused from timeline code). Horizon = stitched current plans' block range. Day label: `Tue 21 Dec` + zone abbrev.
- **Axis:** 24 h per row, hour ticks 00/06/12/18/24 (small labels), row height ~56–64 dp.
- **Primary segments** (priority-1 blocks clipped to day bounds): SEEK_LIGHT amber/yellow `#F2B705`-ish (Material3-adaptive, dark-mode safe tones defined in widget), AVOID_LIGHT grey-blue with diagonal hatch (CustomPainter stripes — distinguishable without color), SLEEP deep blue `#26356E`, NAP pale blue, NEUTRAL transparent/subtle outline. Border radius small; segment ≥2 min wide rendered min 2 dp w/ tap target expanded via row hit areas.
- **Overlays (priority-2 markers):** CAFFEINE_OK span → coffee icon row tinted segment underline/icons at span start..end (icon ☕ via Material `Icons.coffee` in brown); CAFFEINE_CUTOFF instant → coffee-off icon (`Icons.coffee_outlined` + slash painter or `Icons.block` badge) at instant x; MELATONIN instant → pill icon (`Icons.medication`) white dot style; flight spans: blocks whose contextEnv IN_FLIGHT/TAKEOFF_LANDING get ✈ icon at span start + span rendered slightly elevated/hatched border — implement as small plane icon at segment start for flight-context segments (contextEnv available on persisted blocks).
- **Now-line:** vertical line at current-time x-position on today's row (and only today's), clock-calced via existing injected clock provider; screenshot/refresh on minute tick while visible (Timer.periodic 60 s, cancelled on dispose). Past portion of today's segments dimmed (alpha overlay left of now-line).
- **Tap:** segment tap → existing BlockDetailSheet(block) (same guidance resolution). Markers have Semantics labels describing action+time for accessibility; segments carry `Semantics(identifier: 'plan_segment_<blockId>')` + label "Seek light 08:00–10:30" for Maestro/a11y.
- **Legend:** bottom row of chips: Seek light / Avoid light / Sleep / Nap / Caffeine / Melatonin with color swatches (Semantics `plan_visual_legend`).
- **NowView upgrade:** big rounded card colored by current action type with large icon (sun/moon/coffee/pill/plane per action), action title, local time range, progress bar through block (elapsed/total), countdown text ("ends in 1 h 20 min"), next-action strip below. Keep existing Semantics ids (`now_current_action` etc.) working for Maestro/integration tests (move ids to new card roots).
- **Text list preserved** as List mode (existing `_blockTile`), incl. adherence controls. Visual mode rows also expose adherence via detail sheet (already there).

Data: no schema/model changes — consumes stitched blocks (start/end UTC, actionType, contextEnv, guidanceCode) + display-tz logic extracted/shared from timeline_screen (refactor minimal: extract tz-label/offset helpers into a small shared file used by both, no behavior change to list mode).

## 4. Testing

- Widget tests: day-row segmentation/clipping at midnight, overlay marker placement (melatonin instant x within tolerance), now-line position with fake clock, tap segment opens correct detail sheet, Visual/List toggle, AUTO display zone rows shift correctly, legend present, NowView progress fraction.
- Golden screenshot tests for one fixture day at phone size (light+dark) — using Roboto/standard test fonts available on host; if host rasterization flakes, keep Maestro screenshot evidence instead and say so.
- Maestro: new flow `visual_plan.yaml` (tag smoke? NO — full suite flow; smoke stays onboarding→plan existence) taps a `plan_segment_*` + asserts detail sheet; update e2e scripts run locally on emulator, evidence recorded.
- Notifications: gateway/scheduler unit tests for permission-state banner logic + payload parse/deep-link routing (fake gateway captures payload); device verification script run recorded (emulator required; iOS sim best-effort documented).
- Gates unchanged: check.sh (format100, analyze fatal-infos, coverage ≥90% app, complexity ≤15), pre-push hook, PR CI required checks. Visual code must be covered by widget tests to hold coverage.

## 5. Delivery order

1. Notifications: permission UX + banner, deep-link payload/tap routing (+launch details), unit tests.
2. Visual: shared display-tz helpers, PlanVisual widget + legend, NowView upgrade, toggle wiring, widget/golden tests.
3. Device verification: notifications script run (Android required, iOS best-effort), Maestro visual flow on emulator, screenshots.
4. Release: bump pubspec patch (1.0.1+2), PR or direct push per branch protection flow used in v1.0.0 (admin push allowed, CI must go green), tag v1.0.1 → signed release assets verified by download+checksum+apksigner.

## 5a. Builder-check resolutions (2026-12-15, controller calls — covered by design approval)

1. **Permission state machine:** explainer shown at generate-sheet confirm, *before* solving; declining/dismissing never blocks generation (reconcile simply schedules nothing, banner appears). "Asked" flag persisted via new `shared_preferences` dependency (also enables display-tz persistence as a bonus fix). OS status queried via gateway (new `notificationPermissionStatus()` returning authorized/denied/notDetermined where platform allows; Android notDetermined-vs-denied ambiguity resolved by the asked-flag: not authorized + asked ⇒ denied/banner; not authorized + not asked ⇒ explainer). v1.0.0 upgraders: authorized ⇒ skip explainer; denied + no flag ⇒ treated denied (banner + Open Settings at next generate). Disruption replans never re-ask (banner covers). Request happens *before* solve so the post-generation reconcile sees the final status.
2. **AUTO geometry:** segment edges projected per-instant with existing `displayOffsetMin` interpolation; day rows bucketed by projected local date of segment start; westbound-warp inverted segments clamped to minimum width at segment start x; now-line uses same per-instant projection. HOME/DESTINATION unaffected (fixed offset). Westbound AUTO golden/widget test pins behavior; footnote in UI when AUTO day contains warped segments? (skip footnote v1 — clamp is cosmetic-minor; note in report).
3. **Verification evidence split:** (a) delivery proof = on-device `integration_test` seeding manufactured imminent blocks via repositories with real clock + real plugin gateway, asserting OS-pending then posted within window; (b) generation proof = UI flow on emulator asserting pending count >0 after real generation (dumpsys). Shell script wraps (a)/(b) captures for Android; iOS best-effort documented. Neither alone is claimed as full-flow proof.

## 6. Non-goals / calls made

- No circadian-curve chart (Approach C rejected: not actionable). No new charting dependency (hand-rolled CustomPainter/Row layout — zero-setup NFR-08 preserved). No notification *content* redesign beyond deep-link (copy already action-specific).
- Display-tz toggle remains session-only (pre-existing documented limitation, unchanged).
- *(My calls: legend always visible; flight icon only at span start; past-dim overlay on today row — cosmetic, correctable.)*
