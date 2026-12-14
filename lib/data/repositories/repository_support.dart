import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:uuid/uuid.dart';

/// Injectable clock: epoch milliseconds (tests pin it, production reads the
/// wall clock via [systemNowUtcMs]).
typedef NowUtcMsProvider = int Function();

/// Injectable UUIDv7 generator (tests use deterministic ids).
typedef IdGenerator = String Function();

/// Production clock.
int systemNowUtcMs() => DateTime.now().millisecondsSinceEpoch;

/// Production id source: time-ordered UUIDv7 (spec §3.2 primary keys).
String newUuidV7() => const Uuid().v7();

/// Stores a §3.2 boolean flag as its INTEGER 0/1 column value.
int flagToInt(bool value) => value ? 1 : 0;

/// Writes `sync_outbox` rows (spec §3.2 table 10) for the Task 13 sync
/// service. Callers invoke this inside the same drift transaction as the
/// entity mutation, so a queued outbox row can never diverge from the
/// committed entity state. `retry_count` defaults to 0 in the schema and
/// `next_retry_utc_ms` starts at creation time (immediately eligible).
class OutboxWriter {
  new(this._db, {NowUtcMsProvider? nowUtcMs, IdGenerator? newId})
    : _nowUtcMs = nowUtcMs ?? systemNowUtcMs,
      _newId = newId ?? newUuidV7;

  final AppDatabase _db;
  final NowUtcMsProvider _nowUtcMs;
  final IdGenerator _newId;

  /// Current time from the injected clock (shared with callers' timestamps).
  int now() => _nowUtcMs();

  /// Enqueues one outbox row. [operation] is `UPSERT` or `DELETE`;
  /// [entityType] is `PROFILE`, `TRIP`, `ADHERENCE` or `SURVEY`.
  Future<void> enqueue({
    required String entityType,
    required String entityId,
    required String operation,
    required String payloadJson,
  }) async {
    final now = _nowUtcMs();
    await _db
        .into(_db.syncOutbox)
        .insert(
          SyncOutboxCompanion.insert(
            id: _newId(),
            entityType: entityType,
            entityId: entityId,
            operation: operation,
            payloadJson: payloadJson,
            createdAtUtcMs: now,
            nextRetryUtcMs: now,
          ),
        );
  }
}
