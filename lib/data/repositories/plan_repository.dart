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
    this.eyewearMode,
    this.melatoninMode,
    this.napTier,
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
  final String? eyewearMode;
  final String? melatoninMode;
  final String? napTier;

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
    this.sleepInertiaW = 0,
    this.phaseSigmaH = 1.5,
    this.melatoninH1 = 0,
    this.melatoninH2 = 0,
    this.melatoninH3 = 0,
  });

  final int timestampUtcMs;
  final double oscX;
  final double oscXc;
  final double photoreceptorN;
  final double sleepPressureS;
  final double caffeinePlasmaC;
  final int predictedCbtminMs;
  final double sleepInertiaW;
  final double phaseSigmaH;
  final double melatoninH1;
  final double melatoninH2;
  final double melatoninH3;
}

/// One segment's slice of a whole-trip generation (Task 10 fix round 1):
/// the plan row plus its blocks/checkpoints, persisted together by
/// [PlanRepository.saveGeneration] in a single transaction.
class PlanSave {
  const new(this.value, {this.blocks = const [], this.checkpoints = const []});

  final PlanUpsert value;
  final List<BlockUpsert> blocks;
  final List<CheckpointUpsert> checkpoints;
}

/// Persists solver output atomically: plan + blocks + checkpoints in one
/// transaction, with the new plan marked current **for its segment** (§9a.3:
/// a trip carries one current plan per segment — OUTBOUND, STOPOVER and
/// HOMEBOUND coexist; §3.2, FR-02). Whole-trip generations go through
/// [PlanRepository.saveGeneration], which additionally retires stale-segment
/// currents and is atomic across segments.
class PlanRepository {
  new(AppDatabase db, {NowUtcMsProvider? nowUtcMs, IdGenerator? newId})
    : _db = db,
      _outbox = OutboxWriter(db, nowUtcMs: nowUtcMs, newId: newId),
      _newId = newId ?? newUuidV7;

  final AppDatabase _db;
  final OutboxWriter _outbox;
  final IdGenerator _newId;

  /// Saves [value] with its [blocks] and [checkpoints] as the trip's current
  /// plan **for its segment**: only a previously-current plan with the same
  /// `trip_id` **and** `segment_type` is demoted (`is_current = 0`) in the
  /// same transaction; other segments' current plans are untouched (§9a.3).
  /// A CHECK/FK failure anywhere rolls back the entire save. Returns the
  /// stored plan row.
  Future<CircadianPlan> savePlan(
    PlanUpsert value, {
    List<BlockUpsert> blocks = const [],
    List<CheckpointUpsert> checkpoints = const [],
  }) {
    return _db.transaction(() async {
      final now = _outbox.now();
      final id = value.id ?? _newId();
      await (_db.update(_db.circadianPlans)..where(
            (plan) =>
                plan.tripId.equals(value.tripId) &
                plan.segmentType.equals(value.segmentType) &
                plan.isCurrent.equals(1),
          ))
          .write(const CircadianPlansCompanion(isCurrent: Value(0)));
      await _insertPlanRow(value, id, now);
      await _insertBlocks(id, blocks);
      await _insertCheckpoints(id, checkpoints);
      return (await getPlan(id))!;
    });
  }

  /// Persists a whole-trip generation ([saves], one per segment) atomically:
  /// in ONE transaction it demotes every currently-current plan of [tripId]
  /// (same-segment successors *and* stale segments absent from the new set —
  /// e.g. a HOMEBOUND ghost after a round-trip → one-way edit), then inserts
  /// all new plan/block/checkpoint rows as current. A failure on any segment
  /// rolls the entire generation back: the previous currents stay fully
  /// intact and no partial generation is ever visible. All rows share one
  /// `generated_at_utc_ms`. Returns the stored rows in [saves] order.
  /// Throws [ArgumentError] for an empty set or a trip-stamp mismatch.
  Future<List<CircadianPlan>> saveGeneration(String tripId, List<PlanSave> saves) {
    if (saves.isEmpty) {
      throw ArgumentError.value(saves, 'saves', 'a generation needs at least one segment');
    }
    for (final save in saves) {
      if (save.value.tripId != tripId) {
        throw ArgumentError.value(
          save.value.tripId,
          'saves',
          'every segment must belong to trip $tripId',
        );
      }
    }
    return _db.transaction(() async {
      final now = _outbox.now();
      await (_db.update(_db.circadianPlans)
            ..where((plan) => plan.tripId.equals(tripId) & plan.isCurrent.equals(1)))
          .write(const CircadianPlansCompanion(isCurrent: Value(0)));
      final ids = <String>[];
      for (final save in saves) {
        final id = save.value.id ?? _newId();
        ids.add(id);
        await _insertPlanRow(save.value, id, now);
        await _insertBlocks(id, save.blocks);
        await _insertCheckpoints(id, save.checkpoints);
      }
      return [for (final id in ids) (await getPlan(id))!];
    });
  }

  Future<void> _insertPlanRow(PlanUpsert value, String id, int now) async {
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
  }

  /// The plan with [id], or null when absent.
  Future<CircadianPlan?> getPlan(String id) {
    return (_db.select(_db.circadianPlans)..where((plan) => plan.id.equals(id))).getSingleOrNull();
  }

  /// Trip owning [planId] (notification tap deep-link resolution), or
  /// null when the plan is absent or its trip is soft-deleted.
  Future<String?> getTripIdForPlan(String planId) async {
    final plan = await getPlan(planId);
    if (plan == null || !await _isTripActive(plan.tripId)) {
      return null;
    }
    return plan.tripId;
  }

