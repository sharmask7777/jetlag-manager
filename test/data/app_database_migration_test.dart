import 'dart:io';

import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3pkg;

Future<void> _seedParentRows(AppDatabase db) async {
  await db.customStatement('''
    INSERT INTO user_profiles (id, sleep_start_min, sleep_end_min, chronotype,
      age_years, sex, updated_at_utc_ms) VALUES ('profile-1', 1380, 420,
      'INTERMEDIATE', 30, 'FEMALE', 1000)
  ''');
  await db.customStatement('''
    INSERT INTO trips (id, profile_id, title, status, home_iana_tz,
      created_at_utc_ms, updated_at_utc_ms) VALUES ('trip-1', 'profile-1',
      'BLR to SFO', 'UPCOMING', 'Asia/Kolkata', 1000, 1000)
  ''');
  await db.customStatement('''
    INSERT INTO circadian_plans (id, trip_id, segment_type, strategy,
      engine_version, profile_snapshot_json, horizon_start_utc_ms,
      horizon_end_utc_ms, generated_at_utc_ms) VALUES ('plan-1', 'trip-1',
      'OUTBOUND', 'SHIFT_ADVANCE', 'test-engine', '{}', 1000, 2000, 1000)
  ''');
  await db.customStatement('''
    INSERT INTO action_blocks (id, plan_id, start_utc_ms, end_utc_ms,
      action_type, context_env, guidance_code) VALUES ('block-1', 'plan-1',
      1500, 1800, 'SLEEP', 'GROUND_NIGHT', 'sleep')
  ''');
}

Future<void> _downgradeNotificationsToV1(File file) async {
  final raw = sqlite3pkg.sqlite3.open(file.path);
  try {
    raw
      ..execute('PRAGMA foreign_keys = OFF')
      ..execute('DROP INDEX IF EXISTS idx_notif_trigger')
      ..execute('ALTER TABLE scheduled_notifications RENAME TO scheduled_notifications_v2')
      ..execute('''
        CREATE TABLE scheduled_notifications (
          os_notif_id INTEGER NOT NULL,
          plan_id TEXT NOT NULL REFERENCES circadian_plans (id) ON DELETE CASCADE,
          block_id TEXT NULL REFERENCES action_blocks (id) ON DELETE CASCADE,
          notif_kind TEXT NOT NULL CHECK (notif_kind IN ('PRE_ALERT', 'START', 'SENTINEL')),
          trigger_utc_ms INTEGER NOT NULL,
          status TEXT NOT NULL CHECK (status IN ('PENDING', 'FIRED', 'CANCELED')),
          PRIMARY KEY (os_notif_id)
        )
      ''')
      ..execute('''
        INSERT INTO scheduled_notifications (os_notif_id, plan_id, block_id,
          notif_kind, trigger_utc_ms, status) SELECT os_notif_id, plan_id,
          block_id, notif_kind, trigger_utc_ms, status
          FROM scheduled_notifications_v2
      ''')
      ..execute('DROP TABLE scheduled_notifications_v2')
      ..execute(
        'CREATE INDEX idx_notif_trigger ON scheduled_notifications '
        '(status, trigger_utc_ms)',
      )
      ..execute('ALTER TABLE user_profiles RENAME TO user_profiles_v3')
      ..execute('''
        CREATE TABLE user_profiles (
          id TEXT NOT NULL PRIMARY KEY,
          sleep_start_min INTEGER NOT NULL,
          sleep_end_min INTEGER NOT NULL,
          chronotype TEXT NOT NULL,
          age_years INTEGER NOT NULL,
          sex TEXT NOT NULL,
          caffeine_metabolism TEXT NOT NULL DEFAULT 'NORMAL' CHECK (caffeine_metabolism IN ('FAST', 'NORMAL', 'SLOW')),
          default_use_melatonin INTEGER NOT NULL DEFAULT 0,
          melatonin_consent_utc INTEGER,
          default_use_caffeine INTEGER NOT NULL DEFAULT 1,
          default_use_pre_travel INTEGER NOT NULL DEFAULT 1,
          default_use_naps INTEGER NOT NULL DEFAULT 1,
          display_tz_mode TEXT NOT NULL DEFAULT 'AUTO',
          revision INTEGER NOT NULL DEFAULT 1,
          updated_at_utc_ms INTEGER NOT NULL
        )
      ''')
      ..execute('''
        INSERT INTO user_profiles SELECT id, sleep_start_min, sleep_end_min,
          chronotype, age_years, sex, caffeine_metabolism, default_use_melatonin,
          melatonin_consent_utc, default_use_caffeine, default_use_pre_travel,
          default_use_naps, display_tz_mode, revision, updated_at_utc_ms
          FROM user_profiles_v3
      ''')
      ..execute('DROP TABLE user_profiles_v3')
      ..execute('ALTER TABLE circadian_state_checkpoints RENAME TO circadian_state_checkpoints_v3')
      ..execute('''
        CREATE TABLE circadian_state_checkpoints (
          plan_id TEXT NOT NULL REFERENCES circadian_plans (id) ON DELETE CASCADE,
          timestamp_utc_ms INTEGER NOT NULL,
          osc_x REAL NOT NULL,
          osc_xc REAL NOT NULL,
          photoreceptor_n REAL NOT NULL,
          sleep_pressure_s REAL NOT NULL,
          caffeine_plasma_c REAL NOT NULL,
          predicted_cbtmin_ms INTEGER NOT NULL,
          PRIMARY KEY (plan_id, timestamp_utc_ms)
        )
      ''')
      ..execute('''
        INSERT INTO circadian_state_checkpoints SELECT plan_id, timestamp_utc_ms,
          osc_x, osc_xc, photoreceptor_n, sleep_pressure_s, caffeine_plasma_c,
          predicted_cbtmin_ms FROM circadian_state_checkpoints_v3
      ''')
      ..execute('DROP TABLE circadian_state_checkpoints_v3')
      ..execute('PRAGMA user_version = 1');
  } finally {
    raw.close();
  }
}

