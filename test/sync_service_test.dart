import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/app.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/router.dart';
import 'package:jetlag_manager/core/time/dst_validation.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/airport_repository.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/survey_repository.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/data/sync/flight_lookup_service.dart';
import 'package:jetlag_manager/data/sync/reference_manifest_service.dart';
import 'package:jetlag_manager/data/sync/sync_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3pkg;

/// One HTTP request captured by [_FakeAdapter].
typedef CapturedRequest = ({
  String path,
  Map<String, dynamic> headers,
  Map<String, dynamic> query,
  Map<String, dynamic>? body,
});

/// Handler for [_FakeAdapter]: returns `(statusCode, jsonBody)` or throws a
/// [DioException] to simulate a transport failure.
typedef FakeHandler = Future<(int, Map<String, dynamic>)> Function(CapturedRequest request);

/// In-memory `HttpClientAdapter` seam (dio) — no extra test dependency.
final class _FakeAdapter implements HttpClientAdapter {
  new(this.handler);

  FakeHandler handler;
  final requests = <CapturedRequest>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = <int>[];
    if (requestStream != null) {
      await requestStream.forEach(bytes.addAll);
    }
    final text = utf8.decode(bytes);
    final captured = (
      path: options.path,
      headers: Map<String, dynamic>.from(options.headers),
      query: Map<String, dynamic>.from(options.queryParameters),
      body: text.isEmpty ? null : jsonDecode(text) as Map<String, dynamic>,
    );
    requests.add(captured);
    final (status, json) = await handler(captured);
    return ResponseBody.fromString(
      jsonEncode(json),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Dio _dioWith(_FakeAdapter adapter) =>
    Dio(BaseOptions(baseUrl: 'http://test.local'))..httpClientAdapter = adapter;

String? _header(Map<String, dynamic> headers, String name) {
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == name.toLowerCase()) {
      return entry.value?.toString();
    }
  }
  return null;
}

ResolvedLeg _returnLeg() {
  final result = validateLeg(
    originIata: 'SFO',
    destIata: 'BLR',
    depIanaTz: 'America/Los_Angeles',
    depLocalWall: '2026-12-27T14:05',
    arrIanaTz: 'Asia/Kolkata',
    arrLocalWall: '2026-12-28T22:35',
  );
  return switch (result) {
    Valid(:final leg) => leg,
    Invalid(:final reason) => fail('expected a valid leg but got $reason'),
  };
}

AirportDatabase _makeAirportDb() {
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
      " ('LHR','EGLL','London Heathrow','London','GB',51.47,-0.4543,'Europe/London',1),"
      " ('JFK','KJFK','John F. Kennedy International','New York','US',40.6413,-73.7781,'America/New_York',1);",
    );
  return AirportDatabase(NativeDatabase.opened(raw, enableMigrations: false));
}

Finder _byId(String id) =>
    find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.identifier == id);

Future<void> _settle(WidgetTester tester) {
  return tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 30),
  );
}

/// Counting [SyncService] fake for trigger/resume wiring tests.
final class _CountingSyncService implements SyncService {
  int pushes = 0;
  Exception? error;
  SyncPushResult result = const SyncPushResult(
    appliedCount: 0,
    lwwConflictCount: 0,
    tripConflictCount: 0,
    failedCount: 0,
    serverChangesApplied: 0,
    serverChangesDeferred: 0,
    serverChangesErrors: 0,
    conflictedTripIds: [],
    newCursor: null,
  );

  @override
  Future<SyncPushResult> pushOutbox() {
    pushes++;
    final failure = error;
    if (failure != null) {
      throw failure;
    }
    return Future.syncValue(result);
  }

  @override
  Future<SyncPullResult> pullChanges(String? cursor) {
    return Future.syncValue(
      const SyncPullResult(
        appliedCount: 0,
        skippedCount: 0,
        deferredCount: 0,
        errorCount: 0,
        cursor: null,
      ),
    );
  }

  @override
  Future<int> pushSurveyTelemetry() async => 0;
}

ResolvedLeg _mustLeg() {
  final result = validateLeg(
    originIata: 'BLR',
    destIata: 'SFO',
    depIanaTz: 'Asia/Kolkata',
    depLocalWall: '2026-12-20T22:15',
    arrIanaTz: 'America/Los_Angeles',
    arrLocalWall: '2026-12-21T01:45',
  );
  return switch (result) {
    Valid(:final leg) => leg,
    Invalid(:final reason) => fail('expected a valid leg but got $reason'),
  };
}