  /// Trip owning block [blockId] (legacy bare-blockId tap payloads), or
  /// null when the block is absent or its trip is soft-deleted.
  Future<String?> getTripIdForBlock(String blockId) async {
    final block = await (_db.select(
      _db.actionBlocks,
    )..where((row) => row.id.equals(blockId))).getSingleOrNull();
    if (block == null) {
      return null;
    }
    return await getTripIdForPlan(block.planId);
  }

  /// All current plans of [tripId] — one per segment (§9a.3) — ordered
  /// OUTBOUND, STOPOVER, HOMEBOUND. Empty when the trip is unknown or
  /// soft-deleted (tombstoned trips must not surface live plans).
  Future<List<CircadianPlan>> getCurrentPlans(String tripId) async {
    if (!await _isTripActive(tripId)) {
      return const [];
    }
    final rows = await (_db.select(
      _db.circadianPlans,
    )..where((plan) => plan.tripId.equals(tripId) & plan.isCurrent.equals(1))).get();
    return _bySegmentOrder(rows);
  }

  /// One current plan of [tripId], or null.
  ///
  /// With [segmentType] (`OUTBOUND`/`STOPOVER`/`HOMEBOUND`) returns that
  /// segment's current plan — the segment-scoped lookup multi-segment
  /// callers should use. Without it, returns the first current plan in
  /// segment order (OUTBOUND → STOPOVER → HOMEBOUND): kept for single-
  /// segment callers; prefer [getCurrentPlans] when a trip may have
  /// several segments.
  Future<CircadianPlan?> getCurrentPlan(String tripId, {String? segmentType}) async {
    final currents = await getCurrentPlans(tripId);
    if (segmentType == null) {
      return currents.isEmpty ? null : currents.first;
    }
    for (final plan in currents) {
      if (plan.segmentType == segmentType) {
        return plan;
      }
    }
    return null;
  }

  /// Reactive all-segments current plans (see [getCurrentPlans]).
  Stream<List<CircadianPlan>> watchCurrentPlans(String tripId) {
    return _currentPlansQuery(tripId)
        .watch()
        .map((rows) => _bySegmentOrder(rows.map((row) => row.readTable(_db.circadianPlans))));
  }

  /// Reactive current plan for one segment, or — without [segmentType] —
  /// the first current plan in segment order (see [getCurrentPlan]).
  /// Null when absent or the trip is soft-deleted.
  Stream<CircadianPlan?> watchCurrentPlan(String tripId, {String? segmentType}) {
    return watchCurrentPlans(tripId).map((plans) {
      if (segmentType == null) {
        return plans.isEmpty ? null : plans.first;
      }
      for (final plan in plans) {
        if (plan.segmentType == segmentType) {
          return plan;
        }
      }
      return null;
    });
  }

  JoinedSelectStatement<HasResultSet, dynamic> _currentPlansQuery(String tripId) {
    return _db.select(_db.circadianPlans).join([
      innerJoin(_db.trips, _db.circadianPlans.tripId.equalsExp(_db.trips.id)),
    ])..where(
      _db.trips.deletedAtUtcMs.isNull() &
          _db.circadianPlans.tripId.equals(tripId) &
          _db.circadianPlans.isCurrent.equals(1),
    );
  }

  static int _segmentRank(String segmentType) => switch (segmentType) {
    'OUTBOUND' => 0,
    'STOPOVER' => 1,
    'HOMEBOUND' => 2,
    _ => 3,
  };

  List<CircadianPlan> _bySegmentOrder(Iterable<CircadianPlan> plans) {
    final sorted = plans.toList()
      ..sort((a, b) => _segmentRank(a.segmentType).compareTo(_segmentRank(b.segmentType)));
    return sorted;
  }

  /// Every current plan across all non-deleted trips, each with its blocks
  /// (the rolling notification scheduler's input, FR-17/NFR-04). Plans of
  /// soft-deleted trips are excluded, matching [getCurrentPlans].
  Future<List<({CircadianPlan plan, List<ActionBlock> blocks})>>
  getAllCurrentPlansWithBlocks() async {
    final rows = await (_db.select(_db.circadianPlans).join([
      innerJoin(_db.trips, _db.circadianPlans.tripId.equalsExp(_db.trips.id)),
    ])..where(_db.trips.deletedAtUtcMs.isNull() & _db.circadianPlans.isCurrent.equals(1))).get();
    final plans = [for (final row in rows) row.readTable(_db.circadianPlans)]
      ..sort((a, b) => a.horizonStartUtcMs.compareTo(b.horizonStartUtcMs));
    return [for (final plan in plans) (plan: plan, blocks: await getPlanBlocks(plan.id))];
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
  /// block does not exist. Throws [ArgumentError] when the block has not
  /// started yet (`start > now` on the repository clock) — adherence can
  /// only be logged for started blocks (defense in depth behind the UI
  /// gate); nothing is written in that case.
  Future<bool> updateAdherence(String blockId, String status) {
    return _db.transaction(() async {
      final block = await (_db.select(
        _db.actionBlocks,
      )..where((row) => row.id.equals(blockId))).getSingleOrNull();
      if (block == null) {
        return false;
      }
      final now = _outbox.now();
      if (block.startUtcMs > now) {
        throw ArgumentError.value(
          blockId,
          'blockId',
          'cannot log adherence before the block starts',
        );
      }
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
              eyewearMode: Value(block.eyewearMode),
              melatoninMode: Value(block.melatoninMode),
              napTier: Value(block.napTier),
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
              sleepInertiaW: Value(checkpoint.sleepInertiaW),
              phaseSigmaH: Value(checkpoint.phaseSigmaH),
              melatoninH1: Value(checkpoint.melatoninH1),
              melatoninH2: Value(checkpoint.melatoninH2),
              melatoninH3: Value(checkpoint.melatoninH3),
            ),
          );
    }
  }
}
