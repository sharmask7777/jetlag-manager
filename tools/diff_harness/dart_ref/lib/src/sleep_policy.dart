import 'dart:math' as math;

/// Minimum accepted habitual sleep-window duration (4 h, design §5.1).
const int minHabitualSleepMin = 240;

/// Maximum accepted habitual sleep-window duration (12 h, design §5.1).
const int maxHabitualSleepMin = 720;

/// Minimum planned daily sleep target after clamping (6 h, design §5.1).
const int minTargetSleepMin = 360;

/// Maximum planned daily sleep target after clamping (9.5 h, design §5.1).
const int maxTargetSleepMin = 570;

/// 15-minute slot grid used for continuous and rolling sleep caps.
const int sleepPolicySlotMs = 900000;

/// Trailing 24 h rolling sleep window length in 15-minute slots.
const int rollingSleepWindowSlots = 96;

const int _minuteMs = 60000;
const int _hourMs = 3600000;
const int _dayMs = 24 * _hourMs;
const int _minutesPerDay = 1440;

int _wrapDay(int minutes) => minutes % _minutesPerDay;

/// Habitual sleep-window width in minutes, wrapping past midnight.
///
/// Equal endpoints yield 0. Endpoints are expected in `[0, 1439]`; use
/// [isValidSleepWindow] for validation.
int habitualSleepDurationMin(int sleepStartMin, int sleepEndMin) =>
    _wrapDay(sleepEndMin - sleepStartMin);

/// Whether `[sleepStartMin, sleepEndMin)` wraps to a valid 4–12 h window.
///
/// Both endpoints must lie in `[0, 1439]`; duration is computed modulo 24 h so
/// windows may cross midnight. Equal endpoints (duration 0) are invalid.
bool isValidSleepWindow(int sleepStartMin, int sleepEndMin) {
  if (sleepStartMin < 0 || sleepStartMin >= _minutesPerDay) {
    return false;
  }
  if (sleepEndMin < 0 || sleepEndMin >= _minutesPerDay) {
    return false;
  }
  final duration = habitualSleepDurationMin(sleepStartMin, sleepEndMin);
  return duration >= minHabitualSleepMin && duration <= maxHabitualSleepMin;
}

/// Hard sleep-duration bounds derived from the profile's target sleep.
///
/// Continuous core SLEEP is measured across adjacent SLEEP slots; rolling 24 h
/// sleep counts all SLEEP/NAP slots across the trailing 96 slots (15-min grid).
class SleepBudget {
  const new({
    required this.targetSleepMin,
    required this.maxContinuousSleepSlots,
    required this.maxRolling24hSleepSlots,
  });

  final int targetSleepMin;
  final int maxContinuousSleepSlots;
  final int maxRolling24hSleepSlots;

  /// Continuous core-sleep cap in milliseconds (`maxContinuousSleepSlots`).
  int get maxContinuousSleepMs => maxContinuousSleepSlots * sleepPolicySlotMs;

  /// Rolling 24 h sleep cap in milliseconds (`maxRolling24hSleepSlots`).
  int get maxRolling24hSleepMs => maxRolling24hSleepSlots * sleepPolicySlotMs;
}

/// Builds the validated sleep budget for a profile sleep window.
///
/// Throws [ArgumentError] unless [isValidSleepWindow] accepts the endpoints.
/// The target clamps habitual duration to 6–9.5 h. Hard caps follow design
/// §5.1: continuous `min(10 h, target + 1.5 h)` and rolling 24 h
/// `min(11 h, target + 2 h)`, each floored to whole 15-minute slots toward
/// the stricter bound.
SleepBudget sleepBudgetForWindow({required int sleepStartMin, required int sleepEndMin}) {
  if (!isValidSleepWindow(sleepStartMin, sleepEndMin)) {
    final duration = habitualSleepDurationMin(sleepStartMin, sleepEndMin);
    throw ArgumentError(
      'invalid sleep window [$sleepStartMin, $sleepEndMin): habitual duration '
      '$duration min must be within '
      '[$minHabitualSleepMin, $maxHabitualSleepMin] min (4-12 h) with '
      'endpoints in [0, 1439]',
    );
  }
  final habitual = habitualSleepDurationMin(sleepStartMin, sleepEndMin);
  final target = math.min(math.max(habitual, minTargetSleepMin), maxTargetSleepMin);
  const slotMinutes = 15;
  const maxContinuousCapMin = 600;
  const maxRollingCapMin = 660;
  return SleepBudget(
    targetSleepMin: target,
    maxContinuousSleepSlots: math.min(maxContinuousCapMin, target + 90) ~/ slotMinutes,
    maxRolling24hSleepSlots: math.min(maxRollingCapMin, target + 120) ~/ slotMinutes,
  );
}

/// Whether [slotMidMs] lies inside the shifted sleep opportunity.
///
/// The target local clock at the slot midpoint is
/// `homeLocal(slotMidMs) - targetDeltaH * 60 min` (design §5.2). Membership is
/// evaluated in continuous time at millisecond precision against
/// `[sleepStartMin, sleepStartMin + targetSleepMin)` modulo 24 h, so both the
/// start and exact end boundary are deterministic and a slot is never split.
bool isInSleepOpportunity({
  required int slotMidMs,
  required int homeOffsetMin,
  required int sleepStartMin,
  required int targetSleepMin,
  required double targetDeltaH,
}) {
  final localMs = slotMidMs + homeOffsetMin * _minuteMs - targetDeltaH * _hourMs;
  final startMs = sleepStartMin * _minuteMs;
  final elapsedMs = (localMs - startMs) % _dayMs;
  return elapsedMs < targetSleepMin * _minuteMs;
}
