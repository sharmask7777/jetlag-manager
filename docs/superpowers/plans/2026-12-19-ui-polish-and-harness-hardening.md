# UI Polish + Harness Hardening Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make every plan-facing surface read as human copy with correct Now/Next semantics, and make the Maestro harness pass on a fresh iOS simulator with reusable, platform-aware flows.

**Architecture:** Presentation-only changes in `lib/features/` (no schema or engine changes), backed by widget/golden tests; harness changes confined to `.maestro/`, `scripts/e2e_ios.sh`, `.githooks/pre-push` and one CI cleanup. Shared copy helpers live beside the existing `planActionLabel` in `plan_visual.dart` so every surface formats identically. The device harness is the acceptance gate for the iOS fixes.

**Tech Stack:** Flutter 3.50.3 / Dart 3.14.3, Material 3, Riverpod, Maestro 2.12.1, iPhone 17 Pro Max simulator (iOS 26.5), optional Android AVD `Medium_Phone_API_37.0`.

**Spec:** `docs/superpowers/specs/2026-12-19-ui-polish-and-harness-hardening-design.md`

## Global Constraints

- Format: `dart format --line-length 100`; Analyze: `flutter analyze --fatal-infos` (very_good_analysis, strict casts/inference/raw types).
- Tests: `flutter test` all green; app line coverage ≥90% (`scripts/coverage_gate.sh`); cognitive complexity ≤15 per unit (`scripts/complexity.sh`).
- No new dependencies. No schema, engine, or persisted-data changes.
- Semantics **identifiers** are frozen (`now_current_action`, `plan_segment_<id>`, `timeline_block_<i>`, …); only human-readable labels may change.
- User-facing copy is English and never renders a raw enum when a known mapping exists; unknown values fall back to the raw value (honest fallback, no crash).
- Times are display-zone projections of stored UTC instants; never mutate `startUtcMs`/`endUtcMs`.
- Never weaken a Maestro assertion to make a flow pass.
- Device runs use simulator UDID `E3D4CF34-A89C-4ED6-91C7-D29F345AC10C` (`xcrun simctl list devices booted`).
- Every task ends with a commit; run `git status --short` before committing to confirm only intended files.

## Review Focus

Inputs/conditions the spec implies but no existing test covers, most likely to bite a user first:

1. Countdowns for very long horizons, exact zero and negative remaining time → must read `367 d 1 h`, `now`, never `8809 h` or `ends in 0 min`.
2. Zero-length point blocks (`MELATONIN`, `CAFFEINE_CUTOFF`) in list mode and the detail sheet → one instant, no `18:30 → 18:30` arrow.
3. Narrow width (320 dp) plus 1.5–2× text scale on the tz toggle, generate sheet, consent sheet and visual markers → no `RenderFlex` overflow, no clipped critical copy.
4. Unknown/legacy action types, contexts and trip statuses → humanized when known, raw fallback when not, never a crash.
5. Fresh iOS simulator where the notification explainer was never answered → flows still reach `plan_visual_grid`.

## File Structure

- `lib/features/timeline/now_view.dart` — Now/Next cards and countdown (Task 1).
- `lib/features/timeline/display_tz.dart` — display-zone enum; gains `shortLabel` (Task 2).
- `lib/features/timeline/timeline_screen.dart` — header (tz toggle, date range), list tiles, call sites (Tasks 2–4).
- `lib/features/timeline/plan_visual.dart` — copy helpers, visual markers/tap extents (Tasks 3, 7).
- `lib/features/timeline/block_detail_sheet.dart` — detail context line + zone (Task 4).
- `lib/features/timeline/generate_plan_sheet.dart`, `lib/features/onboarding/melatonin_consent.dart` — scroll safety (Task 5).
- `lib/features/trip_builder/trip_builder_screen.dart` — trips list + home tz (Task 6).
- `test/timeline/golden_support.dart` (new) — shared tolerant golden comparator.
- `.maestro/subflows/` (new), `.maestro/*.yaml`, `.maestro/ios/*.yaml`, `scripts/e2e_ios.sh`, `.githooks/pre-push`, `.github/workflows/ci.yml` (Tasks 8–9).

---

### Task 1: Now card semantics + day-aware countdown + NowView golden

**Files:**
- Modify: `lib/features/timeline/now_view.dart`
- Modify: `test/timeline/now_view_visual_test.dart`
- Create: `test/timeline/golden_support.dart`
- Modify: `test/timeline/plan_visual_test.dart` (use the extracted comparator)
- Create: `test/timeline/now_view_golden_test.dart`
- Modify: `.github/workflows/ci.yml:99-102` (golden step runs all timeline goldens)

**Interfaces:**
- Consumes: `ActionBlock`, `planActionLabel`, `planActionIcon`.
- Produces: `String formatDurationCountdown(Duration remaining, {String prefix = 'ends'})` (days-aware, `'$prefix now'` at zero), `String planContextLabel(String contextEnv)`, `bool isPointBlock(ActionBlock block)`, and the rebuilt `NowView` whose cards never duplicate text or borrow each other's countdown. Task 3 consumes the two helpers.

- [ ] **Step 1: Write the failing countdown tests**

In `test/timeline/now_view_visual_test.dart`, extend the pure group:

