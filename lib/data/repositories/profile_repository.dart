import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/repository_support.dart';

/// Input for [ProfileRepository.upsert], mirroring `user_profiles` (§3.2)
/// minus the server-managed `revision`/`updated_at_utc_ms`. Flag fields are
/// bools here and stored as the schema's INTEGER 0/1 values.
class ProfileUpsert {
  const new({
    required this.sleepStartMin,
    required this.sleepEndMin,
    required this.chronotype,
    required this.ageYears,
    required this.sex,
    this.id,
    this.caffeineMetabolism = 'NORMAL',
    this.defaultUseMelatonin = false,
    this.melatoninConsentUtc,
    this.defaultUseCaffeine = true,
    this.defaultUsePreTravel = true,
    this.defaultUseNaps = true,
    this.displayTzMode = 'AUTO',
    this.workSleepStartMin,
    this.workSleepEndMin,
    this.freeSleepStartMin,
    this.freeSleepEndMin,
    this.meqScore,
    this.bodyWeightKg = 70,
    this.habitualCaffeineMg = 0,
    this.bipolarHistory = false,
    this.retinalDisease = false,
    this.photosensitizingMeds = false,
    this.melatoninContraindicationsJson = '[]',
    this.lightPerception = true,
    this.caffeineSensitive = false,
    this.pregnantOrNursing = false,
  });

  /// Null adopts the existing singleton row's id when one exists (else a
  /// fresh UUIDv7 is generated on insert); set to update that exact row.
  final String? id;
  final int sleepStartMin;
  final int sleepEndMin;

  /// EXTREME_MORNING | MODERATE_MORNING | INTERMEDIATE | MODERATE_EVENING |
  /// EXTREME_EVENING (enforced by the column CHECK).
  final String chronotype;
  final int ageYears;
  final String sex;
  final String caffeineMetabolism;
  final bool defaultUseMelatonin;
  final int? melatoninConsentUtc;
  final bool defaultUseCaffeine;
  final bool defaultUsePreTravel;
  final bool defaultUseNaps;
  final String displayTzMode;
  final int? workSleepStartMin;
  final int? workSleepEndMin;
  final int? freeSleepStartMin;
  final int? freeSleepEndMin;
  final int? meqScore;
  final double bodyWeightKg;
  final double habitualCaffeineMg;
  final bool bipolarHistory;
  final bool retinalDisease;
  final bool photosensitizingMeds;
  final String melatoninContraindicationsJson;
  final bool lightPerception;
  final bool caffeineSensitive;
  final bool pregnantOrNursing;
}

/// CRUD + sync-outbox enqueue for the local user profile (FR-01/FR-02).
class ProfileRepository {
  new(AppDatabase db, {NowUtcMsProvider? nowUtcMs, IdGenerator? newId})
    : _db = db,
      _outbox = OutboxWriter(db, nowUtcMs: nowUtcMs, newId: newId),
      _newId = newId ?? newUuidV7;

  final AppDatabase _db;
  final OutboxWriter _outbox;
  final IdGenerator _newId;

  /// Inserts a new profile (revision 1) or replaces the row with
  /// [ProfileUpsert.id] (revision +1), atomically with its PROFILE/UPSERT
  /// sync-outbox row. Returns the stored row.
  ///
  /// Singleton defence-in-depth (C1): the profile is a local singleton
  /// (`getSingle` throws on a second row and bricks every caller), so a
  /// null [ProfileUpsert.id] saving while an existing row is present
  /// ADOPTS that row's id inside this transaction and updates it — it
  /// never mints a fresh UUID beside it. The onboarding loaded-gate is
  /// the primary guard; this keeps a missed preload harmless even if a
  /// caller races it.
  Future<UserProfile> upsert(ProfileUpsert value) {
    return _db.transaction(() async {
      final now = _outbox.now();
      final UserProfile? existing;
      final String id;
      if (value.id == null) {
        // `limit(1)` (not getSingle): adoption must also work on a
        // database that somehow already holds >1 rows.
        existing = await (_db.select(_db.userProfiles)..limit(1)).getSingleOrNull();
        id = existing?.id ?? _newId();
      } else {
        id = value.id!;
        existing = await get(id);
      }
      final revision = (existing?.revision ?? 0) + 1;
      final companion = UserProfilesCompanion.insert(
        id: id,
        sleepStartMin: value.sleepStartMin,
        sleepEndMin: value.sleepEndMin,
        chronotype: value.chronotype,
        ageYears: value.ageYears,
        sex: value.sex,
        caffeineMetabolism: Value(value.caffeineMetabolism),
        defaultUseMelatonin: Value(flagToInt(value.defaultUseMelatonin)),
        melatoninConsentUtc: Value(value.melatoninConsentUtc),
        defaultUseCaffeine: Value(flagToInt(value.defaultUseCaffeine)),
        defaultUsePreTravel: Value(flagToInt(value.defaultUsePreTravel)),
        defaultUseNaps: Value(flagToInt(value.defaultUseNaps)),
        displayTzMode: Value(value.displayTzMode),
        workSleepStartMin: Value(value.workSleepStartMin),
        workSleepEndMin: Value(value.workSleepEndMin),
        freeSleepStartMin: Value(value.freeSleepStartMin),
        freeSleepEndMin: Value(value.freeSleepEndMin),
        meqScore: Value(value.meqScore),
        bodyWeightKg: Value(value.bodyWeightKg),
        habitualCaffeineMg: Value(value.habitualCaffeineMg),
        bipolarHistory: Value(flagToInt(value.bipolarHistory)),
        retinalDisease: Value(flagToInt(value.retinalDisease)),
        photosensitizingMeds: Value(flagToInt(value.photosensitizingMeds)),
        melatoninContraindicationsJson: Value(value.melatoninContraindicationsJson),
        lightPerception: Value(flagToInt(value.lightPerception)),
        caffeineSensitive: Value(flagToInt(value.caffeineSensitive)),
        pregnantOrNursing: Value(flagToInt(value.pregnantOrNursing)),
        revision: Value(revision),
        updatedAtUtcMs: now,
      );
      if (existing == null) {
        await _db.into(_db.userProfiles).insert(companion);
      } else {
        await (_db.update(_db.userProfiles)..where((row) => row.id.equals(id))).write(companion);
      }
      // Invariant: the row was just inserted/updated above in this transaction.
      final stored = (await get(id))!;
      await _outbox.enqueue(
        entityType: 'PROFILE',
        entityId: id,
        operation: 'UPSERT',
        payloadJson: jsonEncode(stored.toJson()),
      );
      return stored;
    });
  }

  /// The profile with [id], or null when absent.
  Future<UserProfile?> get(String id) {
    return (_db.select(_db.userProfiles)..where((row) => row.id.equals(id))).getSingleOrNull();
  }

  /// The (single, local-first) profile row, or null before onboarding.
  Future<UserProfile?> getSingle() {
    return _db.select(_db.userProfiles).getSingleOrNull();
  }

  /// Reactive profile by id (null when absent).
  Stream<UserProfile?> watch(String id) {
    return (_db.select(_db.userProfiles)..where((row) => row.id.equals(id))).watchSingleOrNull();
  }
}
