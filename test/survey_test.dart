import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/app.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/router.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/survey_repository.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/features/survey/survey_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3pkg;

Finder byId(String id) =>
    find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.identifier == id);

Future<void> settle(WidgetTester tester) {
  return tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 30),
  );
}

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
      " ('SFO','KSFO','San Francisco International','San Francisco','US',37.6213,-122.379,'America/Los_Angeles',1);",
    );
  return AirportDatabase(NativeDatabase.opened(raw, enableMigrations: false));
}

void main() {
  group('post-trip survey (FR-18)', () {
    late AppDatabase db;
    late AirportDatabase airportDb;
    late CircadianPlan plan;
    var clockMs = DateTime.utc(2026).millisecondsSinceEpoch;

    setUp(() async {
      clockMs = DateTime.utc(2026).millisecondsSinceEpoch;
      db = AppDatabase.memory();
      airportDb = makeAirportDb();
      addTearDown(db.close);
      addTearDown(airportDb.close);
      final profile = await ProfileRepository(db, nowUtcMs: () => clockMs).upsert(
        const ProfileUpsert(
          id: 'profile-1',
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 34,
          sex: 'FEMALE',
        ),
      );
      final trip = await TripRepository(db, nowUtcMs: () => clockMs).createTrip(
        TripUpsert(
          profileId: profile.id,
          title: 'BLR to SFO',
          status: 'COMPLETED',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );
      plan = await PlanRepository(db, nowUtcMs: () => clockMs).savePlan(
        PlanUpsert(
          tripId: trip.id,
          segmentType: 'OUTBOUND',
          strategy: 'SHIFT_ADVANCE',
          engineVersion: 'test-engine',
          profileSnapshotJson: '{}',
          horizonStartUtcMs: clockMs,
          horizonEndUtcMs: clockMs + 1000,
        ),
      );
    });

    test('48h trigger: due exactly at finalArrival+48h, not before', () {
      const arrivalMs = 1700000000000;
      expect(
        isSurveyDue(nowUtcMs: arrivalMs + surveyDelayMs, finalArrivalUtcMs: arrivalMs),
        isTrue,
      );
      expect(
        isSurveyDue(nowUtcMs: arrivalMs + surveyDelayMs - 1, finalArrivalUtcMs: arrivalMs),
        isFalse,
      );
      expect(surveyDelayMs, const Duration(hours: 48).inMilliseconds);
    });

    test('I8: canceled later legs do not extend the due instant', () {
      const hourMs = Duration.millisecondsPerHour;
      final legs = <SurveyLegSpan>[
        (arrUtcMs: 100 * hourMs, status: 'SCHEDULED'),
        (arrUtcMs: 200 * hourMs, status: 'CANCELED'),
      ];
      expect(finalArrivalUtcMsOf(legs), 100 * hourMs);
      expect(
        surveyEntryKind(
          nowUtcMs: 100 * hourMs + surveyDelayMs,
          finalArrivalUtcMs: finalArrivalUtcMsOf(legs),
          tripStatus: 'UPCOMING',
        ),
        SurveyEntryKind.due,
      );
    });

    test('I8: COMPLETED at +24h is manual access, not due; UPCOMING is none', () {
      const arrivalMs = 1700000000000;
      final plus24h = arrivalMs + const Duration(hours: 24).inMilliseconds;
      expect(
        surveyEntryKind(nowUtcMs: plus24h, finalArrivalUtcMs: arrivalMs, tripStatus: 'COMPLETED'),
        SurveyEntryKind.manual,
      );
      expect(
        surveyEntryKind(nowUtcMs: plus24h, finalArrivalUtcMs: arrivalMs, tripStatus: 'UPCOMING'),
        SurveyEntryKind.none,
      );
      expect(
        surveyEntryKind(
          nowUtcMs: arrivalMs + surveyDelayMs,
          finalArrivalUtcMs: arrivalMs,
          tripStatus: 'COMPLETED',
        ),
        SurveyEntryKind.due,
      );
      expect(
        surveyEntryKind(nowUtcMs: plus24h, finalArrivalUtcMs: null, tripStatus: 'COMPLETED'),
        SurveyEntryKind.none,
      );
      expect(finalArrivalUtcMsOf(const <SurveyLegSpan>[(arrUtcMs: 5, status: 'CANCELED')]), isNull);
    });

    test('repository submit persists the row and enqueues a SURVEY outbox mutation', () async {
      final surveys = SurveyRepository(db, nowUtcMs: () => clockMs);
      final row = await surveys.submit(
        SurveyUpsert(
          planId: plan.id,
          jetLagSeverity: 4,
          selfAdherencePct: 65,
          usedMelatonin: false,
          notes: 'rough first two days',
        ),
      );
      expect(row.jetLagSeverity, 4);
      expect(row.selfAdherencePct, 65);
      expect(row.usedMelatonin, 0);
      expect(row.submittedAtUtcMs, clockMs);
      expect((await surveys.latestForPlan(plan.id))!.id, row.id);

      final outbox = await (db.select(
        db.syncOutbox,
      )..where((entry) => entry.entityType.equals('SURVEY'))).get();
      expect(outbox, hasLength(1));
      expect(outbox.single.operation, 'UPSERT');
      expect(outbox.single.entityId, row.id);
      expect(outbox.single.payloadJson, contains('rough first two days'));

      await expectLater(
        surveys.submit(
          SurveyUpsert(
            planId: plan.id,
            jetLagSeverity: 0,
            selfAdherencePct: 50,
            usedMelatonin: false,
          ),
        ),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        surveys.submit(
          SurveyUpsert(
            planId: plan.id,
            jetLagSeverity: 3,
            selfAdherencePct: 101,
            usedMelatonin: false,
          ),
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    Future<void> pumpSurvey(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            airportDatabaseProvider.overrideWithValue(airportDb),
            nowUtcMsProvider.overrideWithValue(() => clockMs),
            routerProvider.overrideWithValue(
              createAppRouter(
                hasProfile: () async => await ProfileRepository(db).getSingle() != null,
                initialLocation: '/survey/${plan.id}',
              ),
            ),
          ],
          child: const JetlagManagerApp(),
        ),
      );
      await settle(tester);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      });
    }

    testWidgets('form submit persists survey + outbox and leaves the survey route', (tester) async {
      await pumpSurvey(tester);

      await tapId(tester, 'survey_severity_4');
      final adherence = find.descendant(
        of: byId('survey_adherence'),
        matching: find.byType(EditableText),
      );
      await ensureVisibleSlow(tester, adherence);
      await tester.enterText(adherence, '75');
      await settle(tester);
      await tapId(tester, 'survey_melatonin');
      final notes = find.descendant(of: byId('survey_notes'), matching: find.byType(EditableText));
      await ensureVisibleSlow(tester, notes);
      await tester.enterText(notes, 'felt fine');
      await settle(tester);

      await tapId(tester, 'survey_submit');

      final stored = await SurveyRepository(db).latestForPlan(plan.id);
      expect(stored, isNotNull);
      expect(stored!.jetLagSeverity, 4);
      expect(stored.selfAdherencePct, 75);
      expect(stored.usedMelatonin, 1);
      expect(stored.notes, 'felt fine');
      final outbox = await (db.select(
        db.syncOutbox,
      )..where((entry) => entry.entityType.equals('SURVEY'))).get();
      expect(outbox, hasLength(1));
      // Submitted surveys navigate back to the trips list.
      expect(find.text('Create trip'), findsOneWidget);
    });

    testWidgets('already-submitted plan shows the submitted state instead of the form', (
      tester,
    ) async {
      await SurveyRepository(db, nowUtcMs: () => clockMs).submit(
        SurveyUpsert(
          planId: plan.id,
          jetLagSeverity: 2,
          selfAdherencePct: 90,
          usedMelatonin: false,
        ),
      );
      await pumpSurvey(tester);

      expect(byId('survey_submitted'), findsOneWidget);
      expect(byId('survey_submit'), findsNothing);
    });
  });
}