void main() {
  test('fresh AppDatabase is schemaVersion 4 and accepts WAKE', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    expect(db.schemaVersion, 4);
    await _seedParentRows(db);

    await db
        .into(db.scheduledNotifications)
        .insert(
          const ScheduledNotificationsCompanion(
            osNotifId: Value(1),
            planId: Value('plan-1'),
            blockId: Value('block-1'),
            notifKind: Value('WAKE'),
            triggerUtcMs: Value(1800),
            status: Value('PENDING'),
          ),
        );

    final row = await db.select(db.scheduledNotifications).getSingle();
    expect(row.notifKind, 'WAKE');
    await expectLater(
      db
          .into(db.scheduledNotifications)
          .insert(
            const ScheduledNotificationsCompanion(
              osNotifId: Value(2),
              planId: Value('plan-1'),
              blockId: Value('block-1'),
              notifKind: Value('BOGUS'),
              triggerUtcMs: Value(1900),
              status: Value('PENDING'),
            ),
          ),
      throwsA(anything),
    );
  });

  test('migration from v1 preserves existing rows and accepts WAKE', () async {
    final dir = Directory.systemTemp.createTempSync('jetlag_migration_test_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/user_app.sqlite');

    final seed = AppDatabase.forFile(file);
    await _seedParentRows(seed);
    for (final row in const [
      ScheduledNotificationsCompanion(
        osNotifId: Value(1),
        planId: Value('plan-1'),
        blockId: Value('block-1'),
        notifKind: Value('PRE_ALERT'),
        triggerUtcMs: Value(1350),
        status: Value('FIRED'),
      ),
      ScheduledNotificationsCompanion(
        osNotifId: Value(2),
        planId: Value('plan-1'),
        blockId: Value('block-1'),
        notifKind: Value('START'),
        triggerUtcMs: Value(1500),
        status: Value('PENDING'),
      ),
      ScheduledNotificationsCompanion(
        osNotifId: Value(3),
        planId: Value('plan-1'),
        notifKind: Value('SENTINEL'),
        triggerUtcMs: Value(1450),
        status: Value('CANCELED'),
      ),
    ]) {
      await seed.into(seed.scheduledNotifications).insert(row);
    }
    await seed.close();

    await _downgradeNotificationsToV1(file);
    final rawCheck = sqlite3pkg.sqlite3.open(file.path);
    try {
      expect(
        () => rawCheck.execute('''
          INSERT INTO scheduled_notifications (os_notif_id, plan_id, block_id,
            notif_kind, trigger_utc_ms, status) VALUES (99, 'plan-1', 'block-1',
            'WAKE', 1800, 'PENDING')
        '''),
        throwsA(anything),
      );
    } finally {
      rawCheck.close();
    }

    final migrated = AppDatabase.forFile(file);
    addTearDown(migrated.close);
    final rows = await (migrated.select(
      migrated.scheduledNotifications,
    )..orderBy([(row) => OrderingTerm.asc(row.osNotifId)])).get();
    expect(rows, hasLength(3));
    expect(rows.map((row) => row.osNotifId), [1, 2, 3]);
    expect(rows.map((row) => row.notifKind), ['PRE_ALERT', 'START', 'SENTINEL']);
    expect(rows.map((row) => row.triggerUtcMs), [1350, 1500, 1450]);
    expect(rows.map((row) => row.status), ['FIRED', 'PENDING', 'CANCELED']);
    expect(rows[0].blockId, 'block-1');
    expect(rows[1].blockId, 'block-1');
    expect(rows[2].blockId, isNull);

    await migrated
        .into(migrated.scheduledNotifications)
        .insert(
          const ScheduledNotificationsCompanion(
            osNotifId: Value(4),
            planId: Value('plan-1'),
            blockId: Value('block-1'),
            notifKind: Value('WAKE'),
            triggerUtcMs: Value(1800),
            status: Value('PENDING'),
          ),
        );

    final version = await migrated.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 4);
    final indexes = await migrated.customSelect('''
          SELECT name FROM sqlite_master WHERE type = 'index'
            AND tbl_name = 'scheduled_notifications'
        ''').get();
    expect(indexes.map((row) => row.read<String>('name')), contains('idx_notif_trigger'));

    // v4 clinical metadata columns exist with safe defaults/nullable values.
    final profileRow = await migrated
        .customSelect("SELECT pregnant_or_nursing FROM user_profiles WHERE id = 'profile-1'")
        .getSingle();
    expect(profileRow.read<int>('pregnant_or_nursing'), 0);
    final blockRow = await migrated
        .customSelect(
          'SELECT eyewear_mode, melatonin_mode, nap_tier FROM action_blocks '
          "WHERE id = 'block-1'",
        )
        .getSingle();
    expect(blockRow.read<String?>('eyewear_mode'), isNull);
    expect(blockRow.read<String?>('melatonin_mode'), isNull);
    expect(blockRow.read<String?>('nap_tier'), isNull);

    await migrated.customStatement(
      "UPDATE user_profiles SET pregnant_or_nursing = 1 WHERE id = 'profile-1'",
    );
    await migrated.customStatement(
      "UPDATE action_blocks SET eyewear_mode = 'CAT3_DRIVING', "
      "melatonin_mode = 'SOPORIFIC', nap_tier = 'POWER_15_MIN' "
      "WHERE id = 'block-1'",
    );
    final updatedProfile = await migrated
        .customSelect("SELECT pregnant_or_nursing FROM user_profiles WHERE id = 'profile-1'")
        .getSingle();
    expect(updatedProfile.read<int>('pregnant_or_nursing'), 1);
    final updatedBlock = await migrated
        .customSelect(
          'SELECT eyewear_mode, melatonin_mode, nap_tier FROM action_blocks '
          "WHERE id = 'block-1'",
        )
        .getSingle();
    expect(updatedBlock.read<String?>('eyewear_mode'), 'CAT3_DRIVING');
    expect(updatedBlock.read<String?>('melatonin_mode'), 'SOPORIFIC');
    expect(updatedBlock.read<String?>('nap_tier'), 'POWER_15_MIN');
  });
}
