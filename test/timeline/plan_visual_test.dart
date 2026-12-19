import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/time/dst_validation.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/features/timeline/display_tz_store.dart';
import 'package:jetlag_manager/features/timeline/plan_visual.dart';
import 'package:jetlag_manager/features/timeline/timeline_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'golden_support.dart';

Finder byId(String id) =>
    find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.identifier == id);

String? labelOf(WidgetTester tester, Finder finder) =>
    tester.widget<Semantics>(finder).properties.label;

final int baseMs = DateTime.utc(2026, 12, 20).millisecondsSinceEpoch;
const int hourMs = Duration.millisecondsPerHour;
const int minMs = Duration.millisecondsPerMinute;

int at(int dayOffset, int hour, [int minute = 0]) =>
    baseMs + dayOffset * 24 * hourMs + hour * hourMs + minute * minMs;

ActionBlock blk(
  String id,
  int startMs,
  int endMs,
  String type, {
  int priority = 1,
  String context = 'GROUND_DAY',
}) {
  return ActionBlock(
    id: id,
    planId: 'p1',
    startUtcMs: startMs,
    endUtcMs: endMs,
    actionType: type,
    priority: priority,
    contextEnv: context,
    guidanceCode: 'g_$type',
  );
}

/// HOME-offset legs pinned at UTC so displayed times equal UTC times.
List<LegSpan> utcLegs() => [
  (
    depUtcMs: baseMs - 24 * hourMs,
    arrUtcMs: baseMs + 72 * hourMs,
    depTzOffsetMin: 0,
    arrTzOffsetMin: 0,
  ),
];

