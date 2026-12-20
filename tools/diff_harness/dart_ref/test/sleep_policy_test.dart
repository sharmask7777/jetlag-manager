import 'package:circadian_engine_dart_ref/circadian_engine.dart';
import 'package:test/test.dart';

const _minuteMs = 60000;
const _hourMs = 3600000;

final int _day0 = DateTime.utc(2026, 12, 20).millisecondsSinceEpoch;

void main() {
  group('sleep policy constants', () {
    test('match design 5.1 bounds and 15-min slot grid', () {
      expect(minHabitualSleepMin, 240);
      expect(maxHabitualSleepMin, 720);
      expect(minTargetSleepMin, 360);
      expect(maxTargetSleepMin, 570);
      expect(sleepPolicySlotMs, 900000);
      expect(rollingSleepWindowSlots, 96);
      expect(rollingSleepWindowSlots * sleepPolicySlotMs, 24 * _hourMs);
    });
  });

  group('sleep window validation and habitual duration', () {
    test('accepts 4 h and 12 h windows including wrap past midnight', () {
      expect(isValidSleepWindow(0, 240), isTrue);
      expect(isValidSleepWindow(1380, 180), isTrue);
      expect(isValidSleepWindow(0, 720), isTrue);
      expect(isValidSleepWindow(1320, 600), isTrue);
    });

    test('rejects shorter than 4 h, longer than 12 h, and equal endpoints', () {
      expect(isValidSleepWindow(0, 239), isFalse);
      expect(isValidSleepWindow(1381, 180), isFalse);
      expect(isValidSleepWindow(0, 721), isFalse);
      expect(isValidSleepWindow(0, 1439), isFalse);
      expect(isValidSleepWindow(420, 420), isFalse);
    });

    test('rejects endpoints outside [0, 1439]', () {
      expect(isValidSleepWindow(-1, 240), isFalse);
      expect(isValidSleepWindow(0, 1440), isFalse);
    });

    test('habitualSleepDurationMin wraps modulo 24 h', () {
      expect(habitualSleepDurationMin(1380, 420), 480);
      expect(habitualSleepDurationMin(0, 240), 240);
      expect(habitualSleepDurationMin(1439, 0), 1);
      expect(habitualSleepDurationMin(420, 420), 0);
    });
  });

  group('sleepBudgetForWindow', () {
    test('clamps 4 h habitual to 6 h and 12 h habitual to 9.5 h target', () {
      final short = sleepBudgetForWindow(sleepStartMin: 1380, sleepEndMin: 180);
      expect(short.targetSleepMin, 360);
      final long = sleepBudgetForWindow(sleepStartMin: 1320, sleepEndMin: 600);
      expect(long.targetSleepMin, 570);
    });

    test('keeps a habitual duration inside the target band', () {
      final eight = sleepBudgetForWindow(sleepStartMin: 1380, sleepEndMin: 420);
      expect(eight.targetSleepMin, 480);
    });

    test('caps for 6 h, 8 h, and 9.5 h targets floor to 15-min slots', () {
      final six = sleepBudgetForWindow(sleepStartMin: 1380, sleepEndMin: 180);
      expect(six.maxContinuousSleepSlots, 30);
      expect(six.maxRolling24hSleepSlots, 32);

      final eight = sleepBudgetForWindow(sleepStartMin: 1380, sleepEndMin: 420);
      expect(eight.maxContinuousSleepSlots, 38);
      expect(eight.maxRolling24hSleepSlots, 40);

      final nineHalf = sleepBudgetForWindow(sleepStartMin: 1320, sleepEndMin: 600);
      expect(nineHalf.maxContinuousSleepSlots, 40);
      expect(nineHalf.maxRolling24hSleepSlots, 44);
    });

    test('throws ArgumentError for invalid windows', () {
      expect(() => sleepBudgetForWindow(sleepStartMin: 0, sleepEndMin: 239), throwsArgumentError);
      expect(() => sleepBudgetForWindow(sleepStartMin: 0, sleepEndMin: 721), throwsArgumentError);
      expect(() => sleepBudgetForWindow(sleepStartMin: 420, sleepEndMin: 420), throwsArgumentError);
    });
  });

  group('SleepBudget', () {
    test('exposes slot caps and converts them to milliseconds', () {
      const budget = SleepBudget(
        targetSleepMin: 480,
        maxContinuousSleepSlots: 38,
        maxRolling24hSleepSlots: 40,
      );
      expect(budget.targetSleepMin, 480);
      expect(budget.maxContinuousSleepSlots, 38);
      expect(budget.maxRolling24hSleepSlots, 40);
      expect(budget.maxContinuousSleepMs, 38 * sleepPolicySlotMs);
      expect(budget.maxContinuousSleepMs, 34200000);
      expect(budget.maxRolling24hSleepMs, 40 * sleepPolicySlotMs);
      expect(budget.maxRolling24hSleepMs, 36000000);
    });
  });

  group('isInSleepOpportunity', () {
    const start = 1380; // 23:00
    const target = 480; // 8 h

    bool inOpportunity({
      required int slotMidMs,
      int homeOffsetMin = 0,
      int sleepStartMin = start,
      int targetSleepMin = target,
      double targetDeltaH = 0,
    }) => isInSleepOpportunity(
      slotMidMs: slotMidMs,
      homeOffsetMin: homeOffsetMin,
      sleepStartMin: sleepStartMin,
      targetSleepMin: targetSleepMin,
      targetDeltaH: targetDeltaH,
    );

    test('unshifted window includes start and excludes exact end', () {
      final startMs = _day0 + 23 * _hourMs;
      final endMs = startMs + 8 * _hourMs;
      expect(inOpportunity(slotMidMs: startMs), isTrue);
      expect(inOpportunity(slotMidMs: startMs - 1), isFalse);
      expect(inOpportunity(slotMidMs: startMs + 4 * _hourMs), isTrue);
      expect(inOpportunity(slotMidMs: endMs - 1), isTrue);
      expect(inOpportunity(slotMidMs: endMs), isFalse);
    });

    test('wraps past midnight', () {
      final startMs = _day0 + 23 * _hourMs;
      expect(inOpportunity(slotMidMs: startMs + 3 * _hourMs), isTrue);
      expect(inOpportunity(slotMidMs: startMs + 22 * _hourMs), isFalse);
      expect(inOpportunity(slotMidMs: startMs + 24 * _hourMs), isTrue);
    });

    test('handles half-hour timezone offsets at millisecond precision', () {
      // +05:30 means home-local 23:00 occurs at 17:30 UTC.
      final shiftedStartMs = _day0 + 17 * _hourMs + 30 * _minuteMs;
      expect(inOpportunity(slotMidMs: shiftedStartMs, homeOffsetMin: 330), isTrue);
      expect(inOpportunity(slotMidMs: shiftedStartMs - 1, homeOffsetMin: 330), isFalse);
      expect(inOpportunity(slotMidMs: _day0 + 15 * _hourMs, homeOffsetMin: 330), isFalse);
    });

    test('shifted start and end follow targetDeltaH', () {
      // delta = +3 h shifts the UTC window later by 3 h.
      final shiftedStartMs = _day0 + 26 * _hourMs;
      final shiftedEndMs = shiftedStartMs + 8 * _hourMs;
      expect(inOpportunity(slotMidMs: shiftedStartMs, targetDeltaH: 3), isTrue);
      expect(inOpportunity(slotMidMs: shiftedStartMs - 1, targetDeltaH: 3), isFalse);
      expect(inOpportunity(slotMidMs: shiftedEndMs - 1, targetDeltaH: 3), isTrue);
      expect(inOpportunity(slotMidMs: shiftedEndMs, targetDeltaH: 3), isFalse);

      // delta = -1.5 h shifts the UTC window earlier by 90 min.
      final earlyStartMs = _day0 + 23 * _hourMs - 90 * _minuteMs;
      expect(inOpportunity(slotMidMs: earlyStartMs, targetDeltaH: -1.5), isTrue);
      expect(inOpportunity(slotMidMs: earlyStartMs - 1, targetDeltaH: -1.5), isFalse);
      expect(inOpportunity(slotMidMs: earlyStartMs + 8 * _hourMs, targetDeltaH: -1.5), isFalse);
    });

    test('evaluates non-grid boundaries at the slot midpoint in continuous time', () {
      // delta = +0.25 h puts the shifted boundary at 23:15 UTC.
      final boundaryMs = _day0 + 23 * _hourMs + 15 * _minuteMs;
      expect(inOpportunity(slotMidMs: boundaryMs, targetDeltaH: 0.25), isTrue);
      expect(inOpportunity(slotMidMs: boundaryMs - 1, targetDeltaH: 0.25), isFalse);
      expect(inOpportunity(slotMidMs: boundaryMs + 500, targetDeltaH: 0.25), isTrue);
      final endMs = boundaryMs + 8 * _hourMs;
      expect(inOpportunity(slotMidMs: endMs - 1, targetDeltaH: 0.25), isTrue);
      expect(inOpportunity(slotMidMs: endMs, targetDeltaH: 0.25), isFalse);
    });
  });
}
