/// Display-zone label projection shared by the timeline list, the visual
/// day-bar plan, and the Now view (FR-15).
///
/// These helpers only *label* stored UTC instants in the active display
/// zone; block UTC instants are never altered by the mode.
library;

/// Display-zone modes for timeline clock labels (FR-15), mirroring the
/// `user_profiles.display_tz_mode` CHECK.
enum DisplayTzMode {
  home(dbValue: 'HOME', label: 'Home time'),
  destination(dbValue: 'DESTINATION', label: 'Destination time'),
  auto(dbValue: 'AUTO', label: 'Auto');

  new({required this.dbValue, required this.label});

  final String dbValue;
  final String label;

  /// Compact label for dense chrome (day headers, captions).
  String get shortLabel => switch (this) {
    DisplayTzMode.home => 'Home',
    DisplayTzMode.destination => 'Destination',
    DisplayTzMode.auto => 'Auto',
  };

  /// Parses a persisted mode string; unknown values fall back to AUTO.
  static DisplayTzMode fromDbValue(String value) {
    return DisplayTzMode.values.firstWhere(
      (mode) => mode.dbValue == value,
      orElse: () => DisplayTzMode.auto,
    );
  }
}

/// One leg's UTC span + endpoint offsets (the AUTO interpolation inputs).
typedef LegSpan = ({int depUtcMs, int arrUtcMs, int depTzOffsetMin, int arrTzOffsetMin});

/// The UTC offset (minutes) used to label [utcMs] in [mode] (FR-15):
///
/// * HOME: the first leg's departure offset (home).
/// * DESTINATION: the final leg's arrival offset.
/// * AUTO: while in flight, linear interpolation between that leg's
///   departure and arrival offsets by flight progress ("Auto (In-Flight
///   Interpolated)", §9a); on the ground, the offset of where the traveller
///   currently is — origin before the first departure, the previous leg's
///   arrival airport during a layover, the final destination afterwards.
///
/// Labels only: block UTC instants are never altered by the mode.
int displayOffsetMin({
  required DisplayTzMode mode,
  required int utcMs,
  required List<LegSpan> legs,
}) {
  if (legs.isEmpty) {
    return 0;
  }
  return switch (mode) {
    DisplayTzMode.home => legs.first.depTzOffsetMin,
    DisplayTzMode.destination => legs.last.arrTzOffsetMin,
    DisplayTzMode.auto => _autoOffsetMin(utcMs, legs),
  };
}

int _autoOffsetMin(int utcMs, List<LegSpan> legs) {
  for (var i = 0; i < legs.length; i++) {
    final leg = legs[i];
    if (utcMs < leg.depUtcMs) {
      return i == 0 ? leg.depTzOffsetMin : legs[i - 1].arrTzOffsetMin;
    }
    if (utcMs <= leg.arrUtcMs) {
      final progress = (utcMs - leg.depUtcMs) / (leg.arrUtcMs - leg.depUtcMs);
      final offset = leg.depTzOffsetMin + (leg.arrTzOffsetMin - leg.depTzOffsetMin) * progress;
      return offset.round();
    }
  }
  return legs.last.arrTzOffsetMin;
}

/// Formats [utcMs] shifted by [offsetMin] as `YYYY-MM-DD HH:mm` (a label
/// projection of the instant; the instant itself is unchanged).
String formatDisplayTime(int utcMs, int offsetMin) {
  final shifted = DateTime.fromMillisecondsSinceEpoch(
    utcMs + offsetMin * Duration.millisecondsPerMinute,
    isUtc: true,
  );
  String two(int value) => value.toString().padLeft(2, '0');
  return '${shifted.year}-${two(shifted.month)}-${two(shifted.day)} '
      '${two(shifted.hour)}:${two(shifted.minute)}';
}

/// The instant [utcMs] as a wall-clock [DateTime] (UTC fields) in the
/// display zone: the per-instant offset (incl. AUTO interpolation) applied
/// to the instant shifted into a UTC-typed value, so its fields read as
/// local wall time in the displayed zone.
DateTime displayDateTime(int utcMs, DisplayTzMode mode, List<LegSpan> legs) {
  final offset = displayOffsetMin(mode: mode, utcMs: utcMs, legs: legs);
  return DateTime.fromMillisecondsSinceEpoch(
    utcMs + offset * Duration.millisecondsPerMinute,
    isUtc: true,
  );
}

/// `YYYY-MM-DD` day key for a projected [dateTime] (see [displayDateTime]).
String formatDisplayDateKey(DateTime dateTime) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${dateTime.year}-${two(dateTime.month)}-${two(dateTime.day)}';
}

/// `HH:mm` time-of-day for a projected [dateTime] (see [displayDateTime]).
String formatDisplayTimeOfDay(DateTime dateTime) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(dateTime.hour)}:${two(dateTime.minute)}';
}

/// Minutes since projected midnight for [dateTime], fractional (seconds and
/// milliseconds included so sub-minute edges position correctly).
double displayMinutesOfDay(DateTime dateTime) {
  return dateTime.hour * 60.0 +
      dateTime.minute +
      dateTime.second / 60 +
      dateTime.millisecond / Duration.millisecondsPerMinute;
}
