import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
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
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/data/sync/flight_lookup_service.dart';
import 'package:jetlag_manager/features/trip_builder/ticket_ocr_service.dart';
import 'package:jetlag_manager/features/trip_builder/trip_builder_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3pkg;

Finder byId(String id) =>
    find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.identifier == id);

const _twoLegOcrText = '''
AI 101
BLR → LHR
24 Dec 2026 09:30 14:00
BA 118
LHR → JFK
24 Dec 2026 18:00 21:00''';

const _twoLegOcrLines = [
  'AI 101',
  'BLR → LHR',
  '24 Dec 2026 09:30 14:00',
  'BA 118',
  'LHR → JFK',
  '24 Dec 2026 18:00 21:00',
];

String saveErrorText(WidgetTester tester) {
  final finder = find.descendant(of: byId('trip_save_error'), matching: find.byType(Text));
  return tester.widget<Text>(finder).data ?? '';
}

/// Bounded pumpAndSettle: the unbounded default (10 fake minutes) turns a
/// never-settling frame schedule into a multi-minute real-time hang.
Future<void> settle(WidgetTester tester) {
  return tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 30),
  );
}

/// ensureVisible's scroll animation is ticker-driven, so awaiting it
/// without pumping deadlocks in fake-async when the target sits below
/// the fold (the second leg form, trip_save). Kick it off, pump until
/// settled, then await its completion.
Future<void> ensureVisibleSlow(WidgetTester tester, Finder finder) async {
  final visible = tester.ensureVisible(finder);
  await settle(tester);
  await visible;
}

Future<void> tapId(WidgetTester tester, String id) async {
  final finder = byId(id);
  await ensureVisibleSlow(tester, finder);
  await tester.tap(finder);
  await settle(tester);
}

Future<void> enterByKey(WidgetTester tester, String key, String text) async {
  final finder = find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.byType(EditableText),
  );
  await ensureVisibleSlow(tester, finder);
  await tester.enterText(finder, text);
  await settle(tester);
}

String fieldText(WidgetTester tester, String key) {
  // EditableText sits below both TextFormField (keyed) and plain TextField
  // (keyed) subtrees, so this works for every field kind in the builder.
  return tester
      .widget<EditableText>(
        find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(EditableText)),
      )
      .controller
      .text;
}

AirportDatabase makeAirportDb() {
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
      " ('JFK','KJFK','John F. Kennedy International','New York','US',40.6413,-73.7781,'America/New_York',1),"
      " ('LHR','EGLL','London Heathrow','London','GB',51.47,-0.4543,'Europe/London',1),"
      " ('NRT','RJAA','Narita International','Narita','JP',35.772,140.3929,'Asia/Tokyo',1),"
      " ('CHT',NULL,'Tuuta Airport','Chatham Islands','NZ',-43.8,-176.5,'Pacific/Chatham',1);",
    );
  return AirportDatabase(NativeDatabase.opened(raw, enableMigrations: false));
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

final class _FailingTripRepository extends TripRepository {
  new(super.db);

  @override
  Stream<List<Trip>> watchActiveTrips() => Stream<List<Trip>>.error(StateError('boom'));
}

final class _ThrowingTripRepository extends TripRepository {
  new(super.db);

  @override
  Future<Trip> createTrip(TripUpsert value, {List<LegUpsert> legs = const []}) {
    throw StateError('db locked');
  }
}

final class _SlowTripRepository extends TripRepository {
  new(super.db, {required this.delay});

  final Duration delay;
  int createCalls = 0;

  @override
  Future<Trip> createTrip(TripUpsert value, {List<LegUpsert> legs = const []}) async {
    createCalls++;
    await Future<void>.delayed(delay);
    return await super.createTrip(value, legs: legs);
  }
}

final class _ThrowingProfileRepository extends ProfileRepository {
  new(super.db);

  @override
  Future<UserProfile?> getSingle() {
    throw StateError('profile read failed');
  }
}

