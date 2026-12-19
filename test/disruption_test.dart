import 'dart:async';
import 'dart:convert';

import 'package:circadian_engine/circadian_engine.dart' as eng;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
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
import 'package:jetlag_manager/features/disruption/disruption_modal.dart';
import 'package:jetlag_manager/features/timeline/timeline_screen.dart';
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

/// Taps the first match for [id] (adherence ids repeat per block row).
Future<void> tapIdFirst(WidgetTester tester, String id) async {
  final finder = byId(id).first;
  await ensureVisibleSlow(tester, finder);
  await tester.tap(finder);
  await settle(tester);
}

/// Taps [id] scoped inside the block-detail sheet (the row controls behind
/// the sheet share the same identifiers).
Future<void> tapIdInDetailSheet(WidgetTester tester, String id) async {
  final finder = find.descendant(of: byId('block_detail_sheet'), matching: byId(id));
  await ensureVisibleSlow(tester, finder);
  await tester.tap(finder);
  await settle(tester);
}

Future<void> enterByKey(WidgetTester tester, String key, String text) async {
  final finder = find.byKey(ValueKey(key));
  await ensureVisibleSlow(tester, finder);
  await tester.enterText(finder, text);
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
      " ('SFO','KSFO','San Francisco International','San Francisco','US',37.619,-122.3748,'America/Los_Angeles',1),"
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

/// Return leg delayed by 3 h (same 19 h block duration).
ResolvedLeg delayedReturnLeg() => mustLeg(
  origin: 'SFO',
  dest: 'BLR',
  depTz: 'America/Los_Angeles',
  depWall: '2026-12-27T17:05',
  arrTz: 'Asia/Kolkata',
  arrWall: '2026-12-29T01:35',
);

/// Reroute leg inserted after the outbound arrival (SFO → JFK).
ResolvedLeg rerouteLeg() => mustLeg(
  origin: 'SFO',
  dest: 'JFK',
  depTz: 'America/Los_Angeles',
  depWall: '2026-12-21T10:45',
  arrTz: 'America/New_York',
  arrWall: '2026-12-21T19:05',
);

/// Outbound leg moved 2 days earlier (shifts the horizon before the prior
/// plan's first block — the FR-07 preservation mismatch case).
ResolvedLeg earlierOutboundLeg() =>
    mustLeg(depWall: '2026-12-18T22:15', arrWall: '2026-12-19T01:45');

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

/// Fake solver that refuses any replan carrying a prior plan (the engine's
/// [eng.PriorPlanMismatchError] contract) and solves fresh otherwise.
Future<eng.SegmentedPlanResult> mismatchSolver(eng.SolverInput input) async {
  if (input.priorPlan != null) {
    throw eng.PriorPlanMismatchError('prior plan does not cover the new horizon');
  }
  return await fakeSolver(input);
}

/// Trip repository whose second [updateTrip] (the rollback write in the
/// decline test) fails, simulating a persistence failure mid-rollback.
final class FlakyRollbackRepo extends TripRepository {
  new(super.db);

  int updates = 0;

  @override
  Future<Trip> updateTrip(String id, TripUpsert value, {List<LegUpsert>? legs}) {
    updates++;
    if (updates == 2) {
      throw StateError('rollback write failed');
    }
    return super.updateTrip(id, value, legs: legs);
  }
}

typedef BlockKey = ({int start, int end, String type, String context});

List<BlockKey> blockKeys(List<ActionBlock> blocks) {
  final keys =
      [
        for (final b in blocks)
          (start: b.startUtcMs, end: b.endUtcMs, type: b.actionType, context: b.contextEnv),
      ]..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        return byStart != 0 ? byStart : a.end.compareTo(b.end);
      });
  return keys;
}

/// Fully-past blocks (end <= [nowMs]): the interior of the frozen prefix the
/// engine guarantees bit-identical across a replan.
List<BlockKey> pastBlockKeys(List<ActionBlock> blocks, int nowMs) => blockKeys([
  for (final b in blocks)
    if (b.endUtcMs <= nowMs) b,
]);

