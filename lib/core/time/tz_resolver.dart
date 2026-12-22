import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart';

/// IANA tzdata release bundled with `timezone 0.10.1` (pubspec `^0.10.0`).
///
/// Stamped verbatim into every persisted flight leg (`tzdata_version`) so a
/// future tzdata update can re-resolve the stored wall-clock strings.
const String bundledTzdataVersion = '2025b';

bool _initialized = false;
List<String>? _sortedIanaTimezones;

/// Loads the bundled IANA database into the `timezone` package registry.
///
/// Idempotent and safe to call from every isolate (each isolate owns its
/// registry). [resolveWall] calls this lazily, so explicit initialization
/// from `main()` is optional. Only the package-bundled tables are ever used —
/// OS timezone tables are never consulted (determinism, NFR-07).
void initializeTzResolver() {
  if (_initialized) {
    return;
  }
  tz_data.initializeTimeZones();
  _initialized = true;
}

/// Every IANA timezone identifier in the bundled tzdata database, sorted
/// lexicographically (offline, deterministic, NFR-07).
List<String> availableIanaTimezones() {
  initializeTzResolver();
  return _sortedIanaTimezones ??= List.unmodifiable(
    timeZoneDatabase.locations.keys.toList()..sort(),
  );
}

/// Why a wall time could not be resolved at all.
enum WallTimeError {
  /// Input does not match `YYYY-MM-DDTHH:mm` exactly.
  malformedFormat,

  /// Month/day does not exist on the calendar (e.g. month 13, Feb 30).
  invalidDate,

  /// Hour/minute out of range (hour 24+, minute 60+).
  invalidTimeOfDay,

  /// No such IANA zone in the bundled database.
  unknownTimezone,

  /// Caller asked for a tzdata release other than the bundled one.
  tzdataVersionMismatch,
}

/// Outcome of resolving one local wall-clock time against the bundled IANA
/// database. Exactly one variant is returned per call; expected failures
/// (DST gaps, overlaps, malformed input) are values, never exceptions.
sealed class TzResolution {
  const new();
}

/// The wall time occurs exactly once.
final class Resolved extends TzResolution {
  const new({required this.utcMs, required this.offsetMin, required this.tzdataVersion});

  /// Authoritative UTC epoch milliseconds.
  final int utcMs;

  /// Zone offset east of UTC in minutes (e.g. 330 for Asia/Kolkata).
  final int offsetMin;

  /// Bundled tzdata release this resolution was computed against.
  final String tzdataVersion;
}

/// The wall time never occurs (spring-forward gap or skipped day).
final class NonexistentTime extends TzResolution {
  const new({required this.ianaTz, required this.wallIso});

  final String ianaTz;
  final String wallIso;
}

/// The wall time occurs more than once (fall-back overlap).
final class AmbiguousTime extends TzResolution {
  new({required this.ianaTz, required this.wallIso, required List<int> candidatesUtcMs})
    : candidatesUtcMs = List.unmodifiable(candidatesUtcMs),
      assert(candidatesUtcMs.length >= 2, 'ambiguous time needs at least two candidates');

  final String ianaTz;
  final String wallIso;

  /// Candidate UTC epoch milliseconds, sorted ascending.
  final List<int> candidatesUtcMs;
}

/// The input could not be interpreted at all; see [error].
final class InvalidTime extends TzResolution {
  const new({required this.error, required this.ianaTz, required this.wallIso});

  final WallTimeError error;
  final String ianaTz;
  final String wallIso;
}

final _wallPattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})$');

sealed class _ParsedWall {
  const new();
}

final class _WallOk extends _ParsedWall {
  const new({required this.timelineMs});

  /// Wall components read as if UTC, in epoch milliseconds.
  final int timelineMs;
}

final class _WallBad extends _ParsedWall {
  const new({required this.error});

  final WallTimeError error;
}

bool _isLeapYear(int year) => year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);

int _daysInMonth(int year, int month) {
  const lengths = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  if (month == 2 && _isLeapYear(year)) {
    return 29;
  }
  return lengths[month - 1];
}