```dart
test('countdown formatting is days-aware and clamps to now', () {
  expect(formatDurationCountdown(const Duration(minutes: 90)), 'ends in 1 h 30 min');
  expect(formatDurationCountdown(const Duration(hours: 2)), 'ends in 2 h');
  expect(formatDurationCountdown(const Duration(minutes: 45)), 'ends in 45 min');
  expect(formatDurationCountdown(Duration.zero), 'ends now');
  expect(formatDurationCountdown(const Duration(minutes: -5)), 'ends now');
  expect(formatDurationCountdown(const Duration(hours: 24)), 'starts in 1 d',
      reason: 'exact day');
  expect(formatDurationCountdown(const Duration(hours: 25), prefix: 'starts'),
      'starts in 1 d 1 h');
  expect(
    formatDurationCountdown(const Duration(hours: 8809, minutes: 14), prefix: 'starts'),
    'starts in 367 d 1 h',
  );
});
```

- [ ] **Step 2: Run it to verify it fails**

Run: `flutter test test/timeline/now_view_visual_test.dart --plain-name "countdown formatting is days-aware" -v`
Expected: FAIL (`ends in 0 min` vs `ends now`, `starts in 8809 h 14 min` vs `starts in 367 d 1 h`).

- [ ] **Step 3: Implement the days-aware formatter in `now_view.dart`**

```dart
String formatDurationCountdown(Duration remaining, {String prefix = 'ends'}) {
  final clamped = remaining.isNegative ? Duration.zero : remaining;
  final days = clamped.inDays;
  final hours = clamped.inHours % 24;
  final minutes = clamped.inMinutes % 60;
  if (days > 0) {
    return hours > 0 ? '$prefix in $days d $hours h' : '$prefix in $days d';
  }
  if (hours > 0 && minutes > 0) return '$prefix in $hours h $minutes min';
  if (hours > 0) return '$prefix in $hours h';
  if (minutes > 0) return '$prefix in $minutes min';
  return '$prefix now';
}
```

- [ ] **Step 4: Write the failing Now-card structure tests**

```dart
testWidgets('empty plan shows one empty message per card and no countdown', (tester) async {
  await pumpNow(tester, blocks: const [], nowMs: at(8));
  expect(find.text('No current action'), findsOneWidget);
  expect(find.text('No further actions'), findsOneWidget);
  expect(find.textContaining('starts in'), findsNothing);
  expect(find.textContaining('Nothing scheduled'), findsNothing);
});

testWidgets('next countdown never renders inside the Now card', (tester) async {
  await pumpNow(tester, blocks: [blk('nxt', at(9), at(10), 'SEEK_LIGHT')], nowMs: at(8));
  expect(
    find.descendant(of: byId('now_current_action'), matching: find.textContaining('starts in')),
    findsNothing,
  );
  expect(
    find.descendant(of: byId('now_next_action'), matching: find.textContaining('starts in 1 h')),
    findsOneWidget,
  );
});
```

Also update the existing assertions: `find.textContaining('SEEK_LIGHT')` → `find.textContaining('Seek light')`; the "before the horizon" test now expects the countdown under `now_next_action`; the empty test drops `'Nothing scheduled'`/`'No further actions'` duplication expectations.

- [ ] **Step 5: Run to verify they fail**

Run: `flutter test test/timeline/now_view_visual_test.dart`
Expected: FAIL (`Nothing scheduled right now` still rendered twice; Now card still contains `starts in`).

- [ ] **Step 6: Restructure `_actionCard`/`build`**

- `_actionCard` takes `String emptyTitle` instead of `emptyText`; when `block == null` render only heading + `emptyTitle` (no second line, no countdown).
- `build`: pass `countdown: _countdownFor(view.current, isCurrent: true)` to Now and `_countdownFor(view.next, isCurrent: false)` to Next (delete the `??` fallback).
- When `block != null`, subtitle is `'${planContextLabel(block.contextEnv)} · ${labelFor(block)}'`.
- Add the helpers (and their failing tests first) to `lib/features/timeline/plan_visual.dart` in this task:

```dart
String planContextLabel(String contextEnv) => switch (contextEnv) {
  'GROUND_DAY' => 'On the ground',
  'GROUND_NIGHT' => 'On the ground · night',
  'IN_FLIGHT' => 'In flight',
  'TAKEOFF_LANDING' => 'Takeoff/landing',
  'AIRPORT_TRANSIT' => 'At the airport',
  _ => contextEnv,
};

bool isPointBlock(ActionBlock block) => block.startUtcMs == block.endUtcMs;
```

Tests: `planContextLabel` for every known value plus `'FUTURE_CONTEXT'` → raw; `isPointBlock` true for a zero-length `CAFFEINE_CUTOFF`, false for a 3 h `CAFFEINE_OK` and a 1 h `SLEEP`.

- [ ] **Step 7: Run the whole file and fix the existing tests**

Run: `flutter test test/timeline/now_view_visual_test.dart`
Expected: PASS.

- [ ] **Step 8: Extract the tolerant golden comparator**

Move `_TolerantGoldenFileComparator` from `test/timeline/plan_visual_test.dart` into `test/timeline/golden_support.dart` as `TolerantGoldenFileComparator` (public), exporting a helper:

```dart
Future<void> expectGolden(WidgetTester tester, Finder finder, String goldenPath, {double tolerance = 0.01}) async {
  final previous = goldenFileComparator;
  goldenFileComparator = TolerantGoldenFileComparator(Uri.parse('test/timeline/'), precisionTolerance: tolerance);
  addTearDown(() => goldenFileComparator = previous);
  await expectLater(finder, matchesGoldenFile(goldenPath));
}
```

