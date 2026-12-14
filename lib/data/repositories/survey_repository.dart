import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/repository_support.dart';

/// Input for [SurveyRepository.submit] (`post_trip_surveys`, §3.2 table 7,
/// FR-18). [usedMelatonin] is a bool here and stored as the schema's
/// INTEGER 0/1 flag.
class SurveyUpsert {
  const new({
    required this.planId,
    required this.jetLagSeverity,
    required this.selfAdherencePct,
    required this.usedMelatonin,
    this.notes,
  });

  final String planId;

  /// 1–5 Likert jet-lag severity (column CHECK mirrors this).
  final int jetLagSeverity;

  /// Self-reported plan adherence, 0–100 %.
  final int selfAdherencePct;
  final bool usedMelatonin;
  final String? notes;
}

/// Post-trip survey persistence (FR-18): insert + transactional
/// SURVEY/UPSERT sync-outbox enqueue, matching the other repositories.
class SurveyRepository {
  new(AppDatabase db, {NowUtcMsProvider? nowUtcMs, IdGenerator? newId})
    : _db = db,
      _outbox = OutboxWriter(db, nowUtcMs: nowUtcMs, newId: newId),
      _newId = newId ?? newUuidV7;

  final AppDatabase _db;
  final OutboxWriter _outbox;
  final IdGenerator _newId;

  /// Stores one survey response for [value], atomically with its
  /// SURVEY/UPSERT outbox row (drained by the Task 13 sync service).
  /// Throws [ArgumentError] for out-of-range severity/adherence before
  /// anything is written. Returns the stored row.
  Future<PostTripSurvey> submit(SurveyUpsert value) async {
    if (value.jetLagSeverity < 1 || value.jetLagSeverity > 5) {
      throw ArgumentError.value(value.jetLagSeverity, 'jetLagSeverity', 'must be 1–5');
    }
    if (value.selfAdherencePct < 0 || value.selfAdherencePct > 100) {
      throw ArgumentError.value(value.selfAdherencePct, 'selfAdherencePct', 'must be 0–100');
    }
    return await _db.transaction(() async {
      final now = _outbox.now();
      final id = _newId();
      await _db
          .into(_db.postTripSurveys)
          .insert(
            PostTripSurveysCompanion.insert(
              id: id,
              planId: value.planId,
              jetLagSeverity: value.jetLagSeverity,
              selfAdherencePct: value.selfAdherencePct,
              usedMelatonin: flagToInt(value.usedMelatonin),
              notes: Value(value.notes),
              submittedAtUtcMs: now,
            ),
          );
      // Invariant: the row was just inserted above in this transaction.
      final stored = await (_db.select(
        _db.postTripSurveys,
      )..where((row) => row.id.equals(id))).getSingle();
      await _outbox.enqueue(
        entityType: 'SURVEY',
        entityId: id,
        operation: 'UPSERT',
        payloadJson: jsonEncode(stored.toJson()),
      );
      return stored;
    });
  }

  /// Most recently submitted survey for [planId], or null when none exists.
  Future<PostTripSurvey?> latestForPlan(String planId) {
    return (_db.select(_db.postTripSurveys)
          ..where((row) => row.planId.equals(planId))
          ..orderBy([(row) => OrderingTerm.desc(row.submittedAtUtcMs)])
          ..limit(1))
        .getSingleOrNull();
  }

  /// Every submitted survey, oldest first (the telemetry batch source).
  Future<List<PostTripSurvey>> listAll() {
    return (_db.select(
      _db.postTripSurveys,
    )..orderBy([(row) => OrderingTerm.asc(row.submittedAtUtcMs)])).get();
  }
}
