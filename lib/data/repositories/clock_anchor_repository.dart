import 'package:drift/drift.dart';
import 'package:jetlag_manager/core/time/clock_skew_guard.dart';
// The drift row class for `clock_anchors` shares the name ClockAnchor with
// the guard value type; this repository only needs the database type for
// the table/companion and exposes the guard's ClockAnchor at its API.
import 'package:jetlag_manager/data/db/app_database.dart' hide ClockAnchor;

/// Persists the single `clock_anchors` row (id = 1, §3.2 table 9) that the
/// clock-skew service (NFR-05) reads and advances. Kept deliberately tiny:
/// one row, upsert on save, no sync-outbox traffic (guard state is local
/// device evidence, never synced server-side).
class ClockAnchorRepository {
  new(this._db);

  final AppDatabase _db;

  /// The stored anchor, or null before the first trusted reading.
  Future<ClockAnchor?> get() async {
    final row = await (_db.select(
      _db.clockAnchors,
    )..where((a) => a.id.equals(1))).getSingleOrNull();
    if (row == null) {
      return null;
    }
    return ClockAnchor(
      lastTrustedUtcMs: row.lastTrustedUtcMs,
      monotonicUptimeMs: row.monotonicUptimeMs,
      bootSessionId: row.bootSessionId,
    );
  }

  /// Stores [anchor] as the single clock_anchors row (insert-or-replace).
  /// The companion is built directly (not `.insert`) because the id column's
  /// custom CHECK constraint makes drift type it as a `Value<int>`.
  Future<void> save(ClockAnchor anchor) async {
    await _db
        .into(_db.clockAnchors)
        .insert(
          ClockAnchorsCompanion(
            id: const Value(1),
            lastTrustedUtcMs: Value(anchor.lastTrustedUtcMs),
            monotonicUptimeMs: Value(anchor.monotonicUptimeMs),
            bootSessionId: Value(anchor.bootSessionId),
          ),
          mode: InsertMode.insertOrReplace,
        );
  }
}