Point `plan_visual_test.dart` at the helper (its golden test stays green: `flutter test test/timeline/plan_visual_test.dart --name golden`).

- [ ] **Step 9: Add the NowView golden test (failing first)**

Create `test/timeline/now_view_golden_test.dart`:

```dart
testWidgets('golden: Now view mid-block in light theme', (tester) async {
  await pumpNow(
    tester,
    blocks: [blk('cur', at(8), at(9), 'SEEK_LIGHT'), blk('nxt', at(9), at(10), 'SLEEP')],
    nowMs: at(8, 30),
  );
  await expectGolden(tester, find.byType(NowView), 'goldens/now_view_seek.png');
});
```

Run: `flutter test test/timeline/now_view_golden_test.dart --update-goldens` then open
`test/timeline/goldens/now_view_seek.png` and confirm it shows the two cards with correct icon/color/progress before committing it.

- [ ] **Step 10: Widen the CI golden step**

`.github/workflows/ci.yml` (UI golden tests step):

```yaml
      - name: UI golden tests
        run: |
          export PATH="$HOME/flutter/bin:$PATH"
          flutter test test/timeline --name golden
```

- [ ] **Step 11: Run the gate subset and commit**

```bash
flutter test test/timeline
dart format --line-length 100 lib/features/timeline/now_view.dart test/timeline
git add lib/features/timeline/now_view.dart test/timeline .github/workflows/ci.yml
git commit -m "fix(ui): days-aware countdown and non-duplicating Now/Next cards"
```

---

### Task 2: Timezone toggle never wraps + plan date range

**Files:**
- Modify: `lib/features/timeline/display_tz.dart`
- Modify: `lib/features/timeline/timeline_screen.dart` (`_tzToggle`, new `plan_date_range` caption)
- Test: `test/timeline/plan_visual_test.dart` (TimelineScreen wiring group)

**Interfaces:**
- Produces: `DisplayTzMode.shortLabel` (`Home` / `Destination` / `Auto`) and the `plan_date_range` Semantics caption; Task 7 consumes `shortLabel`.

- [ ] **Step 1: Write the failing tests**

In the `TimelineScreen wiring` group of `test/timeline/plan_visual_test.dart`:

```dart
testWidgets('tz toggle labels stay single-line at 320dp', (tester) async {
  await pumpScreen(tester, width: 320);
  expect(tester.takeException(), isNull);
  for (final label in ['Home time', 'Destination time', 'Auto']) {
    final text = tester.widget<Text>(
      find.descendant(of: byId('tz_toggle'), matching: find.text(label)).first,
    );
    expect(text.maxLines, 1, reason: label);
    expect(text.overflow, TextOverflow.ellipsis, reason: label);
  }
});

testWidgets('plan date range caption follows the display mode', (tester) async {
  await pumpScreen(tester);
  expect(byId('plan_date_range'), findsOneWidget);
  expect(find.textContaining('· Auto'), findsWidgets);
  await tester.tap(find.text('Destination time').first);
  await tester.pumpAndSettle();
  expect(find.textContaining('· Destination'), findsWidgets);
});
```

Add an optional `double width = 1080` parameter to the existing `pumpScreen` helper (it currently hardcodes `Size(1080, 2400)`): `tester.view.physicalSize = Size(width, 2400);`.

- [ ] **Step 2: Run to verify failure**

Run: `flutter test test/timeline/plan_visual_test.dart --plain-name "tz toggle labels stay single-line"`
Expected: FAIL (`maxLines` is null; `plan_date_range` missing).

- [ ] **Step 3: Implement**

`display_tz.dart`:

```dart
/// Compact label for dense chrome (day headers, captions).
String get shortLabel => switch (this) {
  DisplayTzMode.home => 'Home',
  DisplayTzMode.destination => 'Destination',
  DisplayTzMode.auto => 'Auto',
};
```

`timeline_screen.dart`:

```dart
Widget _tzToggle() {
  return Semantics(
    identifier: 'tz_toggle',
    child: SegmentedButton<DisplayTzMode>(
      showSelectedIcon: false,
      segments: [
        for (final mode in DisplayTzMode.values)
          ButtonSegment<DisplayTzMode>(
            value: mode,
            label: Text(mode.label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
      selected: {_tzMode},
      onSelectionChanged: (selection) { /* unchanged persistence body */ },
    ),
  );
}
```

Caption (between AppBar and tz toggle, hidden when `_blocks.isEmpty`):

```dart
String _dateRangeLabel() {
  final first = displayDateTime(_blocks.first.startUtcMs, _tzMode, _spans);
  final lastEndMs = _blocks.map((b) => b.endUtcMs).reduce((a, b) => a > b ? a : b);
  final last = displayDateTime(lastEndMs, _tzMode, _spans);
  String short(DateTime d) => '${d.day} ${_monthLabels[d.month - 1]}';
  return '${short(first)} – ${short(last)} · ${_tzMode.shortLabel}';
}
```

Reuse the existing month labels only by adding a local
`const _monthLabels = ['Jan', …, 'Dec'];` in `timeline_screen.dart` (the list
in `plan_visual.dart` is private). Render
`Semantics(identifier: 'plan_date_range', child: Text(_dateRangeLabel()))`
with `textAlign: TextAlign.center` and `bodySmall`.

