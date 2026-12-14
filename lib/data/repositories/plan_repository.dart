import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/repository_support.dart';

/// Input for persisting one generated plan (`circadian_plans`, §3.2), minus
/// `generated_at_utc_ms` (stamped from the repository clock) and `is_current`
/// (managed by [PlanRepository.savePlan]).
class PlanUpsert {
  const new({
    required this.tripId,
    required this.segmentType,
    required this.strategy,
    required this.engineVersion,
    required this.profileSnapshotJson,
    required this.horizonStartUtcMs,
    required this.horizonEndUtcMs,
    this.id,
    this.settingsLocked = false,
  });

  /// Null generates a UUIDv7.
  final String? id;
  final String tripId;

  /// OUTBOUND | STOPOVER | HOMEBOUND (column CHECK).
  final String segmentType;

  /// SHIFT_ADVANCE | SHIFT_DELAY | QUICK_TURNAROUND_ANCHOR (column CHECK).
  final String strategy;
  final String engineVersion;
  final bool settingsLocked;
  final String profileSnapshotJson;
  final int horizonStartUtcMs;
  final int horizonEndUtcMs;
}

/// One intervention block to persist (`action_blocks`, §3.2). Interval
/// actions carry `endUtcMs > startUtcMs`; point-in-time markers
/// (MELATONIN, CAFFEINE_CUTOFF) use equal start/end.
class BlockUpsert {
  const new({
    required this.startUtcMs,
    required this.endUtcMs,
    required this.actionType,
    required this.contextEnv,
    required this.guidanceCode,
    this.id,
    this.priority = 1,
    this.targetLuxMin,
    this.targetLuxMax,
    this.doseMgMin,
    this.doseMgMax,
    this.adherenceStatus,
    this.adherenceLoggedMs,
  });

  /// Null generates a UUIDv7.
  final String? id;
  final int startUtcMs;
  final int endUtcMs;

  /// SEEK_LIGHT | AVOID_LIGHT | SLEEP | NAP | MELATONIN | CAFFEINE_OK |
  /// CAFFEINE_CUTOFF | NEUTRAL (column CHECK).
  final String actionType;

  /// 1 = primary photic/sleep layer, 2 = melatonin/caffeine overlay.
  final int priority;
  final int? targetLuxMin;
  final int? targetLuxMax;
  final double? doseMgMin;
  final double? doseMgMax;

  /// GROUND_DAY | GROUND_NIGHT | AIRPORT_TRANSIT | IN_FLIGHT |
  /// TAKEOFF_LANDING (column CHECK).
  final String contextEnv;
  final String guidanceCode;
  final String? adherenceStatus;
  final int? adherenceLoggedMs;
}

/// One hourly physiological checkpoint (`circadian_state_checkpoints`, §3.2).
class CheckpointUpsert {
  const new({
    required this.timestampUtcMs,
    required this.oscX,
    required this.oscXc,
    required this.photoreceptorN,
    required this.sleepPressureS,
    required this.caffeinePlasmaC,
    required this.predictedCbtminMs,
  });

  final int timestampUtcMs;
  final double oscX;
  final double oscXc;
  final double photoreceptorN;
  final double sleepPressureS;
  final double caffeinePlasmaC;
  final int predictedCbtminMs;
}

/// Persists solver output atomically: plan + blocks + checkpoints in one
/// transaction, with the new plan marked current (§3.2, FR-02).
class PlanRepository {
  new(AppDatabase db, {NowUtcMsProvider? nowUtcMs, IdGenerator? newId})
    : _db = db,
      _outbox = OutboxWriter(db, nowUtcMs: nowUtcMs, newId: newId),
      _newId = newId ?? newUuidV7;

  final AppDatabase _db;
  final OutboxWriter _outbox;
  final IdGenerator _newId;

  /// Saves [value] with its [blocks] and [checkpoints] as the trip's current
  /// plan: any previously-current plan for the trip is demoted
  /// (`is_current = 0`) in the same transaction. A CHECK/FK failure anywhere
  /// rolls back the entire save. Returns the stored plan row.
  Future<CircadianPlan> savePlan(
    PlanUpsert value, {
    List<BlockUpsert> blocks = const [],
    List<CheckpointUpsert> checkpoints = const [],
  }) {
    return _db.transaction(() async {
      final now = _outbox.now();
      final id = value.id ?? _newId();
      await (_db.update(_db.circadianPlans)
            ..where((plan) => plan.tripId.equals(value.tripId) & plan.isCurrent.equals(1)))
          .write(const CircadianPlansCompanion(isCurrent: Value(0)));
      await _db
          .into(_db.circadianPlans)
          .insert(
            CircadianPlansCompanion.insert(
              id: id,
              tripId: value.tripId,
              segmentType: value.segmentType,
              strategy: value.strategy,
              engineVersion: value.engineVersion,
              settingsLocked: Value(flagToInt(value.settingsLocked)),
              profileSnapshotJson: value.profileSnapshotJson,
              horizonStartUtcMs: value.horizonStartUtcMs,
              horizonEndUtcMs: value.horizonEndUtcMs,
              generatedAtUtcMs: now,
              isCurrent: const Value(1),
            ),
          );
      await _insertBlocks(id, blocks);
      await _insertCheckpoints(id, checkpoints);
      return (await getPlan(id))!;
    });
  }

