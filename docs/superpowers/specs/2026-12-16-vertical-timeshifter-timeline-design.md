# Vertical Timeshifter-Style Timeline Design

**Date:** 2026-12-16
**Branch:** `feat/timeshifter-timeline` (`.worktrees/timeshifter-timeline`)

## Problem

1. **Broken scrolling in Visual mode:** `TimelineScreen._content()` wraps `PlanVisual(shrinkWrap: true)` inside a `SingleChildScrollView`, while `PlanVisual` builds an internal `ListView(shrinkWrap: true)` without `NeverScrollableScrollPhysics()`. Vertical drag gestures are intercepted by the inner `ListView`, whose `maxScrollExtent` is `0`, preventing the user from scrolling down the generated plan.
2. **Horizontal row representation:** `PlanVisual` currently renders each day as a compact 56dp horizontal row. Users expect a Timeshifter-style **vertical** time bar that scrolls freely across the entire trip, shows day/night icons (sun/moon), separates avoid-sunlight, caffeine zones, and melatonin ideal-time bars to the right as composable parallel vertical bars, and auto-scrolls to the current time (`now`) on load.

## Design

### 1. Scroll Ownership & Auto-Jump to Now
- `TimelineScreen._content()` in Visual mode uses a `Column` with `NowView` + action buttons + view toggle at the top, and `Expanded(child: PlanVisual(shrinkWrap: false, ...))` below. `PlanVisual` owns a `ScrollController` and a `SingleChildScrollView` (or `ListView`) so it scrolls for as long as the trip needs.
- When `PlanVisual` mounts with non-empty days (or transitions from empty to non-empty), a post-frame callback computes the vertical pixel offset of `nowUtcMs` in the active `DisplayTzMode` and jumps the `ScrollController` to `(nowOffset - viewportHeight * 0.25).clamp(0, maxScrollExtent)`.
- If `nowUtcMs` is before the first day, it clamps to `0`; if after the last day, it clamps to `maxScrollExtent`.

### 2. Vertical Time Axis & Day Sections
- Scale: `48.0` dp per hour (`1152.0` dp per 24-hour day).
- Each day (`plan_visual_day_YYYY-MM-DD`) has a day header (`Mon 20 Dec · HOME`) followed by a `1152.0` dp vertical canvas.
- Left time gutter (`52` dp wide): hour labels (`00:00`, `03:00`, `06:00`, `09:00`, `12:00`, `15:00`, `18:00`, `21:00`, `24:00`) with subtle horizontal gridlines across the track.

### 3. Composable Vertical Columns (Left to Right)
Inside the track to the right of the time gutter:
1. **Primary Activity Column (~40% width):**
   - `SEEK_LIGHT`: Amber (`planSeekColor`) bar with **Sun** icon (`Icons.wb_sunny`) and `"Seek light"`.
   - `SLEEP`: Deep indigo (`planSleepColor`) bar with **Moon** icon (`Icons.nightlight_round`) and `"Sleep"`.
   - `NAP`: Soft blue (`planNapColor`) bar with **Moon / Bed** icon (`Icons.bed`) and `"Nap"`.
   - `NEUTRAL`: Outlined transparent bar.
   - Flight-context starts (`IN_FLIGHT` / `TAKEOFF_LANDING`) show an `Icons.flight` badge.
2. **Avoid Sunlight Column (~20% width):**
   - `AVOID_LIGHT`: Rendered in its own dedicated vertical bar column with `planAvoidColor`, diagonal `AvoidHatchPainter`, and `"Avoid light"` label/icon so it stands out as a separate bar amongst the others.
3. **Caffeine Zone Column (~20% width):**
   - `CAFFEINE_OK`: Vertical brown (`planCaffeineColor`) zone bar spanning `[startMin, endMin]` with `Icons.coffee` and `"Caffeine OK"`.
   - `CAFFEINE_CUTOFF`: Horizontal cutoff marker at `startMin` with slashed coffee icon (`Icons.coffee_outlined` + `CoffeeSlashPainter`).
4. **Melatonin Ideal-Time Column (~20% width, rightmost):**
   - `MELATONIN`: Point-in-time block rendered to the right as a highlighted ideal-time zone pill (`45` min / `36` dp minimum height centered around `startMin`, clamped to `[0, 1440]`) with `Icons.medication` and dose label (e.g. `"Melatonin 0.5 mg"`).

### 4. Now Line & Past Dim
- On the current day (`day.key == nowKey`), `plan_past_dim` shades `[0, nowY]` across the track (`scrim` 0.25 alpha) and `plan_now_line` renders a `2` dp horizontal error-colored line across all columns at `y = nowY` with a `NOW` badge in the time gutter.

### 5. Preserved Contracts
- Existing `Semantics` identifiers (`plan_visual_grid`, `plan_visual_day_<key>`, `plan_segment_<id>`, `plan_marker_<id>`, `plan_now_line`, `plan_past_dim`, `plan_visual_legend`) are preserved.
- Tapping any bar or marker invokes `onTapBlock(block)` to open `BlockDetailSheet`.
- Inverted projections (`end <= start` on westbound `AUTO` warp) clamp via `clampVerticalSegmentExtent` to a `4` dp minimum height at `max(startY, previousEndY)`.
