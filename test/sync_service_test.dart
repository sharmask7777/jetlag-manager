import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/core/plan_controller.dart';
import 'package:jetlag_manager/core/time/dst_validation.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/survey_repository.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/data/sync/flight_lookup_service.dart';
import 'package:jetlag_manager/data/sync/reference_manifest_service.dart';
import 'package:jetlag_manager/data/sync/sync_service.dart';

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
        authTokenProvider: () => token,
        dio: _dioWith(adapter),
        nowUtcMs: () => nowMs,
        cursorStore: cursorStore,
        deviceId: 'device-1',
      );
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
      profiles = ProfileRepository(db, nowUtcMs: () => nowMs, newId: nextId);
      trips = TripRepository(db, nowUtcMs: () => nowMs, newId: nextId);
      plans = PlanRepository(db, nowUtcMs: () => nowMs, newId: nextId);
      surveys = SurveyRepository(db, nowUtcMs: () => nowMs, newId: nextId);
      adapter = _FakeAdapter((_) async => (200, <String, dynamic>{}));
      cursorStore = InMemorySyncCursorStore();
      addTearDown(db.close);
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
        expect(_header(request.headers, 'X-Client-Engine-Version'), planEngineVersion);
        expect(_header(request.headers, 'X-Tzdata-Version'), bundledTzdataVersion);
        expect(_header(request.headers, 'Idempotency-Key'), outboxId);
        final body = request.body!;
        expect(body['device_id'], 'device-1');
        expect(body['last_sync_cursor'], isNull);
        final mutations = body['mutations'] as List<dynamic>;
        expect(mutations, hasLength(1));
        final mutation = mutations.single as Map<String, dynamic>;
        expect(mutation['outbox_id'], outboxId);
        expect(mutation['idempotency_key'], outboxId);
        expect(mutation['entity_type'], 'PROFILE');
        expect(mutation['entity_id'], 'profile-1');
        expect(mutation['operation'], 'UPSERT');
        expect(mutation['base_revision'], 0);
        final payload = mutation['payload'] as Map<String, dynamic>;
        expect(payload['sleep_start_min'], 1380);
        expect(payload['chronotype'], 'INTERMEDIATE');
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

    test('survey telemetry uploads only the PII-stripped fields, once per instance', () async {
      await seedProfile();
      final trip = await trips.createTrip(
        const TripUpsert(
          id: 'trip-1',
          profileId: 'profile-1',
          title: 'BLR to SFO',
          status: 'COMPLETED',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );
      final plan = await plans.savePlan(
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
      await surveys.submit(
        SurveyUpsert(
          planId: plan.id,
          jetLagSeverity: 3,
          selfAdherencePct: 80,
          usedMelatonin: true,
          notes: 'private note that must never leave the device unsanitised',
        ),
      );
      adapter.handler = (_) async => (200, <String, dynamic>{'ok': true});
      final sync = makeSync();

      final uploaded = await sync.pushSurveyTelemetry();
      final request = adapter.requests.single;
      expect(uploaded, 1);
      expect(request.path, '/api/v1/telemetry/surveys');
      // Anonymous endpoint (§4.4): no Authorization header even with a token.
      expect(_header(request.headers, 'Authorization'), isNull);
      final rows = request.body!['surveys'] as List<dynamic>;
      expect(rows, hasLength(1));
      final row = rows.single as Map<String, dynamic>;
      expect(row.keys.toSet(), {'severity', 'adherence', 'usedMelatonin', 'submittedAt'});
      expect(row['severity'], 3);
      expect(row['adherence'], 80);
      expect(row['usedMelatonin'], isTrue);
      expect(row['submittedAt'], nowMs);
      expect(jsonEncode(request.body), isNot(contains('private note')));

      // In-memory dedupe: a second call on the same instance sends nothing.
      expect(await sync.pushSurveyTelemetry(), 0);
      expect(adapter.requests, hasLength(1));
    });
  });
}
