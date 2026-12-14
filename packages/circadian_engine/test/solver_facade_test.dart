import 'package:circadian_engine/circadian_engine.dart';
import 'package:test/test.dart';

int _ms(DateTime t) => t.millisecondsSinceEpoch;

FlightLegUtc _leg(String o, String d, DateTime dep, DateTime arr, int doff, int aoff) =>
    FlightLegUtc(
      originIata: o,
      destIata: d,
      depUtcMs: _ms(dep),
      arrUtcMs: _ms(arr),
      depTzOffsetMin: doff,
      arrTzOffsetMin: aoff,
      tzdataVersion: '2026a',
    );

Map<String, AirportLocation> _locations() => {
  'BLR': const AirportLocation(lat: 13.1986, lon: 77.7066, elevationM: 915),
  'LHR': const AirportLocation(lat: 51.4706, lon: -0.4619, elevationM: 25),
  'JFK': const AirportLocation(lat: 40.6413, lon: -73.7781, elevationM: 4),
  'SFO': const AirportLocation(lat: 37.6213, lon: -122.379, elevationM: 4),
};

SolverInput _input(
  List<FlightLegUtc> legs, {
  SolverTargetMode targetMode = SolverTargetMode.finalDestination,
  QuickTurnaroundOverride override = QuickTurnaroundOverride.auto,
}) => SolverInput(
  profile: const ProfileSnapshot(
    sleepStartMin: 1380,
    sleepEndMin: 420,
    chronotype: Chronotype.intermediate,
    ageYears: 35,
    sex: Sex.female,
    useMelatonin: true,
  ),
  legs: legs,
  nowUtcMs: _ms(DateTime.utc(2026, 12, 17, 8)),
  replanFromNow: false,
  airportLocations: _locations(),
  targetMode: targetMode,
  quickTurnaroundOverride: override,
);

/// LHR->JFK with a 48 h destination stay (>36 h: two segments). The
/// comparator runs across both segments; auto picks Shift on this shape.
List<FlightLegUtc> _qt48() => [
  _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
  _leg('JFK', 'LHR', DateTime.utc(2026, 12, 22, 16), DateTime.utc(2026, 12, 23, 4), -300, 0),
];

/// 48 h total LHR->SFO round trip (26 h stay): auto picks Home-Anchor.
List<FlightLegUtc> _sfoTotal48() => [
  _leg('LHR', 'SFO', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 19), 0, -480),
  _leg('SFO', 'LHR', DateTime.utc(2026, 12, 21, 21), DateTime.utc(2026, 12, 22, 8), -480, 0),
];

List<FlightLegUtc> _stopoverTrip() => [
  _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
  // 5-day JFK stay (>36 h layover -> segment split), then on to SFO.
  _leg('JFK', 'SFO', DateTime.utc(2026, 12, 25, 15), DateTime.utc(2026, 12, 25, 21), -300, -480),
];

List<ActionBlock> _primaries(PlanResult p) =>
    p.blocks.where((b) => b.priority == 1).toList()
      ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));

bool _sameBlock(ActionBlock a, ActionBlock b) =>
    a.startUtcMs == b.startUtcMs &&
    a.endUtcMs == b.endUtcMs &&
    a.type == b.type &&
    a.priority == b.priority &&
    a.contextEnv == b.contextEnv &&
    a.guidanceCode == b.guidanceCode &&
    a.targetLuxMin == b.targetLuxMin &&
    a.targetLuxMax == b.targetLuxMax &&
    a.doseMgMin == b.doseMgMin &&
    a.doseMgMax == b.doseMgMax;

void _expectSamePlan(PlanResult a, PlanResult b) {
  expect(a.strategy, b.strategy);
  expect(a.blocks.length, b.blocks.length);
  for (var i = 0; i < a.blocks.length; i++) {
    expect(_sameBlock(a.blocks[i], b.blocks[i]), isTrue, reason: 'block $i');
  }
  expect(a.checkpoints.length, b.checkpoints.length);
  for (var i = 0; i < a.checkpoints.length; i++) {
    final x = a.checkpoints[i];
    final y = b.checkpoints[i];
    expect(x.timestampUtcMs, y.timestampUtcMs);
    expect(x.predictedCbtminMs, y.predictedCbtminMs);
    expect(x.state.x, y.state.x);
    expect(x.state.xc, y.state.xc);
    expect(x.state.n, y.state.n);
    expect(x.state.s, y.state.s);
    expect(x.state.melatoninH1, y.state.melatoninH1);
    expect(x.state.melatoninH2, y.state.melatoninH2);
    expect(x.state.melatoninH3, y.state.melatoninH3);
  }
}

