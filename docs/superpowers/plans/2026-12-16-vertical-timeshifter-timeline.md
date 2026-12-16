# Vertical Timeshifter-Style Timeline Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the Visual plan scrolling bug and replace the horizontal 24h day-row representation with a vertical Timeshifter-style composable timeline that displays sun/moon day/night bars, separate avoid-light, caffeine-zone, and melatonin ideal-time sub-bars, and auto-scrolls to the current time on load.

**Architecture:** `PlanVisual` owns a `ScrollController` and renders a vertical `SingleChildScrollView` of 24-hour day canvases (`48` dp/hour = `1152` dp/day) with a left time gutter and four parallel vertical columns (Primary/Sun/Moon, Avoid Light, Caffeine Zone, Melatonin Zone). `TimelineScreen._content()` gives `PlanVisual` an `Expanded` viewport in Visual mode so touch scrolling works across the full trip and `PlanVisual` can jump to `nowUtcMs` on initial load.

**Tech Stack:** Flutter, Riverpod, `material_ui`, `flutter_test`

**Spec:** `docs/superpowers/specs/2026-12-16-vertical-timeshifter-timeline-design.md`

## Global Constraints
- Preserve existing `Semantics` identifiers: `plan_visual_grid`, `plan_visual_day_<key>`, `plan_segment_<id>`, `plan_marker_<id>`, `plan_now_line`, `plan_past_dim`, `plan_visual_legend`.
- Pass `dart format --line-length 100`, `flutter analyze --fatal-infos`, `flutter test`, and `./scripts/check.sh` (including >=90% coverage and cognitive complexity gates).

## Review Focus
- Empty `blocks` list: renders cleanly without scroll/range exceptions.
- `nowUtcMs` before first day or after last day: clamps auto-scroll offset safely within `[0, maxScrollExtent]`.
- Inverted projection (`end <= start` on westbound `AUTO` warp): `clampVerticalSegmentExtent` produces a non-negative `>= 4` dp bar inside the day bounds.
- Short segments (e.g., 30-min `NAP` = `24` dp): no `RenderFlex` text overflow inside bars.
- Multi-day trip scrolling in `TimelineScreen` Visual mode: dragging vertically on `PlanVisual` scrolls the timeline smoothly.

---

### Task 1: Vertical Geometry, Composable Bars, and Auto-Scroll in `PlanVisual`

**Files:**
- Modify: `lib/features/timeline/plan_visual.dart`
- Test: `test/timeline/plan_visual_test.dart`

- [ ] **Step 1: Write failing tests for vertical timeline layout, separate avoid-light/caffeine/melatonin columns, sun/moon icons, and auto-scroll to `now`**
  Update `test/timeline/plan_visual_test.dart` to assert:
  - `y`-axis time progression (`06:00` is above `18:00`, `day 2` is below `day 1`).
  - Sun (`Icons.wb_sunny`) on `SEEK_LIGHT` and Moon (`Icons.nightlight_round`) on `SLEEP`.
  - `AVOID_LIGHT`, `CAFFEINE_OK`, and `MELATONIN` appear in separate parallel horizontal columns (distinct `left` offsets, with `MELATONIN` to the right of the primary bar).
  - `CAFFEINE_OK` spans a vertical height proportional to its duration (`endMin - startMin`), not just a 24x24 icon.
  - `plan_now_line` is a horizontal line (`width > height`, `height == 2`) positioned at `nowMinutes / 1440 * dayHeight`, and `plan_past_dim` spans from `top == 0` to `nowY`.
  - Auto-scroll on load positions the `now` line inside the visible viewport on a multi-day trip.
  - Dragging vertically on `PlanVisual` scrolls the timeline.

- [ ] **Step 2: Run `flutter test test/timeline/plan_visual_test.dart` to verify failure**
  Expected: FAIL against the old horizontal `PlanVisual` implementation.

- [ ] **Step 3: Implement vertical `PlanVisual` in `lib/features/timeline/plan_visual.dart`**
  - Add `clampVerticalSegmentExtent` (vertical counterpart of `clampSegmentExtent`).
  - Split `CAFFEINE_OK` into interval portions (`_caffeinePortionsForBlock`) so it renders as a vertical zone bar in the Caffeine column; keep `CAFFEINE_CUTOFF` and `MELATONIN` as overlay markers/pills in their respective columns.
  - Build `_DaySection` with day header + `1152.0` dp vertical track:
    - Left time gutter (`52` dp) with 3-hour ticks (`00:00`..`24:00`) and horizontal gridlines.
    - 4 parallel vertical columns: Primary (`SEEK_LIGHT` w/ sun, `SLEEP` w/ moon, `NAP` w/ bed, `NEUTRAL`), Avoid Light (`AVOID_LIGHT` w/ hatch), Caffeine (`CAFFEINE_OK` zone + `CAFFEINE_CUTOFF` marker), Melatonin (`MELATONIN` ideal-time zone pill to the right).
    - Horizontal `plan_past_dim` and `plan_now_line` with `NOW` pill.
  - Add `ScrollController` to `_PlanVisualState` with post-frame `_scrollToNow()` on initial load and when blocks populate, plus `SingleChildScrollView(controller: _scrollController, ...)`.

- [ ] **Step 4: Run `flutter test test/timeline/plan_visual_test.dart --update-goldens` (and re-run without `--update-goldens`)**
  Expected: PASS.

- [ ] **Step 5: Commit Task 1**

---

### Task 2: Fix Scrolling Ownership in `TimelineScreen`

**Files:**
- Modify: `lib/features/timeline/timeline_screen.dart`
- Test: `test/timeline/plan_visual_test.dart`

- [ ] **Step 1: Write failing widget test in `test/timeline/plan_visual_test.dart` verifying `TimelineScreen` in Visual mode scrolls when dragged vertically**
  Pump `TimelineScreen` with a multi-day plan, drag up on `byId('plan_visual_grid')`, and verify the scroll offset changes / later day becomes visible.

- [ ] **Step 2: Run the new test to verify it fails on the old `SingleChildScrollView` + `shrinkWrap: true` wiring**

- [ ] **Step 3: Update `TimelineScreen._content()` in `lib/features/timeline/timeline_screen.dart`**
  - In Visual mode (`_visualMode == true`), return a `Column` with `NowView` + action `Wrap` + `_viewToggle` at the top, and `Expanded(child: PlanVisual(..., shrinkWrap: false))` below so `PlanVisual` owns the bounded viewport and scrolls freely + auto-scrolls to `now`.
  - In List mode (`_visualMode == false`), keep `SingleChildScrollView` around `NowView` + controls + `ListView.builder(shrinkWrap: true, physics: NeverScrollableScrollPhysics())`.

- [ ] **Step 4: Run `flutter test test/timeline/plan_visual_test.dart test/timeline_test.dart`**
  Expected: PASS.

- [ ] **Step 5: Commit Task 2**

---

### Task 3: Full Verification & Quality Gates

- [ ] **Step 1: Run `dart format --line-length 100 lib test`**
- [ ] **Step 2: Run `./scripts/check.sh` (analyze, full test suite, coverage >=90%, package gate, complexity gate)**
- [ ] **Step 3: Commit any formatting/cleanup fixes**