- [ ] **Step 4: Run and fix**

Run: `flutter test test/timeline/plan_visual_test.dart`
Expected: PASS. If 320 dp uncovers another overflow, fix that widget (do not widen the test).

- [ ] **Step 5: Commit**

```bash
git add lib/features/timeline/display_tz.dart lib/features/timeline/timeline_screen.dart test/timeline/plan_visual_test.dart
git commit -m "fix(ui): keep tz toggle labels on one line and show the plan date range"
```

---

### Task 3: List-mode tiles (friendly copy, compact range, point instants)

**Files:**
- Modify: `lib/features/timeline/timeline_screen.dart` (`_labelFor`, `_blockTile`, new `_compactRange`)
- Test: `test/timeline_test.dart`

**Interfaces:**
- Consumes: `planActionLabel`, `planActionIcon`, `planActionColor`, `planContextLabel`, `isPointBlock` (Task 1), `displayDateTime`/`formatDisplayTimeOfDay` helpers.
- Produces: `_labelFor` returns a single instant for point blocks (used by the detail sheet in Task 4).

- [ ] **Step 1: Write the failing tile tests**

```dart
testWidgets('list tile uses friendly copy and a single instant for point blocks', (tester) async {
  clockMs = depMs - hourMs;
  final trip = await makeTrip();
  await seedPlan(
    trip.id,
    blocks: [blk(depMs, depMs, 'CAFFEINE_CUTOFF', 'GROUND_NIGHT', 'caffeine_cutoff')],
  );
  await pumpPlan(tester, trip);
  await tapId(tester, 'plan_view_toggle_list');

  expect(find.text('Caffeine cutoff'), findsWidgets);
  expect(find.textContaining('GROUND_NIGHT'), findsNothing);
  expect(find.textContaining('→'), findsNothing);
  expect(
    find.descendant(of: byId('timeline_block_0'), matching: find.textContaining('·')),
    findsWidgets,
  );
});

testWidgets('list tile keeps the range for interval blocks and humanizes context', (tester) async {
  clockMs = depMs - hourMs;
  final trip = await makeTrip();
  await seedPlan(
    trip.id,
    blocks: [blk(depMs, depMs + 2 * hourMs, 'SLEEP', 'GROUND_NIGHT', 'sleep_dark_fallback')],
  );
  await pumpPlan(tester, trip);
  await tapId(tester, 'plan_view_toggle_list');

  expect(find.text('Sleep'), findsWidgets);
  expect(find.textContaining('→'), findsWidgets);
  expect(find.textContaining('On the ground · night'), findsWidgets);
  expect(find.textContaining('GROUND_NIGHT'), findsNothing);
});
```

- [ ] **Step 2: Run to verify failure**

Run: `flutter test test/timeline_test.dart --plain-name "list tile uses friendly copy"`
Expected: FAIL (title is `CAFFEINE_CUTOFF`, subtitle has `→` and `GROUND_NIGHT`).

- [ ] **Step 3: Implement**

`timeline_screen.dart`:

```dart
String _labelFor(ActionBlock block) {
  if (isPointBlock(block)) {
    return formatDisplayTime(
      block.startUtcMs,
      displayOffsetMin(mode: _tzMode, utcMs: block.startUtcMs, legs: _spans),
    );
  }
  // existing start → end body unchanged
}

String _compactRange(ActionBlock block) {
  final start = displayDateTime(block.startUtcMs, _tzMode, _spans);
  if (isPointBlock(block)) {
    return formatDisplayTimeOfDay(start);
  }
  final end = displayDateTime(block.endUtcMs, _tzMode, _spans);
  final sameDay = formatDisplayDateKey(start) == formatDisplayDateKey(end);
  String part(DateTime d) => sameDay
      ? formatDisplayTimeOfDay(d)
      : '${d.day} ${_monthLabels[d.month - 1]} ${formatDisplayTimeOfDay(d)}';
  return '${part(start)} → ${part(end)}';
}
```

`_blockTile`:

```dart
Semantics(
  identifier: 'timeline_block_$index',
  label: '${planActionLabel(block.actionType)}, $emphasis',
  child: Card(
    // leading avatar
    ListTile(
      leading: CircleAvatar(
        backgroundColor: planActionColor(block.actionType, Theme.of(context).brightness) == Colors.transparent
            ? Theme.of(context).colorScheme.surfaceContainerHighest
            : planActionColor(block.actionType, Theme.of(context).brightness),
        child: Icon(
          planActionIcon(block.actionType),
          color: planActionOnColor(block.actionType, Theme.of(context).brightness),
        ),
      ),
      title: Text(planActionLabel(block.actionType)),
      subtitle: Text('${_compactRange(block)} · ${planContextLabel(block.contextEnv)}'),
      onTap: /* unchanged */,
    ),
    // adherence controls unchanged
  ),
)
```

Declare `const _monthLabels = ['Jan', …, 'Dec'];` only if Task 2 did not already add it to `timeline_screen.dart` (it did - reuse it).

Update `tapBlockTitle` in `test/timeline_test.dart` to tap the friendly label and update its four call sites (`'Sleep'`, `'Seek light'`).

- [ ] **Step 4: Run the full affected files**

