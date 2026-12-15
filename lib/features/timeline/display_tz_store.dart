import 'package:jetlag_manager/features/timeline/display_tz.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persistence for the display-tz shared_preferences mirror
/// (`display_tz_mode_v1` + its write timestamp, fix round 1): the mirror
/// carries the chosen mode across a lagged/failed profile-row write.
/// Abstracted so tests can substitute a fake (incl. delayed reads/writes
/// for race coverage); production uses
/// [SharedPreferencesDisplayTzModeStore]. The profile row remains the
/// source of truth — see `TimelineScreen._applyPrefsTzMode`.
abstract interface class DisplayTzModeStore {
  /// The mirrored mode + when it was written (ms on the app clock), or
  /// null when no mirror exists.
  Future<({DisplayTzMode mode, int writtenAtMs})?> read();

  /// Persists [mode] as the mirror, stamped with [writtenAtMs].
  Future<void> write(DisplayTzMode mode, int writtenAtMs);
}

/// [SharedPreferences]-backed display-tz mirror. Fail-safe: where the
/// plugin is unavailable (desktop/tests) reads report null and writes are
/// dropped rather than throwing into the timeline.
final class SharedPreferencesDisplayTzModeStore implements DisplayTzModeStore {
  const new();

  /// The persisted mirror keys (v1 of the display-tz persistence fix).
  static const String modeKey = 'display_tz_mode_v1';
  static const String writtenAtKey = 'display_tz_mode_v1_at';

  @override
  Future<({DisplayTzMode mode, int writtenAtMs})?> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(modeKey);
      if (raw == null) {
        return null;
      }
      return (mode: DisplayTzMode.fromDbValue(raw), writtenAtMs: prefs.getInt(writtenAtKey) ?? 0);
    } on Object {
      return null;
    }
  }

  @override
  Future<void> write(DisplayTzMode mode, int writtenAtMs) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(modeKey, mode.dbValue);
      await prefs.setInt(writtenAtKey, writtenAtMs);
    } on Object {
      // Persistence unavailable (desktop/tests): the profile write is the
      // persistence path that matters there.
    }
  }
}
