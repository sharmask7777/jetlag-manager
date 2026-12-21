import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/features/timeline/now_view.dart';
import 'package:jetlag_manager/features/timeline/plan_visual.dart';
import 'package:material_ui/material_ui.dart';

Finder byId(String id) =>
    find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.identifier == id);

final int baseMs = DateTime.utc(2026, 12, 20).millisecondsSinceEpoch;
const int hourMs = Duration.millisecondsPerHour;
const int minMs = Duration.millisecondsPerMinute;

int at(int hour, [int minute = 0]) => baseMs + hour * hourMs + minute * minMs;

ActionBlock blk(String id, int startMs, int endMs, String type) {
  return ActionBlock(
    id: id,
    planId: 'p1',
    startUtcMs: startMs,
    endUtcMs: endMs,
    actionType: type,
    priority: 1,
    contextEnv: 'GROUND_DAY',
    guidanceCode: 'g_$type',
  );
}

Future<void> pumpNow(
  WidgetTester tester, {
  required List<ActionBlock> blocks,
  required int nowMs,
  Brightness brightness = Brightness.light,
  List<ActionBlock>? tapped,
  bool lightRestricted = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: Scaffold(
        body: NowView(
          blocks: blocks,
          nowMs: nowMs,
          labelFor: (b) => '${b.startUtcMs}→${b.endUtcMs}',
          onTapBlock: (b) => tapped?.add(b),
          lightRestricted: lightRestricted,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

double progressValue(WidgetTester tester) {
  final finder = find.descendant(
    of: byId('now_current_action'),
    matching: find.byType(LinearProgressIndicator),
  );
  expect(finder, findsOneWidget);
  return tester.widget<LinearProgressIndicator>(finder).value!;
}

void main() {
  group('formatDurationCountdown / nowProgressFraction (pure)', () {
    test('countdown formatting', () {
      expect(formatDurationCountdown(const Duration(minutes: 90)), 'ends in 1 h 30 min');
      expect(formatDurationCountdown(const Duration(hours: 2)), 'ends in 2 h');
      expect(formatDurationCountdown(const Duration(minutes: 45)), 'ends in 45 min');
      expect(formatDurationCountdown(Duration.zero), 'ends now');
      expect(formatDurationCountdown(const Duration(minutes: -5)), 'ends now');
      expect(
        formatDurationCountdown(const Duration(minutes: 65), prefix: 'starts'),
        'starts in 1 h 5 min',
      );
    });

    test('countdown formatting is days-aware and clamps to now', () {
      expect(formatDurationCountdown(const Duration(minutes: 90)), 'ends in 1 h 30 min');
      expect(formatDurationCountdown(const Duration(hours: 2)), 'ends in 2 h');
      expect(formatDurationCountdown(const Duration(minutes: 45)), 'ends in 45 min');
      expect(formatDurationCountdown(Duration.zero), 'ends now');
      expect(formatDurationCountdown(const Duration(minutes: -5)), 'ends now');
      expect(
        formatDurationCountdown(const Duration(hours: 24), prefix: 'starts'),
        'starts in 1 d',
        reason: 'exact day',
      );
      expect(
        formatDurationCountdown(const Duration(hours: 25), prefix: 'starts'),
        'starts in 1 d 1 h',
      );
      expect(
        formatDurationCountdown(const Duration(hours: 8809, minutes: 14), prefix: 'starts'),
        'starts in 367 d 1 h',
      );
    });

    test('progress fraction clamps and handles zero-length blocks', () {
      final block = blk('b', at(8), at(10), 'SLEEP');
      expect(nowProgressFraction(block, at(9)), closeTo(0.5, 0.001));
      expect(nowProgressFraction(block, at(7)), 0);
      expect(nowProgressFraction(block, at(11)), 1);
      final point = blk('p', at(9), at(9), 'MELATONIN');
      expect(nowProgressFraction(point, at(9)), 0);
    });
  });

  group('NowView visual upgrade', () {
    testWidgets('(e) mid-block SEEK: sunny icon, seek color, 50% progress, ends-in text', (
      tester,
    ) async {
      final tapped = <ActionBlock>[];
      await pumpNow(
        tester,
        blocks: [blk('cur', at(8), at(9), 'SEEK_LIGHT'), blk('nxt', at(9), at(10), 'SLEEP')],
        nowMs: at(8, 30),
        tapped: tapped,
      );

      expect(byId('now_current_action'), findsOneWidget);
      expect(byId('now_next_action'), findsOneWidget);
      expect(
        find.descendant(of: byId('now_current_action'), matching: find.byIcon(Icons.wb_sunny)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: byId('now_current_action'),
          matching: find.textContaining('Seek light'),
        ),
        findsWidgets,
      );
      expect(progressValue(tester), closeTo(0.5, 0.02));
      expect(find.textContaining('ends in 30 min'), findsWidgets);

      final card = tester.widget<Card>(
        find.descendant(of: byId('now_current_action'), matching: find.byType(Card)).first,
      );
      expect(card.color, planSeekColor);

      await tester.tap(find.byIcon(Icons.wb_sunny));
      await tester.pumpAndSettle();
      expect(tapped.map((b) => b.id), ['cur']);
    });

    testWidgets('SLEEP uses the nightlight icon and sleep color, even in dark mode', (
      tester,
    ) async {
      await pumpNow(
        tester,
        blocks: [blk('cur', at(22), at(24), 'SLEEP')],
        nowMs: at(23),
        brightness: Brightness.dark,
      );
      expect(find.byIcon(Icons.nightlight_round), findsOneWidget);
      final card = tester.widget<Card>(find.byType(Card).first);
      expect(card.color, planActionColor('SLEEP', Brightness.dark));
      expect(progressValue(tester), closeTo(0.5, 0.02));
      expect(find.textContaining('ends in 1 h'), findsWidgets);
    });

    testWidgets('AVOID uses the block icon; NAP uses the bed icon', (tester) async {
      await pumpNow(
        tester,
        blocks: [blk('a', at(8), at(9), 'AVOID_LIGHT'), blk('n', at(9), at(10), 'NAP')],
        nowMs: at(8, 15),
      );
      expect(find.byIcon(Icons.block), findsWidgets);
      expect(find.byIcon(Icons.bed), findsWidgets);

      await pumpNow(tester, blocks: [blk('n', at(14), at(15), 'NAP')], nowMs: at(14, 30));
      final card = tester.widget<Card>(find.byType(Card).first);
      expect(card.color, planNapColor);
    });

    testWidgets('NEUTRAL current uses the schedule icon', (tester) async {
      await pumpNow(tester, blocks: [blk('u', at(8), at(9), 'NEUTRAL')], nowMs: at(8, 30));
      expect(find.byIcon(Icons.schedule), findsWidgets);
      expect(progressValue(tester), closeTo(0.5, 0.02));
    });

    testWidgets('before the horizon: starts-in countdown under the Next card', (tester) async {
      await pumpNow(tester, blocks: [blk('nxt', at(9), at(10), 'SEEK_LIGHT')], nowMs: at(8));
      expect(byId('now_current_action'), findsOneWidget);
      expect(
        find.descendant(
          of: byId('now_next_action'),
          matching: find.textContaining('starts in 1 h'),
        ),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.schedule), findsWidgets);
    });

    testWidgets('finished plan keeps the completion state with a check icon', (tester) async {
      await pumpNow(tester, blocks: [blk('x', at(8), at(9), 'SEEK_LIGHT')], nowMs: at(10));
      expect(byId('now_current_action'), findsOneWidget);
      expect(find.textContaining('Plan complete'), findsWidgets);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('light-restricted current SEEK_LIGHT uses capped-light label', (tester) async {
      await pumpNow(
        tester,
        blocks: [blk('cur', at(8), at(9), 'SEEK_LIGHT')],
        nowMs: at(8, 30),
        lightRestricted: true,
      );
      expect(
        find.descendant(of: byId('now_current_action'), matching: find.text('Capped light only')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: byId('now_current_action'), matching: find.text('Seek light')),
        findsNothing,
      );
    });

    testWidgets('empty plan shows both placeholder cards', (tester) async {
      await pumpNow(tester, blocks: const [], nowMs: at(8));
      expect(byId('now_current_action'), findsOneWidget);
      expect(byId('now_next_action'), findsOneWidget);
    });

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
        find.descendant(
          of: byId('now_next_action'),
          matching: find.textContaining('starts in 1 h'),
        ),
        findsOneWidget,
      );
    });
  });
}