Run: `flutter test test/timeline/plan_visual_test.dart test/timeline_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/timeline/timeline_screen.dart test/timeline_test.dart
git commit -m "fix(ui): humanize list tiles and render point blocks as one instant"
```

---

### Task 4: Detail sheet context, zone and instant

**Files:**
- Modify: `lib/features/timeline/block_detail_sheet.dart`
- Modify: `lib/features/timeline/timeline_screen.dart` (four `showBlockDetail` call sites)
- Test: `test/timeline_test.dart`
- Create: `test/timeline/block_detail_golden_test.dart` (+ `test/timeline/goldens/block_detail_neutral.png`)

**Interfaces:**
- Consumes: `planActionLabel`, `planContextLabel`, `isPointBlock` (Task 3).
- Produces: `Future<void> showBlockDetail(BuildContext context, ActionBlock block, {String? whenLabel, String? zoneLabel, bool lightRestricted = false})`.

- [ ] **Step 1: Write the failing tests**

```dart
testWidgets('detail sheet states its range, context and zone', (tester) async {
  final block = ActionBlock(
    id: 'ctx', planId: 'p1', startUtcMs: depMs, endUtcMs: depMs + hourMs,
    actionType: 'SLEEP', priority: 1, contextEnv: 'GROUND_NIGHT',
    guidanceCode: 'sleep_dark_fallback',
  );
  await tester.pumpWidget(ProviderScope(child: MaterialApp(home: Scaffold(
    body: BlockDetailSheet(block: block, whenLabel: '22:00 → 23:00', zoneLabel: 'Auto'),
  ))));
  await pumpUntilFound(tester, find.textContaining('Sleep now in a dark'));
  expect(byId('block_detail_context'), findsOneWidget);
  expect(find.textContaining('On the ground · night · 22:00 → 23:00 · Auto'), findsOneWidget);
  expect(find.text('Sleep'), findsWidgets);
  expect(find.text('SLEEP'), findsNothing);
});

testWidgets('point block detail shows one instant', (tester) async {
  final block = ActionBlock(
    id: 'pt', planId: 'p1', startUtcMs: depMs, endUtcMs: depMs,
    actionType: 'CAFFEINE_CUTOFF', priority: 2, contextEnv: 'GROUND_DAY',
    guidanceCode: 'caffeine_cutoff',
  );
  await tester.pumpWidget(ProviderScope(child: MaterialApp(home: Scaffold(
    body: BlockDetailSheet(block: block, whenLabel: '18:30'),
  ))));
  await pumpUntilFound(tester, find.textContaining('Caffeine cutoff'));
  expect(find.textContaining('→'), findsNothing);
});
```

- [ ] **Step 2: Run to verify failure**

Run: `flutter test test/timeline_test.dart --plain-name "detail sheet states its range"`
Expected: FAIL (`block_detail_context` not found; title is `SLEEP`).

- [ ] **Step 3: Implement**

- `BlockDetailSheet` gains `final String? zoneLabel;` and `showBlockDetail` forwards it.
- Title: `planActionLabel(_current.actionType)` (keep the raw fallback inside that helper).
- Context line (both `_content` and `_unavailable`, under the title):

```dart
Semantics(
  identifier: 'block_detail_context',
  child: Text([
    planContextLabel(_current.contextEnv),
    if (widget.whenLabel != null) widget.whenLabel!,
    if (widget.zoneLabel != null) widget.zoneLabel!,
  ].join(' · ')),
)
```

- Pass `zoneLabel: _tzMode.label` at all four timeline call sites.

- [ ] **Step 4: Run and fix**

Run: `flutter test test/timeline_test.dart`
Expected: PASS.

- [ ] **Step 5: Add the detail-sheet golden**

`test/timeline/block_detail_golden_test.dart` overrides the guidance provider (no asset IO) and uses `expectGolden` (`neutralBlock` = `blk('neutral', at(0, 18, 30), at(0, 22, 45), 'NEUTRAL')`):

```dart
await tester.pumpWidget(ProviderScope(
  overrides: [guidanceCardsProvider.overrideWith((ref) => {
    'NEUTRAL_GROUND_DAY': const GuidanceCard(
      instruction: 'No special light instruction right now.',
      whyNow: 'At this phase the engine is not trying to move your clock.',
      tips: ['Normal daylight exposure is fine.'],
    ),
  })],
  child: MaterialApp(
    theme: ThemeData(),
    home: Scaffold(body: BlockDetailSheet(block: neutralBlock, whenLabel: '18:30 → 22:45', zoneLabel: 'Auto')),
  ),
));
await tester.pumpAndSettle();
await expectGolden(tester, find.byType(BlockDetailSheet), 'goldens/block_detail_neutral.png');
```

Generate with `--update-goldens`, then visually inspect the PNG.

- [ ] **Step 6: Commit**

```bash
git add lib/features/timeline/block_detail_sheet.dart lib/features/timeline/timeline_screen.dart test/timeline_test.dart test/timeline/block_detail_golden_test.dart test/timeline/goldens/block_detail_neutral.png
git commit -m "fix(ui): detail sheet names its action, context, range and zone"
```

---

### Task 5: Sheet scroll safety