void main() {
  group('segment splitting (FR-05)', () {
    test('layover <=36h stays one segment; >36h splits', () {
      final tight = [
        _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
        _leg(
          'JFK',
          'SFO',
          DateTime.utc(2026, 12, 21, 16),
          DateTime.utc(2026, 12, 21, 22),
          -300,
          -480,
        ),
      ];
      expect(splitTripSegments(tight), hasLength(1));
      // Exactly 36 h layover: still one segment (split only when exceeding).
      final exact36 = [
        _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
        _leg(
          'JFK',
          'SFO',
          DateTime.utc(2026, 12, 22, 4),
          DateTime.utc(2026, 12, 22, 10),
          -300,
          -480,
        ),
      ];
      expect(splitTripSegments(exact36), hasLength(1));
      final over = [
        _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
        _leg(
          'JFK',
          'SFO',
          DateTime.utc(2026, 12, 22, 4, 30),
          DateTime.utc(2026, 12, 22, 10, 30),
          -300,
          -480,
        ),
      ];
      final segs = splitTripSegments(over);
      expect(segs, hasLength(2));
      expect(segs[0].type, SegmentType.outbound);
      expect(segs[1].type, SegmentType.homebound);
      expect(segs[0].legs.single.destIata, 'JFK');
      expect(segs[1].legs.single.originIata, 'JFK');
    });

    test('three segments label the middle STOPOVER', () {
      final legs = [
        _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
        _leg(
          'JFK',
          'SFO',
          DateTime.utc(2026, 12, 25, 15),
          DateTime.utc(2026, 12, 25, 21),
          -300,
          -480,
        ),
        _leg(
          'SFO',
          'BLR',
          DateTime.utc(2026, 12, 30, 6),
          DateTime.utc(2026, 12, 31, 20),
          -480,
          330,
        ),
      ];
      final segs = splitTripSegments(legs);
      expect(segs.map((s) => s.type), [
        SegmentType.outbound,
        SegmentType.stopover,
        SegmentType.homebound,
      ]);
      expect(segs.map((s) => s.index), [0, 1, 2]);
      expect(segs.map((s) => s.legs.length), [1, 1, 1]);
      expect(SegmentType.stopover.dbValue, 'STOPOVER');
    });

    test('single leg is one OUTBOUND segment; empty legs throw', () {
      final one = [
        _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
      ];
      final segs = splitTripSegments(one);
      expect(segs, hasLength(1));
      expect(segs.single.type, SegmentType.outbound);
      expect(() => splitTripSegments(const []), throwsArgumentError);
    });
  });

  group('solveTrip segment plans with chained state', () {
    test('stopover trip slices one continuous solve into chained segments', () {
      final input = _input(_stopoverTrip());
      final result = solveTrip(input);
      expect(result.segments, hasLength(2));
      expect(result.quickTurnaroundEvaluation, isNull);
      // Stitched plan is exactly the direct single-horizon solver output:
      // segments are slices of one trajectory, so state chains by construction.
      final direct = const CircadianBeamSolver().solve(input);
      _expectSamePlan(result.stitchedPlan, direct);
      // Primary blocks tile the horizon across segments without gaps.
      final concatenated = [for (final s in result.segments) ..._primaries(s.plan)];
      final stitchedPrimaries = _primaries(result.stitchedPlan);
      expect(concatenated.length, stitchedPrimaries.length);
      for (var i = 0; i < concatenated.length; i++) {
        expect(_sameBlock(concatenated[i], stitchedPrimaries[i]), isTrue, reason: 'primary $i');
      }
      // Checkpoints partition identically (chained state at segment joins).
      final concatenatedCps = [for (final s in result.segments) ...s.plan.checkpoints];
      expect(concatenatedCps.length, result.stitchedPlan.checkpoints.length);
      for (var i = 0; i < concatenatedCps.length; i++) {
        expect(
          concatenatedCps[i].timestampUtcMs,
          result.stitchedPlan.checkpoints[i].timestampUtcMs,
        );
        expect(concatenatedCps[i].state.x, result.stitchedPlan.checkpoints[i].state.x);
      }
      for (final s in result.segments) {
        expect(s.plan.strategy, result.stitchedPlan.strategy);
      }
      // Segment range getters + stitched conveniences describe the slice.
      expect(result.segments.first.startMs, _primaries(result.stitchedPlan).first.startUtcMs);
      expect(result.segments.last.endMs, _primaries(result.stitchedPlan).last.endUtcMs);
      expect(result.blocks.length, result.stitchedPlan.blocks.length);
      expect(result.checkpoints.length, result.stitchedPlan.checkpoints.length);
      expect(result.strategy, result.stitchedPlan.strategy);
    });

    test('quick-turnaround crosses segments: comparator spans both segments', () {
      final result = solveTrip(_input(_qt48()));
      // 48 h destination layover >36 h -> OUTBOUND + HOMEBOUND segments,
      // but the comparator integrates dep->ret+72h across both before the
      // winner is sliced. Auto picks Shift on this 5 h/48 h shape.
      expect(result.segments, hasLength(2));
      expect(result.quickTurnaroundEvaluation, isNotNull);
      expect(result.quickTurnaroundEvaluation!.eligible, isTrue);
      expect(result.strategy, Strategy.shiftDelay);
      for (final s in result.segments) {
        expect(s.plan.strategy, Strategy.shiftDelay);
      }
      _expectSamePlan(result.stitchedPlan, result.quickTurnaroundEvaluation!.shiftPlan!);
    });

    test('forced anchor badges every segment across the split', () {
      final result = solveTrip(_input(_qt48(), override: QuickTurnaroundOverride.forceAnchor));
      expect(result.segments, hasLength(2));
      expect(result.strategy, Strategy.quickTurnaroundAnchor);
      for (final s in result.segments) {
        expect(s.plan.strategy, Strategy.quickTurnaroundAnchor);
      }
      _expectSamePlan(result.stitchedPlan, result.quickTurnaroundEvaluation!.anchorPlan!);
    });

    test('anchor-winning short stay ships the anchor badge (single segment)', () {
      final result = solveTrip(_input(_sfoTotal48()));
      expect(result.strategy, Strategy.quickTurnaroundAnchor);
      expect(result.quickTurnaroundEvaluation!.anchorToShiftRatio, lessThan(0.85));
      _expectSamePlan(result.stitchedPlan, result.quickTurnaroundEvaluation!.anchorPlan!);
    });

    test('long-stay round trip ships the excursion shift plan across segments', () {
      final legs = [
        _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
        _leg('JFK', 'LHR', DateTime.utc(2026, 12, 25, 16), DateTime.utc(2026, 12, 26, 4), -300, 0),
      ];
      final input = _input(legs);
      final result = solveTrip(input);
      expect(result.segments, hasLength(2));
      expect(result.strategy, Strategy.shiftDelay);
      final direct = const CircadianBeamSolver().solve(
        solverInputWithTargetMode(input, SolverTargetMode.shiftExcursion),
      );
      _expectSamePlan(result.stitchedPlan, direct);
    });

    test('explicit solver target mode is respected by solveTrip', () {
      final input = _input(_qt48(), targetMode: SolverTargetMode.homeAnchor);
      final result = solveTrip(input);
      final direct = const CircadianBeamSolver().solve(input);
      _expectSamePlan(result.stitchedPlan, direct);
      // Raw solver primitive reports the shift direction; the QT badge is
      // applied only by the comparator (documented layering).
      expect(result.quickTurnaroundEvaluation, isNull);
    });

    test('homeAnchor mode without a turnaround still solves (home-locked)', () {
      final input = _input([
        _leg('JFK', 'LHR', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 20), -300, 0),
      ], targetMode: SolverTargetMode.homeAnchor);
      final r = const CircadianBeamSolver().solve(input);
      // No destination business window exists; strategy delta falls back
      // to the final destination (advance), target phase stays home.
      expect(r.strategy, Strategy.shiftAdvance);
      expect(r.blocks, isNotEmpty);
    });

    test('shiftExcursion mode on a one-way trip throws ArgumentError', () {
      final input = _input([
        _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
      ], targetMode: SolverTargetMode.shiftExcursion);
      expect(() => const CircadianBeamSolver().solve(input), throwsArgumentError);
    });
  });

  group('isolate facade (computePlanOffline)', () {
    test('returns the in-process stitched plan bit-identically', () async {
      final input = _input(_sfoTotal48());
      final viaIsolate = await computePlanOffline(input);
      final direct = solveTrip(input).stitchedPlan;
      _expectSamePlan(viaIsolate, direct);
      expect(viaIsolate.strategy, Strategy.quickTurnaroundAnchor);
    });

    test('two isolate calls are bit-identical (NFR-07 determinism)', () async {
      final input = _input(_qt48());
      final first = await computePlanOffline(input);
      final second = await computePlanOffline(input);
      _expectSamePlan(first, second);
    });

    test('segmented facade returns per-segment plans through the isolate', () async {
      final result = await computeTripPlanOffline(_input(_stopoverTrip()));
      expect(result.segments, hasLength(2));
      expect(result.segments[0].segment.type, SegmentType.outbound);
      expect(result.segments[1].segment.type, SegmentType.homebound);
    });

    test('isolate path handles the flagship one-way trip', () async {
      final input = _input([
        _leg(
          'BLR',
          'SFO',
          DateTime.utc(2026, 12, 20, 9, 30),
          DateTime.utc(2026, 12, 21, 1, 30),
          330,
          -480,
        ),
      ]);
      final viaIsolate = await computePlanOffline(input);
      _expectSamePlan(viaIsolate, const CircadianBeamSolver().solve(input));
    });
  });
}