/// Strictly parses `YYYY-MM-DDTHH:mm`. Anything else (space separator,
/// seconds, unpadded fields, impossible calendar dates) is a typed error,
/// never a rolled-over `DateTime` or a crash.
_ParsedWall _parseWall(String wallIso) {
  final match = _wallPattern.firstMatch(wallIso);
  if (match == null) {
    return const _WallBad(error: WallTimeError.malformedFormat);
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final hour = int.parse(match.group(4)!);
  final minute = int.parse(match.group(5)!);
  if (month < 1 || month > 12 || day < 1 || day > _daysInMonth(year, month)) {
    return const _WallBad(error: WallTimeError.invalidDate);
  }
  if (hour > 23 || minute > 59) {
    return const _WallBad(error: WallTimeError.invalidTimeOfDay);
  }
  return _WallOk(timelineMs: DateTime.utc(year, month, day, hour, minute).millisecondsSinceEpoch);
}

/// Wall-clock timeline milliseconds for [wallIso] (components read as UTC),
/// or null when [wallIso] is malformed. Useful for offset arithmetic on an
/// already-validated wall time.
int? parseWallTimelineMs(String wallIso) => switch (_parseWall(wallIso)) {
  _WallOk(:final timelineMs) => timelineMs,
  _WallBad() => null,
};

typedef _Candidate = ({int utcMs, int offsetMs});

/// Every UTC instant whose projection in [location] equals [timelineMs].
///
/// A candidate is valid iff projecting it back through the zone reproduces
/// the wall time exactly. Enumerating the zone's distinct historical offsets
/// handles DST gaps/overlaps, non-hour offsets (e.g. Pacific/Chatham
/// +12:45/+13:45) and historical offset changes uniformly: zero surviving
/// candidates means the wall time is in a gap, two or more means an overlap.
List<_Candidate> _candidates(Location location, int timelineMs) {
  final offsets = <int>{for (final zone in location.zones) zone.offset};
  final found = <_Candidate>[];
  for (final offsetMs in offsets) {
    final utcMs = timelineMs - offsetMs;
    if (location.translate(utcMs) == timelineMs) {
      found.add((utcMs: utcMs, offsetMs: offsetMs));
    }
  }
  found.sort((a, b) => a.utcMs.compareTo(b.utcMs));
  return found;
}

/// Resolves wall time [wallIso] (`YYYY-MM-DDTHH:mm`) in IANA zone [ianaTz]
/// against the bundled tzdata only.
///
/// [tzdataVersion], when supplied, must equal [bundledTzdataVersion]: the
/// package bundles exactly one dataset, so any other label is a typed
/// [WallTimeError.tzdataVersionMismatch] instead of a silent mis-stamp.
TzResolution resolveWall({required String ianaTz, required String wallIso, String? tzdataVersion}) {
  initializeTzResolver();
  final version = tzdataVersion ?? bundledTzdataVersion;
  if (version != bundledTzdataVersion) {
    return InvalidTime(
      error: WallTimeError.tzdataVersionMismatch,
      ianaTz: ianaTz,
      wallIso: wallIso,
    );
  }
  return switch (_parseWall(wallIso)) {
    _WallBad(:final error) => InvalidTime(error: error, ianaTz: ianaTz, wallIso: wallIso),
    _WallOk(:final timelineMs) => _resolveTimeline(
      ianaTz: ianaTz,
      wallIso: wallIso,
      timelineMs: timelineMs,
    ),
  };
}

TzResolution _resolveTimeline({
  required String ianaTz,
  required String wallIso,
  required int timelineMs,
}) {
  final Location location;
  try {
    location = getLocation(ianaTz);
  } on LocationNotFoundException {
    return InvalidTime(error: WallTimeError.unknownTimezone, ianaTz: ianaTz, wallIso: wallIso);
  }
  final candidates = _candidates(location, timelineMs);
  return switch (candidates.length) {
    0 => NonexistentTime(ianaTz: ianaTz, wallIso: wallIso),
    1 => Resolved(
      utcMs: candidates.single.utcMs,
      // Offsets are whole minutes for every zone since standard time
      // (pre-1900 local-mean-time offsets carry seconds and truncate here;
      // utcMs above remains exact regardless).
      offsetMin: candidates.single.offsetMs ~/ Duration.millisecondsPerMinute,
      tzdataVersion: bundledTzdataVersion,
    ),
    _ => AmbiguousTime(
      ianaTz: ianaTz,
      wallIso: wallIso,
      candidatesUtcMs: [for (final c in candidates) c.utcMs],
    ),
  };
}