Future<void> pumpVisual(
  WidgetTester tester, {
  required List<ActionBlock> blocks,
  required int nowMs,
  required List<ActionBlock> tapped,
  int Function()? clock,
  DisplayTzMode mode = DisplayTzMode.home,
  List<LegSpan>? legs,
  Brightness brightness = Brightness.light,
  double textScale = 1,
}) async {
  tester.view.physicalSize = const Size(800, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [nowUtcMsProvider.overrideWithValue(clock ?? () => nowMs)],
      child: MaterialApp(
        theme: ThemeData(brightness: brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: PlanVisual(
            blocks: blocks,
            mode: mode,
            legs: legs ?? utcLegs(),
            nowUtcMs: nowMs,
            onTapBlock: tapped.add,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

/// Controllable display-tz mirror store: reads can be gated on a completer
/// and writes can be delayed one gate at a time (race tests, fix round 1).
final class _FakeDisplayTzStore implements DisplayTzModeStore {
  new({this.delayWrites = false});

  ({DisplayTzMode mode, int writtenAtMs})? value;
  Completer<({DisplayTzMode mode, int writtenAtMs})?>? readGate;
  final bool delayWrites;
  final List<DisplayTzMode> writesStarted = [];
  final List<({DisplayTzMode mode, int writtenAtMs})> writes = [];
  final List<Completer<void>> writeGates = [];

  @override
  Future<({DisplayTzMode mode, int writtenAtMs})?> read() {
    final gate = readGate;
    if (gate != null) {
      return gate.future;
    }
    return Future.syncValue(value);
  }

  @override
  Future<void> write(DisplayTzMode mode, int writtenAtMs) async {
    writesStarted.add(mode);
    if (delayWrites) {
      final gate = Completer<void>();
      writeGates.add(gate);
      await gate.future;
    }
    writes.add((mode: mode, writtenAtMs: writtenAtMs));
    value = (mode: mode, writtenAtMs: writtenAtMs);
  }
}

/// Y fraction of [finder]'s center within [trackFinder]'s rect.
double yCenterFraction(WidgetTester tester, Finder trackFinder, Finder finder) {
  final track = tester.getRect(trackFinder);
  final center = tester.getCenter(finder);
  return (center.dy - track.top) / track.height;
}

/// Finder for the 24h vertical track container inside a day section.
Finder dayTrackOf(String dayKey) => find.descendant(
  of: byId('plan_visual_day_$dayKey'),
  matching: byId('plan_visual_track_$dayKey'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('palette / labels / icons (pure)', () {
    test('palette consts match the brief hex values', () {
      expect(planSeekColor, const Color(0xFFF2B705));
      expect(planAvoidColor, const Color(0xFF8A93A6));
      expect(planSleepColor, const Color(0xFF26356E));
      expect(planNapColor, const Color(0xFF7FA3C8));
    });

    test('light palette is solid; dark palette uses alpha adjustments', () {
      expect(planActionColor('SEEK_LIGHT', Brightness.light), planSeekColor);
      expect(planActionColor('AVOID_LIGHT', Brightness.light), planAvoidColor);
      expect(planActionColor('SLEEP', Brightness.light), planSleepColor);
      expect(planActionColor('NAP', Brightness.light), planNapColor);
      expect(planActionColor('NEUTRAL', Brightness.light), Colors.transparent);
      for (final type in ['SEEK_LIGHT', 'AVOID_LIGHT', 'SLEEP', 'NAP']) {
        final dark = planActionColor(type, Brightness.dark);
        expect(dark.a, lessThan(1), reason: '$type dark alpha');
        expect(dark.a, greaterThan(0), reason: '$type dark alpha');
      }
      expect(planActionColor('NEUTRAL', Brightness.dark), Colors.transparent);
      expect(planActionColor('UNKNOWN', Brightness.light), Colors.transparent);
      expect(planActionColor('UNKNOWN', Brightness.dark), Colors.transparent);
    });

    test('pretty labels and icons cover every action type', () {
      expect(planActionLabel('SEEK_LIGHT'), 'Seek light');
      expect(planActionLabel('SEEK_LIGHT', lightRestricted: true), 'Capped light only');
      expect(planActionLabel('AVOID_LIGHT'), 'Avoid light');
      expect(planActionLabel('SLEEP'), 'Sleep');
      expect(planActionLabel('NAP'), 'Nap');
      expect(planActionLabel('NEUTRAL'), 'Neutral');
      expect(planActionLabel('MELATONIN'), 'Melatonin');
      expect(planActionLabel('CAFFEINE_OK'), 'Caffeine OK');
      expect(planActionLabel('CAFFEINE_CUTOFF'), 'Caffeine cutoff');
      expect(planActionLabel('WHATEVER'), 'WHATEVER');

      expect(planActionIcon('SEEK_LIGHT'), Icons.wb_sunny);
      expect(planActionIcon('AVOID_LIGHT'), Icons.block);
      expect(planActionIcon('SLEEP'), Icons.nightlight_round);
      expect(planActionIcon('NAP'), Icons.bed);
      expect(planActionIcon('NEUTRAL'), Icons.schedule);
      expect(planActionIcon('MELATONIN'), Icons.medication);
      expect(planActionIcon('CAFFEINE_OK'), Icons.coffee);
      expect(planActionIcon('CAFFEINE_CUTOFF'), Icons.coffee_outlined);
      expect(planActionIcon('WHATEVER'), Icons.schedule);
    });

    test('context labels cover every known context and fall back to raw', () {
      expect(planContextLabel('GROUND_DAY'), 'On the ground');
      expect(planContextLabel('GROUND_NIGHT'), 'On the ground · night');
      expect(planContextLabel('IN_FLIGHT'), 'In flight');
      expect(planContextLabel('TAKEOFF_LANDING'), 'Takeoff/landing');
      expect(planContextLabel('AIRPORT_TRANSIT'), 'At the airport');
      expect(planContextLabel('FUTURE_CONTEXT'), 'FUTURE_CONTEXT');
    });

    test('isPointBlock is strictly zero-length, unlike marker/interval types', () {
      expect(isPointBlock(blk('cut', at(0, 18), at(0, 18), 'CAFFEINE_CUTOFF')), isTrue);
      expect(isPointBlock(blk('caf', at(0, 7), at(0, 10), 'CAFFEINE_OK')), isFalse);
      expect(isPointBlock(blk('slp', at(0, 22), at(0, 23), 'SLEEP')), isFalse);
    });

    test('clamp helper: inverted segments get 2dp at max(start, prevEnd)', () {
      final plain = clampSegmentExtent(startX: 100, endX: 200, previousEndX: 0, trackWidth: 800);
      expect(plain.left, 100);
      expect(plain.width, 100);

      final inverted = clampSegmentExtent(startX: 300, endX: 100, previousEndX: 0, trackWidth: 800);
      expect(inverted.left, 300);
      expect(inverted.width, 2);

      final behindPrev = clampSegmentExtent(
        startX: 300,
        endX: 100,
        previousEndX: 450,
        trackWidth: 800,
      );
      expect(behindPrev.left, 450);
      expect(behindPrev.width, 2);

      final atEdge = clampSegmentExtent(startX: 799, endX: 10, previousEndX: 0, trackWidth: 800);
      expect(atEdge.left, 798);
      expect(atEdge.width, 2);
    });
  });

  group('PlanVisual day rows', () {
    testWidgets('(a) midnight-spanning block clips onto both day rows; either part taps it', (
      tester,
    ) async {
      final tapped = <ActionBlock>[];
      final night = blk('night1', at(0, 22), at(1, 2), 'SLEEP', context: 'GROUND_NIGHT');
      await pumpVisual(tester, blocks: [night], nowMs: at(0, 12), tapped: tapped);

      expect(byId('plan_visual_grid'), findsOneWidget);
      expect(byId('plan_visual_day_2026-12-20'), findsOneWidget);
      expect(byId('plan_visual_day_2026-12-21'), findsOneWidget);
      expect(byId('plan_visual_legend'), findsOneWidget);

      final parts = byId('plan_segment_night1');
      expect(parts, findsNWidgets(2));
      expect(labelOf(tester, parts.first), contains('Sleep 22:00–02:00'));

      // Each clipped part is 2 h of its 24 h vertical track.
      final day20 = tester.getRect(byId('plan_visual_day_2026-12-20'));
      final day21 = tester.getRect(byId('plan_visual_day_2026-12-21'));
      expect(day21.top, greaterThan(day20.top));
      final track20 = tester.getRect(dayTrackOf('2026-12-20'));
      final track21 = tester.getRect(dayTrackOf('2026-12-21'));
      expect(tester.getSize(parts.first).height / track20.height, closeTo(2 / 24, 0.02));
      expect(tester.getSize(parts.last).height / track21.height, closeTo(2 / 24, 0.02));

      await tester.tap(parts.first);
      await tester.pump();
      await tester.tap(parts.last);
      await tester.pump();
      expect(tapped.map((b) => b.id), ['night1', 'night1']);
    });

    testWidgets('hour ticks and legend labels render', (tester) async {
      final tapped = <ActionBlock>[];
      await pumpVisual(
        tester,
        blocks: [blk('s1', at(0, 8), at(0, 9), 'SEEK_LIGHT')],
        nowMs: at(0, 7),
        tapped: tapped,
      );
      for (final tick in ['00', '06', '12', '18', '24']) {
        expect(find.text(tick), findsWidgets, reason: 'tick $tick');
      }
      final legend = find.descendant(of: byId('plan_visual_legend'), matching: find.byType(Text));
      expect(legend, findsWidgets);
      for (final label in ['Seek light', 'Avoid light', 'Sleep', 'Nap', 'Caffeine', 'Melatonin']) {
        expect(
          find.descendant(of: byId('plan_visual_legend'), matching: find.text(label)),
          findsOneWidget,
          reason: label,
        );
      }
    });

    testWidgets('(b) composable vertical bars & overlay zones sit at their instants and columns', (
      tester,
    ) async {
      final tapped = <ActionBlock>[];
      await pumpVisual(
        tester,
        blocks: [
          blk('fly1', at(0, 5), at(0, 7), 'NEUTRAL', context: 'IN_FLIGHT'),
          blk('s1', at(0, 8), at(0, 16), 'SEEK_LIGHT'),
          blk('av1', at(0, 10), at(0, 14), 'AVOID_LIGHT'),
          blk('sl1', at(0, 20), at(0, 23), 'SLEEP', context: 'GROUND_NIGHT'),
          blk('caf1', at(0, 9), at(0, 12), 'CAFFEINE_OK', priority: 2),
          blk('cut1', at(0, 15), at(0, 15), 'CAFFEINE_CUTOFF', priority: 2),
          blk('mel1', at(0, 18), at(0, 18), 'MELATONIN', priority: 2),
        ],
        nowMs: at(0, 4),
        tapped: tapped,
      );

      final track = dayTrackOf('2026-12-20');
      expect(track, findsOneWidget);

      // Day (sun) and Night (moon) icons on primary vertical bars.
      expect(
        find.descendant(of: byId('plan_segment_s1'), matching: find.byIcon(Icons.wb_sunny)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: byId('plan_segment_sl1'),
          matching: find.byIcon(Icons.nightlight_round),
        ),
        findsOneWidget,
      );

      // Separate parallel vertical columns left-to-right:
      // Primary (s1) < Avoid (av1) < Caffeine (caf1) < Melatonin (mel1).
      final s1Rect = tester.getRect(byId('plan_segment_s1'));
      final av1Rect = tester.getRect(byId('plan_segment_av1'));
      final caf1Rect = tester.getRect(byId('plan_marker_caf1'));
      final mel1Rect = tester.getRect(byId('plan_marker_mel1'));
      expect(av1Rect.left, greaterThanOrEqualTo(s1Rect.right - 1));
      expect(caf1Rect.left, greaterThanOrEqualTo(av1Rect.right - 1));
      expect(mel1Rect.left, greaterThanOrEqualTo(caf1Rect.right - 1));

      // CAFFEINE_OK spans a vertical duration bar (3h = 3/24 of track height).
      expect(
        find.descendant(of: byId('plan_marker_caf1'), matching: find.byIcon(Icons.coffee)),
        findsOneWidget,
      );
      expect(caf1Rect.height / tester.getRect(track).height, closeTo(3 / 24, 0.02));
      expect(yCenterFraction(tester, track, byId('plan_marker_caf1')), closeTo(10.5 / 24, 0.02));
      expect(labelOf(tester, byId('plan_marker_caf1')), contains('caf1'));
      expect(labelOf(tester, byId('plan_marker_caf1')), contains('09:00'));

      expect(
        find.descendant(of: byId('plan_marker_cut1'), matching: find.byIcon(Icons.coffee_outlined)),
        findsOneWidget,
      );
      expect(yCenterFraction(tester, track, byId('plan_marker_cut1')), closeTo(15 / 24, 0.02));
      expect(labelOf(tester, byId('plan_marker_cut1')), contains('cut1'));

      expect(
        find.descendant(of: byId('plan_marker_mel1'), matching: find.byIcon(Icons.medication)),
        findsOneWidget,
      );
      expect(yCenterFraction(tester, track, byId('plan_marker_mel1')), closeTo(18 / 24, 0.02));
      expect(labelOf(tester, byId('plan_marker_mel1')), contains('mel1'));
      expect(labelOf(tester, byId('plan_marker_mel1')), contains('18:00'));

      // Flight-context segment carries the plane icon at its start.
      expect(find.byIcon(Icons.flight), findsOneWidget);
      expect(yCenterFraction(tester, track, find.byIcon(Icons.flight)), closeTo(5 / 24, 0.03));

      await tester.ensureVisible(byId('plan_marker_mel1'));
      await tester.pump();
      await tester.tap(byId('plan_marker_mel1'));
      await tester.pump();
      expect(tapped.map((b) => b.id), ['mel1']);
    });

    testWidgets('(c) westbound-warped AUTO segment renders clamped, no overflow', (tester) async {
      // BLR (+330) -> SFO (-480) over 10 h: the offset falls 810 min while
      // only 600 min elapse, so the projected end (12:00) precedes the
      // projected start (15:30) — an inverted segment.
      final dep = at(0, 10);
      final legs = <LegSpan>[
        (depUtcMs: dep, arrUtcMs: dep + 10 * hourMs, depTzOffsetMin: 330, arrTzOffsetMin: -480),
      ];
      final tapped = <ActionBlock>[];
      await pumpVisual(
        tester,
        blocks: [blk('warp1', dep, dep + 10 * hourMs, 'SEEK_LIGHT', context: 'IN_FLIGHT')],
        mode: DisplayTzMode.auto,
        legs: legs,
        nowMs: dep + 5 * hourMs,
        tapped: tapped,
      );

      expect(tester.takeException(), isNull);
      expect(byId('plan_visual_day_2026-12-20'), findsOneWidget);
      final segment = byId('plan_segment_warp1');
      expect(segment, findsOneWidget);
      // The painted bar keeps its true 2dp height; the touch target is >=24dp.
      final painted = find.descendant(of: segment, matching: find.byType(ClipRRect));
      expect(tester.getSize(painted).height, closeTo(2, 0.01));
      expect(tester.getSize(segment).height, greaterThanOrEqualTo(24));
      // Bucketed by the projected local date of the segment start.
      expect(yCenterFraction(tester, dayTrackOf('2026-12-20'), segment), closeTo(15.5 / 24, 0.02));
    });

    testWidgets('(c2) date-crossing inverted AUTO segment clamps to 2dp (review §5a.2)', (
      tester,
    ) async {
      // Reviewer probe shape: dep offset +780 -> arr -600 over 5 h.
      // Projected start 01:00 Dec 21, projected end 07:00 Dec 20 (previous
      // day): inverted across a date boundary — must still clamp to 2dp.
      final dep = DateTime.utc(2026, 12, 20, 12).millisecondsSinceEpoch;
      final legs = <LegSpan>[
        (depUtcMs: dep, arrUtcMs: dep + 5 * hourMs, depTzOffsetMin: 780, arrTzOffsetMin: -600),
      ];
      final tapped = <ActionBlock>[];
      await pumpVisual(
        tester,
        blocks: [blk('warpX', dep, dep + 5 * hourMs, 'SEEK_LIGHT', context: 'IN_FLIGHT')],
        mode: DisplayTzMode.auto,
        legs: legs,
        nowMs: dep + 2 * hourMs,
        tapped: tapped,
      );

      expect(tester.takeException(), isNull);
      expect(byId('plan_visual_day_2026-12-21'), findsOneWidget);
      final segment = byId('plan_segment_warpX');
      expect(segment, findsOneWidget);
      // Painted bar stays at the 2dp clamp; the interactive rect stays usable.
      final painted = find.descendant(of: segment, matching: find.byType(ClipRRect));
      expect(tester.getSize(painted).height, closeTo(2, 0.01));
      expect(tester.getSize(segment).height, greaterThanOrEqualTo(24));
    });

    testWidgets('inverted 2dp AUTO segment keeps a >=24dp touch target', (tester) async {
      // Same westbound warp fixture as test (c).
      final dep = at(0, 10);
      final legs = <LegSpan>[
        (depUtcMs: dep, arrUtcMs: dep + 10 * hourMs, depTzOffsetMin: 330, arrTzOffsetMin: -480),
      ];
      final tapped = <ActionBlock>[];
      await pumpVisual(
        tester,
        blocks: [blk('warp1', dep, dep + 10 * hourMs, 'SEEK_LIGHT', context: 'IN_FLIGHT')],
        mode: DisplayTzMode.auto,
        legs: legs,
        nowMs: dep + 5 * hourMs,
        tapped: tapped,
      );

      expect(tester.getSize(byId('plan_segment_warp1')).height, greaterThanOrEqualTo(24));
      // The painted bar itself stays 2dp.
      expect(
        tester
            .getSize(
              find.descendant(of: byId('plan_segment_warp1'), matching: find.byType(ClipRRect)),
            )
            .height,
        closeTo(2, 0.01),
      );

      // The enlarged target still taps the block it wraps.
      await tester.tap(byId('plan_segment_warp1'));
      await tester.pump();
      expect(tapped.map((b) => b.id), ['warp1']);
    });

    testWidgets("adjacent thin portions do not steal each other's taps", (tester) async {
      // Two back-to-back 15-minute bars (12dp each) in the same column.
      final tapped = <ActionBlock>[];
      await pumpVisual(
        tester,
        blocks: [
          blk('thin1', at(0, 12), at(0, 12, 15), 'SEEK_LIGHT'),
          blk('thin2', at(0, 12, 15), at(0, 12, 30), 'SEEK_LIGHT'),
        ],
        nowMs: at(0, 6),
        tapped: tapped,
      );

      Finder paintOf(String id) =>
          find.descendant(of: byId('plan_segment_$id'), matching: find.byType(ClipRRect));
      final firstHit = tester.getRect(byId('plan_segment_thin1'));
      final secondHit = tester.getRect(byId('plan_segment_thin2'));
      final firstPaint = tester.getRect(paintOf('thin1'));
      final secondPaint = tester.getRect(paintOf('thin2'));

      // Both targets stay usable, they do not overlap each other, and the
      // earlier one never crosses into the next portion's painted bar.
      expect(firstHit.height, greaterThanOrEqualTo(24));
      expect(secondHit.height, greaterThanOrEqualTo(24));
      expect(firstHit.bottom, lessThanOrEqualTo(secondHit.top + 0.01));
      expect(firstHit.bottom, lessThanOrEqualTo(secondPaint.top + 0.01));

      // A tap on the lower part of the first painted bar resolves to thin1,
      // not to an expanded hit box of the later Stack child.
      await tester.tapAt(Offset(firstPaint.center.dx, firstPaint.bottom - 1));
      await tester.pump();
      expect(tapped.map((b) => b.id), ['thin1']);
    });

    testWidgets('renders without overflow at 2x text scale', (tester) async {
      final tapped = <ActionBlock>[];
      await pumpVisual(
        tester,
        blocks: [
          blk('s1', at(0, 8), at(0, 16), 'SEEK_LIGHT'),
          blk('m1', at(0, 18), at(0, 18), 'MELATONIN', priority: 2),
        ],
        nowMs: at(0, 7),
        tapped: tapped,
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('day header uses a display label, not the raw db value', (tester) async {
      final tapped = <ActionBlock>[];
      await pumpVisual(
        tester,
        blocks: [blk('s1', at(0, 8), at(0, 9), 'SEEK_LIGHT')],
        nowMs: at(0, 7),
        tapped: tapped,
        mode: DisplayTzMode.auto,
      );
      expect(find.textContaining('· Auto'), findsOneWidget);
      expect(find.textContaining('· AUTO'), findsNothing);

      // UI-11: the Home mode label is display-cased too ('Home', not 'HOME').
      // The Ahem golden font cannot see this, so assert it here.
      await pumpVisual(
        tester,
        blocks: [blk('s1', at(0, 8), at(0, 9), 'SEEK_LIGHT')],
        nowMs: at(0, 7),
        tapped: tapped,
      );
      expect(find.textContaining('· Home'), findsOneWidget);
      expect(find.textContaining('· HOME'), findsNothing);
    });

    testWidgets('(d) AVOID segments carry the hatch painter (light and dark)', (tester) async {
      Finder hatch() => find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter is AvoidHatchPainter,
      );

      final tapped = <ActionBlock>[];
      await pumpVisual(
        tester,
        blocks: [blk('av1', at(0, 8), at(0, 12), 'AVOID_LIGHT')],
        nowMs: at(0, 7),
        tapped: tapped,
      );
      expect(hatch(), findsWidgets);
      expect(labelOf(tester, byId('plan_segment_av1')), contains('Avoid light 08:00–12:00'));

      await pumpVisual(
        tester,
        blocks: [blk('av1', at(0, 8), at(0, 12), 'AVOID_LIGHT')],
        nowMs: at(0, 7),
        brightness: Brightness.dark,
        tapped: tapped,
      );
      expect(hatch(), findsWidgets);
    });

    testWidgets('now-line and past-dim sit at the projected now on the today row only', (
      tester,
    ) async {
      final tapped = <ActionBlock>[];
      await pumpVisual(
        tester,
        blocks: [
          blk('s1', at(0, 8), at(0, 16), 'SEEK_LIGHT'),
          blk('s2', at(1, 8), at(1, 16), 'SEEK_LIGHT'),
        ],
        nowMs: at(0, 10),
        tapped: tapped,
      );

      final track = dayTrackOf('2026-12-20');
      expect(byId('plan_now_line'), findsOneWidget);
      expect(yCenterFraction(tester, track, byId('plan_now_line')), closeTo(10 / 24, 0.02));
      expect(byId('plan_past_dim'), findsOneWidget);
      expect(
        tester.getSize(byId('plan_past_dim')).height / tester.getRect(track).height,
        closeTo(10 / 24, 0.02),
      );
      // Horizontal now-line spans wider than its 2dp thickness.
      expect(tester.getSize(byId('plan_now_line')).height, closeTo(2, 0.01));
      expect(tester.getSize(byId('plan_now_line')).width, greaterThan(100));
      // The now-line container uses the error color.
      final line = tester.widget<Container>(
        find.descendant(of: byId('plan_now_line'), matching: find.byType(Container)).first,
      );
      expect(
        (line.decoration! as BoxDecoration).color,
        Theme.of(tester.element(find.byType(PlanVisual))).colorScheme.error,
      );
    });

    testWidgets('minute timer refresh re-reads the injected clock; dispose cancels it', (
      tester,
    ) async {
      var clock = at(0, 10);
      final tapped = <ActionBlock>[];
      await pumpVisual(
        tester,
        blocks: [blk('s1', at(0, 0), at(0, 23), 'SEEK_LIGHT')],
        nowMs: at(0, 10),
        clock: () => clock,
        tapped: tapped,
      );
      final track = dayTrackOf('2026-12-20');
      expect(yCenterFraction(tester, track, byId('plan_now_line')), closeTo(10 / 24, 0.02));

      clock = at(0, 12);
      await tester.pump(const Duration(minutes: 60));
      await tester.pump();
      expect(yCenterFraction(tester, track, byId('plan_now_line')), closeTo(12 / 24, 0.02));

      // Disposing cancels the periodic timer: advancing time is inert.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(minutes: 120));
      expect(tester.takeException(), isNull);
    });

    testWidgets('auto-scrolls on load to bring the current time into view and scrolls vertically', (
      tester,
    ) async {
      final tapped = <ActionBlock>[];
      await pumpVisual(
        tester,
        blocks: [
          blk('d0', at(0, 8), at(0, 16), 'SEEK_LIGHT'),
          blk('d1', at(1, 8), at(1, 16), 'SEEK_LIGHT'),
          blk('d2', at(2, 8), at(2, 16), 'SEEK_LIGHT'),
        ],
        nowMs: at(2, 14),
        tapped: tapped,
      );
      await tester.pumpAndSettle();

      // Now line on day 2 must be scrolled into the visible 1200px viewport.
      final nowRect = tester.getRect(byId('plan_now_line'));
      expect(nowRect.top, greaterThanOrEqualTo(0));
      expect(nowRect.bottom, lessThanOrEqualTo(1200));

      // Dragging down scrolls back toward earlier days.
      final beforeTop = tester.getRect(byId('plan_visual_day_2026-12-22')).top;
      await tester.drag(byId('plan_visual_grid'), const Offset(0, 400));
      await tester.pump();
      final afterTop = tester.getRect(byId('plan_visual_day_2026-12-22')).top;
      expect(afterTop, greaterThan(beforeTop));
    });

    testWidgets('empty block list still renders the grid shell and legend', (tester) async {
      await pumpVisual(tester, blocks: const [], nowMs: at(0, 10), tapped: <ActionBlock>[]);
      expect(byId('plan_visual_grid'), findsOneWidget);
      expect(byId('plan_visual_legend'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is Semantics && (w.properties.identifier ?? '').startsWith('plan_visual_day_'),
        ),
        findsNothing,
      );
    });

    testWidgets('golden: one fixture day in light theme', (tester) async {
      await pumpVisual(
        tester,
        blocks: [
          blk('s1', at(0, 6), at(0, 10), 'SEEK_LIGHT'),
          blk('av1', at(0, 10), at(0, 14), 'AVOID_LIGHT'),
          blk('nap1', at(0, 14), at(0, 15), 'NAP'),
          blk('sl1', at(0, 22), at(1, 2), 'SLEEP', context: 'GROUND_NIGHT'),
          blk('mel1', at(0, 21, 30), at(0, 21, 30), 'MELATONIN', priority: 2),
          blk('caf1', at(0, 7), at(0, 9), 'CAFFEINE_OK', priority: 2),
        ],
        nowMs: at(0, 9),
        tapped: <ActionBlock>[],
      );
      await expectGolden(tester, find.byType(PlanVisual), 'goldens/plan_visual_day.png');
      // JETLAG_SKIP_GOLDENS=1 (CI ubuntu quality job): the golden was
      // rasterized on macOS, so it runs on the macos CI job instead —
      // same convention as the engine package gate.
    }, skip: Platform.environment['JETLAG_SKIP_GOLDENS'] == '1');
  });

  group('display_tz helpers (extracted)', () {
    test('projected date/time helpers agree with formatDisplayTime', () {
      final legs = utcLegs();
      final dt = displayDateTime(at(0, 22, 15), DisplayTzMode.home, legs);
      expect(formatDisplayDateKey(dt), '2026-12-20');
      expect(formatDisplayTimeOfDay(dt), '22:15');
      expect(displayMinutesOfDay(dt), closeTo(22 * 60 + 15, 0.001));
      expect(formatDisplayTime(at(0, 22, 15), 0), '2026-12-20 22:15');
    });

    test('real SharedPreferences display-tz store round-trips the mirror keys', () async {
      SharedPreferences.setMockInitialValues({});
      const store = SharedPreferencesDisplayTzModeStore();
      expect(await store.read(), isNull);
      await store.write(DisplayTzMode.destination, 12345);
      expect(await store.read(), (mode: DisplayTzMode.destination, writtenAtMs: 12345));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('display_tz_mode_v1'), 'DESTINATION');
      expect(prefs.getInt('display_tz_mode_v1_at'), 12345);
    });
  });

  group('TimelineScreen wiring: default Visual, List toggle, tz persistence', () {
    late AppDatabase db;
    late UserProfile profile;
    late Trip trip;
    late int depMs;
    late int clockMs;

    setUp(() async {
      db = AppDatabase.memory();
      addTearDown(db.close);
      SharedPreferences.setMockInitialValues({});
      depMs = DateTime.utc(2026, 12, 20, 16, 45).millisecondsSinceEpoch;
      clockMs = depMs - 2 * hourMs;
      profile = await ProfileRepository(db).upsert(
        const ProfileUpsert(
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 30,
          sex: 'FEMALE',
        ),
      );
      final leg = ResolvedLeg(
        originIata: 'BLR',
        destIata: 'SFO',
        depIanaTz: 'Asia/Kolkata',
        depWall: '2026-12-20T22:15',
        arrIanaTz: 'America/Los_Angeles',
        arrWall: '2026-12-21T01:45',
        depUtcMs: depMs,
        arrUtcMs: depMs + 12 * hourMs,
        depTzOffsetMin: 330,
        arrTzOffsetMin: -480,
        tzdataVersion: 'test',
      );
      trip = await TripRepository(db).createTrip(
        TripUpsert(
          profileId: profile.id,
          title: 'BLR to SFO',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: leg)],
      );
      final planRepo = PlanRepository(db);
      await planRepo.savePlan(
        PlanUpsert(
          tripId: trip.id,
          segmentType: 'OUTBOUND',
          strategy: 'SHIFT_ADVANCE',
          engineVersion: 'test-engine',
          profileSnapshotJson: '{}',
          horizonStartUtcMs: depMs,
          horizonEndUtcMs: depMs + hourMs,
        ),
        blocks: [
          BlockUpsert(
            startUtcMs: depMs,
            endUtcMs: depMs + hourMs,
            actionType: 'SEEK_LIGHT',
            contextEnv: 'GROUND_DAY',
            guidanceCode: 'seek_light',
          ),
        ],
      );
    });

    Future<void> pumpScreen(
      WidgetTester tester, {
      List<Override> extraOverrides = const [],
      double width = 1080,
    }) async {
      tester.view.physicalSize = Size(width, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            nowUtcMsProvider.overrideWithValue(() => clockMs),
            ...extraOverrides,
          ],
          child: MaterialApp(home: TimelineScreen(tripId: trip.id)),
        ),
      );
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      for (var i = 0; i < 30 && byId('plan_visual_grid').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 30),
      );
    }

    Future<void> drain(WidgetTester tester) async {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('default is Visual; List toggle swaps bodies and back', (tester) async {
      await pumpScreen(tester);

      expect(byId('plan_visual_grid'), findsOneWidget);
      expect(byId('timeline_list'), findsNothing);
      expect(byId('plan_view_toggle_visual'), findsOneWidget);
      expect(byId('plan_view_toggle_list'), findsOneWidget);
      expect(byId('tz_toggle'), findsOneWidget);

      await tester.tap(byId('plan_view_toggle_list'));
      await tester.pumpAndSettle();
      expect(byId('timeline_list'), findsOneWidget);
      expect(byId('plan_visual_grid'), findsNothing);
      // List mode keeps the adherence controls.
      expect(find.text('Followed'), findsWidgets);

      await tester.tap(byId('plan_view_toggle_visual'));
      await tester.pumpAndSettle();
      expect(byId('plan_visual_grid'), findsOneWidget);
      expect(byId('timeline_list'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('light-restricted profile caps list tile titles and semantics labels', (
      tester,
    ) async {
      final current = await ProfileRepository(db).getSingle();
      await ProfileRepository(db).upsert(
        ProfileUpsert(
          id: current!.id,
          sleepStartMin: current.sleepStartMin,
          sleepEndMin: current.sleepEndMin,
          chronotype: current.chronotype,
          ageYears: current.ageYears,
          sex: current.sex,
          displayTzMode: current.displayTzMode,
          retinalDisease: true,
        ),
      );
      await pumpScreen(tester);
      await tester.tap(byId('plan_view_toggle_list'));
      await tester.pumpAndSettle();

      expect(byId('timeline_list'), findsOneWidget);
      expect(
        find.descendant(of: byId('timeline_block_0'), matching: find.text('Capped light only')),
        findsOneWidget,
      );
      expect(find.text('Seek light'), findsNothing);
      expect(labelOf(tester, byId('timeline_block_0')), contains('Capped light only'));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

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
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('plan date range caption follows the display mode', (tester) async {
      await pumpScreen(tester);
      expect(byId('plan_date_range'), findsOneWidget);
      expect(find.textContaining('· Auto'), findsWidgets);
      await tester.tap(find.text('Destination time').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('· Destination'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a newer shared_preferences mirror overrides the profile mode on load', (
      tester,
    ) async {
      // Simulates a toggle whose profile write lagged: the mirror carries
      // a far-future write timestamp, newer than the seeded profile row.
      SharedPreferences.setMockInitialValues({
        'display_tz_mode_v1': 'DESTINATION',
        'display_tz_mode_v1_at': 9999999999999,
      });
      await pumpScreen(tester);
      await drain(tester);
      await drain(tester);
      expect(find.textContaining('2026-12-20 08:45'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('(f) tz toggle persists to the profile row and shared_preferences', (tester) async {
      await pumpScreen(tester);
      // AUTO at the departure instant uses the origin offset (+05:30): 22:15.
      expect(find.textContaining('2026-12-20 22:15'), findsWidgets);

      await tester.tap(find.text('Destination time').first);
      await tester.pumpAndSettle();
      await drain(tester);
      await drain(tester);

      expect(find.textContaining('2026-12-20 08:45'), findsWidgets);
      final stored = await ProfileRepository(db).getSingle();
      expect(stored!.displayTzMode, 'DESTINATION');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('display_tz_mode_v1'), 'DESTINATION');

      // A brand-new screen instance reads the persisted destination mode.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      await pumpScreen(tester);
      expect(find.textContaining('2026-12-20 08:45'), findsWidgets);
      expect(find.textContaining('2026-12-20 22:15'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('(i) stale mirror cannot override toggle-away-and-back before read resolves', (
      tester,
    ) async {
      final store = _FakeDisplayTzStore()
        ..readGate = Completer<({DisplayTzMode mode, int writtenAtMs})?>();
      await pumpScreen(
        tester,
        extraOverrides: [displayTzModeStoreProvider.overrideWithValue(store)],
      );
      // Profile mode AUTO renders origin times.
      expect(find.textContaining('2026-12-20 22:15'), findsWidgets);

      // Toggle away to Destination and back to Auto while the initial
      // mirror read is still unresolved.
      await tester.tap(find.text('Destination time').first);
      await tester.pump();
      await tester.tap(find.text('Auto').first);
      await tester.pump();

      // The delayed read now resolves with a stale DESTINATION mirror.
      store.readGate!.complete((mode: DisplayTzMode.destination, writtenAtMs: 9999999999999));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Latest user choice (AUTO) wins; the stale mirror must not flip it.
      expect(find.textContaining('2026-12-20 22:15'), findsWidgets);
      expect(find.textContaining('2026-12-20 08:45'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('(ii) rapid double-toggle persists are serialized; final state is last choice', (
      tester,
    ) async {
      final store = _FakeDisplayTzStore(delayWrites: true);
      await pumpScreen(
        tester,
        extraOverrides: [displayTzModeStoreProvider.overrideWithValue(store)],
      );

      await tester.tap(find.text('Destination time').first);
      await tester.pump();
      await tester.pump();
      expect(store.writesStarted, [DisplayTzMode.destination]);

      // Second toggle while the first persist is still gated: its persist
      // must queue behind the first, not start immediately.
      await tester.tap(find.text('Auto').first);
      await tester.pump();
      await tester.pump();
      expect(store.writesStarted, [DisplayTzMode.destination]);

      // Release writes one at a time; each is stamped by the injected
      // provider clock, not the wall clock.
      store.writeGates[0].complete();
      await drain(tester);
      await drain(tester);
      expect(store.writesStarted, [DisplayTzMode.destination, DisplayTzMode.auto]);
      store.writeGates[1].complete();
      await drain(tester);
      await drain(tester);

      expect(store.writes.map((w) => w.mode), [DisplayTzMode.destination, DisplayTzMode.auto]);
      expect(store.writes.every((w) => w.writtenAtMs == clockMs), isTrue);
      final stored = await ProfileRepository(db).getSingle();
      expect(stored!.displayTzMode, 'AUTO');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('(iii) tz persist preserves a concurrent external profile edit', (tester) async {
      await pumpScreen(tester);

      // External edit (e.g. a sync pull / another screen) while the
      // timeline holds its cached profile copy.
      final current = await ProfileRepository(db).getSingle();
      await ProfileRepository(db).upsert(
        ProfileUpsert(
          id: current!.id,
          sleepStartMin: current.sleepStartMin,
          sleepEndMin: current.sleepEndMin,
          chronotype: current.chronotype,
          ageYears: 41,
          sex: current.sex,
          caffeineMetabolism: current.caffeineMetabolism,
          defaultUseMelatonin: current.defaultUseMelatonin == 1,
          melatoninConsentUtc: current.melatoninConsentUtc,
          defaultUseCaffeine: current.defaultUseCaffeine == 1,
          defaultUsePreTravel: current.defaultUsePreTravel == 1,
          defaultUseNaps: current.defaultUseNaps == 1,
          displayTzMode: current.displayTzMode,
        ),
      );

      await tester.tap(find.text('Destination time').first);
      await tester.pumpAndSettle();
      await drain(tester);
      await drain(tester);

      final stored = await ProfileRepository(db).getSingle();
      expect(stored!.displayTzMode, 'DESTINATION');
      expect(stored.ageYears, 41);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('Visual mode scrolls vertically and auto-scrolls to current time on load', (
      tester,
    ) async {
      // Save a multi-day plan and set clock to day 3 (14:00) so the now-line
      // is far below the top of the trip.
      final planRepo = PlanRepository(db);
      final day0 = DateTime.utc(2026, 12, 20).millisecondsSinceEpoch;
      clockMs = day0 + 2 * 24 * hourMs + 14 * hourMs;
      await planRepo.savePlan(
        PlanUpsert(
          tripId: trip.id,
          segmentType: 'OUTBOUND',
          strategy: 'SHIFT_ADVANCE',
          engineVersion: 'test-engine',
          profileSnapshotJson: '{}',
          horizonStartUtcMs: day0,
          horizonEndUtcMs: day0 + 3 * 24 * hourMs,
        ),
        blocks: [
          BlockUpsert(
            startUtcMs: day0 + 8 * hourMs,
            endUtcMs: day0 + 16 * hourMs,
            actionType: 'SEEK_LIGHT',
            contextEnv: 'GROUND_DAY',
            guidanceCode: 'seek_light',
          ),
          BlockUpsert(
            startUtcMs: day0 + 24 * hourMs + 8 * hourMs,
            endUtcMs: day0 + 24 * hourMs + 16 * hourMs,
            actionType: 'SEEK_LIGHT',
            contextEnv: 'GROUND_DAY',
            guidanceCode: 'seek_light',
          ),
          BlockUpsert(
            startUtcMs: day0 + 48 * hourMs + 8 * hourMs,
            endUtcMs: day0 + 48 * hourMs + 16 * hourMs,
            actionType: 'SEEK_LIGHT',
            contextEnv: 'GROUND_DAY',
            guidanceCode: 'seek_light',
          ),
        ],
      );

      await pumpScreen(tester);
      await tester.pumpAndSettle();

      // Now line must be visible within the 2400px viewport on initial load.
      final nowRect = tester.getRect(byId('plan_now_line'));
      expect(nowRect.top, greaterThanOrEqualTo(0));
      expect(nowRect.bottom, lessThanOrEqualTo(2400));

      // Dragging vertically on the visual plan scrolls the timeline.
      final beforeTop = tester.getRect(byId('plan_now_line')).top;
      await tester.drag(byId('plan_visual_grid'), const Offset(0, 400));
      await tester.pump();
      final afterTop = tester.getRect(byId('plan_now_line')).top;
      expect(afterTop, greaterThan(beforeTop));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
