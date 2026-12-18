// Drift's documented .check() DSL references each column getter inside
// its own declaration; the generator rewrites these, so the analyzer's
// recursive_getters lint is a false positive here.
// ignore_for_file: recursive_getters

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import 'package:jetlag_manager/data/db/db_key_provider.dart';

part 'app_database.g.dart';

/// User & application database (`user_app.sqlite`), spec §3.2 verbatim:
/// UUIDv7 text primary keys, WAL journal, foreign keys ON, CHECK constraints,
/// FK `ON DELETE CASCADE` from trips → legs/plans and plans → blocks/
/// checkpoints/surveys/notifications, and the named indexes below.
///
/// iOS file protection (NFR-06): after obtaining the database file (via
/// `path_provider`), call `applyIosFileProtection` from `db_key_provider.dart`
/// so the file carries `NSFileProtectionCompleteUntilFirstUserAuthentication`.
/// Android encryption keys arrive through the same `DbKeyProvider` seam.

// coverage:ignore-start
// Declarative Drift schema below: the generator rewrites these getters into
// the generated table classes, so these lines never execute at runtime and
// are excluded from coverage (the executable AppDatabase logic further down
// stays counted and tested).
/// §3.2 table 1: the single local user profile and intervention defaults.
class UserProfiles extends Table {
  TextColumn get id => text()();

  IntColumn get sleepStartMin => integer().check(sleepStartMin.isBetweenValues(0, 1439))();

  IntColumn get sleepEndMin => integer().check(sleepEndMin.isBetweenValues(0, 1439))();

  TextColumn get chronotype => text().check(
    chronotype.isIn(const [
      'EXTREME_MORNING',
      'MODERATE_MORNING',
      'INTERMEDIATE',
      'MODERATE_EVENING',
      'EXTREME_EVENING',
    ]),
  )();

  IntColumn get ageYears => integer().check(ageYears.isBetweenValues(18, 100))();

  TextColumn get sex => text().check(sex.isIn(const ['FEMALE', 'MALE', 'OTHER_UNSPECIFIED']))();

  TextColumn get caffeineMetabolism => text()
      .withDefault(const Constant('NORMAL'))
      .check(
        caffeineMetabolism.isIn(const ['FAST', 'NORMAL', 'SLOW', 'CYP1A2_INHIBITED', 'PREGNANCY']),
      )();

  IntColumn get workSleepStartMin => integer().nullable()();

  IntColumn get workSleepEndMin => integer().nullable()();

  IntColumn get freeSleepStartMin => integer().nullable()();

  IntColumn get freeSleepEndMin => integer().nullable()();

  IntColumn get meqScore => integer().nullable()();

  RealColumn get bodyWeightKg => real().withDefault(const Constant(70))();

  RealColumn get habitualCaffeineMg => real().withDefault(const Constant(0))();

  IntColumn get bipolarHistory =>
      integer().withDefault(const Constant(0)).check(bipolarHistory.isIn(const [0, 1]))();

  IntColumn get retinalDisease =>
      integer().withDefault(const Constant(0)).check(retinalDisease.isIn(const [0, 1]))();

  IntColumn get photosensitizingMeds =>
      integer().withDefault(const Constant(0)).check(photosensitizingMeds.isIn(const [0, 1]))();

  TextColumn get melatoninContraindicationsJson => text().withDefault(const Constant('[]'))();

  IntColumn get lightPerception =>
      integer().withDefault(const Constant(1)).check(lightPerception.isIn(const [0, 1]))();

  IntColumn get caffeineSensitive =>
      integer().withDefault(const Constant(0)).check(caffeineSensitive.isIn(const [0, 1]))();

  /// Explicit pregnancy/lactation safety flag (independent of caffeine
  /// metabolism phenotype): suppresses melatonin and caps caffeine at 200 mg.
  IntColumn get pregnantOrNursing =>
      integer().withDefault(const Constant(0)).check(pregnantOrNursing.isIn(const [0, 1]))();

  IntColumn get defaultUseMelatonin =>
      integer().withDefault(const Constant(0)).check(defaultUseMelatonin.isIn(const [0, 1]))();

  /// Epoch ms when melatonin contraindications were acknowledged; NULL until then.
  IntColumn get melatoninConsentUtc => integer().nullable()();

  IntColumn get defaultUseCaffeine =>
      integer().withDefault(const Constant(1)).check(defaultUseCaffeine.isIn(const [0, 1]))();

  IntColumn get defaultUsePreTravel =>
      integer().withDefault(const Constant(1)).check(defaultUsePreTravel.isIn(const [0, 1]))();