void main() {
  late AppDatabase db;
  late AirportDatabase airportDb;
  late UserProfile profile;

  setUp(() async {
    db = AppDatabase.memory();
    airportDb = makeAirportDb();
    addTearDown(db.close);
    addTearDown(airportDb.close);
    profile = await ProfileRepository(db).upsert(
      const ProfileUpsert(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: 'INTERMEDIATE',
        ageYears: 30,
        sex: 'FEMALE',
      ),
    );
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    String initialLocation = '/trips/new',
    FlightLookupService? lookupService,
    Duration? lookupTimeout,
    List<Override> extraOverrides = const [],
  }) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          airportDatabaseProvider.overrideWithValue(airportDb),
          routerProvider.overrideWithValue(
            createAppRouter(
              hasProfile: () async => await ProfileRepository(db).getSingle() != null,
              initialLocation: initialLocation,
            ),
          ),
          if (lookupService != null) flightLookupServiceProvider.overrideWithValue(lookupService),
          if (lookupTimeout != null) flightLookupTimeoutProvider.overrideWithValue(lookupTimeout),
          ...extraOverrides,
        ],
        child: const JetlagManagerApp(),
      ),
    );
    await settle(tester);
    // Drain pending drift-stream timers before the binding's invariant
    // check: unmount the tree (cancels the trips stream subscription),
    // then advance fake time so any scheduled dispatch timer fires.
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  Future<void> enterLeg(
    WidgetTester tester, {
    required String origin,
    required String dest,
    required String dep,
    required String arr,
  }) async {
    await tapId(tester, 'trip_add_leg');
    await enterByKey(tester, 'leg_origin', origin);
    await enterByKey(tester, 'leg_dest', dest);
    await enterByKey(tester, 'leg_dep_wall', dep);
    await enterByKey(tester, 'leg_arr_wall', arr);
    await tapId(tester, 'leg_save');
  }

  Future<void> enterDefaultLeg(WidgetTester tester) => enterLeg(
    tester,
    origin: 'BLR',
    dest: 'SFO',
    dep: '2026-12-20T22:15',
    arr: '2026-12-21T01:45',
  );

  group('trip list', () {
    testWidgets('empty list shows create button that opens the builder', (tester) async {
      await pumpApp(tester, initialLocation: '/trips');

      expect(find.text('No trips yet'), findsOneWidget);
      expect(find.text('Create a trip to generate your first plan.'), findsOneWidget);
      await tapId(tester, 'trips_create');
      expect(find.byKey(const ValueKey('trip_title')), findsOneWidget);
    });

    testWidgets('trips list humanizes status', (tester) async {
      await TripRepository(db).createTrip(
        TripUpsert(
          profileId: profile.id,
          title: 'Humanized trip',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );

      await pumpApp(tester, initialLocation: '/trips');

      expect(find.textContaining('UPCOMING'), findsNothing);
      expect(find.textContaining('Upcoming'), findsWidgets);
      expect(find.text('Upcoming · Home Asia/Kolkata'), findsOneWidget);
    });

    testWidgets('lists active trips only and opens a trip for editing', (tester) async {
      final trips = TripRepository(db);
      final active = await trips.createTrip(
        TripUpsert(
          profileId: profile.id,
          title: 'BLR to SFO',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: mustLeg())],
      );
      final deleted = await trips.createTrip(
        TripUpsert(
          profileId: profile.id,
          title: 'Deleted trip',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );
      await trips.softDelete(deleted.id);

      await pumpApp(tester, initialLocation: '/trips');
      expect(find.text('BLR to SFO'), findsOneWidget);
      expect(find.text('Deleted trip'), findsNothing);

      await tester.tap(find.text('BLR to SFO'));
      await settle(tester);
      expect(fieldText(tester, 'trip_title'), 'BLR to SFO');
      expect(byId('saved_leg_0'), findsOneWidget);
      expect(find.text('OUTBOUND'), findsOneWidget);
      expect(active.id, isNotEmpty);
    });

    testWidgets('stream error shows a load failure message', (tester) async {
      await pumpApp(
        tester,
        initialLocation: '/trips',
        extraOverrides: [tripRepositoryProvider.overrideWithValue(_FailingTripRepository(db))],
      );

      expect(find.textContaining('Could not load trips'), findsOneWidget);
    });
  });

  group('create trip with legs (FR-03)', () {
    testWidgets('two legs persist wall + UTC + offsets + tzdata version', (tester) async {
      await pumpApp(tester);
      await enterByKey(tester, 'trip_title', 'Winter trip');
      await enterDefaultLeg(tester);
      await enterLeg(
        tester,
        origin: 'SFO',
        dest: 'BLR',
        dep: '2026-12-27T14:05',
        arr: '2026-12-28T22:35',
      );

      expect(byId('saved_leg_0'), findsOneWidget);
      expect(byId('saved_leg_1'), findsOneWidget);
      // The return departs ~6 days after arrival (>36h layover), so the
      // preview splits it into a HOMEBOUND segment (FR-05).
      expect(find.text('OUTBOUND'), findsOneWidget);
      expect(find.text('HOMEBOUND'), findsOneWidget);

      await tapId(tester, 'trip_save');
      expect(find.text('Winter trip'), findsOneWidget);

      final trips = await TripRepository(db).listActive();
      expect(trips.single.title, 'Winter trip');
      expect(trips.single.homeIanaTz, isNotEmpty);
      final legs = await TripRepository(db).getLegsForTrip(trips.single.id);
      expect(legs, hasLength(2));
      expect(legs.first.originIata, 'BLR');
      expect(legs.first.destIata, 'SFO');
      expect(legs.first.depLocalWall, '2026-12-20T22:15');
      expect(legs.first.arrLocalWall, '2026-12-21T01:45');
      // 22:15 IST (+05:30) = 16:45Z; 01:45 PST (-08:00) = 09:45Z next day.
      expect(legs.first.depUtcMs, DateTime.utc(2026, 12, 20, 16, 45).millisecondsSinceEpoch);
      expect(legs.first.arrUtcMs, DateTime.utc(2026, 12, 21, 9, 45).millisecondsSinceEpoch);
      expect(legs.first.depTzOffsetMin, 330);
      expect(legs.first.arrTzOffsetMin, -480);
      expect(legs.first.tzdataVersion, bundledTzdataVersion);
      expect(legs.last.originIata, 'SFO');
      expect(legs.last.depTzOffsetMin, -480);
      expect(legs.last.arrTzOffsetMin, 330);
    });

    testWidgets('trip save validation: title, home timezone, at least one leg', (tester) async {
      await pumpApp(tester);

      await tapId(tester, 'trip_save');
      expect(find.text('Enter a trip title'), findsOneWidget);

      await enterByKey(tester, 'trip_title', 'Some trip');
      await enterByKey(tester, 'trip_home_tz', 'Nowhere/Special');
      await tapId(tester, 'trip_save');
      expect(find.textContaining('valid IANA timezone'), findsOneWidget);

      await enterByKey(tester, 'trip_home_tz', 'Asia/Kolkata');
      await tapId(tester, 'trip_save');
      expect(find.text('Add at least one flight leg'), findsOneWidget);
      expect(await TripRepository(db).listActive(), isEmpty);
    });

    testWidgets('builder without a profile cannot save', (tester) async {
      final emptyDb = AppDatabase.memory();
      addTearDown(emptyDb.close);
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(emptyDb),
            airportDatabaseProvider.overrideWithValue(airportDb),
          ],
          child: const MaterialApp(home: TripBuilderScreen()),
        ),
      );
      await settle(tester);

      await enterByKey(tester, 'trip_title', 'No profile trip');
      await enterDefaultLeg(tester);
      await tapId(tester, 'trip_save');
      expect(find.textContaining('profile first'), findsOneWidget);
      expect(await TripRepository(emptyDb).listActive(), isEmpty);
    });

    testWidgets('saved leg can be removed and the leg form can be cancelled', (tester) async {
      await pumpApp(tester);
      await enterDefaultLeg(tester);
      expect(byId('saved_leg_0'), findsOneWidget);

      await tapId(tester, 'leg_remove_0');
      expect(byId('saved_leg_0'), findsNothing);

      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_origin', 'BLR');
      await tapId(tester, 'leg_cancel');
      expect(find.byKey(const ValueKey('leg_origin')), findsNothing);
      expect(byId('trip_add_leg'), findsOneWidget);
    });

    testWidgets('the 13th leg is blocked at the 12-leg maximum', (tester) async {
      await pumpApp(tester);
      for (var i = 0; i < 12; i++) {
        await enterDefaultLeg(tester);
      }

      expect(byId('saved_leg_11'), findsOneWidget);
      expect(find.textContaining('Maximum of 12 legs'), findsOneWidget);
      final addButton = tester.widget<FilledButton>(
        find.descendant(of: byId('trip_add_leg'), matching: find.byType(FilledButton)),
      );
      expect(addButton.onPressed, isNull);
      expect(find.byKey(const ValueKey('leg_origin')), findsNothing);
    });
  });

  group('ticket scan (Task 7)', () {
    List<Override> scanOverrides(FakeTicketOcrService ocr) => [
      ticketOcrServiceProvider.overrideWithValue(ocr),
      nowUtcMsProvider.overrideWithValue(() => DateTime.utc(2026, 12, 20).millisecondsSinceEpoch),
    ];

    testWidgets('multi-leg scan adds selected legs once and persists them', (tester) async {
      final ocr = FakeTicketOcrService(
        result: const TicketOcrSuccess(rawText: _twoLegOcrText, lines: _twoLegOcrLines),
      );
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));
      await enterByKey(tester, 'trip_title', 'Scanned trip');

      await tapId(tester, 'trip_scan_ticket');
      expect(ocr.callCount, 1);
      expect(byId('scan_review_leg_0'), findsOneWidget);
      expect(byId('scan_review_leg_1'), findsOneWidget);

      await tapId(tester, 'scan_review_add');
      expect(byId('scan_review_add'), findsNothing);
      expect(byId('saved_leg_0'), findsOneWidget);
      expect(byId('saved_leg_1'), findsOneWidget);
      expect(find.text('BLR → LHR'), findsOneWidget);
      expect(find.text('LHR → JFK'), findsOneWidget);

      final scanButton = tester.widget<FilledButton>(
        find.descendant(of: byId('trip_scan_ticket'), matching: find.byType(FilledButton)),
      );
      expect(scanButton.onPressed, isNotNull);

      await tapId(tester, 'trip_save');
      final trips = await TripRepository(db).listActive();
      final legs = await TripRepository(db).getLegsForTrip(trips.single.id);
      expect(legs, hasLength(2));
      expect(legs.first.originIata, 'BLR');
      expect(legs.first.destIata, 'LHR');
      expect(legs.first.carrierIata, 'AI');
      expect(legs.first.flightNumber, '101');
      expect(legs.last.originIata, 'LHR');
      expect(legs.last.destIata, 'JFK');
      expect(legs.last.carrierIata, 'BA');
      expect(legs.last.flightNumber, '118');
    });

    testWidgets('scan-first fills an untouched home timezone from the first scanned leg', (
      tester,
    ) async {
      final ocr = FakeTicketOcrService(
        result: const TicketOcrSuccess(rawText: _twoLegOcrText, lines: _twoLegOcrLines),
      );
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));

      await tapId(tester, 'trip_scan_ticket');
      await tapId(tester, 'scan_review_add');

      expect(byId('saved_leg_0'), findsOneWidget);
      expect(fieldText(tester, 'trip_home_tz'), 'Asia/Kolkata');
    });

    testWidgets('a user-edited home timezone is not overwritten by a scanned leg', (tester) async {
      final ocr = FakeTicketOcrService(
        result: const TicketOcrSuccess(rawText: _twoLegOcrText, lines: _twoLegOcrLines),
      );
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));
      await enterByKey(tester, 'trip_home_tz', 'Europe/Paris');

      await tapId(tester, 'trip_scan_ticket');
      await tapId(tester, 'scan_review_add');

      expect(byId('saved_leg_0'), findsOneWidget);
      expect(fieldText(tester, 'trip_home_tz'), 'Europe/Paris');
    });

    testWidgets('scan cancel leaves existing legs untouched and shows no error', (tester) async {
      final ocr = FakeTicketOcrService();
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));
      await enterDefaultLeg(tester);

      await tapId(tester, 'trip_scan_ticket');
      expect(ocr.callCount, 1);
      expect(byId('scan_review_leg_0'), findsNothing);
      expect(byId('trip_save_error'), findsNothing);
      expect(byId('saved_leg_0'), findsOneWidget);
      final scanButton = tester.widget<FilledButton>(
        find.descendant(of: byId('trip_scan_ticket'), matching: find.byType(FilledButton)),
      );
      expect(scanButton.onPressed, isNotNull);
    });

    testWidgets('permission denied shows inline message and manual entry still works', (
      tester,
    ) async {
      final ocr = FakeTicketOcrService(result: const TicketOcrPermissionDenied());
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));
      await enterDefaultLeg(tester);

      await tapId(tester, 'trip_scan_ticket');
      expect(byId('scan_review_leg_0'), findsNothing);
      expect(byId('trip_save_error'), findsOneWidget);
      final message = saveErrorText(tester).toLowerCase();
      expect(message, contains('camera'));
      expect(message, contains('permission'));
      expect(message, contains('manual'));
      expect(byId('saved_leg_0'), findsOneWidget);

      await enterLeg(
        tester,
        origin: 'SFO',
        dest: 'BLR',
        dep: '2026-12-21T13:45',
        arr: '2026-12-22T22:35',
      );
      expect(byId('saved_leg_0'), findsOneWidget);
      expect(byId('saved_leg_1'), findsOneWidget);
      expect(byId('trip_save_error'), findsNothing);
    });

    testWidgets('unavailable scan shows reason inline and preserves existing legs', (tester) async {
      final ocr = FakeTicketOcrService(result: const TicketOcrUnavailable('no camera'));
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));
      await enterDefaultLeg(tester);

      await tapId(tester, 'trip_scan_ticket');
      expect(byId('scan_review_leg_0'), findsNothing);
      expect(byId('trip_save_error'), findsOneWidget);
      final message = saveErrorText(tester);
      expect(message.toLowerCase(), contains('unavailable'));
      expect(message, contains('no camera'));
      expect(message.toLowerCase(), contains('manual'));
      expect(byId('saved_leg_0'), findsOneWidget);
    });

    testWidgets('scan uses the local calendar for year inference near New Year', (tester) async {
      final ocr = FakeTicketOcrService(
        result: const TicketOcrSuccess(
          rawText: 'AI 101\nBLR → LHR\n01 Jan 09:30 14:00',
          lines: ['AI 101', 'BLR → LHR', '01 Jan 09:30 14:00'],
        ),
      );
      final nowMs = DateTime(2026, 1, 1, 0, 30).toUtc().millisecondsSinceEpoch;
      await pumpApp(
        tester,
        extraOverrides: [
          ticketOcrServiceProvider.overrideWithValue(ocr),
          nowUtcMsProvider.overrideWithValue(() => nowMs),
        ],
      );

      await tapId(tester, 'trip_scan_ticket');
      expect(byId('scan_review_leg_0'), findsOneWidget);
      await tapId(tester, 'scan_review_edit_0');

      final depWall = fieldText(tester, 'leg_dep_wall');
      expect(depWall, startsWith('2026-01-01'));
      expect(depWall, isNot(contains('2027')));
      expect(depWall, '2026-01-01T09:30');
    });

    testWidgets('scan respects remaining capacity and appends only one leg from eleven', (
      tester,
    ) async {
      final ocr = FakeTicketOcrService(
        result: const TicketOcrSuccess(rawText: _twoLegOcrText, lines: _twoLegOcrLines),
      );
      final seeded = await TripRepository(db).createTrip(
        TripUpsert(
          profileId: profile.id,
          title: 'Near full trip',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [for (var i = 0; i < 11; i++) LegUpsert(legOrder: i, resolved: mustLeg())],
      );
      await pumpApp(
        tester,
        initialLocation: '/trips/${seeded.id}',
        extraOverrides: scanOverrides(ocr),
      );
      expect(byId('saved_leg_10'), findsOneWidget);

      await tapId(tester, 'trip_scan_ticket');
      expect(byId('scan_review_leg_0'), findsOneWidget);
      expect(byId('scan_review_leg_1'), findsOneWidget);
      await tapId(tester, 'scan_review_add');

      expect(byId('scan_review_add'), findsNothing);
      expect(byId('saved_leg_11'), findsOneWidget);
      expect(byId('saved_leg_12'), findsNothing);
      expect(find.text('BLR → LHR'), findsOneWidget);
      expect(find.text('LHR → JFK'), findsNothing);
    });

    testWidgets('unexpected scan exception shows inline error and keeps legs', (tester) async {
      final ocr = FakeTicketOcrService(error: StateError('boom'));
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));
      await enterDefaultLeg(tester);

      await tapId(tester, 'trip_scan_ticket');
      expect(byId('scan_review_leg_0'), findsNothing);
      expect(byId('trip_save_error'), findsOneWidget);
      final message = saveErrorText(tester).toLowerCase();
      expect(message, contains('failed'));
      expect(message, contains('manual'));
      expect(byId('saved_leg_0'), findsOneWidget);
      final scanButton = tester.widget<FilledButton>(
        find.descendant(of: byId('trip_scan_ticket'), matching: find.byType(FilledButton)),
      );
      expect(scanButton.onPressed, isNotNull);
    });

    testWidgets('scan button is disabled while the leg form is open', (tester) async {
      final ocr = FakeTicketOcrService();
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));
      await tapId(tester, 'trip_add_leg');

      final disabled = tester.widget<FilledButton>(
        find.descendant(of: byId('trip_scan_ticket'), matching: find.byType(FilledButton)),
      );
      expect(disabled.onPressed, isNull);

      await tapId(tester, 'leg_cancel');
      final enabled = tester.widget<FilledButton>(
        find.descendant(of: byId('trip_scan_ticket'), matching: find.byType(FilledButton)),
      );
      expect(enabled.onPressed, isNotNull);
    });

    testWidgets('scan button is disabled at the 12-leg maximum', (tester) async {
      final ocr = FakeTicketOcrService();
      final trips = TripRepository(db);
      final seeded = await trips.createTrip(
        TripUpsert(
          profileId: profile.id,
          title: 'Full trip',
          status: 'UPCOMING',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [for (var i = 0; i < 12; i++) LegUpsert(legOrder: i, resolved: mustLeg())],
      );
      await pumpApp(
        tester,
        initialLocation: '/trips/${seeded.id}',
        extraOverrides: scanOverrides(ocr),
      );
      expect(byId('saved_leg_11'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.descendant(of: byId('trip_scan_ticket'), matching: find.byType(FilledButton)),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('empty parse opens review empty state and manual entry opens the leg form', (
      tester,
    ) async {
      final ocr = FakeTicketOcrService(
        result: const TicketOcrSuccess(
          rawText: 'No flight details found.',
          lines: ['No flight details found.'],
        ),
      );
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));

      await tapId(tester, 'trip_scan_ticket');
      expect(find.text('No flight legs were detected in the scanned text.'), findsOneWidget);
      expect(byId('scan_review_leg_0'), findsNothing);

      await tapId(tester, 'scan_review_manual');
      expect(find.text('No flight legs were detected in the scanned text.'), findsNothing);
      expect(find.byKey(const ValueKey('leg_origin')), findsOneWidget);
      final scanButton = tester.widget<FilledButton>(
        find.descendant(of: byId('trip_scan_ticket'), matching: find.byType(FilledButton)),
      );
      expect(scanButton.onPressed, isNull);
    });

    testWidgets('upload success opens review and adds legs', (tester) async {
      final ocr = FakeTicketOcrService(
        uploadResult: const TicketOcrSuccess(rawText: _twoLegOcrText, lines: _twoLegOcrLines),
      );
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));

      await tapId(tester, 'trip_upload_ticket');
      expect(ocr.uploadCallCount, 1);
      expect(byId('scan_review_leg_0'), findsOneWidget);

      await tapId(tester, 'scan_review_add');
      expect(byId('saved_leg_0'), findsOneWidget);
      expect(byId('saved_leg_1'), findsOneWidget);
    });

    testWidgets('upload unavailable shows inline and keeps legs', (tester) async {
      final ocr = FakeTicketOcrService(uploadResult: const TicketOcrUnavailable('no picker'));
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));
      await enterDefaultLeg(tester);

      await tapId(tester, 'trip_upload_ticket');
      expect(byId('scan_review_leg_0'), findsNothing);
      expect(byId('trip_save_error'), findsOneWidget);
      expect(saveErrorText(tester), contains('no picker'));
      expect(byId('saved_leg_0'), findsOneWidget);
    });

    testWidgets('upload busy error re-enables the button', (tester) async {
      final ocr = FakeTicketOcrService(error: PlatformException(code: 'OCR_BUSY'));
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));

      await tapId(tester, 'trip_upload_ticket');
      expect(ocr.uploadCallCount, 1);

      final button = tester.widget<FilledButton>(
        find.descendant(of: byId('trip_upload_ticket'), matching: find.byType(FilledButton)),
      );
      expect(button.onPressed, isNotNull);
      expect(byId('trip_save_error'), findsOneWidget);
      expect(
        saveErrorText(tester),
        'Ticket scanning failed. Please try again or add the leg manually.',
      );
    });

    testWidgets('upload button is disabled while the leg form is open', (tester) async {
      final ocr = FakeTicketOcrService();
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));
      await tapId(tester, 'trip_add_leg');

      final disabled = tester.widget<FilledButton>(
        find.descendant(of: byId('trip_upload_ticket'), matching: find.byType(FilledButton)),
      );
      expect(disabled.onPressed, isNull);

      await tapId(tester, 'leg_cancel');
      final enabled = tester.widget<FilledButton>(
        find.descendant(of: byId('trip_upload_ticket'), matching: find.byType(FilledButton)),
      );
      expect(enabled.onPressed, isNotNull);
    });

    testWidgets('debug sample menu runs a bundled sample through recognizeFile', (tester) async {
      final ocr = FakeTicketOcrService(
        fileResult: const TicketOcrSuccess(rawText: _twoLegOcrText, lines: _twoLegOcrLines),
      );
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));

      await tapId(tester, 'ocr_samples_menu');
      await tapId(tester, 'ocr_sample_multi_leg_pdf');

      expect(ocr.fileCallCount, 1);
      expect(ocr.lastFilePath, endsWith('/multi_leg.pdf'));
      expect(byId('scan_review_leg_0'), findsOneWidget);
      expect(File(ocr.lastFilePath!).existsSync(), isFalse);
      expect(Directory(File(ocr.lastFilePath!).parent.path).existsSync(), isFalse);
    });

    testWidgets('debug sample menu error clears scanning and deletes the temp file', (
      tester,
    ) async {
      final ocr = FakeTicketOcrService(error: StateError('ocr boom'));
      await pumpApp(tester, extraOverrides: scanOverrides(ocr));

      await tapId(tester, 'ocr_samples_menu');
      await tapId(tester, 'ocr_sample_multi_leg_pdf');

      expect(ocr.fileCallCount, 1);
      final path = ocr.lastFilePath!;
      expect(path, endsWith('/multi_leg.pdf'));
      expect(File(path).existsSync(), isFalse);
      expect(Directory(File(path).parent.path).existsSync(), isFalse);
      expect(byId('trip_save_error'), findsOneWidget);
      expect(
        saveErrorText(tester),
        'Ticket scanning failed. Please try again or add the leg manually.',
      );
      final scanButton = tester.widget<FilledButton>(
        find.descendant(of: byId('trip_scan_ticket'), matching: find.byType(FilledButton)),
      );
      expect(scanButton.onPressed, isNotNull);
      final menuButton = tester.widget<IconButton>(
        find.descendant(of: byId('ocr_samples_menu'), matching: find.byType(IconButton)),
      );
      expect(menuButton.onPressed, isNotNull);
    });
  });

  group('home timezone (UI-10)', () {
    testWidgets('first saved leg fills an untouched home timezone', (tester) async {
      await pumpApp(tester);
      await enterDefaultLeg(tester);

      expect(fieldText(tester, 'trip_home_tz'), 'Asia/Kolkata');
    });

    testWidgets('a user-edited home timezone is not overwritten', (tester) async {
      await pumpApp(tester);
      await enterByKey(tester, 'trip_home_tz', 'Europe/Paris');
      await enterDefaultLeg(tester);

      expect(fieldText(tester, 'trip_home_tz'), 'Europe/Paris');
    });

    testWidgets('editing a trip keeps its loaded home timezone when legs change', (tester) async {
      final seeded = await TripRepository(db).createTrip(
        TripUpsert(
          profileId: profile.id,
          title: 'Paris trip',
          status: 'UPCOMING',
          homeIanaTz: 'Europe/Paris',
        ),
      );
      await pumpApp(tester, initialLocation: '/trips/${seeded.id}');
      expect(fieldText(tester, 'trip_home_tz'), 'Europe/Paris');

      // Zero-leg edit: the first added leg must not overwrite the loaded zone.
      await enterDefaultLeg(tester);
      expect(fieldText(tester, 'trip_home_tz'), 'Europe/Paris');

      // Removing the last leg and adding a corrected one must not either.
      await tapId(tester, 'leg_remove_0');
      await enterDefaultLeg(tester);
      expect(fieldText(tester, 'trip_home_tz'), 'Europe/Paris');
    });
  });

  group('edit trip + generate plan navigation', () {
    testWidgets('editing preloads, saves with new title, keeps status, generates nav', (
      tester,
    ) async {
      final trips = TripRepository(db);
      final seeded = await trips.createTrip(
        TripUpsert(
          profileId: profile.id,
          title: 'Old title',
          status: 'DRAFT',
          homeIanaTz: 'Asia/Kolkata',
        ),
        legs: [LegUpsert(legOrder: 0, resolved: mustLeg())],
      );

      await pumpApp(tester, initialLocation: '/trips/${seeded.id}');
      expect(fieldText(tester, 'trip_title'), 'Old title');
      expect(fieldText(tester, 'trip_home_tz'), 'Asia/Kolkata');

      await enterByKey(tester, 'trip_title', 'New title');
      await tapId(tester, 'trip_save');
      expect(find.text('New title'), findsOneWidget);

      final stored = await trips.getById(seeded.id);
      expect(stored!.title, 'New title');
      expect(stored.status, 'DRAFT');
      expect(stored.revision, seeded.revision + 1);
      expect(await trips.getLegsForTrip(seeded.id), hasLength(1));

      await tester.tap(find.text('New title'));
      await settle(tester);
      await tapId(tester, 'trip_generate_plan');
      // Task 10: the plan screen presents the generate-confirm sheet when
      // the trip has no current plan yet.
      expect(byId('generate_confirm'), findsOneWidget);
    });

    testWidgets('generate plan button is disabled on the create screen', (tester) async {
      await pumpApp(tester);

      final button = tester.widget<FilledButton>(
        find.descendant(of: byId('trip_generate_plan'), matching: find.byType(FilledButton)),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('unknown trip id shows not found', (tester) async {
      await pumpApp(tester, initialLocation: '/trips/ghost-id');

      expect(find.text('Trip not found'), findsOneWidget);
    });
  });

  group('leg validation (FR-04)', () {
    testWidgets('DST-gap departure is rejected on the departure field', (tester) async {
      await pumpApp(tester);
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_origin', 'JFK');
      await enterByKey(tester, 'leg_dest', 'LHR');
      await enterByKey(tester, 'leg_dep_wall', '2026-03-08T02:30');
      await enterByKey(tester, 'leg_arr_wall', '2026-03-08T20:00');
      await tapId(tester, 'leg_save');

      expect(find.text('Departure time does not exist in this timezone (DST gap)'), findsOneWidget);
      expect(byId('saved_leg_0'), findsNothing);
    });

    testWidgets('DST-gap arrival is rejected on the arrival field', (tester) async {
      await pumpApp(tester);
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_origin', 'JFK');
      await enterByKey(tester, 'leg_dest', 'JFK');
      await enterByKey(tester, 'leg_dep_wall', '2026-03-07T08:00');
      await enterByKey(tester, 'leg_arr_wall', '2026-03-08T02:30');
      await tapId(tester, 'leg_save');

      expect(find.text('Arrival time does not exist in this timezone (DST gap)'), findsOneWidget);
      expect(byId('saved_leg_0'), findsNothing);
    });

    testWidgets('malformed departure and arrival walls are field errors', (tester) async {
      await pumpApp(tester);
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_origin', 'BLR');
      await enterByKey(tester, 'leg_dest', 'SFO');
      await enterByKey(tester, 'leg_dep_wall', 'junk');
      await enterByKey(tester, 'leg_arr_wall', '2026-12-21T01:45');
      await tapId(tester, 'leg_save');
      expect(find.text('Enter a valid departure date/time (YYYY-MM-DDTHH:mm)'), findsOneWidget);

      await enterByKey(tester, 'leg_dep_wall', '2026-12-20T22:15');
      await enterByKey(tester, 'leg_arr_wall', 'junk');
      await tapId(tester, 'leg_save');
      expect(find.text('Enter a valid arrival date/time (YYYY-MM-DDTHH:mm)'), findsOneWidget);
      expect(byId('saved_leg_0'), findsNothing);
    });

    testWidgets('duration rules: not-after, too short, too long', (tester) async {
      await pumpApp(tester);
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_origin', 'BLR');
      await enterByKey(tester, 'leg_dest', 'BLR');
      await enterByKey(tester, 'leg_dep_wall', '2026-12-20T10:00');
      await enterByKey(tester, 'leg_arr_wall', '2026-12-20T09:00');
      await tapId(tester, 'leg_save');
      expect(find.text('Arrival must be after departure'), findsOneWidget);

      await enterByKey(tester, 'leg_arr_wall', '2026-12-20T10:10');
      await tapId(tester, 'leg_save');
      expect(find.text('Flight duration must be at least 20 minutes'), findsOneWidget);

      await enterByKey(tester, 'leg_arr_wall', '2026-12-21T11:00');
      await tapId(tester, 'leg_save');
      expect(find.text('Flight must not exceed 22 hours'), findsOneWidget);
      expect(byId('saved_leg_0'), findsNothing);
    });

    testWidgets('unknown and malformed IATA codes never save', (tester) async {
      await pumpApp(tester);
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_dep_wall', '2026-12-20T22:15');
      await enterByKey(tester, 'leg_arr_wall', '2026-12-21T01:45');

      await enterByKey(tester, 'leg_origin', 'BL');
      await enterByKey(tester, 'leg_dest', 'SFO');
      await tapId(tester, 'leg_save');
      expect(find.text('Enter a 3-letter airport code'), findsOneWidget);

      await enterByKey(tester, 'leg_origin', 'ZZZ');
      await tapId(tester, 'leg_save');
      expect(find.text('Unknown airport code ZZZ'), findsOneWidget);

      await enterByKey(tester, 'leg_origin', 'BLR');
      await enterByKey(tester, 'leg_dest', 'ZZZ');
      await tapId(tester, 'leg_save');
      expect(find.text('Unknown airport code ZZZ'), findsOneWidget);
      expect(byId('saved_leg_0'), findsNothing);
    });
  });

  group('ambiguous times (FR-04)', () {
    testWidgets('ambiguous departure opens chooser and stores the chosen offset', (tester) async {
      await pumpApp(tester);
      await enterByKey(tester, 'trip_title', 'Fall back');
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_origin', 'JFK');
      await enterByKey(tester, 'leg_dest', 'LHR');
      await enterByKey(tester, 'leg_dep_wall', '2026-11-01T01:30');
      await enterByKey(tester, 'leg_arr_wall', '2026-11-01T20:00');
      await tapId(tester, 'leg_save');

      expect(find.text('Departure time occurs twice'), findsOneWidget);
      expect(find.textContaining('UTC-04:00'), findsOneWidget);
      expect(find.textContaining('UTC-05:00'), findsOneWidget);
      await tapId(tester, 'ambiguous_choice_1');
      expect(find.text('Departure time occurs twice'), findsNothing);
      expect(byId('saved_leg_0'), findsOneWidget);

      await tapId(tester, 'trip_save');
      final trips = await TripRepository(db).listActive();
      final legs = await TripRepository(db).getLegsForTrip(trips.single.id);
      expect(legs.single.depTzOffsetMin, -300);
      expect(legs.single.depUtcMs, DateTime.utc(2026, 11, 1, 6, 30).millisecondsSinceEpoch);
      expect(legs.single.depLocalWall, '2026-11-01T01:30');
    });

    testWidgets('ambiguous arrival chooser shows non-hour offsets', (tester) async {
      await pumpApp(tester);
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_origin', 'CHT');
      await enterByKey(tester, 'leg_dest', 'CHT');
      await enterByKey(tester, 'leg_dep_wall', '2026-04-04T20:00');
      await enterByKey(tester, 'leg_arr_wall', '2026-04-05T03:00');
      await tapId(tester, 'leg_save');

      expect(find.text('Arrival time occurs twice'), findsOneWidget);
      expect(find.textContaining('UTC+13:45'), findsOneWidget);
      expect(find.textContaining('UTC+12:45'), findsOneWidget);
      await tapId(tester, 'ambiguous_choice_1');
      expect(byId('saved_leg_0'), findsOneWidget);
    });

    testWidgets('cancelling the ambiguous chooser aborts the save with a field error', (
      tester,
    ) async {
      await pumpApp(tester);
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_origin', 'JFK');
      await enterByKey(tester, 'leg_dest', 'LHR');
      await enterByKey(tester, 'leg_dep_wall', '2026-11-01T01:30');
      await enterByKey(tester, 'leg_arr_wall', '2026-11-01T20:00');
      await tapId(tester, 'leg_save');
      expect(find.text('Departure time occurs twice'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(find.textContaining('Choose which departure time'), findsOneWidget);
      expect(byId('saved_leg_0'), findsNothing);
    });
  });

  group('segment preview (FR-05)', () {
    testWidgets('40h layovers label the middle segment STOPOVER', (tester) async {
      await pumpApp(tester);
      await enterLeg(
        tester,
        origin: 'BLR',
        dest: 'LHR',
        dep: '2026-12-20T08:00',
        arr: '2026-12-20T13:00',
      );
      await enterLeg(
        tester,
        origin: 'LHR',
        dest: 'JFK',
        dep: '2026-12-22T05:00',
        arr: '2026-12-22T08:00',
      );
      await enterLeg(
        tester,
        origin: 'JFK',
        dest: 'BLR',
        dep: '2026-12-24T01:00',
        arr: '2026-12-25T06:00',
      );

      expect(find.text('OUTBOUND'), findsOneWidget);
      expect(find.text('STOPOVER'), findsOneWidget);
      expect(find.text('HOMEBOUND'), findsOneWidget);
    });

    testWidgets('12h layover stays a single OUTBOUND segment', (tester) async {
      await pumpApp(tester);
      await enterDefaultLeg(tester);
      await enterLeg(
        tester,
        origin: 'SFO',
        dest: 'BLR',
        dep: '2026-12-21T13:45',
        arr: '2026-12-22T22:35',
      );

      expect(find.text('STOPOVER'), findsNothing);
      expect(find.text('HOMEBOUND'), findsNothing);
      expect(find.text('OUTBOUND'), findsNWidgets(2));
    });

    test('segmentLabelsForLegs mirrors the engine split rule', () {
      ResolvedLeg legAt(int depH, int arrH) => ResolvedLeg(
        originIata: 'BLR',
        destIata: 'SFO',
        depIanaTz: 'Asia/Kolkata',
        depWall: 'x',
        arrIanaTz: 'America/Los_Angeles',
        arrWall: 'y',
        depUtcMs: depH * Duration.millisecondsPerHour,
        arrUtcMs: arrH * Duration.millisecondsPerHour,
        depTzOffsetMin: 330,
        arrTzOffsetMin: -480,
        tzdataVersion: bundledTzdataVersion,
      );

      expect(segmentLabelsForLegs(const []), isEmpty);
      expect(segmentLabelsForLegs([legAt(0, 10)]), ['OUTBOUND']);
      // 12h layover: no split.
      expect(segmentLabelsForLegs([legAt(0, 10), legAt(22, 30)]), ['OUTBOUND', 'OUTBOUND']);
      // Exactly 36h layover: no split (split only when exceeding).
      expect(segmentLabelsForLegs([legAt(0, 10), legAt(46, 50)]), ['OUTBOUND', 'OUTBOUND']);
      // 40h layovers on both sides: middle segment is STOPOVER.
      expect(segmentLabelsForLegs([legAt(0, 10), legAt(50, 60), legAt(100, 110)]), [
        'OUTBOUND',
        'STOPOVER',
        'HOMEBOUND',
      ]);
      // Single 40h layover: OUTBOUND then HOMEBOUND.
      expect(segmentLabelsForLegs([legAt(0, 10), legAt(50, 60)]), ['OUTBOUND', 'HOMEBOUND']);
    });
  });

  group('airport autocomplete', () {
    testWidgets('city search and exact IATA suggestions fill the fields', (tester) async {
      await pumpApp(tester);
      await tapId(tester, 'trip_add_leg');

      await enterByKey(tester, 'leg_origin', 'Ben');
      expect(byId('leg_origin_suggestion_BLR'), findsOneWidget);
      await tapId(tester, 'leg_origin_suggestion_BLR');
      expect(fieldText(tester, 'leg_origin'), 'BLR');

      await enterByKey(tester, 'leg_dest', 'SFO');
      expect(byId('leg_dest_suggestion_SFO'), findsOneWidget);
      await tapId(tester, 'leg_dest_suggestion_SFO');
      expect(fieldText(tester, 'leg_dest'), 'SFO');

      await enterByKey(tester, 'leg_dep_wall', '2026-12-20T22:15');
      await enterByKey(tester, 'leg_arr_wall', '2026-12-21T01:45');
      await tapId(tester, 'leg_save');
      expect(byId('saved_leg_0'), findsOneWidget);
    });
  });

  group('wall-clock pickers and tzdata horizon note', () {
    testWidgets('date/time pickers fill the wall field; cancels leave it unchanged', (
      tester,
    ) async {
      await pumpApp(tester);
      await tapId(tester, 'trip_add_leg');

      await tapId(tester, 'leg_dep_picker');
      expect(find.text('Select date'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(fieldText(tester, 'leg_dep_wall'), '');

      await tapId(tester, 'leg_dep_picker');
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(find.text('Select time'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(fieldText(tester, 'leg_dep_wall'), '');

      await tapId(tester, 'leg_dep_picker');
      await tester.tap(find.text('OK'));
      await settle(tester);
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(
        fieldText(tester, 'leg_dep_wall'),
        matches(RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$')),
      );
    });

    testWidgets('picker opens safely with an out-of-range typed time', (tester) async {
      await pumpApp(tester);
      await tapId(tester, 'trip_add_leg');

      // Invalid typed time falls back to the arrival field's time-of-day:
      // confirming the pickers must yield 08:30, never 99:99.
      await enterByKey(tester, 'leg_arr_wall', '2026-06-02T08:30');
      await enterByKey(tester, 'leg_dep_wall', '2026-06-01T99:99');
      await tapId(tester, 'leg_dep_picker');
      expect(find.text('Select date'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(find.text('Select time'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(fieldText(tester, 'leg_dep_wall'), endsWith('T08:30'));

      // Cancelling at the time stage leaves the typed text untouched.
      await enterByKey(tester, 'leg_dep_wall', '2026-06-01T99:99');
      await tapId(tester, 'leg_dep_picker');
      await tester.tap(find.text('OK'));
      await settle(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(fieldText(tester, 'leg_dep_wall'), '2026-06-01T99:99');

      // Out-of-range calendar fields open the date picker without throwing
      // (no DateTime rollover into a different month).
      await enterByKey(tester, 'leg_dep_wall', '2026-13-45T10:00');
      await tapId(tester, 'leg_dep_picker');
      expect(find.text('Select date'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(fieldText(tester, 'leg_dep_wall'), '2026-13-45T10:00');
    });

    testWidgets('dates beyond the bundled tzdata horizon show a warning', (tester) async {
      await pumpApp(tester);
      await tapId(tester, 'trip_add_leg');

      await enterByKey(tester, 'leg_dep_wall', '2026-06-01T10:00');
      expect(find.textContaining('2037'), findsNothing);

      await enterByKey(tester, 'leg_dep_wall', '2038-06-01T10:00');
      expect(find.textContaining('2037'), findsOneWidget);
    });
  });

  group('flight lookup (FR-06)', () {
    const lookupResult = FlightLookupResult(
      carrierIata: 'UA',
      flightNumber: '838',
      originIata: 'BLR',
      destIata: 'SFO',
      depLocalWall: '2026-12-20T22:15',
      arrLocalWall: '2026-12-21T01:45',
    );

    testWidgets('successful lookup autofills the leg fields', (tester) async {
      await pumpApp(tester, lookupService: const FakeFlightLookupService(result: lookupResult));
      await enterByKey(tester, 'trip_title', 'Lookup trip');
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_origin', 'JFK');
      await enterByKey(tester, 'lookup_carrier', 'UA');
      await enterByKey(tester, 'lookup_number', '838');
      await enterByKey(tester, 'lookup_date', '2026-12-20');
      await tapId(tester, 'lookup_button');

      expect(find.textContaining('Flight details filled in'), findsOneWidget);
      expect(fieldText(tester, 'leg_origin'), 'BLR');
      expect(fieldText(tester, 'leg_dest'), 'SFO');
      expect(fieldText(tester, 'leg_dep_wall'), '2026-12-20T22:15');
      expect(fieldText(tester, 'leg_arr_wall'), '2026-12-21T01:45');

      await tapId(tester, 'leg_save');
      await tapId(tester, 'trip_save');
      final trips = await TripRepository(db).listActive();
      final legs = await TripRepository(db).getLegsForTrip(trips.single.id);
      expect(legs.single.carrierIata, 'UA');
      expect(legs.single.flightNumber, '838');
    });

    testWidgets('lookup timeout preserves all typed form state', (tester) async {
      await pumpApp(
        tester,
        lookupService: const FakeFlightLookupService(
          result: lookupResult,
          delay: Duration(milliseconds: 300),
        ),
        lookupTimeout: const Duration(milliseconds: 50),
      );
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_origin', 'BLR');
      await enterByKey(tester, 'leg_dep_wall', '2026-12-20T22:15');
      await enterByKey(tester, 'lookup_carrier', 'UA');
      await enterByKey(tester, 'lookup_number', '838');

      final button = find.descendant(
        of: byId('lookup_button'),
        matching: find.byType(FilledButton),
      );
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.textContaining('timed out'), findsOneWidget);
      expect(fieldText(tester, 'leg_origin'), 'BLR');
      expect(fieldText(tester, 'leg_dep_wall'), '2026-12-20T22:15');
      expect(fieldText(tester, 'lookup_carrier'), 'UA');

      // Flush the fake service's delayed future so no timer leaks past the test.
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('lookup finishing after manual edits keeps the edits', (tester) async {
      await pumpApp(
        tester,
        lookupService: const FakeFlightLookupService(
          result: lookupResult,
          delay: Duration(milliseconds: 300),
        ),
        lookupTimeout: const Duration(seconds: 5),
      );
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'lookup_carrier', 'UA');
      await enterByKey(tester, 'lookup_number', '838');

      final button = find.descendant(
        of: byId('lookup_button'),
        matching: find.byType(FilledButton),
      );
      await ensureVisibleSlow(tester, button);
      await tester.tap(button);
      await tester.pump(const Duration(milliseconds: 50));
      final originFinder = find.descendant(
        of: find.byKey(const ValueKey('leg_origin')),
        matching: find.byType(EditableText),
      );
      await tester.enterText(originFinder, 'BLR');
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);

      expect(fieldText(tester, 'leg_origin'), 'BLR');
      expect(fieldText(tester, 'leg_dest'), '');
      expect(find.textContaining('your entries were kept'), findsOneWidget);
    });

    testWidgets('editing carrier during lookup flight blocks the stale result', (tester) async {
      await pumpApp(
        tester,
        lookupService: const FakeFlightLookupService(
          result: lookupResult,
          delay: Duration(milliseconds: 300),
        ),
        lookupTimeout: const Duration(seconds: 5),
      );
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_origin', 'JFK');
      await enterByKey(tester, 'lookup_carrier', 'UA');
      await enterByKey(tester, 'lookup_number', '838');

      final button = find.descendant(
        of: byId('lookup_button'),
        matching: find.byType(FilledButton),
      );
      await ensureVisibleSlow(tester, button);
      await tester.tap(button);
      await tester.pump(const Duration(milliseconds: 50));
      final carrierFinder = find.descendant(
        of: find.byKey(const ValueKey('lookup_carrier')),
        matching: find.byType(EditableText),
      );
      await tester.enterText(carrierFinder, 'LH');
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);

      // The UA result must not overwrite the manual leg: the query the
      // user now sees (LH) no longer matches the flight that was queried.
      expect(fieldText(tester, 'leg_origin'), 'JFK');
      expect(fieldText(tester, 'leg_dest'), '');
      expect(fieldText(tester, 'lookup_carrier'), 'LH');
      expect(find.textContaining('your entries were kept'), findsOneWidget);
    });

    testWidgets('offline lookup falls back to manual entry preserving state', (tester) async {
      await pumpApp(tester, lookupService: const FakeFlightLookupService());
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_origin', 'BLR');
      await enterByKey(tester, 'lookup_carrier', 'UA');
      await tapId(tester, 'lookup_button');

      expect(find.textContaining('unavailable offline'), findsOneWidget);
      expect(fieldText(tester, 'leg_origin'), 'BLR');
      expect(fieldText(tester, 'lookup_carrier'), 'UA');
    });

    testWidgets('typed lookup timeout exception shows the timeout notice', (tester) async {
      await pumpApp(
        tester,
        lookupService: const FakeFlightLookupService(error: FlightLookupTimeout()),
      );
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'lookup_carrier', 'UA');
      await tapId(tester, 'lookup_button');

      expect(find.textContaining('timed out'), findsOneWidget);
    });

    testWidgets('generic lookup failure shows the failure notice', (tester) async {
      await pumpApp(
        tester,
        lookupService: const FakeFlightLookupService(error: FormatException('bad')),
      );
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_origin', 'BLR');
      await tapId(tester, 'lookup_button');

      expect(find.textContaining('Flight lookup failed'), findsOneWidget);
      expect(fieldText(tester, 'leg_origin'), 'BLR');
    });
  });

  group('save/load robustness (fix round 1)', () {
    testWidgets('repository failure on save shows trip_save_error and stays put', (tester) async {
      await pumpApp(
        tester,
        extraOverrides: [tripRepositoryProvider.overrideWithValue(_ThrowingTripRepository(db))],
      );
      await enterByKey(tester, 'trip_title', 'Doomed trip');
      await enterDefaultLeg(tester);
      await tapId(tester, 'trip_save');

      expect(find.text('Could not save trip. Please try again.'), findsOneWidget);
      expect(byId('trip_save_error'), findsOneWidget);
      expect(find.byKey(const ValueKey('trip_title')), findsOneWidget);
      expect(await TripRepository(db).listActive(), isEmpty);
      final button = tester.widget<FilledButton>(
        find.descendant(of: byId('trip_save'), matching: find.byType(FilledButton)),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('double-tap during a slow save creates exactly one trip', (tester) async {
      final slow = _SlowTripRepository(db, delay: const Duration(milliseconds: 500));
      await pumpApp(tester, extraOverrides: [tripRepositoryProvider.overrideWithValue(slow)]);
      await enterByKey(tester, 'trip_title', 'Slow trip');
      await enterDefaultLeg(tester);

      final saveFinder = byId('trip_save');
      await ensureVisibleSlow(tester, saveFinder);
      await tester.tap(saveFinder);
      await tester.pump(const Duration(milliseconds: 100));
      final button = tester.widget<FilledButton>(
        find.descendant(of: saveFinder, matching: find.byType(FilledButton)),
      );
      expect(button.onPressed, isNull);
      await tester.tap(saveFinder);
      await tester.pump(const Duration(milliseconds: 100));
      await settle(tester);

      expect(slow.createCalls, 1);
      final trips = await TripRepository(db).listActive();
      expect(trips, hasLength(1));
      expect(find.text('Slow trip'), findsOneWidget);
    });

    testWidgets('load failure shows error state with retry and back', (tester) async {
      await pumpApp(
        tester,
        extraOverrides: [
          profileRepositoryProvider.overrideWithValue(_ThrowingProfileRepository(db)),
        ],
      );

      expect(find.text('Could not load this trip.'), findsOneWidget);
      expect(byId('trip_load_error'), findsOneWidget);

      await tapId(tester, 'trip_load_retry');
      expect(find.text('Could not load this trip.'), findsOneWidget);

      await tapId(tester, 'trip_load_back');
      expect(byId('trips_create'), findsOneWidget);
    });

    testWidgets('trip save is blocked while a leg form is open', (tester) async {
      await pumpApp(tester);
      await enterByKey(tester, 'trip_title', 'Half typed');
      await tapId(tester, 'trip_add_leg');
      await enterByKey(tester, 'leg_origin', 'BLR');
      await tapId(tester, 'trip_save');

      expect(find.text('Finish or cancel the current leg before saving the trip.'), findsOneWidget);
      expect(byId('trip_save_error'), findsOneWidget);
      expect(find.byKey(const ValueKey('leg_origin')), findsOneWidget);
      expect(await TripRepository(db).listActive(), isEmpty);

      await tapId(tester, 'leg_cancel');
      await tapId(tester, 'trip_save');
      expect(find.text('Add at least one flight leg'), findsOneWidget);
    });
  });

  group('FakeFlightLookupService', () {
    test('returns the configured result', () async {
      const fake = FakeFlightLookupService(
        result: FlightLookupResult(
          carrierIata: 'UA',
          flightNumber: '838',
          originIata: 'BLR',
          destIata: 'SFO',
          depLocalWall: '2026-12-20T22:15',
          arrLocalWall: '2026-12-21T01:45',
        ),
      );
      final result = await fake.lookup(carrier: 'UA', number: '838', depDate: '2026-12-20');
      expect(result.originIata, 'BLR');
      expect(result.destIata, 'SFO');
    });

    test('throws FlightLookupUnavailable when no result is configured', () async {
      const fake = FakeFlightLookupService();
      await expectLater(
        fake.lookup(carrier: 'UA', number: '1', depDate: '2026-12-20'),
        throwsA(isA<FlightLookupUnavailable>()),
      );
    });

    test('configured errors are rethrown and delay is honoured', () async {
      const failing = FakeFlightLookupService(error: FormatException('x'));
      await expectLater(
        failing.lookup(carrier: 'UA', number: '1', depDate: '2026-12-20'),
        throwsFormatException,
      );

      const slow = FakeFlightLookupService(
        result: FlightLookupResult(
          carrierIata: 'UA',
          flightNumber: '838',
          originIata: 'BLR',
          destIata: 'SFO',
          depLocalWall: '2026-12-20T22:15',
          arrLocalWall: '2026-12-21T01:45',
        ),
        delay: Duration(milliseconds: 20),
      );
      final result = await slow.lookup(carrier: 'UA', number: '838', depDate: '2026-12-20');
      expect(result.flightNumber, '838');
      expect(
        const FlightLookupUnavailable('offline').toString(),
        contains('FlightLookupUnavailable'),
      );
      expect(const FlightLookupTimeout().toString(), contains('timed out'));
    });

    test('bundled asset airport DB still opens through the repository', () async {
      final assetDb = AirportDatabase.forFile(File('assets/db/airports_ref_v1.sqlite'));
      addTearDown(assetDb.close);
      expect((await AirportRepository(assetDb).byIata('BLR'))?.ianaTimezone, 'Asia/Kolkata');
    });
  });
}
