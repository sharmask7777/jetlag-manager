import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/core/time/dst_validation.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/db/db_key_provider.dart';
import 'package:jetlag_manager/data/repositories/airport_repository.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3pkg;

void main() {
  group('AppDatabase + repositories (in-memory)', () {
    late AppDatabase db;
    late ProfileRepository profiles;
    late TripRepository trips;
    late PlanRepository plans;
    late AirportRepository airports;
    late AirportDatabase airportDb;
    var nowMs = DateTime.utc(2026).millisecondsSinceEpoch;
    var idCounter = 0;

    String nextId() {
      idCounter++;
      return '00000000-0000-7000-8000-${idCounter.toString().padLeft(12, '0')}';
    }

    int clock() => nowMs;

    ProfileUpsert profileDraft({String? id, String chronotype = 'INTERMEDIATE'}) {
      return ProfileUpsert(
        id: id,
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: chronotype,
        ageYears: 34,
        sex: 'FEMALE',
      );
    }

    ResolvedLeg mustLeg({
      String origin = 'BLR',
      String dest = 'SFO',
      String depTz = 'Asia/Kolkata',
      String depWall = '2026-12-20T22:15',
      String arrTz = 'America/Los_Angeles',
      String arrWall = '2026-12-21T01:45',
    }) {
      final result = validateLeg(
        originIata: origin,
        destIata: dest,
        depIanaTz: depTz,
        depLocalWall: depWall,
        arrIanaTz: arrTz,
        arrLocalWall: arrWall,
      );
      return switch (result) {
        Valid(:final leg) => leg,
        Invalid(:final reason) => fail('expected a valid leg but got $reason'),
      };
    }

    ResolvedLeg returnLeg() => mustLeg(
      origin: 'SFO',
      dest: 'BLR',
      depTz: 'America/Los_Angeles',
      depWall: '2026-12-27T14:05',
      arrTz: 'Asia/Kolkata',
      arrWall: '2026-12-28T22:35',
    );

    setUp(() async {
      nowMs = DateTime.utc(2026).millisecondsSinceEpoch;
      idCounter = 0;
      db = AppDatabase.memory();
      profiles = ProfileRepository(db, nowUtcMs: clock, newId: nextId);
      trips = TripRepository(db, nowUtcMs: clock, newId: nextId);
      plans = PlanRepository(db, nowUtcMs: clock, newId: nextId);

      final raw = sqlite3pkg.sqlite3.openInMemory()
        ..execute('''
        CREATE TABLE airports (
          iata_code TEXT PRIMARY KEY CHECK (length(iata_code) = 3),
          icao_code TEXT,
          name TEXT NOT NULL,
          city TEXT NOT NULL,
          country_iso2 TEXT NOT NULL,
          latitude REAL NOT NULL CHECK (latitude BETWEEN -90.0 AND 90.0),
          longitude REAL NOT NULL CHECK (longitude BETWEEN -180.0 AND 180.0),
          iana_timezone TEXT NOT NULL,
          data_version INTEGER NOT NULL
        );
        ''')
        ..execute(
          'INSERT INTO airports VALUES '
          " ('BLR','VOBL','Kempegowda International Airport','Bengaluru','IN',13.1986,77.7066,'Asia/Kolkata',1),"
          " ('SFO','KSFO','San Francisco International','San Francisco','US',37.6213,-122.379,'America/Los_Angeles',1),"
          " ('NRT','RJAA','Narita International','Narita','JP',35.772,140.3929,'Asia/Tokyo',1),"
          " ('JFK','KJFK','John F. Kennedy International','New York','US',40.6413,-73.7781,'America/New_York',1);",
        );
      airportDb = AirportDatabase(NativeDatabase.opened(raw, enableMigrations: false));
      airports = AirportRepository(airportDb);
    });

    tearDown(() async {
      await airportDb.close();
      await db.close();
    });

    test('profile upsert inserts with defaults, then bumps revision + outbox', () async {
      final created = await profiles.upsert(profileDraft(id: 'profile-1'));
      expect(created.revision, 1);
      expect(created.updatedAtUtcMs, nowMs);
      expect(created.caffeineMetabolism, 'NORMAL');
      expect(created.defaultUseMelatonin, 0);
      expect(created.defaultUseCaffeine, 1);
      expect(created.defaultUsePreTravel, 1);
      expect(created.defaultUseNaps, 1);
      expect(created.displayTzMode, 'AUTO');
      expect((await profiles.get('profile-1'))?.id, 'profile-1');

      nowMs += 60000;
      final updated = await profiles.upsert(
        profileDraft(id: 'profile-1', chronotype: 'MODERATE_MORNING'),
      );
      expect(updated.revision, 2);
      expect(updated.chronotype, 'MODERATE_MORNING');
      expect(updated.updatedAtUtcMs, nowMs);
      expect((await profiles.getSingle())?.revision, 2);

      final outbox = await db.select(db.syncOutbox).get();
      expect(outbox, hasLength(2));
      expect(outbox.every((row) => row.entityType == 'PROFILE'), isTrue);
      expect(outbox.every((row) => row.entityId == 'profile-1'), isTrue);
      expect(outbox.every((row) => row.operation == 'UPSERT'), isTrue);
      expect(outbox.first.payloadJson, contains('profile-1'));
      expect(outbox.first.retryCount, 0);
      expect(outbox.first.nextRetryUtcMs, outbox.first.createdAtUtcMs);
    });

    test('profile and block clinical metadata round-trip through storage', () async {
      final created = await profiles.upsert(
        const ProfileUpsert(
          id: 'profile-meta',
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 34,
          sex: 'FEMALE',
          pregnantOrNursing: true,
          melatoninContraindicationsJson: '["fluvoxamine"]',
        ),
      );
      expect(created.pregnantOrNursing, 1);
      expect(created.melatoninContraindicationsJson, '["fluvoxamine"]');
      final outbox = await db.select(db.syncOutbox).get();
      expect(outbox.single.payloadJson, contains('"pregnantOrNursing":1'));

      await trips.createTrip(
        const TripUpsert(
          id: 'trip-meta',
          profileId: 'profile-meta',
          title: 'Metadata',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );
      await plans.savePlan(
        PlanUpsert(
          id: 'plan-meta',
          tripId: 'trip-meta',
          segmentType: 'OUTBOUND',
          strategy: 'SHIFT_ADVANCE',
          engineVersion: 'circadian_engine-0.3.0',
          profileSnapshotJson: '{}',
          horizonStartUtcMs: nowMs,
          horizonEndUtcMs: nowMs + 3600000,
        ),
        blocks: [
          BlockUpsert(
            id: 'block-meta',
            startUtcMs: nowMs,
            endUtcMs: nowMs + 3600000,
            actionType: 'AVOID_LIGHT',
            contextEnv: 'GROUND_DAY',
            guidanceCode: 'avoid_light',
            eyewearMode: 'CAT3_DRIVING',
            melatoninMode: 'SOPORIFIC',
            napTier: 'POWER_15_MIN',
          ),
        ],
      );
      final stored = (await plans.getPlanBlocks('plan-meta')).single;
      expect(stored.eyewearMode, 'CAT3_DRIVING');
      expect(stored.melatoninMode, 'SOPORIFIC');
      expect(stored.napTier, 'POWER_15_MIN');
    });

    test('profile upsert generates a UUID id when omitted and rejects bad enum', () async {
      final created = await profiles.upsert(profileDraft());
      expect(created.id, isNotEmpty);
      expect(await profiles.get('missing'), isNull);

      await expectLater(
        profiles.upsert(profileDraft(chronotype: 'NOT_A_CHRONOTYPE')),
        throwsA(anything),
      );
      await expectLater(
        profiles.upsert(
          const ProfileUpsert(
            sleepStartMin: 1440,
            sleepEndMin: 420,
            chronotype: 'INTERMEDIATE',
            ageYears: 34,
            sex: 'FEMALE',
          ),
        ),
        throwsA(anything),
      );
    });

    test(
      'profile upsert with null id twice adopts the singleton instead of a 2nd row (C1)',
      () async {
        final first = await profiles.upsert(profileDraft());
        nowMs += 60000;
        final second = await profiles.upsert(profileDraft(chronotype: 'MODERATE_MORNING'));

        expect(second.id, first.id);
        expect(second.revision, first.revision + 1);
        expect(second.chronotype, 'MODERATE_MORNING');
        expect(await db.select(db.userProfiles).get(), hasLength(1));
        expect((await profiles.getSingle())?.id, first.id);

        final outbox = await db.select(db.syncOutbox).get();
        expect(outbox, hasLength(2));
        expect(outbox.every((row) => row.entityId == first.id), isTrue);
      },
    );

    test(
      'profile upsert with null id adopts an explicitly-id-ed existing singleton (C1)',
      () async {
        final seeded = await profiles.upsert(profileDraft(id: 'profile-1'));
        final adopted = await profiles.upsert(profileDraft(chronotype: 'EXTREME_EVENING'));

        expect(adopted.id, seeded.id);
        expect(adopted.revision, seeded.revision + 1);
        expect(adopted.chronotype, 'EXTREME_EVENING');
        expect(await db.select(db.userProfiles).get(), hasLength(1));
      },
    );

    test('repositories work with default clock and id providers', () async {
      final defaultProfiles = ProfileRepository(db);
      final created = await defaultProfiles.upsert(profileDraft());
      expect(created.id, matches(RegExp(r'^[0-9a-f-]{36}$')));
      expect(created.updatedAtUtcMs, greaterThan(0));
    });

    test('trip create stores resolved legs and enqueues TRIP UPSERT', () async {
      final profile = await profiles.upsert(profileDraft(id: 'profile-1'));
      final trip = await trips.createTrip(
        TripUpsert(
          id: 'trip-1',
          profileId: profile.id,
          title: 'BLR to SFO',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [
          LegUpsert(legOrder: 0, resolved: mustLeg(), carrierIata: 'UA', flightNumber: '838'),
          LegUpsert(legOrder: 1, resolved: returnLeg()),
        ],
      );
      expect(trip.revision, 1);
      expect(trip.deletedAtUtcMs, isNull);

      final legs = await trips.getLegsForTrip('trip-1');
      expect(legs, hasLength(2));
      expect(legs.first.originIata, 'BLR');
      expect(legs.first.destIata, 'SFO');
      expect(legs.first.depLocalWall, '2026-12-20T22:15');
      expect(legs.first.arrLocalWall, '2026-12-21T01:45');
      expect(legs.first.depTzOffsetMin, 330);
      expect(legs.first.arrTzOffsetMin, -480);
      expect(legs.first.tzdataVersion, isNotEmpty);
      expect(legs.first.carrierIata, 'UA');
      expect(legs.first.flightNumber, '838');
      expect(legs.last.originIata, 'SFO');
      expect(legs.every((leg) => leg.arrUtcMs > leg.depUtcMs), isTrue);

      final outbox = await (db.select(
        db.syncOutbox,
      )..where((row) => row.entityType.equals('TRIP'))).get();
      expect(outbox, hasLength(1));
      expect(outbox.single.operation, 'UPSERT');
      expect(outbox.single.entityId, 'trip-1');
      expect(outbox.single.payloadJson, contains('BLR to SFO'));
    });

    test('trip update bumps revision and replaces legs in one transaction', () async {
      await profiles.upsert(profileDraft(id: 'profile-1'));
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'Before',
          status: 'DRAFT',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: mustLeg())],
      );

      nowMs += 60000;
      final updated = await trips.updateTrip(
        'trip-1',
        const TripUpsert(
          profileId: 'profile-1',
          title: 'After',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: returnLeg())],
      );
      expect(updated.revision, 2);
      expect(updated.title, 'After');
      expect(updated.updatedAtUtcMs, nowMs);

      final legs = await trips.getLegsForTrip('trip-1');
      expect(legs, hasLength(1));
      expect(legs.single.originIata, 'SFO');

      final outbox = await (db.select(
        db.syncOutbox,
      )..where((row) => row.entityType.equals('TRIP'))).get();
      expect(outbox, hasLength(2));
      expect(outbox.last.operation, 'UPSERT');
    });

    test('failed leg replacement rolls back title, revision and old legs', () async {
      await profiles.upsert(profileDraft(id: 'profile-1'));
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'Original',
          status: 'DRAFT',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: mustLeg())],
      );

      final badLeg = LegUpsert(legOrder: 0, resolved: mustLeg(origin: 'XX'));
      await expectLater(
        trips.updateTrip(
          'trip-1',
          const TripUpsert(
            profileId: 'profile-1',
            title: 'Should not stick',
            status: 'UPCOMING',
            homeIanaTz: 'Asia/Kolkata',
          ),
          legs: [badLeg],
        ),
        throwsA(anything),
      );

      final trip = await trips.getById('trip-1');
      expect(trip?.title, 'Original');
      expect(trip?.revision, 1);
      final legs = await trips.getLegsForTrip('trip-1');
      expect(legs, hasLength(1));
      expect(legs.single.originIata, 'BLR');
    });

    test('soft delete tombstones, bumps revision, hides from active queries', () async {
      await profiles.upsert(profileDraft(id: 'profile-1'));
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'To delete',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );

      final deleted = await trips.softDelete('trip-1');
      expect(deleted.revision, 2);
      expect(deleted.deletedAtUtcMs, nowMs);

      expect(await trips.getById('trip-1'), isNull);
      expect((await trips.getById('trip-1', includeDeleted: true))?.id, 'trip-1');
      expect(await trips.listActive(), isEmpty);
      expect(await trips.watchActiveTrips().first, isEmpty);
      expect(await trips.watchTrip('trip-1').first, isNull);

      final outbox = await (db.select(
        db.syncOutbox,
      )..where((row) => row.entityType.equals('TRIP'))).get();
      expect(outbox.map((row) => row.operation), ['UPSERT', 'DELETE']);

      await expectLater(trips.softDelete('missing'), throwsStateError);
      await expectLater(
        trips.updateTrip(
          'trip-1',
          const TripUpsert(
            profileId: 'profile-1',
            title: 'Zombie',
            status: 'DRAFT',
            homeIanaTz: 'Asia/Kolkata',
          ),
        ),
        throwsStateError,
      );
      await expectLater(
        trips.updateTrip(
          'missing',
          const TripUpsert(
            profileId: 'profile-1',
            title: 'Ghost',
            status: 'DRAFT',
            homeIanaTz: 'Asia/Kolkata',
          ),
        ),
        throwsStateError,
      );
    });

    test('watch streams emit active trips and FK rejects orphan trip', () async {
      await profiles.upsert(profileDraft(id: 'profile-1'));
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'Watched',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );
      final watched = await trips.watchActiveTrips().first;
      expect(watched.single.id, 'trip-1');
      expect((await trips.watchTrip('trip-1').first)?.title, 'Watched');

      await expectLater(
        trips.createTrip(
          const TripUpsert(
            id: 'orphan',
            profileId: 'no-such-profile',
            title: 'Orphan',
            status: 'DRAFT',
            homeIanaTz: 'Asia/Kolkata',
          ),
        ),
        throwsA(anything),
      );
    });

    test('plan save is atomic, demotes previous current, stores trajectory', () async {
      await profiles.upsert(profileDraft(id: 'profile-1'));
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'Planned',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );

      PlanUpsert planDraft(String id) => PlanUpsert(
        id: id,
        tripId: 'trip-1',
        segmentType: 'OUTBOUND',
        strategy: 'SHIFT_DELAY',
        engineVersion: 'jfk-v1.4.0',
        profileSnapshotJson: '{"chronotype":"INTERMEDIATE"}',
        horizonStartUtcMs: nowMs,
        horizonEndUtcMs: nowMs + 86400000,
      );

      final block = BlockUpsert(
        id: 'block-1',
        startUtcMs: nowMs,
        endUtcMs: nowMs + 7200000,
        actionType: 'SLEEP',
        contextEnv: 'IN_FLIGHT',
        guidanceCode: 'SLEEP_IN_FLIGHT',
      );
      final first = await plans.savePlan(
        planDraft('plan-1'),
        blocks: [
          block,
          BlockUpsert(
            startUtcMs: nowMs + 3600000,
            endUtcMs: nowMs + 3600000,
            actionType: 'MELATONIN',
            priority: 2,
            doseMgMin: 0.5,
            doseMgMax: 3,
            contextEnv: 'GROUND_NIGHT',
            guidanceCode: 'MELATONIN_GROUND_NIGHT',
          ),
        ],
        checkpoints: [
          CheckpointUpsert(
            timestampUtcMs: nowMs,
            oscX: 0.5,
            oscXc: -0.2,
            photoreceptorN: 0.4,
            sleepPressureS: 0.7,
            caffeinePlasmaC: 1.2,
            predictedCbtminMs: nowMs + 1000,
          ),
        ],
      );
      expect(first.isCurrent, 1);
      expect((await plans.getCurrentPlan('trip-1'))?.id, 'plan-1');
      expect((await plans.watchCurrentPlan('trip-1').first)?.id, 'plan-1');

      final blocks = await plans.getPlanBlocks('plan-1');
      expect(blocks.map((row) => row.actionType), ['SLEEP', 'MELATONIN']);
      final checkpoints = await plans.getPlanCheckpoints('plan-1');
      expect(checkpoints.single.oscX, 0.5);
      expect(checkpoints.single.sleepPressureS, 0.7);

      await plans.savePlan(planDraft('plan-2'));
      expect((await plans.getCurrentPlan('trip-1'))?.id, 'plan-2');
      final old = await (db.select(
        db.circadianPlans,
      )..where((row) => row.id.equals('plan-1'))).getSingle();
      expect(old.isCurrent, 0);
    });

    test('bad block type rolls back the whole plan save', () async {
      await profiles.upsert(profileDraft(id: 'profile-1'));
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'Atomic',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );
      await expectLater(
        plans.savePlan(
          PlanUpsert(
            id: 'plan-bad',
            tripId: 'trip-1',
            segmentType: 'OUTBOUND',
            strategy: 'SHIFT_ADVANCE',
            engineVersion: 'jfk-v1.4.0',
            profileSnapshotJson: '{}',
            horizonStartUtcMs: nowMs,
            horizonEndUtcMs: nowMs + 1000,
          ),
          blocks: [
            BlockUpsert(
              startUtcMs: nowMs,
              endUtcMs: nowMs + 1000,
              actionType: 'NOT_AN_ACTION',
              contextEnv: 'GROUND_DAY',
              guidanceCode: 'BOGUS',
            ),
          ],
        ),
        throwsA(anything),
      );
      expect(await plans.getCurrentPlan('trip-1'), isNull);
    });

    test('current plans are per-segment: other segments stay current when saving', () async {
      await profiles.upsert(profileDraft(id: 'profile-1'));
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'Segments',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );

      PlanUpsert segmentPlan(String id, String segment) => PlanUpsert(
        id: id,
        tripId: 'trip-1',
        segmentType: segment,
        strategy: 'SHIFT_DELAY',
        engineVersion: 'jfk-v1.4.0',
        profileSnapshotJson: '{}',
        horizonStartUtcMs: nowMs,
        horizonEndUtcMs: nowMs + 1000,
      );

      // Save segments out of chronological order (design §9a.3: one current
      // plan PER SEGMENT — OUTBOUND/STOPOVER/HOMEBOUND coexist).
      await plans.savePlan(segmentPlan('plan-home', 'HOMEBOUND'));
      await plans.savePlan(segmentPlan('plan-out', 'OUTBOUND'));
      await plans.savePlan(segmentPlan('plan-stop', 'STOPOVER'));

      final currents = await plans.getCurrentPlans('trip-1');
      expect(currents.map((plan) => plan.id), ['plan-out', 'plan-stop', 'plan-home']);
      expect(currents.every((plan) => plan.isCurrent == 1), isTrue);

      // Segment-scoped lookup; unscoped getCurrentPlan documents first-in-
      // segment-order (OUTBOUND -> STOPOVER -> HOMEBOUND) semantics.
      expect((await plans.getCurrentPlan('trip-1', segmentType: 'HOMEBOUND'))?.id, 'plan-home');
      expect((await plans.getCurrentPlan('trip-1', segmentType: 'OUTBOUND'))?.id, 'plan-out');
      expect((await plans.getCurrentPlan('trip-1'))?.id, 'plan-out');

      final watched = await plans.watchCurrentPlans('trip-1').first;
      expect(watched.map((plan) => plan.id), ['plan-out', 'plan-stop', 'plan-home']);
      expect(
        (await plans.watchCurrentPlan('trip-1', segmentType: 'STOPOVER').first)?.id,
        'plan-stop',
      );

      // Re-saving OUTBOUND demotes only the previous OUTBOUND plan.
      await plans.savePlan(segmentPlan('plan-out-2', 'OUTBOUND'));
      final after = await plans.getCurrentPlans('trip-1');
      expect(after.map((plan) => plan.id), ['plan-out-2', 'plan-stop', 'plan-home']);
      final oldOut = await (db.select(
        db.circadianPlans,
      )..where((row) => row.id.equals('plan-out'))).getSingle();
      expect(oldOut.isCurrent, 0);
    });

    test('adherence update stamps time and enqueues ADHERENCE outbox', () async {
      await profiles.upsert(profileDraft(id: 'profile-1'));
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'Adherence',
          status: 'ACTIVE',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );
      await plans.savePlan(
        PlanUpsert(
          id: 'plan-1',
          tripId: 'trip-1',
          segmentType: 'OUTBOUND',
          strategy: 'SHIFT_ADVANCE',
          engineVersion: 'jfk-v1.4.0',
          profileSnapshotJson: '{}',
          horizonStartUtcMs: nowMs,
          horizonEndUtcMs: nowMs + 1000,
        ),
        blocks: [
          BlockUpsert(
            id: 'block-1',
            startUtcMs: nowMs,
            endUtcMs: nowMs + 1000,
            actionType: 'SEEK_LIGHT',
            contextEnv: 'GROUND_DAY',
            guidanceCode: 'SEEK_LIGHT_GROUND_DAY',
          ),
        ],
      );

      expect(await plans.updateAdherence('block-1', 'FOLLOWED'), isTrue);
      final blocks = await plans.getPlanBlocks('plan-1');
      expect(blocks.single.adherenceStatus, 'FOLLOWED');
      expect(blocks.single.adherenceLoggedMs, nowMs);

      final outbox = await (db.select(
        db.syncOutbox,
      )..where((row) => row.entityType.equals('ADHERENCE'))).get();
      expect(outbox, hasLength(1));
      expect(outbox.single.entityId, 'block-1');
      expect(outbox.single.payloadJson, contains('FOLLOWED'));

      expect(await plans.updateAdherence('missing', 'SKIPPED'), isFalse);
      final after = await (db.select(
        db.syncOutbox,
      )..where((row) => row.entityType.equals('ADHERENCE'))).get();
      expect(after, hasLength(1));
    });

    test('FK cascade: deleting a plan removes blocks and checkpoints', () async {
      await profiles.upsert(profileDraft(id: 'profile-1'));
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'Cascade',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );
      await plans.savePlan(
        PlanUpsert(
          id: 'plan-1',
          tripId: 'trip-1',
          segmentType: 'OUTBOUND',
          strategy: 'SHIFT_ADVANCE',
          engineVersion: 'jfk-v1.4.0',
          profileSnapshotJson: '{}',
          horizonStartUtcMs: nowMs,
          horizonEndUtcMs: nowMs + 1000,
        ),
        blocks: [
          BlockUpsert(
            id: 'block-1',
            startUtcMs: nowMs,
            endUtcMs: nowMs + 1000,
            actionType: 'NEUTRAL',
            contextEnv: 'GROUND_DAY',
            guidanceCode: 'NEUTRAL_GROUND_DAY',
          ),
        ],
        checkpoints: [
          CheckpointUpsert(
            timestampUtcMs: nowMs,
            oscX: 0,
            oscXc: 0,
            photoreceptorN: 0,
            sleepPressureS: 0,
            caffeinePlasmaC: 0,
            predictedCbtminMs: nowMs,
          ),
        ],
      );

      await (db.delete(db.circadianPlans)..where((row) => row.id.equals('plan-1'))).go();
      expect(await db.select(db.actionBlocks).get(), isEmpty);
      expect(await db.select(db.circadianStateCheckpoints).get(), isEmpty);
    });

    test('FK cascade: hard-deleting a trip removes legs, plans and blocks', () async {
      await profiles.upsert(profileDraft(id: 'profile-1'));
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'Cascade trip',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: mustLeg())],
      );
      await plans.savePlan(
        PlanUpsert(
          id: 'plan-1',
          tripId: 'trip-1',
          segmentType: 'OUTBOUND',
          strategy: 'SHIFT_DELAY',
          engineVersion: 'jfk-v1.4.0',
          profileSnapshotJson: '{}',
          horizonStartUtcMs: nowMs,
          horizonEndUtcMs: nowMs + 1000,
        ),
        blocks: [
          BlockUpsert(
            id: 'block-1',
            startUtcMs: nowMs,
            endUtcMs: nowMs + 1000,
            actionType: 'SLEEP',
            contextEnv: 'GROUND_NIGHT',
            guidanceCode: 'SLEEP_GROUND_NIGHT',
          ),
        ],
      );

      await (db.delete(db.trips)..where((row) => row.id.equals('trip-1'))).go();
      expect(await db.select(db.flightLegs).get(), isEmpty);
      expect(await db.select(db.circadianPlans).get(), isEmpty);
      expect(await db.select(db.actionBlocks).get(), isEmpty);
    });

    test('current plan watch hides plans of soft-deleted trips', () async {
      await profiles.upsert(profileDraft(id: 'profile-1'));
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'Hidden plan',
          status: 'ACTIVE',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );
      await plans.savePlan(
        PlanUpsert(
          id: 'plan-1',
          tripId: 'trip-1',
          segmentType: 'OUTBOUND',
          strategy: 'SHIFT_ADVANCE',
          engineVersion: 'jfk-v1.4.0',
          profileSnapshotJson: '{}',
          horizonStartUtcMs: nowMs,
          horizonEndUtcMs: nowMs + 1000,
        ),
      );
      expect((await plans.getCurrentPlan('trip-1'))?.id, 'plan-1');

      await trips.softDelete('trip-1');
      expect(await plans.getCurrentPlan('trip-1'), isNull);
      expect(await plans.watchCurrentPlan('trip-1').first, isNull);
    });

    test('airport repository: byIata normalizes and returns null when unknown', () async {
      expect((await airports.byIata('blr'))?.ianaTimezone, 'Asia/Kolkata');
      expect((await airports.byIata(' BLR '))?.city, 'Bengaluru');
      expect(await airports.byIata('ZZZ'), isNull);
      expect(await airports.byIata('BL'), isNull);
      expect(await airports.byIata(''), isNull);
    });

    test('airport repository: prefix search by city or name, limit respected', () async {
      final byCity = await airports.search('Beng');
      expect(byCity.map((row) => row.iataCode), ['BLR']);

      final byName = await airports.search('san fran');
      expect(byName.map((row) => row.iataCode), ['SFO']);

      final limited = await airports.search('', limit: 2);
      expect(limited, hasLength(2));

      expect(await airports.search('%'), isEmpty);
      expect(await airports.search('ZZZ'), isEmpty);
    });
  });

  group('AppDatabase file opening and NFR-06 key seam', () {
    test('forFile enables WAL + foreign keys and persists across reopen', () async {
      final dir = await Directory.systemTemp.createTemp('jetlag_db_test');
      addTearDown(() async {
        await dir.delete(recursive: true);
      });
      final file = File('${dir.path}/user_app.sqlite');

      final db = AppDatabase.forFile(file);
      final profiles = ProfileRepository(db, nowUtcMs: () => 42, newId: () => 'profile-file');
      await profiles.upsert(
        const ProfileUpsert(
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 30,
          sex: 'MALE',
        ),
      );
      final journal = await db
          .customSelect('SELECT CAST(journal_mode AS TEXT) AS mode FROM pragma_journal_mode')
          .getSingle();
      expect(journal.read<String>('mode'), 'wal');
      final fk = await db.customSelect('PRAGMA foreign_keys').getSingle();
      expect(fk.read<int>('foreign_keys'), 1);
      await db.close();

      final reopened = AppDatabase.forFile(file);
      final rows = await reopened.select(reopened.userProfiles).get();
      expect(rows.single.id, 'profile-file');
      await reopened.close();
    });

    test('DbKeyProvider seam: no-key default, static key, loud misuse', () async {
      expect(await const NoDbKeyProvider().databaseKey(), isNull);
      expect(await const StaticDbKeyProvider(null).databaseKey(), isNull);
      expect(await const StaticDbKeyProvider('secret').databaseKey(), 'secret');

      final dir = await Directory.systemTemp.createTemp('jetlag_key_test');
      addTearDown(() async {
        await dir.delete(recursive: true);
      });
      final file = File('${dir.path}/keyed.sqlite');

      await expectLater(
        AppDatabase.open(file, keyProvider: const StaticDbKeyProvider('secret')),
        throwsArgumentError,
      );

      final db = await AppDatabase.open(file, keyProvider: const NoDbKeyProvider());
      final rows = await db.select(db.userProfiles).get();
      expect(rows, isEmpty);
      await db.close();
    });

    test('AppDatabase.open on mobile with sqlCipher and null key fails loud (I1)', () async {
      final dir = await Directory.systemTemp.createTemp('jetlag_mobile_key_test');
      addTearDown(() async {
        await dir.delete(recursive: true);
      });
      final file = File('${dir.path}/user_app.sqlite');

      await expectLater(
        AppDatabase.open(
          file,
          keyProvider: const NoDbKeyProvider(),
          sqlCipher: true,
          isMobilePlatform: true,
        ),
        throwsStateError,
      );
      expect(file.existsSync(), isFalse);
    });

    test('cipher_version guard rejects empty/missing versions, accepts a real one (I1)', () {
      expect(() => assertSqlCipherVersion('4.6.1 community'), returnsNormally);
      expect(() => assertSqlCipherVersion(''), throwsStateError);
      expect(() => assertSqlCipherVersion(null), throwsStateError);
      expect(() => assertSqlCipherVersion(42), throwsStateError);
    });

    test('iOS file-protection hook fails loudly where native side is absent', () async {
      await expectLater(
        applyIosFileProtection(File('/nonexistent/user_app.sqlite')),
        throwsA(anything),
      );
    });

    test('linked native library really is SQLCipher (no silent fallback)', () async {
      final db = AppDatabase.memory();
      final row = await db.customSelect('PRAGMA cipher_version').getSingleOrNull();
      await db.close();
      // Drift/sqlite3 docs warn Dart can silently fall back to plain SQLite
      // when native assets fail to load; an empty cipher_version would mean
      // PRAGMA key silently does nothing and NFR-06 encryption is fictional.
      expect(row, isNotNull);
      expect(row!.read<String>('cipher_version'), isNotEmpty);
    });

    test('keyed DB is unreadable without the key and readable with it', () async {
      final dir = await Directory.systemTemp.createTemp('jetlag_cipher_test');
      addTearDown(() async {
        await dir.delete(recursive: true);
      });
      final file = File('${dir.path}/user_app.sqlite');
      const key = 'correct horse battery staple';

      final db = await AppDatabase.open(
        file,
        keyProvider: const StaticDbKeyProvider(key),
        sqlCipher: true,
      );
      final profiles = ProfileRepository(db, nowUtcMs: () => 7, newId: () => 'enc-profile');
      await profiles.upsert(
        const ProfileUpsert(
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 30,
          sex: 'FEMALE',
        ),
      );
      await db.close();

      final header = file.readAsBytesSync().take(16).toList();
      expect(String.fromCharCodes(header), isNot('SQLite format 3\u0000'));

      final wrongDb = await AppDatabase.open(
        file,
        keyProvider: const StaticDbKeyProvider('wrong key'),
        sqlCipher: true,
      );
      await expectLater(wrongDb.select(wrongDb.userProfiles).get(), throwsA(anything));
      await wrongDb.close();

      final keylessDb = AppDatabase.forFile(file);
      await expectLater(keylessDb.select(keylessDb.userProfiles).get(), throwsA(anything));
      await keylessDb.close();

      final rightDb = await AppDatabase.open(
        file,
        keyProvider: const StaticDbKeyProvider(key),
        sqlCipher: true,
      );
      final rows = await rightDb.select(rightDb.userProfiles).get();
      expect(rows.single.id, 'enc-profile');
      await rightDb.close();
    });
  });
}