  IntColumn get defaultUseNaps =>
      integer().withDefault(const Constant(1)).check(defaultUseNaps.isIn(const [0, 1]))();

  TextColumn get displayTzMode => text()
      .withDefault(const Constant('AUTO'))
      .check(displayTzMode.isIn(const ['HOME', 'DESTINATION', 'AUTO']))();

  IntColumn get revision => integer().withDefault(const Constant(1))();

  IntColumn get updatedAtUtcMs => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// §3.2 table 2: trips (soft-delete tombstone column for sync).
class Trips extends Table {
  TextColumn get id => text()();

  TextColumn get profileId => text().references(UserProfiles, #id)();

  TextColumn get title => text()();

  TextColumn get status =>
      text().check(status.isIn(const ['DRAFT', 'UPCOMING', 'ACTIVE', 'COMPLETED', 'ARCHIVED']))();

  TextColumn get homeIanaTz => text()();

  IntColumn get revision => integer().withDefault(const Constant(1))();

  IntColumn get createdAtUtcMs => integer()();

  IntColumn get updatedAtUtcMs => integer()();

  IntColumn get deletedAtUtcMs => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// §3.2 table 3: flight legs, dual wall-clock + resolved-UTC storage (FR-03/04).
@TableIndex(name: 'idx_legs_trip_order', columns: {#tripId, #legOrder})
class FlightLegs extends Table {
  TextColumn get id => text()();

  TextColumn get tripId => text().references(Trips, #id, onDelete: KeyAction.cascade)();

  IntColumn get legOrder => integer()();

  TextColumn get carrierIata => text().nullable()();

  TextColumn get flightNumber => text().nullable()();

  TextColumn get originIata =>
      text().customConstraint('NOT NULL CHECK (length(origin_iata) = 3)')();

  TextColumn get destIata => text().customConstraint('NOT NULL CHECK (length(dest_iata) = 3)')();

  /// Authoritative wall-clock strings (`YYYY-MM-DDTHH:mm`, no offset).
  TextColumn get depLocalWall => text()();

  TextColumn get arrLocalWall => text()();

  IntColumn get depUtcMs => integer()();

  IntColumn get arrUtcMs => integer()();

  IntColumn get depTzOffsetMin => integer()();

  IntColumn get arrTzOffsetMin => integer()();

  TextColumn get tzdataVersion => text()();

  TextColumn get status => text()
      .withDefault(const Constant('SCHEDULED'))
      .check(status.isIn(const ['SCHEDULED', 'DELAYED', 'CANCELED']))();

  IntColumn get updatedAtUtcMs => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => ['CHECK (arr_utc_ms > dep_utc_ms)'];
}

/// §3.2 table 4: generated circadian plans (one current plan per trip).
@TableIndex(name: 'idx_plans_trip_current', columns: {#tripId, #isCurrent})
class CircadianPlans extends Table {
  TextColumn get id => text()();

  TextColumn get tripId => text().references(Trips, #id, onDelete: KeyAction.cascade)();

  TextColumn get segmentType =>
      text().check(segmentType.isIn(const ['OUTBOUND', 'STOPOVER', 'HOMEBOUND']))();

  TextColumn get strategy => text().check(
    strategy.isIn(const ['SHIFT_ADVANCE', 'SHIFT_DELAY', 'QUICK_TURNAROUND_ANCHOR']),
  )();

  TextColumn get engineVersion => text()();

  IntColumn get settingsLocked =>
      integer().withDefault(const Constant(0)).check(settingsLocked.isIn(const [0, 1]))();

  /// Immutable JSON snapshot of profile + toggles at generation time (FR-02).
  TextColumn get profileSnapshotJson => text()();

  IntColumn get horizonStartUtcMs => integer()();

  IntColumn get horizonEndUtcMs => integer()();

  IntColumn get generatedAtUtcMs => integer()();

  IntColumn get isCurrent =>
      integer().withDefault(const Constant(1)).check(isCurrent.isIn(const [0, 1]))();

  @override
  Set<Column> get primaryKey => {id};
}

/// §3.2 table 5: intervention blocks. Interval actions have
/// `end_utc_ms > start_utc_ms`; point-in-time markers (MELATONIN,
/// CAFFEINE_CUTOFF) have `end_utc_ms == start_utc_ms`.
@TableIndex(name: 'idx_blocks_plan_time', columns: {#planId, #startUtcMs, #endUtcMs})
class ActionBlocks extends Table {
  TextColumn get id => text()();

  TextColumn get planId => text().references(CircadianPlans, #id, onDelete: KeyAction.cascade)();

  IntColumn get startUtcMs => integer()();

  IntColumn get endUtcMs => integer()();

  TextColumn get actionType => text().check(
    actionType.isIn(const [
      'SEEK_LIGHT',
      'AVOID_LIGHT',
      'SLEEP',
      'NAP',
      'MELATONIN',
      'CAFFEINE_OK',
      'CAFFEINE_CUTOFF',
      'PEAK_FATIGUE',
      'NEUTRAL',
    ]),
  )();

  /// 1 = primary photic/sleep layer, 2 = melatonin/caffeine overlay.
  IntColumn get priority => integer().withDefault(const Constant(1))();

  IntColumn get targetLuxMin => integer().nullable()();

  IntColumn get targetLuxMax => integer().nullable()();

  RealColumn get doseMgMin => real().nullable()();

  RealColumn get doseMgMax => real().nullable()();

  /// Clinical metadata emitted by the v1 solver (lens safety, melatonin dosing
  /// mode, nap tier), persisted so the UI can render the exact prescription.
  TextColumn get eyewearMode => text().nullable().check(
    eyewearMode.isIn(const ['NONE', 'CAT3_DRIVING', 'AMBER_INDOOR_530NM', 'BLACKOUT_MASK']),
  )();

  TextColumn get melatoninMode => text().nullable().check(
    melatoninMode.isIn(const ['CHRONOBIOTIC', 'COMBINED', 'SOPORIFIC']),
  )();

  TextColumn get napTier =>
      text().nullable().check(napTier.isIn(const ['POWER_15_MIN', 'RECOVERY_75_MIN']))();

  TextColumn get contextEnv => text().check(
    contextEnv.isIn(const [
      'GROUND_DAY',
      'GROUND_NIGHT',
      'AIRPORT_TRANSIT',
      'IN_FLIGHT',
      'TAKEOFF_LANDING',
    ]),
  )();

  /// Maps to a localized UI guidance card (assets/copy/guidance_cards_en.json).
  TextColumn get guidanceCode => text()();

  TextColumn get adherenceStatus =>
      text().nullable().check(adherenceStatus.isIn(const ['FOLLOWED', 'PARTIAL', 'SKIPPED']))();

  IntColumn get adherenceLoggedMs => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => ['CHECK (end_utc_ms >= start_utc_ms)'];
}

/// §3.2 table 6: hourly physiological checkpoints for mid-trip replans.
class CircadianStateCheckpoints extends Table {
  TextColumn get planId => text().references(CircadianPlans, #id, onDelete: KeyAction.cascade)();

  IntColumn get timestampUtcMs => integer()();

  RealColumn get oscX => real()();

  RealColumn get oscXc => real()();

  RealColumn get photoreceptorN => real()();

  RealColumn get sleepPressureS => real()();

  RealColumn get caffeinePlasmaC => real()();

  IntColumn get predictedCbtminMs => integer()();

  RealColumn get sleepInertiaW => real().withDefault(const Constant(0))();

  RealColumn get phaseSigmaH => real().withDefault(const Constant(1.5))();

  RealColumn get melatoninH1 => real().withDefault(const Constant(0))();

  RealColumn get melatoninH2 => real().withDefault(const Constant(0))();

  RealColumn get melatoninH3 => real().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {planId, timestampUtcMs};
}

/// §3.2 table 7: post-trip jet-lag survey (FR-18).
class PostTripSurveys extends Table {
  TextColumn get id => text()();

  TextColumn get planId => text().references(CircadianPlans, #id, onDelete: KeyAction.cascade)();

  IntColumn get jetLagSeverity => integer().check(jetLagSeverity.isBetweenValues(1, 5))();

  IntColumn get selfAdherencePct => integer().check(selfAdherencePct.isBetweenValues(0, 100))();

  IntColumn get usedMelatonin => integer().check(usedMelatonin.isIn(const [0, 1]))();

  TextColumn get notes => text().nullable()();

  IntColumn get submittedAtUtcMs => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// §3.2 table 8: local notification ledger (FR-17 / NFR-04).
@TableIndex(name: 'idx_notif_trigger', columns: {#status, #triggerUtcMs})
class ScheduledNotifications extends Table {
  /// 32-bit int required by Android/iOS notification APIs.
  IntColumn get osNotifId => integer()();

  TextColumn get planId => text().references(CircadianPlans, #id, onDelete: KeyAction.cascade)();

  /// NULL for the rolling-scheduler sentinel.
  TextColumn get blockId =>
      text().nullable().references(ActionBlocks, #id, onDelete: KeyAction.cascade)();

  TextColumn get notifKind =>
      text().check(notifKind.isIn(const ['PRE_ALERT', 'START', 'SENTINEL', 'WAKE']))();

  IntColumn get triggerUtcMs => integer()();

  TextColumn get status => text().check(status.isIn(const ['PENDING', 'FIRED', 'CANCELED']))();

  @override
  Set<Column> get primaryKey => {osNotifId};
}

/// §3.2 table 9: monotonic clock anchor guarding wall-clock tampering (NFR-05).
class ClockAnchors extends Table {
  IntColumn get id => integer().customConstraint('NOT NULL CHECK (id = 1)')();

  IntColumn get lastTrustedUtcMs => integer()();

  IntColumn get monotonicUptimeMs => integer()();

  /// Detects reboots where the monotonic counter resets.
  TextColumn get bootSessionId => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// §3.2 table 10: offline sync outbox (entity_type PROFILE | TRIP |
/// ADHERENCE | SURVEY), drained by the Task 13 sync service.
class SyncOutbox extends Table {
  /// UUIDv7, also used as the sync Idempotency-Key.
  TextColumn get id => text()();

  TextColumn get entityType => text()();

  TextColumn get entityId => text()();

  TextColumn get operation => text().check(operation.isIn(const ['UPSERT', 'DELETE']))();

  TextColumn get payloadJson => text()();

  IntColumn get createdAtUtcMs => integer()();

  IntColumn get retryCount => integer().withDefault(const Constant(0))();

  IntColumn get nextRetryUtcMs => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

// coverage:ignore-end
/// Production mobile-platform detection for the NFR-06 foreground key
/// probe: true on Android/iOS, false on desktop/test hosts (where the
/// plaintext [NoDbKeyProvider] seam is documented and intentional).
/// Injectable via `AppDatabase.open(isMobilePlatform:)` and
/// `openDatabases(isMobilePlatform:)` so tests can simulate a mobile
/// platform on a desktop host.
bool defaultIsMobilePlatform() => Platform.isAndroid || Platform.isIOS;

/// Runtime SQLCipher guard (I1): [cipherVersion] is the raw
/// `PRAGMA cipher_version` result at open setup. A non-empty string
/// proves the linked library really is SQLCipher; anything else (no
/// row, empty, non-string) means `PRAGMA key` would be a silent no-op
/// on plain SQLite while claiming NFR-06 encryption — fail loud.
void assertSqlCipherVersion(Object? cipherVersion) {
  if (cipherVersion is String && cipherVersion.isNotEmpty) {
    return;
  }
  throw StateError(
    'SQLCipher cipher_version is empty at database open: the linked SQLite '
    'library is not the SQLCipher build (or PRAGMA key was ignored), so '
    'opening would silently store plaintext. Check the '
    'hooks.user_defines.sqlite3.source: sqlcipher wiring.',
  );
}

@DriftDatabase(
  tables: [
    UserProfiles,
    Trips,
    FlightLegs,
    CircadianPlans,
    ActionBlocks,
    CircadianStateCheckpoints,
    PostTripSurveys,
    ScheduledNotifications,
    ClockAnchors,
    SyncOutbox,
  ],
)
class AppDatabase extends _$AppDatabase {
  new(super.e);

  /// In-memory database with the same pragmas as [AppDatabase.forFile].
  ///
  /// Always open through this factory (or [AppDatabase.forFile]) rather than
  /// a bare `NativeDatabase.memory()`: `PRAGMA foreign_keys` is a no-op
  /// inside a transaction, and drift runs its migration/`beforeOpen` inside
  /// one — so the pragma must be applied in the executor `setup` callback,
  /// before any transaction starts, or FK enforcement silently stays OFF.
  factory memory() {
    return AppDatabase(
      NativeDatabase.memory(
        setup: (db) {
          db
            ..execute('PRAGMA journal_mode = WAL')
            ..execute('PRAGMA foreign_keys = ON');
        },
      ),
    );
  }

  /// Opens the on-disk user DB at [file] with WAL + foreign keys enabled.
  ///
  /// [encryptionKey] comes from a [DbKeyProvider]; it is applied via
  /// `PRAGMA key` only when [sqlCipher] asserts the linked native library is
  /// the SQLCipher build. A key without that assertion is an [ArgumentError]
  /// — on plain SQLite `PRAGMA key` is a silent no-op, and silently storing
  /// plaintext while claiming encryption would defeat NFR-06. When a key
  /// IS applied, the setup callback asserts `PRAGMA cipher_version` is
  /// non-empty ([assertSqlCipherVersion]) so a plain-library fallback
  /// fails loud at open instead of storing plaintext.
  factory forFile(File file, {String? encryptionKey, bool sqlCipher = false}) {
    if (encryptionKey != null && !sqlCipher) {
      throw ArgumentError(
        'encryptionKey requires the SQLCipher native build '
        '(hooks.user_defines.sqlite3.source: sqlcipher); the linked plain '
        'SQLite library would silently ignore PRAGMA key.',
      );
    }
    return AppDatabase(
      NativeDatabase(
        file,
        setup: (db) {
          if (encryptionKey != null) {
            db.execute("PRAGMA key = '${encryptionKey.replaceAll("'", "''")}'");
            // I1 runtime guard: prove the linked library is SQLCipher
            // (cipher_version non-empty) the moment a key is applied, so
            // a plain-SQLite fallback can never silently store plaintext.
            final rows = db.select('PRAGMA cipher_version');
            final Object? cipherVersion = rows.isEmpty ? null : rows.first.columnAt(0);
            assertSqlCipherVersion(cipherVersion);
          }
          db
            ..execute('PRAGMA journal_mode = WAL')
            ..execute('PRAGMA foreign_keys = ON');
        },
      ),
    );
  }

  /// Resolves the key through [keyProvider] (default: no key) and opens the
  /// database at [file]; see [AppDatabase.forFile].
  ///
  /// Mobile key probe (I1): when [sqlCipher] is asserted and this is a
  /// mobile platform ([isMobilePlatform], default
  /// [defaultIsMobilePlatform]), a null/empty key — e.g. the native
  /// db_key channel is missing and the platform provider fell back to
  /// null — throws [StateError] BEFORE anything writable is opened,
  /// instead of silently creating a plaintext file beside the encrypted
  /// one. Desktop/test hosts keep the documented plaintext seam.
  static Future<AppDatabase> open(
    File file, {
    DbKeyProvider? keyProvider,
    bool sqlCipher = false,
    bool? isMobilePlatform,
  }) async {
    final key = await keyProvider?.databaseKey();
    final mobile = isMobilePlatform ?? defaultIsMobilePlatform();
    if (sqlCipher && mobile && (key == null || key.isEmpty)) {
      throw StateError(
        'Refusing to open the user database in plaintext on a mobile '
        'platform: sqlCipher is asserted but no database key was supplied '
        '(the jetlag_manager/db_key channel is missing or unavailable). '
        'Register the native key handler instead of downgrading to '
        'plaintext.',
      );
    }
    return AppDatabase.forFile(file, encryptionKey: key, sqlCipher: sqlCipher);
  }

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await migrator.createAll();
    },
    onUpgrade: (migrator, from, to) async {
      if (from < 2) {
        await migrator.alterTable(TableMigration(scheduledNotifications));
      }
      if (from < 3) {
        await migrator.alterTable(
          TableMigration(
            userProfiles,
            newColumns: [
              userProfiles.workSleepStartMin,
              userProfiles.workSleepEndMin,
              userProfiles.freeSleepStartMin,
              userProfiles.freeSleepEndMin,
              userProfiles.meqScore,
              userProfiles.bodyWeightKg,
              userProfiles.habitualCaffeineMg,
              userProfiles.bipolarHistory,
              userProfiles.retinalDisease,
              userProfiles.photosensitizingMeds,
              userProfiles.melatoninContraindicationsJson,
              userProfiles.lightPerception,
              userProfiles.caffeineSensitive,
              userProfiles.pregnantOrNursing,
            ],
          ),
        );
        await migrator.alterTable(
          TableMigration(
            circadianStateCheckpoints,
            newColumns: [
              circadianStateCheckpoints.sleepInertiaW,
              circadianStateCheckpoints.phaseSigmaH,
              circadianStateCheckpoints.melatoninH1,
              circadianStateCheckpoints.melatoninH2,
              circadianStateCheckpoints.melatoninH3,
            ],
          ),
        );
        await migrator.alterTable(
          TableMigration(
            actionBlocks,
            newColumns: [
              actionBlocks.eyewearMode,
              actionBlocks.melatoninMode,
              actionBlocks.napTier,
            ],
          ),
        );
      } else if (from < 4) {
        await migrator.alterTable(
          TableMigration(userProfiles, newColumns: [userProfiles.pregnantOrNursing]),
        );
        await migrator.alterTable(
          TableMigration(
            actionBlocks,
            newColumns: [
              actionBlocks.eyewearMode,
              actionBlocks.melatoninMode,
              actionBlocks.napTier,
            ],
          ),
        );
      }
    },
    // No beforeOpen pragmas: foreign_keys/journal_mode pragmas are no-ops
    // inside drift's migration transaction, so both factories above apply
    // them in the NativeDatabase setup callback instead.
  );
}
