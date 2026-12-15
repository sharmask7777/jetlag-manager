# Visual Plan + Notification Hardening Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close v1.0.0's notification gaps (permission UX, tap deep-linking, on-device delivery proof) and add a Timeshifter-style visual day-bar plan + upgraded Now view, shipped as signed v1.0.1.

**Architecture:** NotificationGateway gains a status query; permission explainer hooks generate-sheet confirm with a `shared_preferences`-persisted asked-flag; payloads become JSON `{planId, blockId}` routed through go_router to the existing BlockDetailSheet. Visual plan is a hand-rolled widget (no new charting dep) rendering stitched priority-1 blocks as day rows in the active display zone with overlay markers, reusing extracted display-tz helpers; text list remains as List mode.

**Tech Stack:** Flutter 3.50.3/Dart 3.14.3, flutter_local_notifications 18, go_router, Riverpod, shared_preferences (new), Maestro, GitHub Actions release workflow (existing).

**Spec:** `docs/superpowers/specs/2026-12-15-visual-plan-notifications-design.md` (incl. §5a resolutions)

## Global Constraints

- Existing gates unchanged: very_good_analysis + strict modes, `flutter analyze --fatal-infos` clean, format 100 cols, complexity ≤15 root, coverage ≥90% app / ≥95% engine, `scripts/check.sh` green, pre-push hook + PR CI required checks (5) must stay green.
- Toolchain: `export PATH="$HOME/flutter/bin:$HOME/Library/Android/sdk/platform-tools:$PATH"` prefix; subagents on `opencode-go/muse-ember-1.1-free`.
- Notifications: ≤55 pending + 1 sentinel; START + 15-min PRE_ALERT (AVOID_LIGHT/SLEEP only); sentinel body exactly "Open app to load your next jet lag alerts."; exact→inexact fallback unchanged.
- No schema changes (no new tables/columns); no new charting dependency (shared_preferences is the only new dep, for asked-flag + display-tz persistence).
- Keep all existing Semantics ids working (`now_current_action`, `timeline_list`, `tz_toggle`, detail-sheet ids); new ids added per task Interfaces.
- Release: signed only via existing keystore/secrets path; version bump 1.0.1+2; tag `v1.0.1`; verify assets by download + checksum + `apksigner verify`.

## Review Focus

1. **Permanently-denied permission (Android):** reasonable expectation — explainer at most once per generate attempt, then banner + Open Settings; never a nag loop, never blocks plan creation. Pinned in Task 1 tests.
2. **Notification tap with app killed / trip deleted since scheduling:** reasonable expectation — opens app at plan or trips list gracefully, never crashes. Pinned in Task 2 tests.
3. **Westbound AUTO warp:** reasonable expectation — no negative-width segments, no layout overflow, rows remain readable. Pinned in Task 3 westbound test.
4. **Midnight-spanning block:** reasonable expectation — clipped correctly on both day rows; tapping either part opens the same block's detail sheet. Pinned in Task 3 tests.
5. **Color-only encoding:** reasonable expectation — AVOID distinguishable by hatch in dark mode/grayscale; every segment/marker has a Semantics label. Pinned in Task 3 tests.

---

### Task 1: Notification permission status, explainer, denied banner

