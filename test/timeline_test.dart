import 'dart:convert';

import 'package:circadian_engine/circadian_engine.dart' as eng;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/app.dart';
import 'package:jetlag_manager/core/plan_controller.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/router.dart';
import 'package:jetlag_manager/core/time/dst_validation.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/airport_repository.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/features/timeline/block_detail_sheet.dart';
import 'package:jetlag_manager/features/timeline/now_view.dart';
import 'package:jetlag_manager/features/timeline/plan_visual.dart';
import 'package:jetlag_manager/features/timeline/timeline_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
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

/// Pumps until [finder] matches (bounded): the guidance asset loads over
/// real async IO, which fake-time settling alone may not flush — drain the
/// real event loop briefly first, then pump in fake time.
Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });
  for (var i = 0; i < 30 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await settle(tester);
}

Future<void> tapId(WidgetTester tester, String id) async {
  final finder = byId(id);
  await ensureVisibleSlow(tester, finder);
  await tester.tap(finder);
  await settle(tester);
}

/// Taps a block row's friendly title (the row now also carries adherence
/// controls, so tapping the row Semantics' center can land on those instead).
Future<void> tapBlockTitle(WidgetTester tester, int index, String title) async {
  // Visual is the default body since Task 3; list-only tests switch first.
  if (byId('plan_view_toggle_list').evaluate().isNotEmpty) {
    await tester.tap(byId('plan_view_toggle_list'));
    await settle(tester);
  }
  final finder = find.descendant(of: byId('timeline_block_$index'), matching: find.text(title));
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
      " ('SFO','KSFO','San Francisco International','San Francisco','US',37.6213,-122.379,'America/Los_Angeles',1),"
      " ('JFK','KJFK','John F. Kennedy International','New York','US',40.6413,-73.7781,'America/New_York',1),"
      " ('LHR','EGLL','London Heathrow','London','GB',51.47,-0.4543,'Europe/London',1);",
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

ResolvedLeg returnLeg() => mustLeg(
  origin: 'SFO',
  dest: 'BLR',
  depTz: 'America/Los_Angeles',
  depWall: '2026-12-27T14:05',
  arrTz: 'Asia/Kolkata',
  arrWall: '2026-12-28T22:35',
);

/// A canned solver result for widget tests: one SLEEP block + one checkpoint
/// on the input's first leg, so persistence runs the real controller path
/// without paying isolate latency inside the fake-async zone.
Future<eng.SegmentedPlanResult> fakeSolver(eng.SolverInput input) async {
  final start = input.legs.first.depUtcMs;
  const hourMs = Duration.millisecondsPerHour;
  final block = eng.ActionBlock(
    startUtcMs: start,
    endUtcMs: start + hourMs,
    type: eng.ActionType.sleep,
    contextEnv: eng.ContextEnv.groundNight,
    guidanceCode: 'sleep_dark_fallback',
  );
  final checkpoint = eng.StateCheckpoint(
    timestampUtcMs: start + hourMs,
    predictedCbtminMs: start + 2 * hourMs,
    state: const eng.EngineState(x: 0.5, xc: 0.1, n: 0.2, s: 0.4),
  );
  final plan = eng.PlanResult(
    blocks: [block],
    checkpoints: [checkpoint],
    strategy: eng.Strategy.shiftAdvance,
  );
  final segment = eng.TripSegment(index: 0, type: eng.SegmentType.outbound, legs: input.legs);
  return eng.SegmentedPlanResult(
    segments: [eng.SegmentPlan(segment: segment, plan: plan)],
    stitchedPlan: plan,
  );
}

ActionBlock rowBlock(int startMs, int endMs, String type, {int priority = 1}) {
  return ActionBlock(
    id: 'b$startMs-$priority',
    planId: 'p1',
    startUtcMs: startMs,
    endUtcMs: endMs,
    actionType: type,
    priority: priority,
    contextEnv: 'GROUND_DAY',
    guidanceCode: 'seek_light',
  );
}

void main() {
  late AppDatabase db;
  late AirportDatabase airportDb;
  late UserProfile profile;
  late int clockMs;

  final depMs = DateTime.utc(2026, 12, 20, 16, 45).millisecondsSinceEpoch;
  const hourMs = Duration.millisecondsPerHour;
  final preTripMs = DateTime.utc(2026, 12).millisecondsSinceEpoch;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.memory();
    airportDb = makeAirportDb();
    clockMs = preTripMs;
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

  PlanController makeController({bool fake = false}) {
    return PlanController(
      tripRepository: TripRepository(db),
      profileRepository: ProfileRepository(db),
      planRepository: PlanRepository(db),
      airportRepository: AirportRepository(airportDb),
      nowUtcMs: () => clockMs,
      solve: fake ? fakeSolver : null,
    );
  }

  Future<Trip> makeTrip({String status = 'UPCOMING', List<ResolvedLeg>? legs}) {
    return TripRepository(db).createTrip(
      TripUpsert(
        profileId: profile.id,
        title: 'BLR to SFO',
        status: status,
        homeIanaTz: 'Asia/Kolkata',
      ),
      legs: [
        for (var i = 0; i < (legs ?? [mustLeg()]).length; i++)
          LegUpsert(legOrder: i, resolved: (legs ?? [mustLeg()])[i]),
      ],
    );
  }

  Future<CircadianPlan> seedPlan(
    String tripId, {
    required List<BlockUpsert> blocks,
    bool locked = false,
    String segmentType = 'OUTBOUND',
    String engineVersion = planEngineVersion,
    String profileSnapshotJson = '{}',
  }) {
    final start = blocks.first.startUtcMs;
    final end = blocks.map((b) => b.endUtcMs).reduce((a, b) => a > b ? a : b);
    return PlanRepository(db).savePlan(
      PlanUpsert(
        tripId: tripId,
        segmentType: segmentType,
        strategy: 'SHIFT_ADVANCE',
        engineVersion: engineVersion,
        settingsLocked: locked,
        profileSnapshotJson: profileSnapshotJson,
        horizonStartUtcMs: start,
        horizonEndUtcMs: end,
      ),
      blocks: blocks,
    );
  }

  BlockUpsert blk(int startMs, int endMs, String type, String context, String guidance) {
    return BlockUpsert(
      startUtcMs: startMs,
      endUtcMs: endMs,
      actionType: type,
      contextEnv: context,
      guidanceCode: guidance,
    );
  }

  Future<void> pumpPlan(WidgetTester tester, Trip trip, {PlanController? controller}) async {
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
              initialLocation: '/trips/${trip.id}/plan',
            ),
          ),
          if (controller != null) planControllerProvider.overrideWithValue(controller),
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

  group('PlanController.generate (real engine, plain async)', () {
    test('persists current plan with locked snapshot + conservation', () async {
      final trip = await makeTrip();
      final outcome = await makeController().generate(trip.id);

      expect(outcome.plans, hasLength(1));
      final plan = outcome.plans.single;
      expect(plan.segmentType, 'OUTBOUND');
      // UPCOMING trip: snapshot is stored immutable, settings not locked.
      expect(plan.settingsLocked, 0);
      expect(planEngineVersion, 'circadian_engine-0.4.0');
      expect(plan.engineVersion, 'circadian_engine-0.4.0');

      final snapshot = jsonDecode(plan.profileSnapshotJson) as Map<String, dynamic>;
      expect(snapshot['engine_version'], 'circadian_engine-0.4.0');
      expect(snapshot['tzdata_version'], bundledTzdataVersion);
      expect(snapshot['generated_at_utc_ms'], preTripMs);
      final toggles = snapshot['toggles'] as Map<String, dynamic>;
      expect(toggles['use_melatonin'], isFalse);
      expect(toggles['use_caffeine'], isTrue);
      expect(toggles['use_pre_travel'], isTrue);
      expect(toggles['use_naps'], isTrue);
      final snapProfile = snapshot['profile'] as Map<String, dynamic>;
      expect(snapProfile['sleep_start_min'], 1380);
      expect(snapProfile['chronotype'], 'INTERMEDIATE');

      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents, hasLength(1));
      expect(currents.single.id, plan.id);

      final blocks = await PlanRepository(db).getPlanBlocks(plan.id);
      expect(blocks, hasLength(outcome.segmented.stitchedPlan.blocks.length));
      final checkpoints = await PlanRepository(db).getPlanCheckpoints(plan.id);
      expect(checkpoints, hasLength(outcome.segmented.stitchedPlan.checkpoints.length));
      // A SLEEP block exists in a long-haul plan and carries FR-10 guidance.
      expect(blocks.any((b) => b.actionType == 'SLEEP'), isTrue);
    });

    test('multi-segment trip persists one current plan per segment', () async {
      final trip = await makeTrip(legs: [mustLeg(), returnLeg()]);
      final outcome = await makeController().generate(trip.id);

      expect(outcome.segmented.segments, hasLength(2));
      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.map((p) => p.segmentType), ['OUTBOUND', 'HOMEBOUND']);

      var blockCount = 0;
      var checkpointCount = 0;
      for (final plan in currents) {
        blockCount += (await PlanRepository(db).getPlanBlocks(plan.id)).length;
        checkpointCount += (await PlanRepository(db).getPlanCheckpoints(plan.id)).length;
      }
      // Conservation: no block/checkpoint dropped across segment slicing.
      expect(blockCount, outcome.segmented.stitchedPlan.blocks.length);
      expect(checkpointCount, outcome.segmented.stitchedPlan.checkpoints.length);
    });

    test('snapshot is immutable after a profile edit (FR-02)', () async {
      final trip = await makeTrip();
      final outcome = await makeController().generate(trip.id);
      final before = outcome.plans.single.profileSnapshotJson;

      await ProfileRepository(db).upsert(
        ProfileUpsert(
          id: profile.id,
          sleepStartMin: 1320,
          sleepEndMin: 360,
          chronotype: 'EXTREME_MORNING',
          ageYears: 41,
          sex: 'FEMALE',
          defaultUseCaffeine: false,
        ),
      );

      final stored = await PlanRepository(db).getPlan(outcome.plans.single.id);
      expect(stored!.profileSnapshotJson, before);
    });

    test('melatonin without consent is blocked before solving', () async {
      final trip = await makeTrip();
      await expectLater(
        makeController().generate(trip.id, settings: const PlanSettings(useMelatonin: true)),
        throwsA(isA<MelatoninConsentRequiredError>()),
      );
      expect(await PlanRepository(db).getCurrentPlans(trip.id), isEmpty);
    });

    test('malformed persisted contraindication JSON fails closed before solving', () async {
      await ProfileRepository(db).upsert(
        ProfileUpsert(
          id: profile.id,
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 30,
          sex: 'FEMALE',
          melatoninConsentUtc: 123456,
          melatoninContraindicationsJson: '{corrupted',
        ),
      );
      final trip = await makeTrip();
      var solverCalls = 0;
      Future<eng.SegmentedPlanResult> forbiddenSolver(eng.SolverInput input) async {
        solverCalls++;
        throw StateError('solver must not run for malformed contraindication JSON');
      }

      final controller = PlanController(
        tripRepository: TripRepository(db),
        profileRepository: ProfileRepository(db),
        planRepository: PlanRepository(db),
        airportRepository: AirportRepository(airportDb),
        nowUtcMs: () => clockMs,
        solve: forbiddenSolver,
      );
      await expectLater(
        controller.generate(trip.id, settings: const PlanSettings(useMelatonin: true)),
        throwsA(isA<MelatoninContraindicatedError>()),
      );
      expect(solverCalls, 0);
    });

    test('melatonin contraindication is blocked before solving even with consent', () async {
      await ProfileRepository(db).upsert(
        ProfileUpsert(
          id: profile.id,
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 30,
          sex: 'FEMALE',
          melatoninConsentUtc: 123456,
          melatoninContraindicationsJson: '["fluvoxamine"]',
        ),
      );
      final trip = await makeTrip();
      var solverCalls = 0;
      Future<eng.SegmentedPlanResult> forbiddenSolver(eng.SolverInput input) async {
        solverCalls++;
        throw StateError('solver must not run for contraindicated melatonin');
      }

      final controller = PlanController(
        tripRepository: TripRepository(db),
        profileRepository: ProfileRepository(db),
        planRepository: PlanRepository(db),
        airportRepository: AirportRepository(airportDb),
        nowUtcMs: () => clockMs,
        solve: forbiddenSolver,
      );
      await expectLater(
        controller.generate(trip.id, settings: const PlanSettings(useMelatonin: true)),
        throwsA(isA<MelatoninContraindicatedError>()),
      );
      expect(solverCalls, 0);
      expect(await PlanRepository(db).getCurrentPlans(trip.id), isEmpty);
    });

    test(
      'pregnantOrNursing is passed independently of caffeine phenotype and blocks melatonin',
      () async {
        await ProfileRepository(db).upsert(
          ProfileUpsert(
            id: profile.id,
            sleepStartMin: 1380,
            sleepEndMin: 420,
            chronotype: 'INTERMEDIATE',
            ageYears: 30,
            sex: 'FEMALE',
            melatoninConsentUtc: 123456,
            pregnantOrNursing: true,
          ),
        );
        final trip = await makeTrip();
        eng.SolverInput? captured;
        Future<eng.SegmentedPlanResult> capturingSolver(eng.SolverInput input) {
          captured = input;
          return fakeSolver(input);
        }

        final controller = PlanController(
          tripRepository: TripRepository(db),
          profileRepository: ProfileRepository(db),
          planRepository: PlanRepository(db),
          airportRepository: AirportRepository(airportDb),
          nowUtcMs: () => clockMs,
          solve: capturingSolver,
        );
        await controller.generate(trip.id);
        expect(captured!.profile.clinicalScreen.pregnantOrNursing, isTrue);
        expect(eng.evaluateClinicalGates(captured!.profile).dailyCaffeineCapMg, 200);
        await expectLater(
          controller.generate(trip.id, settings: const PlanSettings(useMelatonin: true)),
          throwsA(isA<MelatoninContraindicatedError>()),
        );
      },
    );

    test('block clinical metadata is persisted and replayed in a prior plan', () async {
      final trip = await makeTrip();
      var calls = 0;
      eng.PlanResult? seenPrior;
      Future<eng.SegmentedPlanResult> metadataSolver(eng.SolverInput input) async {
        calls++;
        if (calls > 1) {
          seenPrior = input.priorPlan;
        }
        final start = input.legs.first.depUtcMs;
        final block = eng.ActionBlock(
          startUtcMs: start,
          endUtcMs: start + hourMs,
          type: eng.ActionType.avoidLight,
          contextEnv: eng.ContextEnv.groundDay,
          guidanceCode: 'avoid_light',
          targetLuxMin: 0,
          targetLuxMax: 10,
          eyewearMode: eng.EyewearMode.cat3Driving,
          napTier: eng.NapTier.power15Min,
        );
        final checkpoint = eng.StateCheckpoint(
          timestampUtcMs: start + hourMs,
          predictedCbtminMs: start + 2 * hourMs,
          state: const eng.EngineState(x: 0.5, xc: 0.1, n: 0.2, s: 0.4),
        );
        final plan = eng.PlanResult(
          blocks: [block],
          checkpoints: [checkpoint],
          strategy: eng.Strategy.shiftAdvance,
        );
        final segment = eng.TripSegment(index: 0, type: eng.SegmentType.outbound, legs: input.legs);
        return eng.SegmentedPlanResult(
          segments: [eng.SegmentPlan(segment: segment, plan: plan)],
          stitchedPlan: plan,
        );
      }

      final controller = PlanController(
        tripRepository: TripRepository(db),
        profileRepository: ProfileRepository(db),
        planRepository: PlanRepository(db),
        airportRepository: AirportRepository(airportDb),
        nowUtcMs: () => clockMs,
        solve: metadataSolver,
      );
      final first = await controller.generate(trip.id);
      final stored = (await PlanRepository(db).getPlanBlocks(first.plans.single.id)).single;
      expect(stored.eyewearMode, 'CAT3_DRIVING');
      expect(stored.napTier, 'POWER_15_MIN');
      await controller.generate(trip.id);
      final replayed = seenPrior!.blocks.firstWhere((b) => b.type == eng.ActionType.avoidLight);
      expect(replayed.eyewearMode, eng.EyewearMode.cat3Driving);
      expect(replayed.napTier, eng.NapTier.power15Min);
    });

    test('missing airport is a typed error with no partial plan', () async {
      final ghostLeg = ResolvedLeg(
        originIata: 'BLR',
        destIata: 'ZZZ',
        depIanaTz: 'Asia/Kolkata',
        depWall: '2026-12-20T22:15',
        arrIanaTz: 'UTC',
        arrWall: '2026-12-21T10:00',
        depUtcMs: depMs,
        arrUtcMs: depMs + 12 * hourMs,
        depTzOffsetMin: 330,
        arrTzOffsetMin: 0,
        tzdataVersion: bundledTzdataVersion,
      );
      final trip = await makeTrip(legs: [ghostLeg]);

      await expectLater(
        makeController().generate(trip.id),
        throwsA(isA<MissingAirportError>().having((e) => e.iata, 'iata', 'ZZZ')),
      );
      expect(await PlanRepository(db).getCurrentPlans(trip.id), isEmpty);
    });

    test('unknown trip id is a typed error', () async {
      await expectLater(makeController().generate('ghost-trip'), throwsA(isA<TripNotFoundError>()));
    });

    test('invalid persisted profile sleep window is blocked before solving', () async {
      final trip = await makeTrip();
      var solverCalls = 0;
      Future<eng.SegmentedPlanResult> forbiddenSolver(eng.SolverInput input) async {
        solverCalls++;
        throw StateError('solver must not run for an invalid profile window');
      }

      for (final window in [(0, 1410), (0, 180)]) {
        // 23.5 h and 3 h windows are both outside the accepted 4-12 h range.
        await ProfileRepository(db).upsert(
          ProfileUpsert(
            id: profile.id,
            sleepStartMin: window.$1,
            sleepEndMin: window.$2,
            chronotype: 'INTERMEDIATE',
            ageYears: 30,
            sex: 'FEMALE',
          ),
        );
        final controller = PlanController(
          tripRepository: TripRepository(db),
          profileRepository: ProfileRepository(db),
          planRepository: PlanRepository(db),
          airportRepository: AirportRepository(airportDb),
          nowUtcMs: () => clockMs,
          solve: forbiddenSolver,
        );
        await expectLater(
          controller.generate(trip.id),
          throwsA(isA<InvalidProfileSleepWindowError>()),
        );
      }

      expect(solverCalls, 0);
      expect(await PlanRepository(db).getCurrentPlans(trip.id), isEmpty);
      expect(
        const InvalidProfileSleepWindowError().toString(),
        contains('InvalidProfileSleepWindowError'),
      );
    });

    test(
      'legacy engineVersion plan refuses freeze and regenerates fresh on explicit flag',
      () async {
        final trip = await makeTrip();
        final legacy = await seedPlan(
          trip.id,
          engineVersion: 'circadian_engine-0.1.0',
          blocks: [blk(depMs, depMs + hourMs, 'SLEEP', 'GROUND_NIGHT', 'sleep_dark_fallback')],
        );
        final inputs = <eng.SolverInput>[];
        final controller = PlanController(
          tripRepository: TripRepository(db),
          profileRepository: ProfileRepository(db),
          planRepository: PlanRepository(db),
          airportRepository: AirportRepository(airportDb),
          nowUtcMs: () => clockMs,
          solve: (input) {
            inputs.add(input);
            return fakeSolver(input);
          },
        );

        await expectLater(controller.generate(trip.id), throwsA(isA<eng.PriorPlanMismatchError>()));
        expect(inputs, isEmpty);
        var currents = await PlanRepository(db).getCurrentPlans(trip.id);
        expect(currents.single.id, legacy.id);

        final outcome = await controller.generate(trip.id, freshSolveOnMismatch: true);
        expect(inputs, hasLength(1));
        expect(inputs.single.priorPlan, isNull);
        expect(inputs.single.replanFromNow, isFalse);
        expect(outcome.plans.single.engineVersion, 'circadian_engine-0.4.0');
        final snapshot =
            jsonDecode(outcome.plans.single.profileSnapshotJson) as Map<String, dynamic>;
        expect(snapshot['engine_version'], 'circadian_engine-0.4.0');
        currents = await PlanRepository(db).getCurrentPlans(trip.id);
        expect(currents.single.id, outcome.plans.single.id);
        expect((await PlanRepository(db).getPlan(legacy.id))!.isCurrent, 0);
      },
    );

    test('fresh generation and same-version replan preserve prior-plan behavior', () async {
      final trip = await makeTrip();
      final inputs = <eng.SolverInput>[];
      final controller = PlanController(
        tripRepository: TripRepository(db),
        profileRepository: ProfileRepository(db),
        planRepository: PlanRepository(db),
        airportRepository: AirportRepository(airportDb),
        nowUtcMs: () => clockMs,
        solve: (input) {
          inputs.add(input);
          return fakeSolver(input);
        },
      );

      final first = await controller.generate(trip.id);
      expect(first.plans.single.engineVersion, 'circadian_engine-0.4.0');
      expect(inputs, hasLength(1));
      expect(inputs[0].priorPlan, isNull);
      expect(inputs[0].replanFromNow, isFalse);

      final second = await controller.generate(trip.id);
      expect(second.plans.single.engineVersion, 'circadian_engine-0.4.0');
      expect(inputs, hasLength(2));
      expect(inputs[1].priorPlan, isNotNull);
      expect(inputs[1].priorPlan!.blocks, isNotEmpty);
      expect(inputs[1].replanFromNow, isTrue);
    });

    test('short-notice fresh plan regenerates without a false horizon mismatch', () async {
      clockMs = depMs - 12 * hourMs;
      final trip = await makeTrip();
      final controller = makeController();
      final first = await controller.generate(trip.id);
      final firstStart = first.segmented.stitchedPlan.blocks
          .where((b) => b.priority == 1)
          .map((b) => b.startUtcMs)
          .reduce((a, b) => a < b ? a : b);
      final desired = depMs - 3 * 24 * hourMs;
      expect(firstStart, greaterThan(desired));
      expect(first.segmented.stitchedPlan.requestedHorizonStartUtcMs, desired);

      clockMs = depMs - 11 * hourMs;
      final second = await controller.generate(trip.id);
      final replannedStart = second.segmented.stitchedPlan.blocks
          .where((b) => b.priority == 1)
          .map((b) => b.startUtcMs)
          .reduce((a, b) => a < b ? a : b);
      expect(replannedStart, firstStart);
    });

    test('DRAFT trip becomes UPCOMING on first generation', () async {
      final trip = await makeTrip(status: 'DRAFT');
      await makeController().generate(trip.id);
      final stored = await TripRepository(db).getById(trip.id);
      expect(stored!.status, 'UPCOMING');
    });

    test('prior-plan mismatch throws by default; explicit fresh flag regenerates', () async {
      final trip = await makeTrip(status: 'ACTIVE');
      final seeded = await seedPlan(
        trip.id,
        locked: true,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );
      var calls = 0;
      final seen = <eng.SolverInput>[];
      Future<eng.SegmentedPlanResult> flaky(eng.SolverInput input) async {
        calls++;
        seen.add(input);
        if (input.priorPlan != null) {
          throw eng.PriorPlanMismatchError('test mismatch');
        }
        return await fakeSolver(input);
      }

      final controller = PlanController(
        tripRepository: TripRepository(db),
        profileRepository: ProfileRepository(db),
        planRepository: PlanRepository(db),
        airportRepository: AirportRepository(airportDb),
        nowUtcMs: () => clockMs,
        solve: flaky,
      );

      // Default contract (Task 11): the typed mismatch reaches the caller
      // and the current plan stays untouched.
      await expectLater(
        controller.generate(trip.id, confirmRegenerate: true),
        throwsA(isA<eng.PriorPlanMismatchError>()),
      );
      expect(calls, 1);
      var currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, seeded.id);

      // Explicit fresh confirmation: one mismatch attempt, then the fresh
      // solve replaces the currents.
      final outcome = await controller.generate(
        trip.id,
        confirmRegenerate: true,
        freshSolveOnMismatch: true,
      );
      expect(calls, 3);
      expect(seen[0].priorPlan, isNotNull);
      expect(seen[1].priorPlan, isNotNull);
      expect(seen[2].priorPlan, isNull);
      expect(seen[2].replanFromNow, isFalse);
      expect(outcome.plans, hasLength(1));
      currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, outcome.plans.single.id);
    });

    test(
      'legacy circadian_engine-0.3.0 persisted plan triggers fresh regeneration on 0.4.0',
      () async {
        final trip = await makeTrip(legs: [mustLeg()]);
        final clockMs = depMs + 2 * hourMs;
        final seeded = await seedPlan(
          trip.id,
          engineVersion: 'circadian_engine-0.3.0',
          blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
        );
        final seen = <eng.SolverInput>[];
        final controller = PlanController(
          tripRepository: TripRepository(db),
          profileRepository: ProfileRepository(db),
          planRepository: PlanRepository(db),
          airportRepository: AirportRepository(airportDb),
          nowUtcMs: () => clockMs,
          solve: (input) async {
            seen.add(input);
            return await fakeSolver(input);
          },
        );

        await expectLater(
          controller.generate(trip.id, confirmRegenerate: true),
          throwsA(isA<eng.PriorPlanMismatchError>()),
        );
        expect(seen, isEmpty);
        var currents = await PlanRepository(db).getCurrentPlans(trip.id);
        expect(currents.single.id, seeded.id);

        final outcome = await controller.generate(
          trip.id,
          confirmRegenerate: true,
          freshSolveOnMismatch: true,
        );
        expect(seen, hasLength(1));
        expect(seen.single.priorPlan, isNull);
        expect(seen.single.replanFromNow, isFalse);
        expect(outcome.plans, hasLength(1));
        currents = await PlanRepository(db).getCurrentPlans(trip.id);
        expect(currents.single.id, outcome.plans.single.id);
      },
    );

    test('segment shrink on regeneration demotes ghost segments', () async {
      final trip = await makeTrip(legs: [mustLeg(), returnLeg()]);
      final first = await makeController().generate(trip.id);
      expect(first.plans.map((p) => p.segmentType), ['OUTBOUND', 'HOMEBOUND']);
      final ghostId = first.plans.firstWhere((p) => p.segmentType == 'HOMEBOUND').id;

      // Edit the itinerary down to a one-way trip, then regenerate.
      await TripRepository(db).updateTrip(
        trip.id,
        TripUpsert(
          profileId: profile.id,
          title: trip.title,
          status: trip.status,
          homeIanaTz: trip.homeIanaTz,
        ),
        legs: [LegUpsert(legOrder: 0, resolved: mustLeg())],
      );
      final second = await makeController().generate(trip.id);

      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.map((p) => p.segmentType), ['OUTBOUND']);
      expect(currents.single.id, second.plans.single.id);
      // The ghost HOMEBOUND row survives only as a demoted (non-current) plan,
      // and no ghost blocks leak into the stitched current timeline.
      expect((await PlanRepository(db).getPlan(ghostId))!.isCurrent, 0);
      var stitched = 0;
      for (final plan in currents) {
        stitched += (await PlanRepository(db).getPlanBlocks(plan.id)).length;
      }
      expect(stitched, second.segmented.stitchedPlan.blocks.length);
    });

    test('ACTIVE trip status alone locks regeneration (I1)', () async {
      final trip = await makeTrip();
      final first = await makeController().generate(trip.id);
      expect(first.plans.single.settingsLocked, 0);
      final firstId = first.plans.single.id;

      // Trip later becomes ACTIVE; its stored plan row still says unlocked.
      await TripRepository(db).updateTrip(
        trip.id,
        TripUpsert(
          profileId: profile.id,
          title: trip.title,
          status: 'ACTIVE',
          homeIanaTz: trip.homeIanaTz,
        ),
      );

      await expectLater(
        makeController().generate(trip.id),
        throwsA(isA<LockedPlanRegenerationRequiredError>()),
      );
      var currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, firstId);

      final second = await makeController().generate(trip.id, confirmRegenerate: true);
      expect(second.plans.single.id, isNot(firstId));
      currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, second.plans.single.id);
    });

    test('regenerating an ACTIVE locked plan requires confirm', () async {
      final trip = await makeTrip(status: 'ACTIVE');
      final first = await makeController().generate(trip.id);
      expect(first.plans.single.settingsLocked, 1);
      final firstId = first.plans.single.id;

      await expectLater(
        makeController().generate(trip.id),
        throwsA(isA<LockedPlanRegenerationRequiredError>()),
      );
      var currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, firstId);

      final second = await makeController().generate(trip.id, confirmRegenerate: true);
      expect(second.plans.single.id, isNot(firstId));
      currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, second.plans.single.id);
    });
  });

  group('PlanRepository.saveGeneration (atomic generation save)', () {
    PlanSave saveFor(String tripId, String segment, {String strategy = 'SHIFT_ADVANCE'}) {
      return PlanSave(
        PlanUpsert(
          tripId: tripId,
          segmentType: segment,
          strategy: strategy,
          engineVersion: 'test-engine',
          profileSnapshotJson: '{}',
          horizonStartUtcMs: depMs,
          horizonEndUtcMs: depMs + hourMs,
        ),
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );
    }

    test('success replaces the whole current set in one call', () async {
      final trip = await makeTrip();
      final repo = PlanRepository(db);
      final seededOut = await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );
      final seededHome = await seedPlan(
        trip.id,
        segmentType: 'HOMEBOUND',
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      final saved = await repo.saveGeneration(trip.id, [
        saveFor(trip.id, 'OUTBOUND'),
        saveFor(trip.id, 'HOMEBOUND'),
      ]);

      expect(saved, hasLength(2));
      final currents = await repo.getCurrentPlans(trip.id);
      expect(currents.map((p) => p.id), saved.map((p) => p.id));
      expect((await repo.getPlan(seededOut.id))!.isCurrent, 0);
      expect((await repo.getPlan(seededHome.id))!.isCurrent, 0);
    });

    test('demotes currents whose segment is absent from the new set', () async {
      final trip = await makeTrip();
      final repo = PlanRepository(db);
      await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );
      final seededHome = await seedPlan(
        trip.id,
        segmentType: 'HOMEBOUND',
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      final saved = await repo.saveGeneration(trip.id, [saveFor(trip.id, 'OUTBOUND')]);

      final currents = await repo.getCurrentPlans(trip.id);
      expect(currents.map((p) => p.id), [saved.single.id]);
      expect((await repo.getPlan(seededHome.id))!.isCurrent, 0);
    });

    test('rejects empty and mismatched-trip generations', () async {
      final trip = await makeTrip();
      final repo = PlanRepository(db);

      expect(() => repo.saveGeneration(trip.id, const []), throwsArgumentError);
      expect(
        () => repo.saveGeneration(trip.id, [saveFor('another-trip', 'OUTBOUND')]),
        throwsArgumentError,
      );
    });

    test('mid-generation failure rolls back: previous currents intact', () async {
      final trip = await makeTrip();
      final repo = PlanRepository(db);
      final seeded = await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      // Second save violates the strategy CHECK — the whole generation,
      // including the first (valid) segment and the demotion, rolls back.
      await expectLater(
        repo.saveGeneration(trip.id, [
          saveFor(trip.id, 'OUTBOUND'),
          saveFor(trip.id, 'HOMEBOUND', strategy: 'BOGUS'),
        ]),
        throwsA(anything),
      );

      final currents = await repo.getCurrentPlans(trip.id);
      expect(currents.map((p) => p.id), [seeded.id]);
      expect(currents.single.isCurrent, 1);
      final blocks = await repo.getPlanBlocks(seeded.id);
      expect(blocks, hasLength(1));
    });
  });

  group('computeNowView', () {
    final t0 = depMs;

    test('current and next primaries around now', () {
      final blocks = [
        rowBlock(t0, t0 + hourMs, 'SEEK_LIGHT'),
        rowBlock(t0 + hourMs, t0 + 2 * hourMs, 'SLEEP'),
        // Overlay markers never become the Now current/next.
        rowBlock(t0, t0, 'MELATONIN', priority: 2),
      ];
      final view = computeNowView(blocks, t0 + hourMs ~/ 2);
      expect(view.current?.actionType, 'SEEK_LIGHT');
      expect(view.next?.actionType, 'SLEEP');
      expect(view.finished, isFalse);
    });

    test('before the horizon: no current, next upcoming', () {
      final view = computeNowView([rowBlock(t0, t0 + hourMs, 'SEEK_LIGHT')], t0 - hourMs);
      expect(view.current, isNull);
      expect(view.next?.actionType, 'SEEK_LIGHT');
      expect(view.finished, isFalse);
    });

    test('after the horizon: finished', () {
      final view = computeNowView([rowBlock(t0, t0 + hourMs, 'SEEK_LIGHT')], t0 + hourMs);
      expect(view.current, isNull);
      expect(view.next, isNull);
      expect(view.finished, isTrue);
    });

    test('empty plan', () {
      final view = computeNowView(const [], t0);
      expect(view.current, isNull);
      expect(view.next, isNull);
      expect(view.finished, isFalse);
    });
  });

  group('displayOffsetMin / formatDisplayTime (FR-15)', () {
    final legs = <LegSpan>[
      (depUtcMs: depMs, arrUtcMs: depMs + 10 * hourMs, depTzOffsetMin: 330, arrTzOffsetMin: -480),
      (
        depUtcMs: depMs + 50 * hourMs,
        arrUtcMs: depMs + 60 * hourMs,
        depTzOffsetMin: -480,
        arrTzOffsetMin: 330,
      ),
    ];

    test('HOME and DESTINATION are fixed endpoint offsets', () {
      expect(displayOffsetMin(mode: DisplayTzMode.home, utcMs: depMs, legs: legs), 330);
      expect(displayOffsetMin(mode: DisplayTzMode.destination, utcMs: depMs, legs: legs), 330);
      // Destination = final leg arrival offset.
      expect(
        displayOffsetMin(mode: DisplayTzMode.destination, utcMs: depMs, legs: [legs.first]),
        -480,
      );
    });

    test('AUTO interpolates in flight and uses ground-local offset', () {
      // Before first departure: origin offset.
      expect(displayOffsetMin(mode: DisplayTzMode.auto, utcMs: depMs - hourMs, legs: legs), 330);
      // Mid-flight: linear interpolation 330 -> -480 at 50% = -75.
      expect(
        displayOffsetMin(mode: DisplayTzMode.auto, utcMs: depMs + 5 * hourMs, legs: legs),
        -75,
      );
      // Layover: previous arrival offset.
      expect(
        displayOffsetMin(mode: DisplayTzMode.auto, utcMs: depMs + 20 * hourMs, legs: legs),
        -480,
      );
      // After final arrival: final destination offset.
      expect(
        displayOffsetMin(mode: DisplayTzMode.auto, utcMs: depMs + 61 * hourMs, legs: legs),
        330,
      );
    });

    test('empty legs resolve to offset 0; label formatting is wall-clock', () {
      expect(displayOffsetMin(mode: DisplayTzMode.auto, utcMs: depMs, legs: const []), 0);
      expect(formatDisplayTime(depMs, 330), '2026-12-20 22:15');
      expect(formatDisplayTime(depMs, -480), '2026-12-20 08:45');
    });
  });

  group('guidance resolution (FR-16)', () {
    GuidanceCard card(String text) => GuidanceCard(instruction: text, whyNow: 'w', tips: const []);

    test('composite > guidance_code > action_type > null', () {
      final cards = {
        'SEEK_LIGHT_GROUND_DAY': card('composite'),
        'seek_light': card('guidance'),
        'SEEK_LIGHT': card('action'),
      };
      expect(
        resolveGuidanceCard(
          cards,
          guidanceCode: 'seek_light',
          actionType: 'SEEK_LIGHT',
          contextEnv: 'GROUND_DAY',
        )?.instruction,
        'composite',
      );
      expect(
        resolveGuidanceCard(
          cards,
          guidanceCode: 'seek_light',
          actionType: 'SEEK_LIGHT',
          contextEnv: 'IN_FLIGHT',
        )?.instruction,
        'guidance',
      );
      expect(
        resolveGuidanceCard(
          cards,
          guidanceCode: 'other',
          actionType: 'SEEK_LIGHT',
          contextEnv: 'IN_FLIGHT',
        )?.instruction,
        'action',
      );
      expect(
        resolveGuidanceCard(
          cards,
          guidanceCode: 'other',
          actionType: 'NAP',
          contextEnv: 'IN_FLIGHT',
        ),
        isNull,
      );
    });

    test('parse defaults missing tips/fallback', () {
      final parsed = parseGuidanceCards(
        jsonEncode({
          'cards': {
            'x': {'instruction': 'Do it', 'why_now': 'Because'},
          },
        }),
      );
      expect(parsed['x']!.instruction, 'Do it');
      expect(parsed['x']!.whyNow, 'Because');
      expect(parsed['x']!.tips, isEmpty);
      expect(parsed['x']!.fallback, isNull);
    });
  });

  group('timeline widgets', () {
    testWidgets('Now view shows current and next at fake clock', (tester) async {
      clockMs = depMs + hourMs ~/ 2;
      final trip = await makeTrip();
      await seedPlan(
        trip.id,
        blocks: [
          blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light'),
          blk(depMs + hourMs, depMs + 2 * hourMs, 'SLEEP', 'GROUND_NIGHT', 'sleep_dark_fallback'),
        ],
      );

      await pumpPlan(tester, trip);

      expect(byId('now_current_action'), findsOneWidget);
      expect(
        find.descendant(
          of: byId('now_current_action'),
          matching: find.textContaining('Seek light'),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(of: byId('now_next_action'), matching: find.textContaining('Sleep')),
        findsWidgets,
      );
      expect(byId('plan_visual_grid'), findsOneWidget);
      await tapId(tester, 'plan_view_toggle_list');
      expect(byId('timeline_list'), findsOneWidget);
      expect(byId('tz_toggle'), findsOneWidget);
    });

    testWidgets('list tile uses friendly copy and a single instant for point blocks', (
      tester,
    ) async {
      clockMs = depMs - hourMs;
      final trip = await makeTrip();
      await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs, 'CAFFEINE_CUTOFF', 'GROUND_NIGHT', 'caffeine_cutoff')],
      );
      await pumpPlan(tester, trip);
      await tapId(tester, 'plan_view_toggle_list');

      expect(find.text('Caffeine cutoff'), findsWidgets);
      expect(find.textContaining('GROUND_NIGHT'), findsNothing);
      expect(find.textContaining('→'), findsNothing);
      expect(
        find.descendant(of: byId('timeline_block_0'), matching: find.textContaining('·')),
        findsWidgets,
      );
    });

    testWidgets('list tile keeps the range for interval blocks and humanizes context', (
      tester,
    ) async {
      clockMs = depMs - hourMs;
      final trip = await makeTrip();
      await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + 2 * hourMs, 'SLEEP', 'GROUND_NIGHT', 'sleep_dark_fallback')],
      );
      await pumpPlan(tester, trip);
      await tapId(tester, 'plan_view_toggle_list');

      expect(find.text('Sleep'), findsWidgets);
      expect(find.textContaining('→'), findsWidgets);
      expect(find.textContaining('On the ground · night'), findsWidgets);
      expect(find.textContaining('GROUND_NIGHT'), findsNothing);
    });

    testWidgets('finished plan shows completion state', (tester) async {
      clockMs = depMs + 3 * hourMs;
      final trip = await makeTrip();
      await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip);

      expect(
        find.descendant(
          of: byId('now_current_action'),
          matching: find.textContaining('Plan complete'),
        ),
        findsWidgets,
      );
    });

    testWidgets('TZ toggle re-labels times without changing block UTC', (tester) async {
      clockMs = depMs - 2 * hourMs;
      final trip = await makeTrip();
      final plan = await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );
      final before = (await PlanRepository(db).getPlanBlocks(plan.id)).single.startUtcMs;

      await pumpPlan(tester, trip);
      // AUTO at the departure instant = origin offset (+05:30): 22:15.
      expect(find.textContaining('2026-12-20 22:15'), findsWidgets);

      await tester.tap(find.text('Destination time').first);
      await settle(tester);
      expect(find.textContaining('2026-12-20 08:45'), findsWidgets);

      final after = (await PlanRepository(db).getPlanBlocks(plan.id)).single.startUtcMs;
      expect(after, before);
      expect(after, depMs);
    });

    testWidgets('tapping a SLEEP block opens guidance with FR-10 fallback', (tester) async {
      clockMs = depMs - hourMs;
      final trip = await makeTrip();
      await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + 2 * hourMs, 'SLEEP', 'GROUND_NIGHT', 'sleep_dark_fallback')],
      );

      await pumpPlan(tester, trip);
      await tapBlockTitle(tester, 0, 'Sleep');
      await pumpUntilFound(tester, find.textContaining('Sleep now in a dark, cool room'));

      expect(byId('block_detail_sheet'), findsOneWidget);
      // Composite SLEEP_GROUND_NIGHT wins over the generic engine code.
      expect(find.textContaining('Sleep now in a dark, cool room'), findsOneWidget);
      expect(find.textContaining('Why now?'), findsOneWidget);
      expect(find.textContaining(fr10FallbackText), findsWidgets);
    });

    testWidgets('missing guidance card shows honest unavailable + FR-10 for SLEEP', (tester) async {
      clockMs = depMs - hourMs;
      final trip = await makeTrip();
      await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + hourMs, 'SLEEP', 'AIRPORT_TRANSIT', 'bogus_code')],
      );

      await pumpPlan(tester, trip);
      await tapBlockTitle(tester, 0, 'Sleep');
      await pumpUntilFound(tester, find.textContaining('Guidance unavailable'));

      expect(byId('block_detail_sheet'), findsOneWidget);
      expect(find.textContaining('Guidance unavailable'), findsOneWidget);
      expect(find.textContaining(fr10FallbackText), findsWidgets);
    });

    testWidgets('SLEEP detail shows bounded duration/when line, FR-10 and early-wake tip', (
      tester,
    ) async {
      clockMs = depMs - hourMs;
      final trip = await makeTrip();
      await seedPlan(
        trip.id,
        blocks: [
          blk(
            depMs,
            depMs + 90 * Duration.millisecondsPerMinute,
            'SLEEP',
            'GROUND_NIGHT',
            'sleep_dark_fallback',
          ),
        ],
      );

      await pumpPlan(tester, trip);
      await tapBlockTitle(tester, 0, 'Sleep');
      await pumpUntilFound(tester, find.textContaining('Sleep now in a dark, cool room'));

      expect(byId('sleep_duration_line'), findsOneWidget);
      final line = find.descendant(
        of: byId('sleep_duration_line'),
        matching: find.textContaining('Scheduled sleep · 1.5 h'),
      );
      expect(line, findsOneWidget);
      expect(
        find.descendant(
          of: byId('sleep_duration_line'),
          matching: find.textContaining('Scheduled sleep · 1.5 h · 2026-12-20 22:15 → '),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('bounded plan sleep window'), findsOneWidget);
      expect(find.textContaining(fr10FallbackText), findsWidgets);
      expect(
        find.textContaining(
          "If you wake early, get up and continue the next plan block; don't force extra sleep",
        ),
        findsWidgets,
      );
    });

    testWidgets('SLEEP detail without whenLabel falls back to local wake time', (tester) async {
      final block = ActionBlock(
        id: 'sleep-detail',
        planId: 'p1',
        startUtcMs: depMs,
        endUtcMs: depMs + 2 * hourMs,
        actionType: 'SLEEP',
        priority: 1,
        contextEnv: 'GROUND_NIGHT',
        guidanceCode: 'sleep_dark_fallback',
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: BlockDetailSheet(block: block)),
          ),
        ),
      );
      await pumpUntilFound(tester, find.textContaining('Sleep now in a dark, cool room'));

      final line = tester.widget<Text>(
        find.descendant(of: byId('sleep_duration_line'), matching: find.byType(Text)),
      );
      expect(line.data, startsWith('Scheduled sleep · 2 h · ends '));
      expect(RegExp(r'ends \d{2}:\d{2}$').hasMatch(line.data!), isTrue);
    });

    testWidgets('detail sheet states its range, context and zone', (tester) async {
      final block = ActionBlock(
        id: 'ctx',
        planId: 'p1',
        startUtcMs: depMs,
        endUtcMs: depMs + hourMs,
        actionType: 'SLEEP',
        priority: 1,
        contextEnv: 'GROUND_NIGHT',
        guidanceCode: 'sleep_dark_fallback',
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: BlockDetailSheet(block: block, whenLabel: '22:00 → 23:00', zoneLabel: 'Auto'),
            ),
          ),
        ),
      );
      await pumpUntilFound(tester, find.textContaining('Sleep now in a dark'));
      expect(byId('block_detail_context'), findsOneWidget);
      expect(find.textContaining('On the ground · night · 22:00 → 23:00 · Auto'), findsOneWidget);
      expect(find.text('Sleep'), findsWidgets);
      expect(find.text('SLEEP'), findsNothing);
    });

    testWidgets('point block detail shows one instant', (tester) async {
      final block = ActionBlock(
        id: 'pt',
        planId: 'p1',
        startUtcMs: depMs,
        endUtcMs: depMs,
        actionType: 'CAFFEINE_CUTOFF',
        priority: 2,
        contextEnv: 'GROUND_DAY',
        guidanceCode: 'caffeine_cutoff',
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: BlockDetailSheet(block: block, whenLabel: '18:30'),
            ),
          ),
        ),
      );
      await pumpUntilFound(tester, find.textContaining('Caffeine cutoff'));
      expect(find.textContaining('→'), findsNothing);
    });

    testWidgets('clinical warning codes render as actionable clinical guidance', (tester) async {
      clockMs = depMs - hourMs;
      final trip = await makeTrip();
      await seedPlan(
        trip.id,
        profileSnapshotJson: jsonEncode({
          'clinical_warnings': ['NON_24_SPECIALIST_REFERRAL', 'MELATONIN_CONTRAINDICATED'],
        }),
        blocks: [blk(depMs, depMs + hourMs, 'NEUTRAL', 'GROUND_DAY', 'neutral')],
      );
      await pumpPlan(tester, trip);
      expect(byId('clinical_warnings_banner'), findsOneWidget);
      expect(find.textContaining('sleep specialist'), findsOneWidget);
      expect(find.textContaining('Melatonin is suppressed'), findsOneWidget);
      expect(find.textContaining('NON_24_SPECIALIST_REFERRAL'), findsNothing);
    });

    testWidgets('pregnancy profile suppresses old plan melatonin blocks and prompts regeneration', (
      tester,
    ) async {
      clockMs = depMs - hourMs;
      final trip = await makeTrip();
      await seedPlan(
        trip.id,
        blocks: [
          blk(
            depMs,
            depMs + 30 * Duration.millisecondsPerMinute,
            'SEEK_LIGHT',
            'GROUND_DAY',
            'seek_light',
          ),
          BlockUpsert(
            startUtcMs: depMs + hourMs,
            endUtcMs: depMs + hourMs,
            actionType: 'MELATONIN',
            contextEnv: 'GROUND_DAY',
            guidanceCode: 'melatonin',
            priority: 2,
            doseMgMin: 0.5,
            doseMgMax: 0.5,
          ),
        ],
      );
      await ProfileRepository(db).upsert(
        ProfileUpsert(
          id: profile.id,
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 30,
          sex: 'FEMALE',
          pregnantOrNursing: true,
          melatoninConsentUtc: 123456,
        ),
      );
      await pumpPlan(tester, trip);
      expect(byId('melatonin_safety_override_banner'), findsOneWidget);
      expect(find.textContaining('Melatonin withdrawn from this plan'), findsOneWidget);
      await tapId(tester, 'plan_view_toggle_list');
      expect(find.text('Melatonin'), findsNothing);
    });

    testWidgets('existing plan downgrades seek-light and warns after bipolar profile edit', (
      tester,
    ) async {
      clockMs = depMs - hourMs;
      final trip = await makeTrip();
      await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );
      await ProfileRepository(db).upsert(
        ProfileUpsert(
          id: profile.id,
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 30,
          sex: 'FEMALE',
          bipolarHistory: true,
        ),
      );
      await pumpPlan(tester, trip);
      expect(byId('light_safety_override_banner'), findsOneWidget);
      expect(find.textContaining('Bipolar spectrum history'), findsOneWidget);
      await tapId(tester, 'plan_view_toggle_list');
      expect(find.text('Seek light'), findsNothing);
    });

    testWidgets(
      'existing plan suppresses seek-light and shows referral when light perception off',
      (tester) async {
        clockMs = depMs - hourMs;
        final trip = await makeTrip();
        await seedPlan(
          trip.id,
          blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
        );
        await ProfileRepository(db).upsert(
          ProfileUpsert(
            id: profile.id,
            sleepStartMin: 1380,
            sleepEndMin: 420,
            chronotype: 'INTERMEDIATE',
            ageYears: 30,
            sex: 'FEMALE',
            lightPerception: false,
          ),
        );
        await pumpPlan(tester, trip);
        expect(byId('light_safety_override_banner'), findsOneWidget);
        expect(find.textContaining('sleep specialist'), findsOneWidget);
        await tapId(tester, 'plan_view_toggle_list');
        expect(find.text('Seek light'), findsNothing);
      },
    );

    testWidgets('fresh bipolar plan keeps phase-delay seek-light without override banner', (
      tester,
    ) async {
      clockMs = depMs - hourMs;
      final trip = await makeTrip();
      await seedPlan(
        trip.id,
        profileSnapshotJson: jsonEncode({
          'profile': {
            'clinical_screen': {'bipolar_history': true, 'light_perception': true},
          },
        }),
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );
      await ProfileRepository(db).upsert(
        ProfileUpsert(
          id: profile.id,
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 30,
          sex: 'FEMALE',
          bipolarHistory: true,
        ),
      );
      await pumpPlan(tester, trip);
      expect(byId('light_safety_override_banner'), findsNothing);
      expect(
        tester
            .widget<PlanVisual>(find.byType(PlanVisual))
            .blocks
            .where((b) => b.actionType == 'SEEK_LIGHT'),
        isNotEmpty,
      );
    });

    testWidgets('long interval caffeine block triggers pregnancy cap override', (tester) async {
      clockMs = depMs - hourMs;
      final trip = await makeTrip();
      await seedPlan(
        trip.id,
        blocks: [
          blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light'),
          BlockUpsert(
            startUtcMs: depMs + hourMs,
            endUtcMs: depMs + hourMs + 18 * hourMs,
            actionType: 'CAFFEINE_OK',
            contextEnv: 'GROUND_DAY',
            guidanceCode: 'caffeine_ok',
            priority: 2,
            doseMgMin: 42,
            doseMgMax: 42,
          ),
        ],
      );
      await ProfileRepository(db).upsert(
        ProfileUpsert(
          id: profile.id,
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 30,
          sex: 'FEMALE',
          pregnantOrNursing: true,
        ),
      );
      await pumpPlan(tester, trip);
      expect(byId('caffeine_safety_override_banner'), findsOneWidget);
      expect(
        tester
            .widget<PlanVisual>(find.byType(PlanVisual))
            .blocks
            .where((b) => b.actionType == 'CAFFEINE_OK'),
        isEmpty,
      );
    });

    testWidgets('existing plan suppresses over-cap caffeine blocks after pregnancy edit', (
      tester,
    ) async {
      clockMs = depMs - hourMs;
      final trip = await makeTrip();
      await seedPlan(
        trip.id,
        blocks: [
          blk(
            depMs,
            depMs + 15 * Duration.millisecondsPerMinute,
            'SEEK_LIGHT',
            'GROUND_DAY',
            'seek_light',
          ),
          for (var i = 0; i < 6; i++)
            BlockUpsert(
              startUtcMs: depMs + (1 + 2 * i) * hourMs,
              endUtcMs: depMs + (1 + 2 * i) * hourMs + 15 * Duration.millisecondsPerMinute,
              actionType: 'CAFFEINE_OK',
              contextEnv: 'GROUND_DAY',
              guidanceCode: 'caffeine_ok',
              priority: 2,
              doseMgMin: 42,
              doseMgMax: 42,
            ),
        ],
      );
      await ProfileRepository(db).upsert(
        ProfileUpsert(
          id: profile.id,
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 30,
          sex: 'FEMALE',
          pregnantOrNursing: true,
        ),
      );
      await pumpPlan(tester, trip);
      expect(byId('caffeine_safety_override_banner'), findsOneWidget);
      expect(find.byType(PlanVisual), findsOneWidget);
      // Caffeine overlay markers are removed from the visible plan.
      expect(
        tester
            .widget<PlanVisual>(find.byType(PlanVisual))
            .blocks
            .where((b) => b.actionType == 'CAFFEINE_OK'),
        isEmpty,
      );
    });

    testWidgets('light-restricted users get clinician-safe seek-light guidance', (tester) async {
      final block = ActionBlock(
        id: 'seek-meta',
        planId: 'p1',
        startUtcMs: depMs,
        endUtcMs: depMs + 30 * Duration.millisecondsPerMinute,
        actionType: 'SEEK_LIGHT',
        priority: 1,
        contextEnv: 'GROUND_DAY',
        guidanceCode: 'seek_light',
        targetLuxMin: 250,
        targetLuxMax: 500,
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: BlockDetailSheet(block: block, lightRestricted: true)),
          ),
        ),
      );
      await pumpUntilFound(tester, find.textContaining('Do not seek outdoor daylight'));
      expect(find.text('Capped light only'), findsOneWidget);
      expect(find.text('Seek light'), findsNothing);
      expect(find.textContaining('UV-protective eyewear'), findsWidgets);
      expect(find.textContaining('Leave sunglasses off'), findsNothing);
    });

    testWidgets('block detail surfaces eyewear, melatonin mode, and nap tier metadata', (
      tester,
    ) async {
      final melBlock = ActionBlock(
        id: 'mel-meta',
        planId: 'p1',
        startUtcMs: depMs,
        endUtcMs: depMs,
        actionType: 'MELATONIN',
        priority: 2,
        contextEnv: 'GROUND_NIGHT',
        guidanceCode: 'melatonin',
        doseMgMin: 0.5,
        doseMgMax: 0.5,
        eyewearMode: 'AMBER_INDOOR_530NM',
        melatoninMode: 'CHRONOBIOTIC',
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: BlockDetailSheet(block: melBlock)),
          ),
        ),
      );
      await pumpUntilFound(tester, find.textContaining('Melatonin'));
      expect(find.textContaining('Melatonin mode: Chronobiotic'), findsOneWidget);
      expect(find.textContaining('Eyewear: Amber indoor'), findsOneWidget);

      final napBlock = ActionBlock(
        id: 'nap-meta',
        planId: 'p1',
        startUtcMs: depMs,
        endUtcMs: depMs + 75 * Duration.millisecondsPerMinute,
        actionType: 'NAP',
        priority: 1,
        contextEnv: 'GROUND_DAY',
        guidanceCode: 'nap',
        napTier: 'RECOVERY_75_MIN',
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: BlockDetailSheet(block: napBlock)),
          ),
        ),
      );
      await pumpUntilFound(tester, find.textContaining('Nap tier'));
      expect(find.textContaining('Nap tier: Recovery (75 min)'), findsOneWidget);
    });

    testWidgets('non-SLEEP detail keeps no sleep duration line or FR-10 fallback', (tester) async {
      clockMs = depMs - hourMs;
      final trip = await makeTrip();
      await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip);
      await tapBlockTitle(tester, 0, 'Seek light');
      await pumpUntilFound(tester, find.textContaining('Get outside into daylight'));

      expect(byId('sleep_duration_line'), findsNothing);
      expect(find.textContaining(fr10FallbackText), findsNothing);
      expect(find.textContaining('bounded plan sleep window'), findsNothing);
    });

    testWidgets('generate sheet confirms and persists a plan (fake solver)', (tester) async {
      final trip = await makeTrip();

      await pumpPlan(tester, trip, controller: makeController(fake: true));

      // No current plan: the generate sheet is presented on arrival.
      expect(byId('generate_confirm'), findsOneWidget);
      expect(byId('settings_melatonin_toggle'), findsOneWidget);
      expect(byId('settings_caffeine_toggle'), findsOneWidget);
      expect(byId('settings_pre_travel_toggle'), findsOneWidget);
      expect(byId('settings_naps_toggle'), findsOneWidget);

      await tapId(tester, 'generate_confirm');

      expect(byId('plan_visual_grid'), findsOneWidget);
      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents, hasLength(1));
      final snapshot = jsonDecode(currents.single.profileSnapshotJson) as Map<String, dynamic>;
      final toggles = snapshot['toggles'] as Map<String, dynamic>;
      expect(toggles['use_melatonin'], isFalse);
      expect(toggles['use_caffeine'], isTrue);
    });

    testWidgets('generate sheet Force anchor ships anchor on the LHR-SFO QT (FR-14/I3)', (
      tester,
    ) async {
      // Eligible QT fixture mirroring eng._sfoTotal48: LHR->SFO out 08:00Z->
      // 19:00Z (11 h), 26 h stay, SFO->LHR back 21:00Z->08:00Z (11 h) — a
      // 48 h round trip returning to the origin offset, stay <= 72 h. The
      // sync engine solver (eng.solveTrip behind the PlanController seam)
      // keeps the real comparator/strategy in the widget test without
      // paying isolate latency in the fake-async zone.
      final trip = await makeTrip(
        legs: [
          // mustLeg defaults already give dest SFO / arrTz America/Los_Angeles.
          mustLeg(
            origin: 'LHR',
            depTz: 'Europe/London',
            depWall: '2026-12-20T08:00',
            arrWall: '2026-12-20T11:00',
          ),
          mustLeg(
            origin: 'SFO',
            dest: 'LHR',
            depTz: 'America/Los_Angeles',
            depWall: '2026-12-21T13:00',
            arrTz: 'Europe/London',
            arrWall: '2026-12-22T08:00',
          ),
        ],
      );
      final controller = PlanController(
        tripRepository: TripRepository(db),
        profileRepository: ProfileRepository(db),
        planRepository: PlanRepository(db),
        airportRepository: AirportRepository(airportDb),
        nowUtcMs: () => clockMs,
        solve: (input) async => eng.solveTrip(input),
      );

      await pumpPlan(tester, trip, controller: controller);

      expect(byId('settings_quick_turnaround_override'), findsOneWidget);
      await ensureVisibleSlow(tester, find.text('Force anchor'));
      await tester.tap(find.text('Force anchor'));
      await settle(tester);
      await tapId(tester, 'generate_confirm');

      expect(byId('plan_visual_grid'), findsOneWidget);
      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents, isNotEmpty);
      expect(currents.every((plan) => plan.strategy == 'QUICK_TURNAROUND_ANCHOR'), isTrue);
      final snapshot = jsonDecode(currents.first.profileSnapshotJson) as Map<String, dynamic>;
      expect(snapshot['quick_turnaround_override'], 'FORCE_ANCHOR');
    });

    testWidgets('generate sheet Auto on the same LHR-SFO QT snapshots AUTO (FR-14/I3)', (
      tester,
    ) async {
      // Contrast case for the Force-anchor test above: same fixture, the
      // default Auto selection. (On this fixture Auto also ships Anchor —
      // measured ratio ~0.70 in the engine tests — but the persisted
      // override differs, which is what the sheet wiring must prove.)
      final trip = await makeTrip(
        legs: [
          // mustLeg defaults already give dest SFO / arrTz America/Los_Angeles.
          mustLeg(
            origin: 'LHR',
            depTz: 'Europe/London',
            depWall: '2026-12-20T08:00',
            arrWall: '2026-12-20T11:00',
          ),
          mustLeg(
            origin: 'SFO',
            dest: 'LHR',
            depTz: 'America/Los_Angeles',
            depWall: '2026-12-21T13:00',
            arrTz: 'Europe/London',
            arrWall: '2026-12-22T08:00',
          ),
        ],
      );
      final controller = PlanController(
        tripRepository: TripRepository(db),
        profileRepository: ProfileRepository(db),
        planRepository: PlanRepository(db),
        airportRepository: AirportRepository(airportDb),
        nowUtcMs: () => clockMs,
        solve: (input) async => eng.solveTrip(input),
      );

      await pumpPlan(tester, trip, controller: controller);
      await tapId(tester, 'generate_confirm');

      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents, isNotEmpty);
      final snapshot = jsonDecode(currents.first.profileSnapshotJson) as Map<String, dynamic>;
      expect(snapshot['quick_turnaround_override'], 'AUTO');
    });

    testWidgets('melatonin toggle without consent routes to consent sheet', (tester) async {
      final trip = await makeTrip();

      await pumpPlan(tester, trip, controller: makeController(fake: true));
      await tapId(tester, 'settings_melatonin_toggle');
      expect(find.textContaining('Melatonin safety check'), findsOneWidget);

      await tapId(tester, 'consent_decline');
      await tapId(tester, 'generate_confirm');

      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents, hasLength(1));
      final snapshot = jsonDecode(currents.single.profileSnapshotJson) as Map<String, dynamic>;
      expect((snapshot['toggles'] as Map<String, dynamic>)['use_melatonin'], isFalse);
    });

    testWidgets('acknowledging consent enables melatonin for this plan', (tester) async {
      final trip = await makeTrip();

      await pumpPlan(tester, trip, controller: makeController(fake: true));
      await tapId(tester, 'settings_melatonin_toggle');
      await tapId(tester, 'consent_acknowledge');
      await tapId(tester, 'generate_confirm');

      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents, hasLength(1));
      final snapshot = jsonDecode(currents.single.profileSnapshotJson) as Map<String, dynamic>;
      expect((snapshot['toggles'] as Map<String, dynamic>)['use_melatonin'], isTrue);
      expect((await ProfileRepository(db).getSingle())!.melatoninConsentUtc, isNotNull);
    });

    testWidgets('missing airport surfaces typed error in sheet, no plan saved', (tester) async {
      final ghostLeg = ResolvedLeg(
        originIata: 'BLR',
        destIata: 'ZZZ',
        depIanaTz: 'Asia/Kolkata',
        depWall: '2026-12-20T22:15',
        arrIanaTz: 'UTC',
        arrWall: '2026-12-21T10:00',
        depUtcMs: depMs,
        arrUtcMs: depMs + 12 * hourMs,
        depTzOffsetMin: 330,
        arrTzOffsetMin: 0,
        tzdataVersion: bundledTzdataVersion,
      );
      final trip = await makeTrip(legs: [ghostLeg]);

      await pumpPlan(tester, trip);
      await tapId(tester, 'generate_confirm');

      expect(byId('generate_error'), findsOneWidget);
      expect(find.textContaining('ZZZ'), findsWidgets);
      expect(await PlanRepository(db).getCurrentPlans(trip.id), isEmpty);
    });

    testWidgets('invalid profile sleep window shows edit-profile path to onboarding', (
      tester,
    ) async {
      await ProfileRepository(db).upsert(
        ProfileUpsert(
          id: profile.id,
          sleepStartMin: 0,
          sleepEndMin: 1410,
          chronotype: 'INTERMEDIATE',
          ageYears: 30,
          sex: 'FEMALE',
        ),
      );
      final trip = await makeTrip();

      await pumpPlan(tester, trip, controller: makeController(fake: true));
      await tapId(tester, 'generate_confirm');

      expect(byId('invalid_profile_edit_profile'), findsOneWidget);
      expect(find.textContaining('sleep window'), findsWidgets);
      await tapId(tester, 'invalid_profile_edit_cancel');
      expect(byId('generate_error'), findsOneWidget);
      expect(await PlanRepository(db).getCurrentPlans(trip.id), isEmpty);

      await tapId(tester, 'generate_confirm');
      await tapId(tester, 'invalid_profile_edit_profile');
      expect(find.byKey(const ValueKey('onboarding_age')), findsOneWidget);
      expect(await PlanRepository(db).getCurrentPlans(trip.id), isEmpty);
    });

    testWidgets('legacy plan notice shows and its regenerate action replaces legacy plan', (
      tester,
    ) async {
      clockMs = depMs - 12 * hourMs;
      final trip = await makeTrip(legs: [mustLeg()]);
      final seeded = await seedPlan(
        trip.id,
        locked: true,
        engineVersion: 'circadian_engine-0.1.0',
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip, controller: makeController(fake: true));
      expect(byId('legacy_plan_notice'), findsOneWidget);
      expect(
        find.text(
          'This plan was generated by an older engine and may include unrealistic sleep '
          'lengths. Regenerate for a bounded plan.',
        ),
        findsOneWidget,
      );

      await tapId(tester, 'legacy_plan_regenerate');
      expect(find.text('Regenerate from now?'), findsOneWidget);
      await tapId(tester, 'regenerate_confirm');
      expect(byId('generate_confirm'), findsOneWidget);
      await tapId(tester, 'generate_confirm');
      await tapId(tester, 'disruption_regenerate_fresh');

      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, isNot(seeded.id));
      expect(currents.single.engineVersion, planEngineVersion);
      await settle(tester);
      expect(byId('legacy_plan_notice'), findsNothing);
      expect(find.textContaining('older engine'), findsNothing);
    });

    testWidgets('current-engine plan shows no legacy notice', (tester) async {
      clockMs = depMs - 12 * hourMs;
      final trip = await makeTrip(legs: [mustLeg()]);
      await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip);
      expect(byId('legacy_plan_notice'), findsNothing);
      expect(find.textContaining('older engine'), findsNothing);
    });

    testWidgets('legacy plan regeneration routes through fresh confirmation and persists 0.3.0', (
      tester,
    ) async {
      clockMs = depMs - 12 * hourMs;
      final trip = await makeTrip(legs: [mustLeg()]);
      final seeded = await seedPlan(
        trip.id,
        locked: true,
        engineVersion: 'circadian_engine-0.1.0',
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip, controller: makeController(fake: true));
      await tapId(tester, 'regenerate_plan');
      await tapId(tester, 'regenerate_confirm');
      await tapId(tester, 'generate_confirm');

      expect(
        find.text("Past plan can't be preserved with these changes. Regenerate from scratch?"),
        findsOneWidget,
      );
      await tapId(tester, 'disruption_fresh_cancel');
      var currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, seeded.id);
      expect(byId('generate_confirm'), findsOneWidget);

      await tapId(tester, 'generate_confirm');
      await tapId(tester, 'disruption_regenerate_fresh');
      currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, isNot(seeded.id));
      expect(currents.single.engineVersion, 'circadian_engine-0.4.0');
    });

    testWidgets('ACTIVE status alone triggers the regenerate dialog (I1)', (tester) async {
      // Plan row itself is unlocked (generated while UPCOMING), but the trip
      // is now ACTIVE — regeneration must still ask first.
      final trip = await makeTrip(status: 'ACTIVE');
      final seeded = await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip);
      await tapId(tester, 'regenerate_plan');
      expect(find.text('Regenerate from now?'), findsOneWidget);

      await tapId(tester, 'regenerate_cancel');
      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, seeded.id);
    });

    testWidgets('regenerating a locked ACTIVE plan: cancel keeps old plan', (tester) async {
      final trip = await makeTrip(status: 'ACTIVE');
      final seeded = await seedPlan(
        trip.id,
        locked: true,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip);
      await tapId(tester, 'regenerate_plan');
      expect(find.text('Regenerate from now?'), findsOneWidget);

      await tapId(tester, 'regenerate_cancel');
      var currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, seeded.id);

      // Confirming opens the settings sheet; cancelling it also keeps plan.
      await tapId(tester, 'regenerate_plan');
      await tapId(tester, 'regenerate_confirm');
      expect(byId('generate_confirm'), findsOneWidget);
      await tapId(tester, 'generate_cancel');
      currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, seeded.id);
    });
  });
}