**Files:**
- Modify: `lib/features/timeline/generate_plan_sheet.dart`
- Modify: `lib/features/onboarding/melatonin_consent.dart`
- Test: `test/timeline/sheets_test.dart` (new; mirror `test/timeline/plan_visual_test.dart`'s wiring group for the `AppDatabase.memory()` setup)

**Interfaces:**
- No signature changes; the sheets become scrollable and safe-area aware.

- [ ] **Step 1: Write the failing overflow test**

```dart
testWidgets('generate sheet scrolls instead of overflowing at 320dp / 1.5x text', (tester) async {
  tester.view.physicalSize = const Size(320, 568);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final profile = await ProfileRepository(db).upsert(const ProfileUpsert(
    sleepStartMin: 1380, sleepEndMin: 420, chronotype: 'INTERMEDIATE', ageYears: 30, sex: 'FEMALE',
  ));
  await tester.pumpWidget(MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)),
      child: child!,
    ),
    home: Scaffold(body: GeneratePlanSheet(
      profile: profile,
      nowUtcMs: () => depMs,
      onConsentGranted: (_) async {},
      onGenerate: (_) async => null,
    )),
  ));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  expect(find.descendant(of: find.byType(GeneratePlanSheet), matching: find.byType(SingleChildScrollView)), findsOneWidget);
});
```

Add the analogous `MelatoninConsentSheet` test at the same size/scale.

- [ ] **Step 2: Run to verify failure**

Run: `flutter test test/timeline/sheets_test.dart --plain-name "generate sheet scrolls instead of overflowing"`
Expected: FAIL with a `RenderFlex overflowed` exception.

- [ ] **Step 3: Implement**

Wrap each sheet body:

```dart
return SafeArea(
  child: SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Column(/* existing children */),
  ),
);
```

- [ ] **Step 4: Run and commit**

```bash
flutter test test/timeline/sheets_test.dart
git add lib/features/timeline/generate_plan_sheet.dart lib/features/onboarding/melatonin_consent.dart test/timeline/sheets_test.dart
git commit -m "fix(ui): make generate and consent sheets scroll on small screens"
```

---

### Task 6: Trips list humanization + iOS home timezone

**Files:**
- Modify: `lib/features/trip_builder/trip_builder_screen.dart`
- Test: `test/trip_builder_test.dart`

**Interfaces:**
- Produces: `String _tripStatusLabel(String status)` (private) and the touched-guard behavior for the home tz field.

- [ ] **Step 1: Write the failing tests**

```dart
testWidgets('trips list humanizes status', (tester) async {
  // seed a trip with status UPCOMING, pump TripsListScreen, expect 'Upcoming · Home …'
  expect(find.textContaining('UPCOMING'), findsNothing);
  expect(find.textContaining('Upcoming'), findsWidgets);
});

testWidgets('first saved leg fills an untouched home timezone', (tester) async {
  // pump TripBuilderScreen (new trip), leave the default, save the BLR leg
  expect(fieldText(tester, 'trip_home_tz'), 'Asia/Kolkata');
});

testWidgets('a user-edited home timezone is not overwritten', (tester) async {
  await enterByKey(tester, 'trip_home_tz', 'Europe/Paris');
  // save the BLR leg
  expect(fieldText(tester, 'trip_home_tz'), 'Europe/Paris');
});
```

Use the existing harness in `test/trip_builder_test.dart` (airport DB fixture with BLR → `Asia/Kolkata`).

- [ ] **Step 2: Run to verify failure**

Run: `flutter test test/trip_builder_test.dart --plain-name "trips list humanizes status"`
Expected: FAIL (`UPCOMING` rendered raw).

- [ ] **Step 3: Implement**

- `_tripStatusLabel`: `DRAFT→Draft`, `UPCOMING→Upcoming`, `ACTIVE→Active`, `COMPLETED→Completed`, else raw.
- `_homeTzTouched = true` from `onChanged` on the home tz field.
- In `_onLegSaved`, when `_savedLegs.isEmpty && !_homeTzTouched`, look up `airportRepository.byIata(leg.originIata)` and set `_homeTzController.text = airport.ianaTimezone` inside the same `setState` when mounted.
- Empty trips list gains `'Create a trip to generate your first plan.'` under "No trips yet".

- [ ] **Step 4: Run and commit**

```bash
flutter test test/trip_builder_test.dart
git add lib/features/trip_builder/trip_builder_screen.dart test/trip_builder_test.dart
git commit -m "fix(ui): humanize trip status and default home timezone from the first leg"
```

---

### Task 7: PlanVisual legibility, touch extent and text-scale safety

**Files:**
- Modify: `lib/features/timeline/plan_visual.dart`
- Modify: `test/timeline/plan_visual_test.dart` (add an optional `double textScale = 1` to `pumpVisual`, wrapped in a `MediaQuery` with `TextScaler.linear(textScale)`)
- Regenerate: `test/timeline/goldens/plan_visual_day.png`

**Interfaces:**
- Consumes: `DisplayTzMode.shortLabel` (Task 2).
- Produces: interactive portions whose Semantics rect is ≥24 dp tall (painted bar height unchanged).

- [ ] **Step 1: Write the failing tests**

```dart
testWidgets('day header uses a display label, not the raw db value', (tester) async {
  await pumpVisual(tester, blocks: [blk('s1', at(0, 8), at(0, 9), 'SEEK_LIGHT')], nowMs: at(0, 7), tapped: [], mode: DisplayTzMode.auto);
  expect(find.textContaining('· Auto'), findsOneWidget);
  expect(find.textContaining('· AUTO'), findsNothing);
});

testWidgets('inverted 2dp AUTO segment keeps a >=24dp touch target', (tester) async {
  // same westbound warp fixture as test (c)
  expect(tester.getSize(byId('plan_segment_warp1')).height, greaterThanOrEqualTo(24));
  // the painted bar itself stays 2dp
  expect(tester.getSize(find.descendant(of: byId('plan_segment_warp1'), matching: find.byType(ClipRRect))).height, closeTo(2, 0.01));
});

testWidgets('renders without overflow at 2x text scale', (tester) async {
  await pumpVisual(
    tester,
    blocks: [blk('s1', at(0, 8), at(0, 16), 'SEEK_LIGHT'), blk('m1', at(0, 18), at(0, 18), 'MELATONIN', priority: 2)],
    nowMs: at(0, 7),
    tapped: [],
    textScale: 2,
  );
  expect(tester.takeException(), isNull);
});
```

- [ ] **Step 2: Run to verify failure**

Run: `flutter test test/timeline/plan_visual_test.dart --plain-name "day header uses a display label"`
Expected: FAIL (`· AUTO` present).

- [ ] **Step 3: Implement**

- `_dayLabel`: `${mode.shortLabel}` instead of `mode.dbValue`.
- `_portionColumnWidgets` gains a `minTouch` of 24: compute `hitTop`/`hitHeight` clamped to `[0, _dayTrackHeight]`; pass `hitHeight` to the builder; `_Segment`/`_CaffeineZone` wrap the painted bar in a `SizedBox(height: hitHeight)` + `Align(alignment: Alignment.center, child: SizedBox(height: barHeight, child: paintedBar))` with the `GestureDetector` on the outer box. Keep `plan_segment_<id>` on the outer Semantics.
- Clamp fixed-height text: day header `maxLines: 1, overflow: ellipsis`; marker labels `FittedBox(fit: BoxFit.scaleDown, child: …)`.

- [ ] **Step 4: Run and regenerate the golden**

```bash
flutter test test/timeline/plan_visual_test.dart
flutter test test/timeline/plan_visual_test.dart --update-goldens --name golden
```

Open `test/timeline/goldens/plan_visual_day.png` and confirm only the header label changed.

- [ ] **Step 5: Commit**

```bash
git add lib/features/timeline/plan_visual.dart test/timeline/plan_visual_test.dart test/timeline/goldens/plan_visual_day.png
git commit -m "fix(ui): readable day labels, tappable thin segments and text-scale-safe plan"
```

---

### Task 8: Maestro subflows, iOS explainer, platform-aware pre-push, CI grant cleanup

**Files:**
- Create: `.maestro/subflows/onboarding.yaml`, `.maestro/subflows/create_trip.yaml`, `.maestro/subflows/generate_plan.yaml`, `.maestro/subflows/dismiss_notification_permission.yaml`
- Modify: `.maestro/smoke_onboarding_to_plan.yaml`, `.maestro/full_timeline_tz.yaml`, `.maestro/visual_plan.yaml`
- Modify: `.maestro/ios/smoke_onboarding_to_plan.yaml`, `.maestro/ios/full_timeline_tz.yaml`
- Modify: `.githooks/pre-push`
- Modify: `.github/workflows/ci.yml` (remove the pre-install `pm grant`)

**Interfaces:**
- Produces: subflows callable with `runFlow: {file: subflows/<name>.yaml}`; platform selection stays in the parent flows.

- [ ] **Step 1: Add the explainer subflow (root cause of today's failure)**

`.maestro/subflows/dismiss_notification_permission.yaml`:

```yaml
appId: com.jetlagmanager.jetlag_manager
---
- tapOn:
    id: "notification_explainer_allow"
    optional: true
- tapOn:
    text: "Allow"
    optional: true
```

(Subflow `appId` is ignored by `runFlow`; keep it for standalone lint.)

- [ ] **Step 2: Reproduce the failure on the unmodified iOS flow**

Run:
```bash
export PATH="$HOME/.maestro/bin:$PATH"
maestro test .maestro/ios/smoke_onboarding_to_plan.yaml --udid E3D4CF34-A89C-4ED6-91C7-D29F345AC10C
```
Expected: FAIL at `plan_visual_grid` (today's baseline; the explainer screenshot is under `build/e2e/`).

- [ ] **Step 3: Wire the subflow into every generate path**

After `tapOn: {id: generate_confirm}` in all five flows add:

```yaml
- runFlow: subflows/dismiss_notification_permission.yaml
```

For `.maestro/*.yaml` the relative path is `subflows/...`; for `.maestro/ios/*.yaml` it is `../subflows/...` (Maestro resolves relative to the flow file).

- [ ] **Step 4: Extract the shared journey**

Move the repeated step sequences verbatim into `subflows/onboarding.yaml` and `subflows/create_trip.yaml` (`generate_plan.yaml` groups "open plan → generate → dismiss → wait for grid"). Where tactics differ, branch inside the subflow:

```yaml
- runFlow:
    when:
      platform: iOS
    file: onboarding_ios_tactics.yaml
```

Android flows must keep their exact command order; do not "improve" them during the move. Parent flows keep `appId`, `name`, `tags` and their unique tails.

- [ ] **Step 5: Fix pre-push platform selection**

`.githooks/pre-push` (replace the final Maestro line):

```bash
if adb devices 2>/dev/null | awk 'NR > 1 && $2 == "device" { found = 1 } END { exit !found }'; then
  printf 'pre-push: running Maestro smoke flows (Android)\n'
  maestro test .maestro/*.yaml --include-tags=smoke
else
  printf 'pre-push: running Maestro smoke flows (iOS)\n'
  maestro test .maestro/ios/*.yaml --include-tags=smoke
fi
```

- [ ] **Step 6: Remove the no-op CI grant**

In `.github/workflows/ci.yml` delete the `adb shell pm grant ...` line that runs before the APK is installed (keep the comment that the e2e script grants after install).

- [ ] **Step 7: Verify on the simulator**

```bash
export PATH="$HOME/.maestro/bin:$PATH"
maestro test .maestro/ios/smoke_onboarding_to_plan.yaml --udid E3D4CF34-A89C-4ED6-91C7-D29F345AC10C
```
Expected: PASS. Android flows cannot run on this host unless the AVD is booted; CI `maestro smoke (android)` is their verification.

- [ ] **Step 8: Commit**

```bash
git add .maestro .githooks/pre-push .github/workflows/ci.yml
git commit -m "test(e2e): share Maestro subflows, fix iOS permission handling and platform-aware pre-push"
```

---

### Task 9: iOS visual flow, sheet dismissal, e2e script parity

**Files:**
- Create: `.maestro/subflows/close_sheet.yaml`
- Create: `.maestro/ios/visual_plan.yaml`
- Modify: `.maestro/visual_plan.yaml` (use the subflow)
- Modify: `scripts/e2e_ios.sh` (`visual` case; `all` includes it)

**Interfaces:**
- Consumes: the Task 8 subflows.
- Produces: `E2E_SUITE=visual` on iOS.

- [ ] **Step 1: Add the platform-conditional dismissal subflow**

`.maestro/subflows/close_sheet.yaml`:

```yaml
appId: com.jetlagmanager.jetlag_manager
---
- runFlow:
    when:
      platform: Android
    commands:
      - pressKey: BACK
- runFlow:
    when:
      platform: iOS
    commands:
      - tapOn:
          point: "50%,8%"
- waitForAnimationToEnd:
    timeout: 10000
```

- [ ] **Step 2: Create the iOS visual flow**

Copy `.maestro/visual_plan.yaml` to `.maestro/ios/visual_plan.yaml`, change `appId` to `com.jetlagmanager.jetlagManager`, replace iOS-incompatible keyboard steps with the iOS tactics already used in `.maestro/ios/smoke_onboarding_to_plan.yaml` (chips before typing, `pressKey: Enter`), and replace `pressKey: BACK` after the detail sheet with `runFlow: ../subflows/close_sheet.yaml`.

- [ ] **Step 3: Wire the script**

`scripts/e2e_ios.sh`: add

```bash
  visual)
    run_flow .maestro/ios/visual_plan.yaml \
      build/e2e/maestro-visual-ios.xml build/e2e/maestro-visual-ios
    ;;
```

and add the visual run to the `all)` case after `full`.

- [ ] **Step 4: Run it**

```bash
export PATH="$HOME/flutter/bin:$HOME/.maestro/bin:$PATH"
E2E_SUITE=visual E2E_INTEGRATION=0 ./scripts/e2e_ios.sh
```
Expected: PASS, screenshots under `build/e2e/maestro-visual-ios/`. If the flow fails on the scrim tap, read the failure screenshot and adjust the dismissal point - never delete the sheet assertion.

- [ ] **Step 5: Commit**

```bash
git add .maestro scripts/e2e_ios.sh
git commit -m "test(e2e): add the iOS visual-plan flow with platform-aware sheet dismissal"
```

---

### Task 10: Final verification

**Files:** none (verification only).

- [ ] **Step 1: Full gate**

```bash
export PATH="$HOME/flutter/bin:$PATH"
make check
```
Expected: every gate green (format, analyze, tests, coverage ≥90%, packages, complexity).

- [ ] **Step 2: Re-run both iOS device flows**

```bash
export PATH="$HOME/.maestro/bin:$PATH"
maestro test .maestro/ios/smoke_onboarding_to_plan.yaml --udid E3D4CF34-A89C-4ED6-91C7-D29F345AC10C
maestro test .maestro/ios/visual_plan.yaml --udid E3D4CF34-A89C-4ED6-91C7-D29F345AC10C
```
Expected: both PASS.

- [ ] **Step 3 (optional, if the Android AVD is booted): Android smoke**

```bash
export PATH="$HOME/flutter/bin:$HOME/Library/Android/sdk/platform-tools:$HOME/Library/Android/sdk/emulator:$HOME/.maestro/bin:$PATH"
emulator -avd Medium_Phone_API_37.0 -no-snapshot -no-audio &
adb wait-for-device
E2E_SUITE=smoke E2E_INTEGRATION=0 ./scripts/e2e_android.sh
```
Expected: PASS; otherwise report the failure with the Maestro artifacts instead of claiming success.

- [ ] **Step 4: Report the final diff**

```bash
git log --oneline main..HEAD
git diff --stat main...HEAD
```

Summarize the UI fixes, harness fixes, test evidence (host + device), and anything deliberately left out (web/Playwright, dark theme, pixel diffing).