**Files:**
- Modify: `pubspec.yaml` (+`shared_preferences`), `lib/core/notifications/notification_gateway.dart` (status API), `lib/main.dart` (remove cold-launch request), `lib/features/timeline/generate_plan_sheet.dart` (explainer hook), `lib/features/timeline/timeline_screen.dart` (banner), `lib/core/providers.dart` (status provider + prefs), `lib/app.dart` (resume re-check refresh)
- Create: `lib/features/timeline/notification_permission_banner.dart` (or fold into clock_skew_banner.dart file — implementer's choice, one file preferred)
- Test: `test/notifications/permission_flow_test.dart`

**Interfaces:**
- Consumes: existing `NotificationGateway.requestNotificationsPermission()` (void today), `exactAlarmDeniedProvider` pattern, `rollingSchedulerProvider`.
- Produces: `enum NotificationPermissionStatus { authorized, denied, notDetermined }`; `Future<NotificationPermissionStatus> notificationPermissionStatus()` on gateway (Android: `areNotificationsEnabled` + asked-flag resolution in Dart service layer; iOS: `checkPermissions()` authorized/notDetermined/denied mapping); `NotificationPermissionService` (lib/core/notifications/) with `Future<bool> ensurePermissionForGeneration(BuildContext)` — shows explainer sheet (Semantics `notification_explainer`, `notification_explainer_allow`, `notification_explainer_not_now`) iff status==notDetermined && !askedFlag, persists askedFlag in shared_preferences key `notif_permission_asked_v1`, then calls OS request iff shouldAsk; returns final authorized bool. Provider `notificationPermissionDeniedProvider` (bool, refreshed on resume + after generate). Banner widget Semantics `notification_permission_banner` + `notification_permission_open_settings`.

- [ ] **Step 1:** Write failing tests: (a) notDetermined+notAsked → explainer shows, Allow → OS request called, flag persisted, returns authorized (fake gateway); (b) Not now → no OS request, flag persisted, returns false, generation still proceeds (service-level: ensure returns false, sheet caller test shows generation continues); (c) denied+asked → no explainer, banner provider true; (d) authorized → no explainer/banner; (e) v1 upgrader (denied, no flag) → banner, explainer shown once at next generate then flag set.
- [ ] **Step 2:** Run `flutter test test/notifications/permission_flow_test.dart` — expect FAIL (API missing).
- [ ] **Step 3:** Implement gateway status (plugin: Android `areNotificationsEnabled()` via `resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()`, iOS `checkPermissions()`), service + explainer sheet (copy: "Get plan alerts — Timeshifter-style reminders fire at each light/sleep/caffeine transition, even with the app closed." buttons Allow / Not now), hook in GeneratePlanSheet confirm BEFORE calling generate (await ensure; ignore result for generation), remove `main.dart` cold-launch request (keep plugin initialize), banner in timeline when deniedProvider true with Open Settings (Android: `Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)` via platform channel — reuse jetlag_platform_plugin package: add `openNotificationSettings` handler Android + iOS `UIApplication.openSettingsURLString` via plugin; if plugin method proves heavy, implement Android intent in plugin + iOS openSettings in AppDelegate channel — document).
- [ ] **Step 4:** Run tests + `scripts/check.sh` — PASS.
- [ ] **Step 5:** Commit `feat(notifications): explainer-at-generation permission flow with denied banner`.

### Task 2: Notification tap deep-linking (foreground + cold start)

**Files:**
- Modify: `lib/core/notifications/rolling_scheduler.dart` (payload JSON), `lib/core/notifications/notification_gateway.dart` (response callback wiring), `lib/core/router.dart` (route param handling), `lib/features/timeline/timeline_screen.dart` (open detail on arrival), `lib/data/repositories/plan_repository.dart` (plan→trip lookup if missing — verify existing `getPlanById`/tripId accessor, add minimal if absent)
- Test: `test/notifications/notification_deeplink_test.dart`

**Interfaces:**
- Consumes: Task 1 gateway; scheduler entries carry `blockId` + owning `planId` (extend internal entry record if needed — scheduler already knows plan per block via getAllCurrentPlansWithBlocks; thread planId through).
- Produces: payload JSON string `{"planId":"...","blockId":"...|sentinel"}` (sentinel payload stays plain `'sentinel'` for back-compat — or migrate sentinel too with blockId null; pick one, document, test old-payload tolerance: malformed/legacy payload → no-op safe); `NotificationTapRouter.handlePayload(String?)` in gateway layer resolving to a route string `/trips/<tripId>/plan?block=<blockId>` or null-safe fallback `/trips`; timeline screen reads `block` query param on open → post-frame opens BlockDetailSheet for that block if still present (deleted trip/block → silently show plan/list).

- [ ] **Step 1:** Write failing tests: payload encode/decode round-trip; legacy `'sentinel'`/garbage payload → null route, no throw; tap routing with fake gateway callback → router receives correct route; cold-start launchDetails with payload → same routing after init; deleted-block id → timeline opens without sheet/crash.
- [ ] **Step 2:** Run tests — expect FAIL.
- [ ] **Step 3:** Implement: scheduler payload JSON (keep ≤55 accounting untouched), gateway `onDidReceiveNotificationResponse` wired to an injectable handler set by app layer (avoid plugin singleton coupling in tests), `getNotificationAppLaunchDetails` check in main/app init (after DB open; route once), timeline query-param consumption.
- [ ] **Step 4:** Run tests + check.sh — PASS. Existing scheduler tests updated for payload shape (count/order assertions unchanged).
- [ ] **Step 5:** Commit `feat(notifications): tap deep-links to plan block (foreground + cold start)`.

### Task 3: Visual day-bar plan + NowView upgrade (+ display-tz persistence)

**Files:**
- Create: `lib/features/timeline/plan_visual.dart`, `lib/features/timeline/display_tz.dart` (extracted helpers from timeline_screen: per-instant offset incl. AUTO interpolation — move, don't duplicate; timeline_screen imports them)
- Modify: `lib/features/timeline/timeline_screen.dart` (Visual/List toggle default Visual, tz toggle persists via shared_preferences key `display_tz_mode_v1` mirroring profile `display_tz_mode` write-back), `lib/features/timeline/now_view.dart` (icon/color/progress upgrade, keep Semantics ids)
- Test: `test/timeline/plan_visual_test.dart`, `test/timeline/now_view_visual_test.dart` (new) + existing timeline tests updated

**Interfaces:**
- Consumes: stitched blocks `List<PlanBlockView>` as already loaded by TimelineScreen (start/end UTC ms, actionType, contextEnv, guidanceCode, ids — adapt to existing row types, no DB changes), display-tz helpers from timeline_screen (extract verbatim semantics), injected clock (`nowUtcMsProvider`), BlockDetailSheet.show API as used today.
- Produces: `PlanVisual({required List blocks, required DisplayTzMode mode, required int nowUtcMs, required void Function(block) onTapBlock})`; day rows keyed `plan_visual_day_yyyy-MM-dd` Semantics identifiers on day containers, segment Semantics `plan_segment_<blockId>` with label `"<Action> <HH:mm>–<HH:mm>"` in displayed zone; legend `plan_visual_legend`; toggle Semantics `plan_view_toggle_visual`/`plan_view_toggle_list` (keep id `tz_toggle` on existing toggle). Colors as consts in file: seek `#F2B705`, avoid base `#8A93A6` + hatch painter, sleep `#26356E`, nap `#7FA3C8`, neutral transparent+outline; dark-mode variants via `Theme.brightness` alpha adjustments (document). Overlay icons: `Icons.coffee` (caffeine_ok span, at span start, brown), `Icons.coffee_outlined`+slash at cutoff instant, `Icons.medication` melatonin instant, `Icons.flight` at flight-context segment starts. Now-line: 2dp `ColorScheme.error` vertical line on current day row only; past-dim `ColorScheme.scrim` alpha .25 overlay left of now on today row. Minute refresh: `Timer.periodic` 60 s only while mounted (dispose cancel), recomputes now via provider clock.
- AUTO/warp (design §5a.2): edges projected per-instant; inverted segment (end<start projected) clamped to 2dp width rendering at max(startX, previousSegmentEndX); bucket rows by projected local date of segment start.

- [ ] **Step 1:** Write failing tests: (a) fixture blocks across midnight → two day rows, segment clipped both rows, tap either part opens same block sheet; (b) melatonin/caffeine markers positioned (finder by icon Semantics label incl. blockId, x within tolerance via tester.getCenter vs expected fraction); (c) westbound AUTO fixture (e.g. SFO→home legs from existing fixtures reversed) → no overflow exception, clamped segment present; (d) hatch painter exists for AVOID (widget type CustomPaint with painter field check or golden); (e) NowView progress fraction at fake-now mid-block = elapsed/total ±0.02, countdown text; (f) tz toggle persists (shared_prefs mock: set destination, pump new screen, still destination) and profile row updated.
- [ ] **Step 2:** Run tests — expect FAIL.
- [ ] **Step 3:** Implement helpers extraction FIRST (existing timeline tests must pass unchanged after refactor), then PlanVisual + legend + toggle + NowView upgrade. Keep List mode identical behavior.
- [ ] **Step 4:** Run tests + check.sh — PASS. Golden screenshots: add 1 golden (visual fixture day, light theme) if host raster stable; else Maestro screenshot evidence in Task 4 and document skip.
- [ ] **Step 5:** Commit `feat(ui): Timeshifter-style visual day-bar plan + Now view progress`.

### Task 4: On-device notification verification + Maestro visual flow + v1.0.1 release

**Files:**
- Create: `integration_test/notification_delivery_test.dart`, `scripts/verify_notifications.sh`, `.maestro/visual_plan.yaml`
- Modify: `.maestro/smoke_onboarding_to_plan.yaml` only if needed for ids, `pubspec.yaml` version → `1.0.1+2`, `README.md` (device-verification matrix update)
- Test: the integration test + Maestro flow themselves

**Interfaces:**
- Consumes: Tasks 1–3; existing e2e scripts (`scripts/e2e_android.sh`), emulator AVD Medium_Phone_API_37, iPhone 17 sim, release workflow from v1.0.0.

- [ ] **Step 1:** Write `integration_test/notification_delivery_test.dart`: seeds trip+plan via repositories (existing test DB setup patterns) with manufactured blocks: one START at now+90 s (seek light), one PRE_ALERT-eligible AVOID at now+120 s (pre-alert at +105 s), generates via PlanController path or direct repository seed + reconcile call with REAL gateway (device run only; guard: skipUnless device via `Platform` check documented — unit host run must skip cleanly, not fail). Assert pending contains ids; test itself waits/polls up to 150 s for delivery evidence hook provided by script (dumpsys), then taps via launch payload path in-process (simulate tap callback → assert route/sheet). Keep total runtime bounded; document timing budget in file header.
- [ ] **Step 2:** `scripts/verify_notifications.sh`: builds/installs debug APK on emulator-5554, grants POST_NOTIFICATIONS (`adb shell pm grant`), runs the integration test device leg, captures `dumpsys notification` before/after trigger window + logcat plugin lines to `build/notification-evidence/`; exits nonzero if posted notification for our package/title not observed within window. Run it — expect PASS evidence (fix scheduling defects if delivery fails; loop back to Task 1/2 code with failing evidence, not script tweaks to force pass).
- [ ] **Step 3:** iOS sim best-effort: boot iPhone 17 sim, run same integration test (compile+run), attempt notification assertion via plugin pending list + `xcrun simctl spawn booted log` capture; record honestly what sim can/cannot prove (presentation in sim NotificationCenter may need screen capture — screenshot evidence acceptable).
- [ ] **Step 4:** Maestro `visual_plan.yaml`: launch (state preserved from smoke helper pattern — standalone with clearState + quick onboarding reuse via runFlow if existing pattern supports), open plan, assertVisible `plan_visual_grid`, tapOn `plan_segment_*` first segment, assertVisible detail sheet title/guidance, back, tap `tz_toggle`, assertVisible destination label text. Run on emulator via e2e script path; record pass + screenshot artifact.
- [ ] **Step 5:** Full gates: `scripts/check.sh` green; push main (pre-push hook incl. Maestro smoke if emulator attached); bump version already done in this task commits; tag `v1.0.1`, push tag, watch release workflow, verify assets (download + sha256 + apksigner), update README device matrix with concrete evidence links (run ids).
- [ ] **Step 6:** Commit(s) `test: on-device notification delivery proof + visual Maestro flow` and `chore(release): v1.0.1` (version bump separate commit before tag).

---

## Self-Review

1. **Spec coverage:** design §2 permission UX→T1, deep-link→T2, device proof→T4 steps1–3; §3 visual grid/legend/overlays/now-line/tap→T3, NowView upgrade→T3, §5a AUTO warp→T3 step1c, §5a asked-flag/upgraders→T1 step1e; Maestro visual→T4 step4; release→T4 step5. No design item without a task.
2. **Step scan:** each step one checkable action; code steps give signatures/payload shapes/Semantics ids (the contracts neighbors need), bodies left to implementer where tests determine behavior. T4 step2 fix-loop-back instruction prevents evidence-fudging.
3. **Type consistency:** `NotificationPermissionStatus` (T1) consumed by banner/provider in T1 only; payload JSON `{planId, blockId}` (T2) matches scheduler change; `PlanVisual` params (T3) match timeline wiring in T3; Semantics ids (`notification_permission_banner`, `plan_visual_grid`, `plan_segment_<id>`, `plan_view_toggle_*`) defined at creation, consumed by Maestro in T4.
4. **Review Focus:** each of 5 items has a pinned test in its owning task (T1 denied, T2 deleted/killed tap, T3 warp + midnight clip + hatch/labels).
5. **Proportion:** plan ≈1/6 the design+spec length; no code transcripts.