  /// The plan with [id], or null when absent.
  Future<CircadianPlan?> getPlan(String id) {
    return (_db.select(_db.circadianPlans)..where((plan) => plan.id.equals(id))).getSingleOrNull();
  }

  /// The trip's current plan, or null. Plans of soft-deleted trips are
  /// hidden (tombstoned trips must not surface a live plan).
  Future<CircadianPlan?> getCurrentPlan(String tripId) async {
    final plan = await (_db.select(
      _db.circadianPlans,
    )..where((plan) => plan.tripId.equals(tripId) & plan.isCurrent.equals(1))).getSingleOrNull();
    if (plan == null || !await _isTripActive(tripId)) {
      return null;
    }
    return plan;
  }

  /// Reactive current plan (null when absent or trip soft-deleted).
  Stream<CircadianPlan?> watchCurrentPlan(String tripId) {
    final query =
        _db.select(_db.circadianPlans).join([
          innerJoin(_db.trips, _db.circadianPlans.tripId.equalsExp(_db.trips.id)),
        ])..where(
          _db.trips.deletedAtUtcMs.isNull() &
              _db.circadianPlans.tripId.equals(tripId) &
              _db.circadianPlans.isCurrent.equals(1),
        );
    return query.watch().map(
      (rows) => rows.isEmpty ? null : rows.first.readTable(_db.circadianPlans),
    );
  }

  /// Blocks of [planId], ordered by start time.
  Future<List<ActionBlock>> getPlanBlocks(String planId) {
    return (_db.select(_db.actionBlocks)
          ..where((block) => block.planId.equals(planId))
          ..orderBy([(block) => OrderingTerm.asc(block.startUtcMs)]))
        .get();
  }

  /// Checkpoints of [planId], ordered by timestamp.
  Future<List<CircadianStateCheckpoint>> getPlanCheckpoints(String planId) {
    return (_db.select(_db.circadianStateCheckpoints)
          ..where((row) => row.planId.equals(planId))
          ..orderBy([(row) => OrderingTerm.asc(row.timestampUtcMs)]))
        .get();
  }

  /// Records adherence for a block (FR-18): sets `adherence_status` and
  /// `adherence_logged_ms`, and enqueues an ADHERENCE/UPSERT outbox row in
  /// the same transaction. Returns false (and enqueues nothing) when the
  /// block does not exist.
  Future<bool> updateAdherence(String blockId, String status) {
    return _db.transaction(() async {
      final block = await (_db.select(
        _db.actionBlocks,
      )..where((row) => row.id.equals(blockId))).getSingleOrNull();
      if (block == null) {
        return false;
      }
      final now = _outbox.now();
      await (_db.update(_db.actionBlocks)..where((row) => row.id.equals(blockId))).write(
        ActionBlocksCompanion(adherenceStatus: Value(status), adherenceLoggedMs: Value(now)),
      );
      await _outbox.enqueue(
        entityType: 'ADHERENCE',
        entityId: blockId,
        operation: 'UPSERT',
        payloadJson: jsonEncode({
          'block_id': blockId,
          'plan_id': block.planId,
          'adherence_status': status,
          'adherence_logged_ms': now,
        }),
      );
      return true;
    });
  }

  Future<bool> _isTripActive(String tripId) async {
    final trip = await (_db.select(
      _db.trips,
    )..where((row) => row.id.equals(tripId))).getSingleOrNull();
    return trip != null && trip.deletedAtUtcMs == null;
  }

  Future<void> _insertBlocks(String planId, List<BlockUpsert> blocks) async {
    for (final block in blocks) {
      await _db
          .into(_db.actionBlocks)
          .insert(
            ActionBlocksCompanion.insert(
              id: block.id ?? _newId(),
              planId: planId,
              startUtcMs: block.startUtcMs,
              endUtcMs: block.endUtcMs,
              actionType: block.actionType,
              priority: Value(block.priority),
              targetLuxMin: Value(block.targetLuxMin),
              targetLuxMax: Value(block.targetLuxMax),
              doseMgMin: Value(block.doseMgMin),
              doseMgMax: Value(block.doseMgMax),
              contextEnv: block.contextEnv,
              guidanceCode: block.guidanceCode,
              adherenceStatus: Value(block.adherenceStatus),
              adherenceLoggedMs: Value(block.adherenceLoggedMs),
            ),
          );
    }
  }

  Future<void> _insertCheckpoints(String planId, List<CheckpointUpsert> checkpoints) async {
    for (final checkpoint in checkpoints) {
      await _db
          .into(_db.circadianStateCheckpoints)
          .insert(
            CircadianStateCheckpointsCompanion.insert(
              planId: planId,
              timestampUtcMs: checkpoint.timestampUtcMs,
              oscX: checkpoint.oscX,
              oscXc: checkpoint.oscXc,
              photoreceptorN: checkpoint.photoreceptorN,
              sleepPressureS: checkpoint.sleepPressureS,
              caffeinePlasmaC: checkpoint.caffeinePlasmaC,
              predictedCbtminMs: checkpoint.predictedCbtminMs,
            ),
          );
    }
  }
}