void main() {
  late AppDatabase db;
  late AirportDatabase airportDb;
  late UserProfile profile;
  late int clockMs;

  final depMs = DateTime.utc(2026, 12, 20, 16, 45).millisecondsSinceEpoch;
  const hourMs = Duration.millisecondsPerHour;
  final preTripMs = DateTime.utc(2026, 12).millisecondsSinceEpoch;
  final midTripMs = DateTime.utc(2026, 12, 23).millisecondsSinceEpoch;

  setUp(() async {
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

  PlanController makeController({bool fake = false, PlanSolver? solve}) {
    return PlanController(
      tripRepository: TripRepository(db),
      profileRepository: ProfileRepository(db),
      planRepository: PlanRepository(db),
      airportRepository: AirportRepository(airportDb),
      nowUtcMs: () => clockMs,
      solve: solve ?? (fake ? fakeSolver : null),
    );
  }

  Future<Trip> makeTrip({required List<ResolvedLeg> legs, String status = 'UPCOMING'}) {
    return TripRepository(db).createTrip(
      TripUpsert(
        profileId: profile.id,
        title: 'BLR to SFO',
        status: status,
        homeIanaTz: 'Asia/Kolkata',
      ),
      legs: [for (var i = 0; i < legs.length; i++) LegUpsert(legOrder: i, resolved: legs[i])],
    );
  }

  Future<List<ActionBlock>> currentBlocks(String tripId) async {
    final repo = PlanRepository(db);
    final blocks = <ActionBlock>[];
    for (final plan in await repo.getCurrentPlans(tripId)) {
      blocks.addAll(await repo.getPlanBlocks(plan.id));
    }
    blocks.sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
    return blocks;
  }

  Future<List<CircadianStateCheckpoint>> currentCheckpoints(String tripId) async {
    final repo = PlanRepository(db);
    final rows = <CircadianStateCheckpoint>[];
    for (final plan in await repo.getCurrentPlans(tripId)) {
      rows.addAll(await repo.getPlanCheckpoints(plan.id));
    }
    rows.sort((a, b) => a.timestampUtcMs.compareTo(b.timestampUtcMs));
    return rows;
  }

  /// LegUpserts mirroring the persisted rows (ids preserved), as the modal
  /// builds them from the stored legs it was handed.
  Future<List<LegUpsert>> persistedUpserts(String tripId) async {
    final rows = await TripRepository(db).getLegsForTrip(tripId);
    final airports = AirportRepository(airportDb);
    final upserts = <LegUpsert>[];
    for (final row in rows) {
      final origin = await airports.byIata(row.originIata);
      final dest = await airports.byIata(row.destIata);
      upserts.add(
        LegUpsert(
          id: row.id,
          legOrder: row.legOrder,
          carrierIata: row.carrierIata,
          flightNumber: row.flightNumber,
          status: row.status,
          resolved: ResolvedLeg(
            originIata: row.originIata,
            destIata: row.destIata,
            depIanaTz: origin!.ianaTimezone,
            depWall: row.depLocalWall,
            arrIanaTz: dest!.ianaTimezone,
            arrWall: row.arrLocalWall,
            depUtcMs: row.depUtcMs,
            arrUtcMs: row.arrUtcMs,
            depTzOffsetMin: row.depTzOffsetMin,
            arrTzOffsetMin: row.arrTzOffsetMin,
            tzdataVersion: row.tzdataVersion,
          ),
        ),
      );
    }
    return upserts;
  }

  Future<CircadianPlan> seedPlan(
    String tripId, {
    required List<BlockUpsert> blocks,
    bool locked = false,
    String engineVersion = planEngineVersion,
  }) {
    final start = blocks.first.startUtcMs;
    final end = blocks.map((b) => b.endUtcMs).reduce((a, b) => a > b ? a : b);
    return PlanRepository(db).savePlan(
      PlanUpsert(
        tripId: tripId,
        segmentType: 'OUTBOUND',
        strategy: 'SHIFT_ADVANCE',
        engineVersion: engineVersion,
        settingsLocked: locked,
        profileSnapshotJson: '{}',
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

  group('snapshot settings (FR-02 locked snapshot governs replans)', () {
    test('parses toggles, pre-travel days and quick-turnaround override', () {
      const json =
          '{"toggles":{"use_melatonin":true,"use_caffeine":false,'
          '"use_pre_travel":false,"use_naps":false},"pre_travel_days":1,'
          '"quick_turnaround_override":"FORCE_ANCHOR"}';
      final settings = planSettingsFromSnapshotJson(json);
      expect(settings.useMelatonin, isTrue);
      expect(settings.useCaffeine, isFalse);
      expect(settings.usePreTravel, isFalse);
      expect(settings.useNaps, isFalse);
      expect(settings.preTravelDays, 1);
      expect(settings.quickTurnaroundOverride.dbValue, 'FORCE_ANCHOR');
    });

    test('missing/legacy keys fall back to the generation defaults', () {
      final settings = planSettingsFromSnapshotJson('{}');
      expect(settings.useMelatonin, isFalse);
      expect(settings.useCaffeine, isTrue);
      expect(settings.usePreTravel, isTrue);
      expect(settings.useNaps, isTrue);
      expect(settings.preTravelDays, 3);
      expect(settings.quickTurnaroundOverride, eng.QuickTurnaroundOverride.auto);
    });
  });

  group('disruption replanning (real engine, plain async)', () {
    test('delaying the return leg +3h preserves fully-past blocks, recomputes future', () async {
      clockMs = preTripMs;
      final trip = await makeTrip(legs: [mustLeg(), returnLeg()]);
      final first = await makeController().generate(trip.id);
      final settings = planSettingsFromSnapshotJson(first.plans.first.profileSnapshotJson);
      final beforeBlocks = await currentBlocks(trip.id);
      final beforeCheckpoints = await currentCheckpoints(trip.id);
      clockMs = midTripMs;
      final pastBefore = pastBlockKeys(beforeBlocks, midTripMs);
      expect(pastBefore, isNotEmpty);

      final rollback = await persistedUpserts(trip.id);
      final delayed = delayedReturnLeg();
      final newLegs = [
        rollback[0],
        LegUpsert(
          id: rollback[1].id,
          legOrder: 1,
          carrierIata: rollback[1].carrierIata,
          flightNumber: rollback[1].flightNumber,
          status: 'DELAYED',
          resolved: delayed,
        ),
      ];

      final outcome = await persistAndReplanDisruption(
        tripRepository: TripRepository(db),
        planController: makeController(),
        trip: trip,
        newLegs: newLegs,
        rollbackLegs: rollback,
        settings: settings,
        onPriorMismatch: () async => fail('delay must not mismatch the prior plan'),
      );
      expect(outcome, isNotNull);

      final afterBlocks = await currentBlocks(trip.id);
      // Past (fully before now) blocks are bit-identical by identity tuple.
      expect(pastBlockKeys(afterBlocks, midTripMs), pastBefore);
      final pastCheckpointsBefore = [
        for (final c in beforeCheckpoints)
          if (c.timestampUtcMs < midTripMs) (c.timestampUtcMs, c.oscX, c.oscXc, c.sleepPressureS),
      ];
      final afterCheckpoints = await currentCheckpoints(trip.id);
      final pastCheckpointsAfter = [
        for (final c in afterCheckpoints)
          if (c.timestampUtcMs < midTripMs) (c.timestampUtcMs, c.oscX, c.oscXc, c.sleepPressureS),
      ];
      expect(pastCheckpointsAfter, pastCheckpointsBefore);
      // Future blocks were recomputed: the tuple lists from now on differ.
      expect(
        blockKeys([
          for (final b in afterBlocks)
            if (b.startUtcMs >= midTripMs) b,
        ]),
        isNot(
          blockKeys([
            for (final b in beforeBlocks)
              if (b.startUtcMs >= midTripMs) b,
          ]),
        ),
      );
      // The flight itself moved: no in-flight block at the old departure.
      final oldDep = returnLeg().depUtcMs;
      expect(
        afterBlocks.any(
          (b) =>
              b.contextEnv == 'IN_FLIGHT' &&
              b.startUtcMs >= oldDep &&
              b.startUtcMs < oldDep + hourMs,
        ),
        isFalse,
      );
      expect(
        afterBlocks.any(
          (b) =>
              b.contextEnv == 'IN_FLIGHT' &&
              b.startUtcMs >= delayed.depUtcMs - hourMs &&
              b.startUtcMs < delayed.arrUtcMs,
        ),
        isTrue,
      );
      final stored = await TripRepository(db).getLegsForTrip(trip.id);
      expect(stored[1].status, 'DELAYED');
      expect(stored[1].depUtcMs, delayed.depUtcMs);
    });

    test('canceling a leg excludes it from the solve but preserves the past', () async {
      clockMs = preTripMs;
      final trip = await makeTrip(legs: [mustLeg(), returnLeg()]);
      final first = await makeController().generate(trip.id);
      final settings = planSettingsFromSnapshotJson(first.plans.first.profileSnapshotJson);
      clockMs = midTripMs;
      final pastBefore = pastBlockKeys(await currentBlocks(trip.id), midTripMs);
      expect(pastBefore, isNotEmpty);

      final rollback = await persistedUpserts(trip.id);
      final canceledUpsert = LegUpsert(
        id: rollback[1].id,
        legOrder: 1,
        carrierIata: rollback[1].carrierIata,
        flightNumber: rollback[1].flightNumber,
        status: 'CANCELED',
        resolved: rollback[1].resolved,
      );

      final outcome = await persistAndReplanDisruption(
        tripRepository: TripRepository(db),
        planController: makeController(),
        trip: trip,
        newLegs: [rollback[0], canceledUpsert],
        rollbackLegs: rollback,
        settings: settings,
        onPriorMismatch: () async => fail('cancel must not mismatch the prior plan'),
      );
      expect(outcome, isNotNull);

      final stored = await TripRepository(db).getLegsForTrip(trip.id);
      expect(stored.map((l) => l.status), contains('CANCELED'));

      final afterBlocks = await currentBlocks(trip.id);
      expect(pastBlockKeys(afterBlocks, midTripMs), pastBefore);
      // No in-flight context survives for the canceled leg's window.
      final window = returnLeg();
      expect(
        afterBlocks.any(
          (b) =>
              b.contextEnv == 'IN_FLIGHT' &&
              b.startUtcMs < window.arrUtcMs &&
              b.endUtcMs > window.depUtcMs,
        ),
        isFalse,
      );
      // Only the outbound segment remains current.
      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.map((p) => p.segmentType), ['OUTBOUND']);
    });

    test('inserting a rerouted leg that changes destination regenerates fresh on sleep policy '
        'mismatch', () async {
      clockMs = preTripMs;
      final trip = await makeTrip(legs: [mustLeg()]);
      final first = await makeController().generate(trip.id);
      final settings = planSettingsFromSnapshotJson(first.plans.first.profileSnapshotJson);
      clockMs = depMs - 12 * hourMs;
      final pastBefore = pastBlockKeys(await currentBlocks(trip.id), clockMs);
      expect(pastBefore, isNotEmpty);

      final rollback = await persistedUpserts(trip.id);
      final reroute = rerouteLeg();
      final newLegs = [rollback[0], LegUpsert(legOrder: 1, resolved: reroute)];

      var mismatchConfirmed = false;
      final outcome = await persistAndReplanDisruption(
        tripRepository: TripRepository(db),
        planController: makeController(),
        trip: trip,
        newLegs: newLegs,
        rollbackLegs: rollback,
        settings: settings,
        onPriorMismatch: () async {
          mismatchConfirmed = true;
          return true;
        },
      );
      expect(outcome, isNotNull);
      // The destination change flips the target-shift ramp, so prior-prefix
      // SLEEP slots violate the new hard sleep-opportunity policy; the
      // disruption flow must route through fresh regeneration from now
      // instead of grandfathering the unsafe prefix (design §5.8/§9).
      expect(mismatchConfirmed, isTrue);

      final stored = await TripRepository(db).getLegsForTrip(trip.id);
      expect(stored, hasLength(2));
      expect(stored[1].originIata, 'SFO');
      expect(stored[1].destIata, 'JFK');

      final afterBlocks = await currentBlocks(trip.id);
      expect(afterBlocks.any((b) => b.startUtcMs < clockMs), isFalse);
      expect(
        afterBlocks.any(
          (b) =>
              b.contextEnv == 'IN_FLIGHT' &&
              b.startUtcMs < reroute.arrUtcMs &&
              b.endUtcMs > reroute.depUtcMs,
        ),
        isTrue,
      );
    });

    test(
      'mismatch: cancel rolls legs back and leaves the plan untouched; fresh regenerates',
      () async {
        clockMs = depMs - 12 * hourMs;
        final trip = await makeTrip(legs: [mustLeg()]);
        final first = await makeController().generate(trip.id);
        final settings = planSettingsFromSnapshotJson(first.plans.first.profileSnapshotJson);
        final planIdBefore = first.plans.single.id;

        final rollback = await persistedUpserts(trip.id);
        final earlier = earlierOutboundLeg();
        List<LegUpsert> earlierLegs() => [
          LegUpsert(id: rollback[0].id, legOrder: 0, resolved: earlier),
        ];

        final cancelled = await persistAndReplanDisruption(
          tripRepository: TripRepository(db),
          planController: makeController(),
          trip: trip,
          newLegs: earlierLegs(),
          rollbackLegs: rollback,
          settings: settings,
          onPriorMismatch: () async => false,
        );
        expect(cancelled, isNull);
        var currents = await PlanRepository(db).getCurrentPlans(trip.id);
        expect(currents.single.id, planIdBefore);
        var stored = await TripRepository(db).getLegsForTrip(trip.id);
        expect(stored.single.depLocalWall, '2026-12-20T22:15');

        final fresh = await persistAndReplanDisruption(
          tripRepository: TripRepository(db),
          planController: makeController(),
          trip: trip,
          newLegs: earlierLegs(),
          rollbackLegs: rollback,
          settings: settings,
          onPriorMismatch: () async => true,
        );
        expect(fresh, isNotNull);
        currents = await PlanRepository(db).getCurrentPlans(trip.id);
        expect(currents.single.id, isNot(planIdBefore));
        stored = await TripRepository(db).getLegsForTrip(trip.id);
        expect(stored.single.depLocalWall, '2026-12-18T22:15');
      },
    );
  });

  group('adherence controls (widget + repository)', () {
    testWidgets('logging then overwriting adherence persists, enqueues, and reflects in UI', (
      tester,
    ) async {
      clockMs = depMs + hourMs ~/ 2;
      final trip = await makeTrip(legs: [mustLeg()]);
      final plan = await seedPlan(
        trip.id,
        blocks: [
          blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light'),
          blk(depMs + hourMs, depMs + 2 * hourMs, 'SLEEP', 'GROUND_NIGHT', 'sleep_dark_fallback'),
        ],
      );
      final seededBlocks = await PlanRepository(db).getPlanBlocks(plan.id);
      final firstBlockId = seededBlocks.first.id;

      await pumpPlan(tester, trip);
      await tapId(tester, 'plan_view_toggle_list');

      await tapIdFirst(tester, 'adherence_followed');
      var blocks = await PlanRepository(db).getPlanBlocks(plan.id);
      expect(blocks.first.id, firstBlockId);
      expect(blocks.first.adherenceStatus, 'FOLLOWED');
      // Logged-ms is stamped by the repository clock (Task 7 wiring).
      expect(blocks.first.adherenceLoggedMs, isNotNull);
      expect(blocks.first.adherenceLoggedMs, greaterThan(0));
      var outbox = await (db.select(
        db.syncOutbox,
      )..where((row) => row.entityType.equals('ADHERENCE'))).get();
      expect(outbox, hasLength(1));
      expect(outbox.single.entityId, firstBlockId);
      expect(find.textContaining('Adherence: FOLLOWED'), findsWidgets);

      // Overwrite: a later log replaces status/time and enqueues a new row.
      await tapIdFirst(tester, 'adherence_skipped');
      blocks = await PlanRepository(db).getPlanBlocks(plan.id);
      expect(blocks.first.adherenceStatus, 'SKIPPED');
      outbox = await (db.select(
        db.syncOutbox,
      )..where((row) => row.entityType.equals('ADHERENCE'))).get();
      expect(outbox, hasLength(2));
      expect(find.textContaining('Adherence: SKIPPED'), findsWidgets);
    });

    testWidgets('block detail sheet logs adherence for the tapped block', (tester) async {
      // Block already started (adherence gates on start <= now, I2).
      clockMs = depMs + hourMs ~/ 2;
      final trip = await makeTrip(legs: [mustLeg()]);
      final plan = await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );
      final blockId = (await PlanRepository(db).getPlanBlocks(plan.id)).single.id;

      await pumpPlan(tester, trip);
      await tapId(tester, 'plan_view_toggle_list');
      await tapId(tester, 'timeline_block_0');
      await settle(tester);
      // The detail sheet carries its own controls for this block.
      await tapIdInDetailSheet(tester, 'adherence_partial');
      final blocks = await PlanRepository(db).getPlanBlocks(plan.id);
      expect(blocks.single.id, blockId);
      expect(blocks.single.adherenceStatus, 'PARTIAL');
      expect(find.textContaining('Adherence: PARTIAL'), findsWidgets);
    });
  });

  group('disruption modal (widget)', () {
    testWidgets('canceling a leg from the modal persists CANCELED and replans', (tester) async {
      clockMs = midTripMs;
      final trip = await makeTrip(legs: [mustLeg(), returnLeg()]);
      final seeded = await seedPlan(
        trip.id,
        locked: true,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip, controller: makeController(fake: true));
      await tapId(tester, 'disruption_open');
      expect(byId('disruption_apply'), findsOneWidget);

      await tapId(tester, 'disruption_leg_1');
      await tapId(tester, 'disruption_cancel_leg');
      await tapId(tester, 'disruption_apply');

      final stored = await TripRepository(db).getLegsForTrip(trip.id);
      expect(stored[1].status, 'CANCELED');
      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, isNot(seeded.id));
      expect(byId('disruption_apply'), findsNothing);
    });

    testWidgets('inserting a rerouted leg from the modal persists and replans', (tester) async {
      clockMs = depMs - 12 * hourMs;
      final trip = await makeTrip(legs: [mustLeg()]);
      await seedPlan(
        trip.id,
        locked: true,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip, controller: makeController(fake: true));
      await tapId(tester, 'disruption_open');
      await tapId(tester, 'disruption_insert_leg');
      await enterByKey(tester, 'leg_origin', 'SFO');
      await enterByKey(tester, 'leg_dest', 'JFK');
      await enterByKey(tester, 'leg_dep_wall', '2026-12-21T10:45');
      await enterByKey(tester, 'leg_arr_wall', '2026-12-21T19:05');
      await tapId(tester, 'disruption_save_leg');
      await tapId(tester, 'disruption_apply');

      final stored = await TripRepository(db).getLegsForTrip(trip.id);
      expect(stored, hasLength(2));
      expect(stored[1].destIata, 'JFK');
      expect(await PlanRepository(db).getCurrentPlans(trip.id), isNotEmpty);
    });

    Future<void> driveToMismatchDialog(WidgetTester tester) async {
      await tapId(tester, 'disruption_open');
      await tapId(tester, 'disruption_leg_0');
      await tapId(tester, 'disruption_edit_leg');
      await enterByKey(tester, 'leg_dep_wall', '2026-12-18T22:15');
      await enterByKey(tester, 'leg_arr_wall', '2026-12-19T01:45');
      await tapId(tester, 'disruption_save_leg');
      await tapId(tester, 'disruption_apply');
      expect(
        find.text("Past plan can't be preserved with these changes. Regenerate from scratch?"),
        findsOneWidget,
      );
      expect(byId('disruption_regenerate_fresh'), findsOneWidget);
    }

    testWidgets('mismatch dialog: canceling leaves plan and legs untouched', (tester) async {
      // Clock sits inside the earlier leg's window so the edit passes the
      // entirely-past gate (I3) and reaches the mismatch dialog.
      clockMs = DateTime.utc(2026, 12, 18, 12).millisecondsSinceEpoch;
      final trip = await makeTrip(legs: [mustLeg()]);
      final seeded = await seedPlan(
        trip.id,
        locked: true,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip, controller: makeController(solve: mismatchSolver));
      await driveToMismatchDialog(tester);

      await tester.tap(find.text('Cancel disruption'));
      await settle(tester);
      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, seeded.id);
      final stored = await TripRepository(db).getLegsForTrip(trip.id);
      expect(stored.single.depLocalWall, '2026-12-20T22:15');
    });

    testWidgets('mismatch dialog: Regenerate fresh replaces the plan', (tester) async {
      // Clock inside the earlier leg's window (see cancel case above).
      clockMs = DateTime.utc(2026, 12, 18, 12).millisecondsSinceEpoch;
      final trip = await makeTrip(legs: [mustLeg()]);
      final seeded = await seedPlan(
        trip.id,
        locked: true,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip, controller: makeController(solve: mismatchSolver));
      await driveToMismatchDialog(tester);

      await tapId(tester, 'disruption_regenerate_fresh');
      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, isNot(seeded.id));
      final stored = await TripRepository(db).getLegsForTrip(trip.id);
      expect(stored.single.depLocalWall, '2026-12-18T22:15');
    });

    testWidgets('legacy plan disruption replan confirms fresh and persists current version', (
      tester,
    ) async {
      clockMs = midTripMs;
      final trip = await makeTrip(legs: [mustLeg(), returnLeg()]);
      final seeded = await seedPlan(
        trip.id,
        locked: true,
        engineVersion: 'circadian_engine-0.1.0',
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip, controller: makeController(fake: true));
      await tapId(tester, 'disruption_open');
      await tapId(tester, 'disruption_leg_1');
      await tapId(tester, 'disruption_cancel_leg');
      await tapId(tester, 'disruption_apply');

      expect(
        find.text("Past plan can't be preserved with these changes. Regenerate from scratch?"),
        findsOneWidget,
      );
      await tapId(tester, 'disruption_regenerate_fresh');
      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, isNot(seeded.id));
      expect(currents.single.engineVersion, 'circadian_engine-0.4.0');
    });

    testWidgets('T10 regenerate path offers fresh confirmation on mismatch', (tester) async {
      clockMs = depMs - 12 * hourMs;
      final trip = await makeTrip(legs: [mustLeg()]);
      final seeded = await seedPlan(
        trip.id,
        locked: true,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip, controller: makeController(solve: mismatchSolver));
      await tapId(tester, 'regenerate_plan');
      await tapId(tester, 'regenerate_confirm');
      await tapId(tester, 'generate_confirm');

      // Mismatch surfaces the explicit fresh-regeneration dialog.
      expect(
        find.text("Past plan can't be preserved with these changes. Regenerate from scratch?"),
        findsOneWidget,
      );
      expect(byId('disruption_regenerate_fresh'), findsOneWidget);

      // Canceling keeps the old plan; the sheet stays open with the message.
      await tapId(tester, 'disruption_fresh_cancel');
      var currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, seeded.id);
      expect(byId('generate_confirm'), findsOneWidget);

      // Confirming fresh regenerates and closes the sheet.
      await tapId(tester, 'generate_confirm');
      await tapId(tester, 'disruption_regenerate_fresh');
      currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, isNot(seeded.id));
      expect(byId('plan_visual_grid'), findsOneWidget);
      expect(bundledTzdataVersion, isNotEmpty);
    });
  });

  group('fix round 1 (C1/I1-I4)', () {
    testWidgets('C1: builder save after modal cancel keeps the leg CANCELED', (tester) async {
      clockMs = midTripMs;
      final trip = await makeTrip(legs: [mustLeg(), returnLeg()]);
      await seedPlan(
        trip.id,
        locked: true,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip, controller: makeController(fake: true));
      await tapId(tester, 'disruption_open');
      await tapId(tester, 'disruption_leg_1');
      await tapId(tester, 'disruption_cancel_leg');
      await tapId(tester, 'disruption_apply');
      expect((await TripRepository(db).getLegsForTrip(trip.id))[1].status, 'CANCELED');

      // Open the trip builder for the same trip: the canceled leg must be
      // badged, and a (title-only) builder save must not resurrect it.
      final context = tester.element(find.byType(TimelineScreen));
      unawaited(GoRouter.of(context).push('/trips/${trip.id}'));
      await settle(tester);
      expect(find.text('CANCELED'), findsWidgets);

      await tapId(tester, 'trip_save');
      final stored = await TripRepository(db).getLegsForTrip(trip.id);
      expect(stored, hasLength(2));
      expect(stored[0].status, 'SCHEDULED');
      expect(stored[1].status, 'CANCELED');
    });

    test('I1: onPriorMismatch throwing still rolls back legs and surfaces mismatch', () async {
      clockMs = depMs - 12 * hourMs;
      final trip = await makeTrip(legs: [mustLeg()]);
      final first = await makeController().generate(trip.id);
      final settings = planSettingsFromSnapshotJson(first.plans.first.profileSnapshotJson);
      final rollback = await persistedUpserts(trip.id);
      final newLegs = [LegUpsert(id: rollback[0].id, legOrder: 0, resolved: earlierOutboundLeg())];

      await expectLater(
        persistAndReplanDisruption(
          tripRepository: TripRepository(db),
          planController: makeController(),
          trip: trip,
          newLegs: newLegs,
          rollbackLegs: rollback,
          settings: settings,
          onPriorMismatch: () async => throw StateError('dialog exploded'),
        ),
        throwsA(isA<eng.PriorPlanMismatchError>()),
      );

      final stored = await TripRepository(db).getLegsForTrip(trip.id);
      expect(stored.single.depLocalWall, '2026-12-20T22:15');
      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, first.plans.single.id);
    });

    test('fix2: rollback failure on DECLINE propagates (no null-decline sentinel)', () async {
      clockMs = depMs - 12 * hourMs;
      final trip = await makeTrip(legs: [mustLeg()]);
      final first = await makeController().generate(trip.id);
      final settings = planSettingsFromSnapshotJson(first.plans.first.profileSnapshotJson);
      final rollback = await persistedUpserts(trip.id);
      final newLegs = [LegUpsert(id: rollback[0].id, legOrder: 0, resolved: earlierOutboundLeg())];

      // Declining the fresh regeneration triggers rollback; the rollback
      // write (2nd updateTrip) fails and must surface to the caller —
      // returning the null "declined" sentinel would falsely report a
      // clean cancel while the disrupted legs stay persisted.
      await expectLater(
        persistAndReplanDisruption(
          tripRepository: FlakyRollbackRepo(db),
          planController: makeController(),
          trip: trip,
          newLegs: newLegs,
          rollbackLegs: rollback,
          settings: settings,
          onPriorMismatch: () async => false,
        ),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', contains('rollback write failed')),
        ),
      );

      // Explicit remaining DB state (reported, not hidden): the new legs
      // stayed persisted (rollback failed) while the plan is still the
      // original generation — legs and plan now diverge, which is exactly
      // why the failure must surface instead of a clean-decline return.
      final stored = await TripRepository(db).getLegsForTrip(trip.id);
      expect(stored.single.depLocalWall, '2026-12-18T22:15');
      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.single.id, first.plans.single.id);
    });

    test('I2: repository rejects adherence for a block that has not started', () async {
      clockMs = depMs - hourMs;
      final trip = await makeTrip(legs: [mustLeg()]);
      final plan = await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );
      final blockId = (await PlanRepository(db).getPlanBlocks(plan.id)).single.id;
      final repo = PlanRepository(db, nowUtcMs: () => clockMs);

      await expectLater(repo.updateAdherence(blockId, 'FOLLOWED'), throwsArgumentError);
      var blocks = await PlanRepository(db).getPlanBlocks(plan.id);
      expect(blocks.single.adherenceStatus, isNull);
      final outbox = await (db.select(
        db.syncOutbox,
      )..where((row) => row.entityType.equals('ADHERENCE'))).get();
      expect(outbox, isEmpty);

      // At the block start the gate opens.
      clockMs = depMs;
      expect(await repo.updateAdherence(blockId, 'FOLLOWED'), isTrue);
      blocks = await PlanRepository(db).getPlanBlocks(plan.id);
      expect(blocks.single.adherenceStatus, 'FOLLOWED');
    });

    testWidgets('I2: future block row shows locked adherence controls', (tester) async {
      clockMs = depMs - hourMs;
      final trip = await makeTrip(legs: [mustLeg()]);
      final plan = await seedPlan(
        trip.id,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip);
      await tapId(tester, 'plan_view_toggle_list');
      expect(find.textContaining('Adherence unlocks'), findsWidgets);
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Followed').first,
      );
      expect(button.onPressed, isNull);
      final blocks = await PlanRepository(db).getPlanBlocks(plan.id);
      expect(blocks.single.adherenceStatus, isNull);
    });

    testWidgets('I3: editing a leg entirely in the past is rejected inline', (tester) async {
      clockMs = depMs + 20 * hourMs;
      final trip = await makeTrip(legs: [mustLeg()]);
      await seedPlan(
        trip.id,
        locked: true,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip, controller: makeController(fake: true));
      await tapId(tester, 'disruption_open');
      await tapId(tester, 'disruption_leg_0');
      await tapId(tester, 'disruption_edit_leg');
      await enterByKey(tester, 'leg_dep_wall', '2026-12-19T22:15');
      await enterByKey(tester, 'leg_arr_wall', '2026-12-20T01:45');
      await tapId(tester, 'disruption_save_leg');

      expect(find.textContaining('entirely in the past'), findsWidgets);
      final stored = await TripRepository(db).getLegsForTrip(trip.id);
      expect(stored.single.depLocalWall, '2026-12-20T22:15');
    });

    testWidgets('I3: inserting a leg entirely in the past is rejected inline', (tester) async {
      clockMs = depMs + hourMs;
      final trip = await makeTrip(legs: [mustLeg()]);
      await seedPlan(
        trip.id,
        locked: true,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip, controller: makeController(fake: true));
      await tapId(tester, 'disruption_open');
      await tapId(tester, 'disruption_insert_leg');
      await enterByKey(tester, 'leg_origin', 'SFO');
      await enterByKey(tester, 'leg_dest', 'JFK');
      await enterByKey(tester, 'leg_dep_wall', '2026-12-19T10:45');
      await enterByKey(tester, 'leg_arr_wall', '2026-12-19T19:05');
      await tapId(tester, 'disruption_save_leg');

      expect(find.textContaining('entirely in the past'), findsWidgets);
      final stored = await TripRepository(db).getLegsForTrip(trip.id);
      expect(stored, hasLength(1));
    });

    testWidgets('I3: delaying an in-flight leg (dep < now < arr) stays allowed', (tester) async {
      clockMs = depMs + 2 * hourMs;
      final trip = await makeTrip(legs: [mustLeg()]);
      await seedPlan(
        trip.id,
        locked: true,
        blocks: [blk(depMs, depMs + hourMs, 'SEEK_LIGHT', 'GROUND_DAY', 'seek_light')],
      );

      await pumpPlan(tester, trip, controller: makeController(fake: true));
      await tapId(tester, 'disruption_open');
      await tapId(tester, 'disruption_leg_0');
      await tapId(tester, 'disruption_edit_leg');
      await enterByKey(tester, 'leg_dep_wall', '2026-12-20T21:15');
      await tapId(tester, 'disruption_save_leg');
      await tapId(tester, 'disruption_apply');

      final stored = await TripRepository(db).getLegsForTrip(trip.id);
      expect(stored.single.depLocalWall, '2026-12-20T21:15');
      expect(stored.single.status, 'DELAYED');
    });

    test('I4a: adherence on a frozen past block survives a disruption replan', () async {
      clockMs = preTripMs;
      final trip = await makeTrip(legs: [mustLeg(), returnLeg()]);
      final first = await makeController().generate(trip.id);
      final settings = planSettingsFromSnapshotJson(first.plans.first.profileSnapshotJson);
      clockMs = midTripMs;
      final pastBlock = (await currentBlocks(trip.id)).firstWhere((b) => b.endUtcMs <= clockMs);
      final loggingRepo = PlanRepository(db, nowUtcMs: () => clockMs);
      expect(await loggingRepo.updateAdherence(pastBlock.id, 'FOLLOWED'), isTrue);

      final rollback = await persistedUpserts(trip.id);
      final outcome = await persistAndReplanDisruption(
        tripRepository: TripRepository(db),
        planController: makeController(),
        trip: trip,
        newLegs: [
          rollback[0],
          LegUpsert(
            id: rollback[1].id,
            legOrder: 1,
            status: 'DELAYED',
            resolved: delayedReturnLeg(),
          ),
        ],
        rollbackLegs: rollback,
        settings: settings,
        onPriorMismatch: () async => fail('delay must not mismatch'),
      );
      expect(outcome, isNotNull);

      final preserved = (await currentBlocks(trip.id)).firstWhere(
        (b) =>
            b.startUtcMs == pastBlock.startUtcMs &&
            b.endUtcMs == pastBlock.endUtcMs &&
            b.actionType == pastBlock.actionType &&
            b.contextEnv == pastBlock.contextEnv,
      );
      expect(preserved.adherenceStatus, 'FOLLOWED');
      expect(preserved.adherenceLoggedMs, pastBlock.adherenceLoggedMs ?? clockMs);
    });

    test('I4b: fresh-decline rolls back staged cancel + insert (legs/status restored)', () async {
      clockMs = depMs - 12 * hourMs;
      final trip = await makeTrip(legs: [mustLeg(), returnLeg()]);
      final first = await makeController().generate(trip.id);
      final settings = planSettingsFromSnapshotJson(first.plans.first.profileSnapshotJson);
      final rollback = await persistedUpserts(trip.id);
      final inserted = mustLeg(
        origin: 'SFO',
        dest: 'JFK',
        depTz: 'America/Los_Angeles',
        depWall: '2026-12-19T10:45',
        arrTz: 'America/New_York',
        arrWall: '2026-12-19T19:05',
      );
      final outcome = await persistAndReplanDisruption(
        tripRepository: TripRepository(db),
        planController: makeController(),
        trip: trip,
        newLegs: [
          LegUpsert(id: rollback[0].id, legOrder: 0, resolved: earlierOutboundLeg()),
          LegUpsert(legOrder: 1, resolved: inserted),
          LegUpsert(
            id: rollback[1].id,
            legOrder: 2,
            status: 'CANCELED',
            resolved: rollback[1].resolved,
          ),
        ],
        rollbackLegs: rollback,
        settings: settings,
        onPriorMismatch: () async => false,
      );
      expect(outcome, isNull);

      // Content restored: original two legs, both SCHEDULED, no insert.
      // (Trip revision/outbox grow by the persist+rollback — documented
      // semantics, deliberately not asserted equal.)
      final stored = await TripRepository(db).getLegsForTrip(trip.id);
      expect(stored, hasLength(2));
      expect(stored.map((l) => l.status), ['SCHEDULED', 'SCHEDULED']);
      expect(stored.map((l) => l.destIata), ['SFO', 'BLR']);
      expect(stored[0].depLocalWall, '2026-12-20T22:15');
      final currents = await PlanRepository(db).getCurrentPlans(trip.id);
      expect(currents.map((p) => p.id), first.plans.map((p) => p.id));
    });

    test('I4c: disruption replan follows SNAPSHOT toggles, not flipped profile defaults', () async {
      clockMs = preTripMs;
      final trip = await makeTrip(legs: [mustLeg(), returnLeg()]);
      final first = await makeController().generate(
        trip.id,
        settings: const PlanSettings(useNaps: false),
      );
      final snapshotJson = first.plans.first.profileSnapshotJson;
      clockMs = midTripMs;

      // Flip ONLY the profile defaults (melatonin on + consent, naps on).
      await ProfileRepository(db).upsert(
        ProfileUpsert(
          id: profile.id,
          sleepStartMin: profile.sleepStartMin,
          sleepEndMin: profile.sleepEndMin,
          chronotype: profile.chronotype,
          ageYears: profile.ageYears,
          sex: profile.sex,
          caffeineMetabolism: profile.caffeineMetabolism,
          defaultUseMelatonin: true,
          melatoninConsentUtc: clockMs,
          displayTzMode: profile.displayTzMode,
        ),
      );

      final rollback = await persistedUpserts(trip.id);
      final outcome = await persistAndReplanDisruption(
        tripRepository: TripRepository(db),
        planController: makeController(),
        trip: trip,
        newLegs: [
          rollback[0],
          LegUpsert(
            id: rollback[1].id,
            legOrder: 1,
            status: 'DELAYED',
            resolved: delayedReturnLeg(),
          ),
        ],
        rollbackLegs: rollback,
        settings: planSettingsFromSnapshotJson(snapshotJson),
        onPriorMismatch: () async => fail('delay must not mismatch'),
      );
      expect(outcome, isNotNull);

      final snapshot = jsonDecode(outcome!.plans.first.profileSnapshotJson) as Map<String, dynamic>;
      final toggles = snapshot['toggles'] as Map<String, dynamic>;
      expect(toggles['use_melatonin'], isFalse);
      expect(toggles['use_naps'], isFalse);
      final blocks = await currentBlocks(trip.id);
      expect(blocks.any((b) => b.actionType == 'MELATONIN'), isFalse);
      expect(blocks.any((b) => b.actionType == 'NAP'), isFalse);

      // Counterfactual: a profile-defaults generation now DOES emit them,
      // proving the toggles discriminate snapshot vs profile.
      await makeController().generate(trip.id, confirmRegenerate: true);
      final profileBlocks = await currentBlocks(trip.id);
      expect(profileBlocks.any((b) => b.actionType == 'MELATONIN'), isTrue);
    });
  });
}