void main() {
  group('DioSyncService + DioFlightLookupService + manifest (fake HTTP)', () {
    late AppDatabase db;
    late AirportDatabase airportDb;
    late ProfileRepository profiles;
    late TripRepository trips;
    late PlanRepository plans;
    late SurveyRepository surveys;
    late _FakeAdapter adapter;
    late InMemorySyncCursorStore cursorStore;
    var nowMs = DateTime.utc(2026).millisecondsSinceEpoch;
    var idCounter = 0;

    String nextId() {
      idCounter++;
      return '00000000-0000-7000-8000-${idCounter.toString().padLeft(12, '0')}';
    }

    DioSyncService makeSync({String? token = 'test-token', String baseUrl = 'http://test.local'}) {
      return DioSyncService(
        baseUrl: baseUrl,
        db: db,
        airportRepository: AirportRepository(airportDb),
        authTokenProvider: () => token,
        dio: _dioWith(adapter),
        nowUtcMs: () => nowMs,
        cursorStore: cursorStore,
        deviceId: 'device-1',
      );
    }

    /// Seeds profile (already created by callers where needed) → trip →
    /// one current plan, returned for survey/block tests.
    Future<CircadianPlan> seedPlan({bool withBlock = false}) async {
      final trip = await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'BLR to SFO',
          status: 'COMPLETED',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );
      return await plans.savePlan(
        PlanUpsert(
          tripId: trip.id,
          segmentType: 'OUTBOUND',
          strategy: 'SHIFT_ADVANCE',
          engineVersion: 'test-engine',
          profileSnapshotJson: '{}',
          horizonStartUtcMs: nowMs,
          horizonEndUtcMs: nowMs + 1000,
        ),
        blocks: withBlock
            ? [
                BlockUpsert(
                  id: 'block-1',
                  startUtcMs: nowMs - 1000,
                  endUtcMs: nowMs + 1000,
                  actionType: 'SEEK_LIGHT',
                  contextEnv: 'GROUND_DAY',
                  guidanceCode: 'seek_light',
                ),
              ]
            : const [],
      );
    }

    Future<void> drainOutboxExcept(String entityType) async {
      await (db.delete(
        db.syncOutbox,
      )..where((row) => row.entityType.equals(entityType).not())).go();
    }

    Future<UserProfile> seedProfile() {
      return profiles.upsert(
        const ProfileUpsert(
          id: 'profile-1',
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 34,
          sex: 'FEMALE',
        ),
      );
    }

    Future<List<SyncOutboxData>> outboxRows() => db.select(db.syncOutbox).get();

    setUp(() async {
      nowMs = DateTime.utc(2026).millisecondsSinceEpoch;
      idCounter = 0;
      db = AppDatabase.memory();
      airportDb = _makeAirportDb();
      profiles = ProfileRepository(db, nowUtcMs: () => nowMs, newId: nextId);
      trips = TripRepository(db, nowUtcMs: () => nowMs, newId: nextId);
      plans = PlanRepository(db, nowUtcMs: () => nowMs, newId: nextId);
      surveys = SurveyRepository(db, nowUtcMs: () => nowMs, newId: nextId);
      adapter = _FakeAdapter((_) async => (200, <String, dynamic>{}));
      cursorStore = InMemorySyncCursorStore();
      addTearDown(db.close);
      addTearDown(airportDb.close);
    });

    test(
      'push APPLIED deletes outbox row, adopts server revision, sends §4 headers/body',
      () async {
        await seedProfile();
        final rows = await outboxRows();
        expect(rows, hasLength(1));
        final outboxId = rows.single.id;
        adapter.handler = (_) async => (
          200,
          <String, dynamic>{
            'new_sync_cursor': 'cursor-1',
            'mutation_results': [
              {'outbox_id': outboxId, 'status': 'APPLIED', 'new_revision': 5},
            ],
            'server_changes': <dynamic>[],
          },
        );

        final result = await makeSync().pushOutbox();

        expect(result.appliedCount, 1);
        expect(result.newCursor, 'cursor-1');
        expect(cursorStore.cursor, 'cursor-1');
        expect(await outboxRows(), isEmpty);
        expect((await profiles.get('profile-1'))!.revision, 5);

        final request = adapter.requests.single;
        expect(request.path, '/api/v1/sync');
        expect(_header(request.headers, 'Authorization'), 'Bearer test-token');
        expect(_header(request.headers, 'X-Client-Engine-Version'), 'circadian_engine-0.4.0');
        expect(_header(request.headers, 'X-Tzdata-Version'), bundledTzdataVersion);
        expect(_header(request.headers, 'Idempotency-Key'), outboxId);
        final body = request.body!;
        expect(body['device_id'], 'device-1');
        expect(body['last_sync_cursor'], isNull);
        final mutations = body['mutations'] as List<dynamic>;
        expect(mutations, hasLength(1));
        final mutation = mutations.single as Map<String, dynamic>;
        expect(mutation['outbox_id'], outboxId);
        // Spec-literal §4.2 mutation shape: no invented idempotency field —
        // idempotency rides the stable Idempotency-Key header only.
        expect(mutation.keys.toSet(), {
          'outbox_id',
          'entity_type',
          'entity_id',
          'operation',
          'base_revision',
          'payload',
        });
        expect(mutation['entity_type'], 'PROFILE');
        expect(mutation['entity_id'], 'profile-1');
        expect(mutation['operation'], 'UPSERT');
        expect(mutation['base_revision'], 0);
        final payload = mutation['payload'] as Map<String, dynamic>;
        expect(payload['sleep_start_min'], 1380);
        expect(payload['chronotype'], 'INTERMEDIATE');
      },
    );

    test(
      'push includes pregnant_or_nursing and pull applies it on a server profile change',
      () async {
        await profiles.upsert(
          const ProfileUpsert(
            id: 'profile-1',
            sleepStartMin: 1380,
            sleepEndMin: 420,
            chronotype: 'INTERMEDIATE',
            ageYears: 34,
            sex: 'FEMALE',
            pregnantOrNursing: true,
            melatoninContraindicationsJson: '["fluvoxamine"]',
          ),
        );
        final outboxId = (await outboxRows()).single.id;
        adapter.handler = (_) async => (
          200,
          <String, dynamic>{
            'new_sync_cursor': 'cursor-preg',
            'mutation_results': [
              {'outbox_id': outboxId, 'status': 'APPLIED', 'new_revision': 2},
            ],
            'server_changes': <dynamic>[],
          },
        );
        await makeSync().pushOutbox();
        final mutation =
            (adapter.requests.single.body!['mutations'] as List<dynamic>).single
                as Map<String, dynamic>;
        final payload = mutation['payload'] as Map<String, dynamic>;
        expect(payload['pregnant_or_nursing'], isTrue);
        expect(payload['melatonin_contraindications_json'], '["fluvoxamine"]');

        final profile = (await profiles.get('profile-1'))!;
        adapter.handler = (_) async => (
          200,
          <String, dynamic>{
            'new_sync_cursor': 'cursor-preg-pull',
            'mutation_results': <dynamic>[],
            'server_changes': [
              {
                'entity_type': 'PROFILE',
                'entity_id': profile.id,
                'revision': 3,
                'payload': {
                  'sleep_start_min': 1380,
                  'sleep_end_min': 420,
                  'chronotype': 'INTERMEDIATE',
                  'age_years': 34,
                  'sex': 'FEMALE',
                  'pregnant_or_nursing': false,
                },
              },
            ],
          },
        );
        await makeSync().pullChanges(null);
        expect((await profiles.get('profile-1'))!.pregnantOrNursing, 0);
      },
    );

    test('LWW conflict (PROFILE) drops the mutation and rebases onto server revision', () async {
      await seedProfile();
      final outboxId = (await outboxRows()).single.id;
      adapter.handler = (_) async => (
        200,
        <String, dynamic>{
          'new_sync_cursor': 'cursor-2',
          'mutation_results': [
            {'outbox_id': outboxId, 'status': 'CONFLICT_REVISION_MISMATCH', 'server_revision': 7},
          ],
          'server_changes': <dynamic>[],
        },
      );

      final result = await makeSync().pushOutbox();

      expect(result.lwwConflictCount, 1);
      expect(result.tripConflictCount, 0);
      expect(await outboxRows(), isEmpty);
      expect((await profiles.get('profile-1'))!.revision, 7);
    });

    test('TRIP conflict keeps the outbox row and surfaces the conflicted trip', () async {
      await seedProfile();
      final trip = await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'BLR to SFO',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: _mustLeg())],
      );
      // Drain the PROFILE row so only the TRIP mutation is pushed.
      await (db.delete(db.syncOutbox)..where((row) => row.entityType.equals('PROFILE'))).go();
      final tripRow = (await outboxRows()).single;
      adapter.handler = (_) async => (
        200,
        <String, dynamic>{
          'new_sync_cursor': 'cursor-3',
          'mutation_results': [
            {'outbox_id': tripRow.id, 'status': 'CONFLICT_REVISION_MISMATCH', 'server_revision': 4},
          ],
          'server_changes': <dynamic>[],
        },
      );

      final result = await makeSync().pushOutbox();

      expect(result.tripConflictCount, 1);
      expect(result.conflictedTripIds, [trip.id]);
      final retained = await outboxRows();
      expect(retained, hasLength(1));
      expect(retained.single.entityType, 'TRIP');
      expect(retained.single.retryCount, 1);
      expect((await trips.getById('trip-1'))!.revision, 1);

      // The pushed TRIP payload carries the spec §4.2 legs enrichment.
      final mutation =
          (adapter.requests.single.body!['mutations'] as List<dynamic>).single
              as Map<String, dynamic>;
      expect(mutation['base_revision'], 0);
      final payload = mutation['payload'] as Map<String, dynamic>;
      expect(payload['title'], 'BLR to SFO');
      expect(payload['home_iana_tz'], 'Asia/Kolkata');
      final legs = payload['legs'] as List<dynamic>;
      expect(legs, hasLength(1));
      final leg = legs.single as Map<String, dynamic>;
      expect(leg['origin_iata'], 'BLR');
      expect(leg['dest_iata'], 'SFO');
      expect(leg['dep_local_wall'], '2026-12-20T22:15');
    });

    test(
      '500 backs off retry_count/next_retry (30s doubling); ineligible rows are skipped',
      () async {
        await seedProfile();
        adapter.handler = (_) async => (
          500,
          <String, dynamic>{
            'error': {'code': 'INTERNAL', 'message': 'boom', 'retryable': true},
          },
        );
        final sync = makeSync();

        await expectLater(sync.pushOutbox(), throwsA(isA<SyncUnavailable>()));
        var row = (await outboxRows()).single;
        expect(row.retryCount, 1);
        expect(row.nextRetryUtcMs, nowMs + 30000);

        // Before next_retry the row is ineligible: no HTTP call, zero result.
        await sync.pushOutbox();
        expect(adapter.requests, hasLength(1));

        // At eligibility the second failure doubles the delay to 60 s.
        nowMs = row.nextRetryUtcMs;
        await expectLater(sync.pushOutbox(), throwsA(isA<SyncUnavailable>()));
        row = (await outboxRows()).single;
        expect(row.retryCount, 2);
        expect(row.nextRetryUtcMs, nowMs + 60000);
      },
    );

    test('offline transport failure surfaces typed SyncUnavailable and retains rows', () async {
      await seedProfile();
      adapter.handler = (request) async {
        throw DioException(
          requestOptions: RequestOptions(path: request.path),
          type: DioExceptionType.connectionError,
        );
      };

      await expectLater(makeSync().pushOutbox(), throwsA(isA<SyncUnavailable>()));
      final row = (await outboxRows()).single;
      expect(row.retryCount, 1);
      expect(row.nextRetryUtcMs, nowMs + 30000);
    });

    test('no auth token or empty base URL is typed-unavailable without any HTTP call', () async {
      await seedProfile();

      await expectLater(makeSync(token: null).pushOutbox(), throwsA(isA<SyncUnavailable>()));
      await expectLater(makeSync(baseUrl: '').pushOutbox(), throwsA(isA<SyncUnavailable>()));
      await expectLater(makeSync(token: null).pullChanges(null), throwsA(isA<SyncUnavailable>()));
      expect(adapter.requests, isEmpty);
    });

    test('pull applies a newer server PROFILE change without enqueueing an echo', () async {
      final profile = await seedProfile();
      // Simulate an already-synced profile: drain its outbox row.
      await db.delete(db.syncOutbox).go();
      adapter.handler = (_) async => (
        200,
        <String, dynamic>{
          'new_sync_cursor': 'cursor-9',
          'mutation_results': <dynamic>[],
          'server_changes': [
            {
              'entity_type': 'PROFILE',
              'entity_id': profile.id,
              'revision': 7,
              'payload': {
                'sleep_start_min': 1320,
                'sleep_end_min': 400,
                'chronotype': 'MODERATE_MORNING',
                'age_years': 35,
                'sex': 'FEMALE',
                'caffeine_metabolism': 'FAST',
              },
            },
          ],
        },
      );

      final result = await makeSync().pullChanges(null);

      expect(result.appliedCount, 1);
      expect(result.cursor, 'cursor-9');
      expect(cursorStore.cursor, 'cursor-9');
      final stored = (await profiles.get(profile.id))!;
      expect(stored.chronotype, 'MODERATE_MORNING');
      expect(stored.sleepStartMin, 1320);
      expect(stored.revision, 7);
      expect(await outboxRows(), isEmpty);
      // Pull piggybacks on POST /sync with no mutations (§4.2 has no pull GET).
      final body = adapter.requests.single.body!;
      expect(body['mutations'], isEmpty);
    });

    test('pull skips a stale server change (revision not newer than local)', () async {
      final profile = await seedProfile();
      await db.delete(db.syncOutbox).go();
      adapter.handler = (_) async => (
        200,
        <String, dynamic>{
          'new_sync_cursor': 'cursor-10',
          'mutation_results': <dynamic>[],
          'server_changes': [
            {
              'entity_type': 'PROFILE',
              'entity_id': profile.id,
              'revision': 1,
              'payload': {'chronotype': 'EXTREME_EVENING'},
            },
          ],
        },
      );

      final result = await makeSync().pullChanges(null);

      expect(result.appliedCount, 0);
      expect(result.skippedCount, 1);
      expect((await profiles.get(profile.id))!.chronotype, 'INTERMEDIATE');
    });

    test('pull skips incoming PROFILE with an invalid 4-12 h sleep window', () async {
      final profile = await seedProfile();
      await db.delete(db.syncOutbox).go();
      for (final window in [(0, 1410), (0, 180)]) {
        // 23.5 h and 3 h windows are outside the accepted 4-12 h range.
        adapter.handler = (_) async => (
          200,
          <String, dynamic>{
            'new_sync_cursor': 'cursor-invalid-${window.$1}-${window.$2}',
            'mutation_results': <dynamic>[],
            'server_changes': [
              {
                'entity_type': 'PROFILE',
                'entity_id': profile.id,
                'revision': 7,
                'payload': {
                  'sleep_start_min': window.$1,
                  'sleep_end_min': window.$2,
                  'chronotype': 'MODERATE_MORNING',
                  'age_years': 35,
                  'sex': 'FEMALE',
                },
              },
            ],
          },
        );

        final result = await makeSync().pullChanges(null);

        expect(result.appliedCount, 0);
        expect(result.skippedCount, 1);
        final stored = (await profiles.get(profile.id))!;
        expect(stored.sleepStartMin, 1380);
        expect(stored.sleepEndMin, 420);
        expect(stored.chronotype, 'INTERMEDIATE');
      }
    });

    test(
      'pull PROFILE with a foreign id adopts the local singleton, never a 2nd row (C1)',
      () async {
        final profile = await seedProfile();
        await db.delete(db.syncOutbox).go();
        adapter.handler = (_) async => (
          200,
          <String, dynamic>{
            'new_sync_cursor': 'cursor-foreign-profile',
            'mutation_results': <dynamic>[],
            'server_changes': [
              {
                'entity_type': 'PROFILE',
                'entity_id': 'profile-from-server',
                'revision': 7,
                'payload': {
                  'id': 'profile-from-server',
                  'sleep_start_min': 1320,
                  'sleep_end_min': 400,
                  'chronotype': 'MODERATE_MORNING',
                  'age_years': 35,
                  'sex': 'FEMALE',
                  'caffeine_metabolism': 'FAST',
                },
              },
            ],
          },
        );

        final result = await makeSync().pullChanges(null);

        expect(result.appliedCount, 1);
        final stored = (await profiles.getSingle())!;
        expect(stored.id, profile.id);
        expect(stored.chronotype, 'MODERATE_MORNING');
        expect(stored.sleepStartMin, 1320);
        expect(stored.revision, 7);
        expect(await profiles.get('profile-from-server'), isNull);
        expect(await db.select(db.userProfiles).get(), hasLength(1));
      },
    );

    test(
      'pull PROFILE with a foreign id and stale revision leaves singleton untouched (C1)',
      () async {
        final profile = await seedProfile();
        await db.delete(db.syncOutbox).go();
        adapter.handler = (_) async => (
          200,
          <String, dynamic>{
            'new_sync_cursor': 'cursor-foreign-stale',
            'mutation_results': <dynamic>[],
            'server_changes': [
              {
                'entity_type': 'PROFILE',
                'entity_id': 'profile-from-server',
                'revision': 1,
                'payload': {'chronotype': 'EXTREME_EVENING'},
              },
            ],
          },
        );

        final result = await makeSync().pullChanges(null);

        expect(result.appliedCount, 0);
        expect(result.skippedCount, 1);
        expect((await profiles.getSingle())!.id, profile.id);
        expect((await profiles.getSingle())!.chronotype, 'INTERMEDIATE');
        expect(await db.select(db.userProfiles).get(), hasLength(1));
      },
    );

    test('pull applies a TRIP change with dual-store legs, replacing the leg set', () async {
      await seedProfile();
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'BLR to SFO',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: _mustLeg())],
      );
      await db.delete(db.syncOutbox).go();
      adapter.handler = (_) async => (
        200,
        <String, dynamic>{
          'new_sync_cursor': 'cursor-11',
          'mutation_results': <dynamic>[],
          'server_changes': [
            {
              'entity_type': 'TRIP',
              'entity_id': 'trip-1',
              'revision': 3,
              'payload': {
                'title': 'BLR to LHR',
                'status': 'UPCOMING',
                'home_iana_tz': 'Asia/Kolkata',
                'profile_id': 'profile-1',
                'legs': [
                  {
                    'id': 'leg-new',
                    'leg_order': 0,
                    'origin_iata': 'BLR',
                    'dest_iata': 'LHR',
                    'dep_local_wall': '2026-12-20T09:30',
                    'arr_local_wall': '2026-12-20T15:00',
                    'dep_utc_ms': DateTime.utc(2026, 12, 20, 4).millisecondsSinceEpoch,
                    'arr_utc_ms': DateTime.utc(2026, 12, 20, 15).millisecondsSinceEpoch,
                    'dep_tz_offset_min': 330,
                    'arr_tz_offset_min': 0,
                    'tzdata_version': bundledTzdataVersion,
                    'status': 'SCHEDULED',
                  },
                ],
              },
            },
          ],
        },
      );

      final result = await makeSync().pullChanges(null);

      expect(result.appliedCount, 1);
      final stored = (await trips.getById('trip-1'))!;
      expect(stored.title, 'BLR to LHR');
      expect(stored.revision, 3);
      final legs = await trips.getLegsForTrip('trip-1');
      expect(legs, hasLength(1));
      expect(legs.single.destIata, 'LHR');
      expect(legs.single.depTzOffsetMin, 330);
      expect(await outboxRows(), isEmpty);
    });

    test('flight lookup maps the §4.1 response (first leg, walls + IANA zones)', () async {
      adapter.handler = (_) async => (
        200,
        <String, dynamic>{
          'carrier_iata': 'UA',
          'flight_number': '838',
          'legs': [
            {
              'origin_iata': 'NRT',
              'dest_iata': 'SFO',
              'dep_local_wall': '2026-12-20T17:15',
              'arr_local_wall': '2026-12-20T09:35',
              'origin_iana_tz': 'Asia/Tokyo',
              'dest_iana_tz': 'America/Los_Angeles',
              'status': 'SCHEDULED',
            },
          ],
          'source_updated_utc_ms': 1797750000000,
        },
      );
      final service = DioFlightLookupService(baseUrl: 'http://test.local', dio: _dioWith(adapter));

      final result = await service.lookup(carrier: 'UA', number: '838', depDate: '2026-12-20');

      expect(result.carrierIata, 'UA');
      expect(result.flightNumber, '838');
      expect(result.originIata, 'NRT');
      expect(result.destIata, 'SFO');
      expect(result.depLocalWall, '2026-12-20T17:15');
      expect(result.arrLocalWall, '2026-12-20T09:35');
      expect(result.originIanaTz, 'Asia/Tokyo');
      expect(result.destIanaTz, 'America/Los_Angeles');
      expect(adapter.requests.single.path, '/api/v1/flights/lookup');
      expect(adapter.requests.single.query['carrier'], 'UA');
      expect(adapter.requests.single.query['number'], '838');
      expect(adapter.requests.single.query['dep_date'], '2026-12-20');
    });

    test('flight lookup slow server surfaces typed FlightLookupTimeout', () async {
      adapter.handler = (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return (200, <String, dynamic>{'legs': <dynamic>[]});
      };
      final service = DioFlightLookupService(
        baseUrl: 'http://test.local',
        dio: _dioWith(adapter),
        timeout: const Duration(milliseconds: 50),
      );

      await expectLater(
        service.lookup(carrier: 'UA', number: '838', depDate: '2026-12-20'),
        throwsA(isA<FlightLookupTimeout>()),
      );
    });

    test('flight lookup offline and 5xx surface typed FlightLookupUnavailable', () async {
      final offline = DioFlightLookupService(baseUrl: 'http://test.local', dio: _dioWith(adapter));
      adapter.handler = (request) async {
        throw DioException(
          requestOptions: RequestOptions(path: request.path),
          type: DioExceptionType.connectionError,
        );
      };
      await expectLater(
        offline.lookup(carrier: 'UA', number: '838', depDate: '2026-12-20'),
        throwsA(isA<FlightLookupUnavailable>()),
      );

      adapter.handler = (_) async => (
        503,
        <String, dynamic>{
          'error': {'code': 'UNAVAILABLE', 'message': 'down', 'retryable': true},
        },
      );
      await expectLater(
        offline.lookup(carrier: 'UA', number: '838', depDate: '2026-12-20'),
        throwsA(isA<FlightLookupUnavailable>()),
      );

      final unconfigured = DioFlightLookupService(baseUrl: '', dio: _dioWith(adapter));
      await expectLater(
        unconfigured.lookup(carrier: 'UA', number: '838', depDate: '2026-12-20'),
        throwsA(isA<FlightLookupUnavailable>()),
      );
    });

    test('reference manifest parses §4.3 and is typed-unavailable when unconfigured', () async {
      adapter.handler = (_) async => (
        200,
        <String, dynamic>{
          'airports_update_available': true,
          'latest_airports_ver': 13,
          'delta_patch_url': 'https://cdn.example.com/ref/airports_12_to_13.json.gz',
          'sha256': 'e3b0c44298fc1c149afbf4c8996fb924',
          'tzdata_update_available': false,
        },
      );
      final service = DioReferenceManifestService(
        baseUrl: 'http://test.local',
        dio: _dioWith(adapter),
      );

      final manifest = await service.check(airportsVer: 12, tzdataVer: bundledTzdataVersion);

      expect(manifest.airportsUpdateAvailable, isTrue);
      expect(manifest.latestAirportsVer, 13);
      expect(manifest.deltaPatchUrl, contains('airports_12_to_13'));
      expect(manifest.sha256, startsWith('e3b0c442'));
      expect(manifest.tzdataUpdateAvailable, isFalse);
      expect(adapter.requests.single.path, '/api/v1/reference/manifest');
      expect(adapter.requests.single.query['airports_ver'].toString(), '12');
      expect(adapter.requests.single.query['tzdata_ver'], bundledTzdataVersion);

      final unconfigured = DioReferenceManifestService(baseUrl: '', dio: _dioWith(adapter));
      await expectLater(
        unconfigured.check(airportsVer: 12, tzdataVer: bundledTzdataVersion),
        throwsA(isA<ReferenceManifestUnavailable>()),
      );
    });

    test('survey telemetry: PII-stripped fields, stable per-survey Idempotency-Key', () async {
      await seedProfile();
      final plan = await seedPlan();
      final first = await surveys.submit(
        SurveyUpsert(
          planId: plan.id,
          jetLagSeverity: 3,
          selfAdherencePct: 80,
          usedMelatonin: true,
          notes: 'private note that must never leave the device unsanitised',
        ),
      );
      nowMs += 1000;
      final second = await surveys.submit(
        SurveyUpsert(
          planId: plan.id,
          jetLagSeverity: 5,
          selfAdherencePct: 40,
          usedMelatonin: false,
        ),
      );
      var attempts = 0;
      adapter.handler = (_) async {
        attempts++;
        // First attempt "loses the response" (500): the retry must reuse
        // the SAME Idempotency-Key (survey id) so the server can dedupe.
        if (attempts == 1) {
          return (
            500,
            <String, dynamic>{
              'error': {'code': 'INTERNAL', 'message': 'boom', 'retryable': true},
            },
          );
        }
        return (200, <String, dynamic>{'ok': true});
      };
      final sync = makeSync();

      expect(await sync.pushSurveyTelemetry(), 0);
      expect(adapter.requests, hasLength(1));
      expect(_header(adapter.requests[0].headers, 'Idempotency-Key'), first.id);
      expect(adapter.requests[0].path, '/api/v1/telemetry/surveys');

      expect(await sync.pushSurveyTelemetry(), 2);
      expect(adapter.requests, hasLength(3));
      expect(_header(adapter.requests[1].headers, 'Idempotency-Key'), first.id);
      expect(_header(adapter.requests[2].headers, 'Idempotency-Key'), second.id);

      final request = adapter.requests[1];
      // Anonymous endpoint (§4.4): no Authorization header even with a token.
      expect(_header(request.headers, 'Authorization'), isNull);
      final rows = request.body!['surveys'] as List<dynamic>;
      expect(rows, hasLength(1));
      final row = rows.single as Map<String, dynamic>;
      expect(row.keys.toSet(), {'severity', 'adherence', 'usedMelatonin', 'submittedAt'});
      expect(row['severity'], 3);
      expect(row['adherence'], 80);
      expect(row['usedMelatonin'], isTrue);
      expect(jsonEncode(request.body), isNot(contains('private note')));

      // In-memory dedupe: a second call on the same instance sends nothing.
      expect(await sync.pushSurveyTelemetry(), 0);
      expect(adapter.requests, hasLength(3));
    });

    test('retry after a lost response reuses the same Idempotency-Key (outbox id)', () async {
      await seedProfile();
      final outboxId = (await outboxRows()).single.id;
      var attempts = 0;
      adapter.handler = (_) async {
        attempts++;
        if (attempts == 1) {
          return (
            500,
            <String, dynamic>{
              'error': {'code': 'INTERNAL', 'message': 'boom', 'retryable': true},
            },
          );
        }
        return (
          200,
          <String, dynamic>{
            'new_sync_cursor': 'cursor-retry',
            'mutation_results': [
              {'outbox_id': outboxId, 'status': 'APPLIED', 'new_revision': 2},
            ],
            'server_changes': <dynamic>[],
          },
        );
      };
      final sync = makeSync();

      await expectLater(sync.pushOutbox(), throwsA(isA<SyncUnavailable>()));
      nowMs += 30000;
      final result = await sync.pushOutbox();

      expect(result.appliedCount, 1);
      expect(adapter.requests, hasLength(2));
      expect(_header(adapter.requests[0].headers, 'Idempotency-Key'), outboxId);
      expect(_header(adapter.requests[1].headers, 'Idempotency-Key'), outboxId);
      // Sequential one-mutation POSTs: spec-literal single-mutation bodies.
      for (final request in adapter.requests) {
        expect(request.body!['mutations'] as List<dynamic>, hasLength(1));
      }
    });

    test('LWW PROFILE conflict applies authoritative server fields and rebases', () async {
      await seedProfile();
      final outboxId = (await outboxRows()).single.id;
      adapter.handler = (_) async => (
        200,
        <String, dynamic>{
          'new_sync_cursor': 'cursor-lww',
          'mutation_results': [
            {'outbox_id': outboxId, 'status': 'CONFLICT_REVISION_MISMATCH', 'server_revision': 7},
          ],
          'server_changes': [
            {
              'entity_type': 'PROFILE',
              'entity_id': 'profile-1',
              'revision': 7,
              'payload': {
                'sleep_start_min': 1200,
                'sleep_end_min': 360,
                'chronotype': 'EXTREME_EVENING',
                'age_years': 40,
                'sex': 'FEMALE',
              },
            },
          ],
        },
      );

      final result = await makeSync().pushOutbox();

      expect(result.lwwConflictCount, 1);
      expect(await outboxRows(), isEmpty);
      final stored = (await profiles.get('profile-1'))!;
      // Field VALUES from the server wins — not just the revision number.
      expect(stored.chronotype, 'EXTREME_EVENING');
      expect(stored.sleepStartMin, 1200);
      expect(stored.sleepEndMin, 360);
      expect(stored.ageYears, 40);
      expect(stored.revision, 7);

      // The next local upsert bases on the adopted server revision (7).
      await profiles.upsert(
        ProfileUpsert(
          id: 'profile-1',
          sleepStartMin: stored.sleepStartMin,
          sleepEndMin: stored.sleepEndMin,
          chronotype: stored.chronotype,
          ageYears: stored.ageYears,
          sex: stored.sex,
        ),
      );
      expect((await profiles.get('profile-1'))!.revision, 8);
      final nextOutboxId = (await outboxRows()).single.id;
      adapter.handler = (_) async => (
        200,
        <String, dynamic>{
          'new_sync_cursor': 'cursor-next',
          'mutation_results': [
            {'outbox_id': nextOutboxId, 'status': 'APPLIED', 'new_revision': 8},
          ],
          'server_changes': <dynamic>[],
        },
      );
      await makeSync().pushOutbox();
      final mutation =
          (adapter.requests.last.body!['mutations'] as List<dynamic>).single
              as Map<String, dynamic>;
      expect(mutation['base_revision'], 7);
    });

    test('LWW PROFILE conflict with an invalid server window keeps local fields', () async {
      await seedProfile();
      final outboxId = (await outboxRows()).single.id;
      adapter.handler = (_) async => (
        200,
        <String, dynamic>{
          'new_sync_cursor': 'cursor-lww-invalid',
          'mutation_results': [
            {'outbox_id': outboxId, 'status': 'CONFLICT_REVISION_MISMATCH', 'server_revision': 7},
          ],
          'server_changes': [
            {
              'entity_type': 'PROFILE',
              'entity_id': 'profile-1',
              'revision': 7,
              'payload': {
                'sleep_start_min': 0,
                'sleep_end_min': 180,
                'chronotype': 'EXTREME_EVENING',
                'age_years': 40,
                'sex': 'FEMALE',
              },
            },
          ],
        },
      );

      final result = await makeSync().pushOutbox();

      expect(result.lwwConflictCount, 1);
      expect(await outboxRows(), isEmpty);
      final stored = (await profiles.get('profile-1'))!;
      // The invalid forced apply is rejected: local valid fields are kept.
      expect(stored.sleepStartMin, 1380);
      expect(stored.sleepEndMin, 420);
      expect(stored.chronotype, 'INTERMEDIATE');
      expect(stored.ageYears, 34);
    });

    test('LWW ADHERENCE conflict applies server adherence to the block row', () async {
      await seedProfile();
      await seedPlan(withBlock: true);
      await plans.updateAdherence('block-1', 'FOLLOWED');
      await drainOutboxExcept('ADHERENCE');

      final outboxId = (await outboxRows()).single.id;
      adapter.handler = (_) async => (
        200,
        <String, dynamic>{
          'new_sync_cursor': 'cursor-adh',
          'mutation_results': [
            {'outbox_id': outboxId, 'status': 'CONFLICT_REVISION_MISMATCH', 'server_revision': 3},
          ],
          'server_changes': [
            {
              'entity_type': 'ADHERENCE',
              'entity_id': 'block-1',
              'revision': 3,
              'payload': {
                'block_id': 'block-1',
                'plan_id': 'any-plan',
                'adherence_status': 'SKIPPED',
                'adherence_logged_ms': nowMs + 5000,
              },
            },
          ],
        },
      );

      final result = await makeSync().pushOutbox();

      expect(result.lwwConflictCount, 1);
      expect(await outboxRows(), isEmpty);
      final block = await (db.select(
        db.actionBlocks,
      )..where((row) => row.id.equals('block-1'))).getSingle();
      expect(block.adherenceStatus, 'SKIPPED');
      expect(block.adherenceLoggedMs, nowMs + 5000);
    });

    test('LWW SURVEY conflict upserts server fields onto the survey row', () async {
      await seedProfile();
      final plan = await seedPlan();
      final survey = await surveys.submit(
        SurveyUpsert(
          planId: plan.id,
          jetLagSeverity: 5,
          selfAdherencePct: 90,
          usedMelatonin: true,
          notes: 'local note',
        ),
      );
      await drainOutboxExcept('SURVEY');
      final outboxId = (await outboxRows()).single.id;
      adapter.handler = (_) async => (
        200,
        <String, dynamic>{
          'new_sync_cursor': 'cursor-survey',
          'mutation_results': [
            {'outbox_id': outboxId, 'status': 'CONFLICT_REVISION_MISMATCH', 'server_revision': 2},
          ],
          'server_changes': [
            {
              'entity_type': 'SURVEY',
              'entity_id': survey.id,
              'revision': 2,
              'payload': {
                'plan_id': plan.id,
                'jet_lag_severity': 2,
                'self_adherence_pct': 10,
                'used_melatonin': false,
                'notes': 'server note',
              },
            },
          ],
        },
      );

      final result = await makeSync().pushOutbox();

      expect(result.lwwConflictCount, 1);
      expect(await outboxRows(), isEmpty);
      final stored = (await surveys.latestForPlan(plan.id))!;
      expect(stored.jetLagSeverity, 2);
      expect(stored.selfAdherencePct, 10);
      expect(stored.usedMelatonin, 0);
      expect(stored.notes, 'server note');
    });

    test(
      'literal-spec 409 (details only server_revision) attributes to the sole mutation',
      () async {
        await seedProfile();
        adapter.handler = (_) async => (
          409,
          <String, dynamic>{
            'error': {
              'code': 'CONFLICT_REVISION_MISMATCH',
              'message': 'Trip revision 4 is stale; server is at revision 5.',
              'retryable': false,
              'details': {'server_revision': 5},
            },
          },
        );

        final result = await makeSync().pushOutbox();

        expect(result.lwwConflictCount, 1);
        expect(await outboxRows(), isEmpty);
        final stored = (await profiles.get('profile-1'))!;
        expect(stored.revision, 5);
        // No authoritative payload in the envelope: local fields kept (documented).
        expect(stored.chronotype, 'INTERMEDIATE');
      },
    );

    test('literal-spec 409 on TRIP without server payload retains the row', () async {
      await seedProfile();
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'BLR to SFO',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: _mustLeg())],
      );
      await drainOutboxExcept('TRIP');
      adapter.handler = (_) async => (
        409,
        <String, dynamic>{
          'error': {
            'code': 'CONFLICT_REVISION_MISMATCH',
            'message': 'Trip revision 1 is stale; server is at revision 4.',
            'retryable': false,
            'details': {'server_revision': 4},
          },
        },
      );

      final result = await makeSync().pushOutbox();

      expect(result.tripConflictCount, 1);
      expect(result.conflictedTripIds, ['trip-1']);
      final retained = await outboxRows();
      expect(retained, hasLength(1));
      expect(retained.single.retryCount, 1);
      expect((await trips.getById('trip-1'))!.title, 'BLR to SFO');
    });

    test('TRIP conflict applies server object then re-enqueues the local fork (no loop)', () async {
      await seedProfile();
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'Local trip',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: _mustLeg())],
      );
      await drainOutboxExcept('TRIP');
      var posts = 0;
      adapter.handler = (request) async {
        posts++;
        if (posts == 1) {
          return (
            200,
            <String, dynamic>{
              'new_sync_cursor': 'cursor-fork-1',
              'mutation_results': [
                {
                  'outbox_id':
                      ((request.body!['mutations'] as List<dynamic>).single
                          as Map<String, dynamic>)['outbox_id'],
                  'status': 'CONFLICT_REVISION_MISMATCH',
                  'server_revision': 4,
                },
              ],
              'server_changes': [
                {
                  'entity_type': 'TRIP',
                  'entity_id': 'trip-1',
                  'revision': 4,
                  'payload': {
                    'title': 'Server trip',
                    'status': 'UPCOMING',
                    'home_iana_tz': 'Asia/Kolkata',
                    'profile_id': 'profile-1',
                    'legs': [
                      {
                        'id': 'server-leg',
                        'leg_order': 0,
                        'origin_iata': 'BLR',
                        'dest_iata': 'LHR',
                        'dep_local_wall': '2026-12-20T09:30',
                        'arr_local_wall': '2026-12-20T15:00',
                      },
                    ],
                  },
                },
              ],
            },
          );
        }
        final mutation =
            (request.body!['mutations'] as List<dynamic>).single as Map<String, dynamic>;
        return (
          200,
          <String, dynamic>{
            'new_sync_cursor': 'cursor-fork-2',
            'mutation_results': [
              {'outbox_id': mutation['outbox_id'], 'status': 'APPLIED', 'new_revision': 5},
            ],
            'server_changes': <dynamic>[],
          },
        );
      };
      final sync = makeSync();

      final first = await sync.pushOutbox();
      expect(first.tripConflictCount, 1);
      expect(first.conflictedTripIds, ['trip-1']);
      final appliedTrip = (await trips.getById('trip-1'))!;
      expect(appliedTrip.title, 'Server trip');
      expect(appliedTrip.revision, 4);
      final serverLegs = await trips.getLegsForTrip('trip-1');
      expect(serverLegs.single.destIata, 'LHR');
      // Fork re-enqueued: exactly one pending TRIP row remains.
      final forkRows = await outboxRows();
      expect(forkRows, hasLength(1));
      expect(forkRows.single.entityId, 'trip-1');

      nowMs += 1000;
      final second = await sync.pushOutbox();
      expect(second.appliedCount, 1);
      expect(await outboxRows(), isEmpty);
      // The fork push bases on the server revision (4) and carries the
      // LOCAL fork fields/legs snapshotted before the server apply.
      final forkMutation =
          (adapter.requests.last.body!['mutations'] as List<dynamic>).single
              as Map<String, dynamic>;
      expect(forkMutation['base_revision'], 4);
      final forkPayload = forkMutation['payload'] as Map<String, dynamic>;
      expect(forkPayload['title'], 'Local trip');
      final forkLegs = forkPayload['legs'] as List<dynamic>;
      expect((forkLegs.single as Map<String, dynamic>)['dest_iata'], 'SFO');
      expect(_header(adapter.requests.last.headers, 'Idempotency-Key'), forkRows.single.id);

      // NEW-1a: fork APPLIED must reapply locally — after round 2 the
      // local DB holds the FORK content at the adopted revision (not the
      // server object overwritten during conflict resolution).
      final afterFork = (await trips.getById('trip-1'))!;
      expect(afterFork.title, 'Local trip');
      expect(afterFork.revision, 5);
      final forkLegsLocal = await trips.getLegsForTrip('trip-1');
      expect(forkLegsLocal.single.destIata, 'SFO');
      expect(forkLegsLocal.single.originIata, 'BLR');
    });

    test('NEW-1b: fork supersedes other pending rows for the same trip', () async {
      await seedProfile();
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'v1 title',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: _mustLeg())],
      );
      await trips.updateTrip(
        'trip-1',
        const TripUpsert(
          profileId: 'profile-1',
          title: 'v2 title',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: _returnLeg())],
      );
      await drainOutboxExcept('TRIP');
      expect(await outboxRows(), hasLength(2));

      var posts = 0;
      adapter.handler = (request) async {
        posts++;
        final mutation =
            (request.body!['mutations'] as List<dynamic>).single as Map<String, dynamic>;
        if (posts == 1) {
          return (
            200,
            <String, dynamic>{
              'new_sync_cursor': 'cursor-dup-1',
              'mutation_results': [
                {
                  'outbox_id': mutation['outbox_id'],
                  'status': 'CONFLICT_REVISION_MISMATCH',
                  'server_revision': 4,
                },
              ],
              'server_changes': [
                {
                  'entity_type': 'TRIP',
                  'entity_id': 'trip-1',
                  'revision': 4,
                  'payload': {
                    'title': 'Server trip',
                    'status': 'UPCOMING',
                    'home_iana_tz': 'Asia/Kolkata',
                    'profile_id': 'profile-1',
                    'legs': [
                      {
                        'id': 'server-leg',
                        'leg_order': 0,
                        'origin_iata': 'BLR',
                        'dest_iata': 'LHR',
                        'dep_local_wall': '2026-12-20T09:30',
                        'arr_local_wall': '2026-12-20T15:00',
                      },
                    ],
                  },
                },
              ],
            },
          );
        }
        return (
          200,
          <String, dynamic>{
            'new_sync_cursor': 'cursor-dup-2',
            'mutation_results': [
              {'outbox_id': mutation['outbox_id'], 'status': 'APPLIED', 'new_revision': 5},
            ],
            'server_changes': <dynamic>[],
          },
        );
      };
      final sync = makeSync();

      final first = await sync.pushOutbox();
      expect(first.tripConflictCount, 1);
      // Exactly ONE POST in round 1: the conflicted rev-1 row. The rev-2
      // row was superseded by the fork (never attempted), and the fork
      // itself pushes next round.
      expect(adapter.requests, hasLength(1));
      final pendingAfterConflict = await outboxRows();
      expect(pendingAfterConflict, hasLength(1));
      expect(pendingAfterConflict.single.entityId, 'trip-1');

      final second = await sync.pushOutbox();
      expect(second.appliedCount, 1);
      expect(adapter.requests, hasLength(2));
      // The round-2 request is the fork: based on the server revision (4)
      // and carrying the LATEST local state (v2 title + return legs) —
      // no duplicate/stale fork was ever pushed.
      final forkMutation =
          (adapter.requests.last.body!['mutations'] as List<dynamic>).single
              as Map<String, dynamic>;
      expect(forkMutation['base_revision'], 4);
      final forkPayload = forkMutation['payload'] as Map<String, dynamic>;
      expect(forkPayload['title'], 'v2 title');
      expect(
        ((forkPayload['legs'] as List<dynamic>).single as Map<String, dynamic>)['dest_iata'],
        'BLR',
      );
      expect(await outboxRows(), isEmpty);
      final stored = (await trips.getById('trip-1'))!;
      expect(stored.title, 'v2 title');
      expect(stored.revision, 5);
      expect((await trips.getLegsForTrip('trip-1')).single.destIata, 'BLR');
    });

    test('plain sequential APPLIED trip rows never revert newer local edits', () async {
      await seedProfile();
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'v1 title',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: _mustLeg())],
      );
      await trips.updateTrip(
        'trip-1',
        const TripUpsert(
          profileId: 'profile-1',
          title: 'v2 title',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: _returnLeg())],
      );
      await drainOutboxExcept('TRIP');
      adapter.handler = (request) async {
        final mutation =
            (request.body!['mutations'] as List<dynamic>).single as Map<String, dynamic>;
        return (
          200,
          <String, dynamic>{
            'new_sync_cursor': 'cursor-seq',
            'mutation_results': [
              {
                'outbox_id': mutation['outbox_id'],
                'status': 'APPLIED',
                'new_revision': (mutation['base_revision'] as int) + 1,
              },
            ],
            'server_changes': <dynamic>[],
          },
        );
      };

      final result = await makeSync().pushOutbox();

      expect(result.appliedCount, 2);
      expect(await outboxRows(), isEmpty);
      final stored = (await trips.getById('trip-1'))!;
      expect(stored.title, 'v2 title');
      expect(stored.revision, 2);
      expect((await trips.getLegsForTrip('trip-1')).single.destIata, 'BLR');
    });

    test(
      'pull resolves spec-shaped TRIP legs via airport tz; bad leg holds revision+cursor',
      () async {
        await seedProfile();
        await trips.createTrip(
          const TripUpsert(
            id: 'trip-1',
            profileId: 'profile-1',
            title: 'BLR to SFO',
            status: 'UPCOMING',
            homeIanaTz: 'Asia/Kolkata',
          ),
          legs: [LegUpsert(legOrder: 0, resolved: _mustLeg())],
        );
        await db.delete(db.syncOutbox).go();
        Map<String, dynamic> specLeg(String origin, String dest) => <String, dynamic>{
          'id': 'spec-leg',
          'leg_order': 0,
          'origin_iata': origin,
          'dest_iata': dest,
          'dep_local_wall': '2026-12-20T09:30',
          'arr_local_wall': '2026-12-20T15:00',
        };
        adapter.handler = (_) async => (
          200,
          <String, dynamic>{
            'new_sync_cursor': 'cursor-spec-1',
            'mutation_results': <dynamic>[],
            'server_changes': [
              {
                'entity_type': 'TRIP',
                'entity_id': 'trip-1',
                'revision': 3,
                'payload': {
                  'title': 'BLR to LHR',
                  'status': 'UPCOMING',
                  'home_iana_tz': 'Asia/Kolkata',
                  'profile_id': 'profile-1',
                  'legs': [specLeg('BLR', 'LHR')],
                },
              },
            ],
          },
        );

        final applied = await makeSync().pullChanges(null);
        expect(applied.appliedCount, 1);
        expect(applied.errorCount, 0);
        expect(cursorStore.cursor, 'cursor-spec-1');
        final legs = await trips.getLegsForTrip('trip-1');
        expect(legs.single.destIata, 'LHR');
        // 09:30 IST == 04:00 UTC; 15:00 GMT (London in Dec) == 15:00 UTC.
        expect(legs.single.depUtcMs, DateTime.utc(2026, 12, 20, 4).millisecondsSinceEpoch);
        expect(legs.single.arrUtcMs, DateTime.utc(2026, 12, 20, 15).millisecondsSinceEpoch);
        expect(legs.single.depTzOffsetMin, 330);
        expect(legs.single.arrTzOffsetMin, 0);

        // Unresolvable leg (unknown origin airport): no revision/cursor advance.
        adapter.handler = (_) async => (
          200,
          <String, dynamic>{
            'new_sync_cursor': 'cursor-spec-2',
            'mutation_results': <dynamic>[],
            'server_changes': [
              {
                'entity_type': 'TRIP',
                'entity_id': 'trip-1',
                'revision': 4,
                'payload': {
                  'title': 'Nowhere trip',
                  'status': 'UPCOMING',
                  'home_iana_tz': 'Asia/Kolkata',
                  'profile_id': 'profile-1',
                  'legs': [specLeg('XXX', 'LHR')],
                },
              },
            ],
          },
        );
        final failed = await makeSync().pullChanges(null);
        expect(failed.appliedCount, 0);
        expect(failed.errorCount, 1);
        expect(failed.cursor, 'cursor-spec-1');
        expect(cursorStore.cursor, 'cursor-spec-1');
        final stored = (await trips.getById('trip-1'))!;
        expect(stored.title, 'BLR to LHR');
        expect(stored.revision, 3);
        expect((await trips.getLegsForTrip('trip-1')).single.destIata, 'LHR');
      },
    );

    test('pull defers entities with pending local edits and holds the cursor', () async {
      final profile = await seedProfile();
      // The PROFILE outbox row from seeding stays pending (unsynced edit).
      adapter.handler = (_) async => (
        200,
        <String, dynamic>{
          'new_sync_cursor': 'cursor-deferred',
          'mutation_results': <dynamic>[],
          'server_changes': [
            {
              'entity_type': 'PROFILE',
              'entity_id': profile.id,
              'revision': 7,
              'payload': {
                'sleep_start_min': 1200,
                'sleep_end_min': 360,
                'chronotype': 'EXTREME_EVENING',
                'age_years': 40,
                'sex': 'FEMALE',
              },
            },
          ],
        },
      );

      final result = await makeSync().pullChanges(null);

      expect(result.appliedCount, 0);
      expect(result.deferredCount, 1);
      expect(result.cursor, isNull);
      expect(cursorStore.cursor, isNull);
      final stored = (await profiles.get(profile.id))!;
      expect(stored.sleepStartMin, 1380);
      expect(stored.chronotype, 'INTERMEDIATE');
      expect(stored.revision, 1);
    });

    test('pull applies a TRIP DELETE as a local tombstone', () async {
      await seedProfile();
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'BLR to SFO',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );
      await db.delete(db.syncOutbox).go();
      adapter.handler = (_) async => (
        200,
        <String, dynamic>{
          'new_sync_cursor': 'cursor-del',
          'mutation_results': <dynamic>[],
          'server_changes': [
            {
              'entity_type': 'TRIP',
              'entity_id': 'trip-1',
              'operation': 'DELETE',
              'revision': 5,
              'payload': <String, dynamic>{},
            },
          ],
        },
      );

      final result = await makeSync().pullChanges(null);

      expect(result.appliedCount, 1);
      expect(await trips.getById('trip-1'), isNull);
      final tombstone = (await trips.getById('trip-1', includeDeleted: true))!;
      expect(tombstone.revision, 5);
      expect(tombstone.deletedAtUtcMs, isNotNull);
    });

    test('trip outbox payload snapshots legs at mutation time (I7)', () async {
      await seedProfile();
      await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'Outbound',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: _mustLeg())],
      );
      await trips.updateTrip(
        'trip-1',
        const TripUpsert(
          profileId: 'profile-1',
          title: 'Rewritten',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: _returnLeg())],
      );

      final rows =
          await (db.select(db.syncOutbox)
                ..where((row) => row.entityType.equals('TRIP'))
                ..orderBy([(row) => OrderingTerm.asc(row.createdAtUtcMs)]))
              .get();
      expect(rows, hasLength(2));
      final firstPayload = jsonDecode(rows[0].payloadJson) as Map<String, dynamic>;
      expect(firstPayload['revision'], 1);
      final firstLegs = firstPayload['legs'] as List<dynamic>;
      expect((firstLegs.single as Map<String, dynamic>)['destIata'], 'SFO');
      final secondPayload = jsonDecode(rows[1].payloadJson) as Map<String, dynamic>;
      expect(secondPayload['revision'], 2);
      final secondLegs = secondPayload['legs'] as List<dynamic>;
      expect((secondLegs.single as Map<String, dynamic>)['destIata'], 'BLR');
    });

    test('sync trigger pushes best-effort and surfaces conflicted trips (I4)', () async {
      final fake = _CountingSyncService()
        ..result = const SyncPushResult(
          appliedCount: 0,
          lwwConflictCount: 0,
          tripConflictCount: 1,
          failedCount: 0,
          serverChangesApplied: 0,
          serverChangesDeferred: 0,
          serverChangesErrors: 0,
          conflictedTripIds: ['trip-9'],
          newCursor: 'cursor-trigger',
        );
      final container = ProviderContainer(overrides: [syncServiceProvider.overrideWithValue(fake)]);
      addTearDown(container.dispose);

      await container.read(syncTriggerProvider)();
      expect(fake.pushes, 1);
      expect(container.read(syncConflictedTripIdsProvider), ['trip-9']);

      // Typed unavailable is offline-normal: swallowed by the trigger.
      fake.error = const SyncUnavailable('offline');
      await container.read(syncTriggerProvider)();
      expect(fake.pushes, 2);
    });

    testWidgets('app resume triggers a sync push (I4)', (tester) async {
      final fake = _CountingSyncService();
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            airportDatabaseProvider.overrideWithValue(airportDb),
            syncServiceProvider.overrideWithValue(fake),
          ],
          child: const JetlagManagerApp(),
        ),
      );
      await _settle(tester);

      await tester.runAsync(() async {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();

      expect(fake.pushes, greaterThanOrEqualTo(1));
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      });
    });

    testWidgets('timeline shows the sync conflict banner for conflicted trips (I4)', (
      tester,
    ) async {
      final profile = await seedProfile();
      final trip = await trips.createTrip(
        TripUpsert(
          profileId: profile.id,
          title: 'BLR to SFO',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: _mustLeg())],
      );
      await plans.savePlan(
        PlanUpsert(
          tripId: trip.id,
          segmentType: 'OUTBOUND',
          strategy: 'SHIFT_ADVANCE',
          engineVersion: 'test-engine',
          profileSnapshotJson: '{}',
          horizonStartUtcMs: nowMs,
          horizonEndUtcMs: nowMs + 1000,
        ),
      );
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            airportDatabaseProvider.overrideWithValue(airportDb),
            nowUtcMsProvider.overrideWithValue(() => nowMs),
            syncConflictedTripIdsProvider.overrideWith((ref) => [trip.id]),
            routerProvider.overrideWithValue(
              createAppRouter(
                hasProfile: () async => await ProfileRepository(db).getSingle() != null,
                initialLocation: '/trips/${trip.id}/plan',
              ),
            ),
          ],
          child: const JetlagManagerApp(),
        ),
      );
      await _settle(tester);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();
      await _settle(tester);

      expect(_byId('sync_conflict_banner'), findsOneWidget);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      });
    });
  });
}
