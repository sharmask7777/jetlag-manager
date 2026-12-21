import 'dart:math' as math;

import 'package:circadian_engine_dart_ref/circadian_engine.dart';
import 'package:test/test.dart';

const _slotMs = 900000;
const _hourMs = 3600000;
const _dayMs = 86400000;

int _ms(DateTime t) => t.millisecondsSinceEpoch;

int _floorSlot(int ms) => ms - (ms % _slotMs);
int _ceilSlot(int ms) {
  final remainder = ms % _slotMs;
  return remainder == 0 ? ms : ms + (_slotMs - remainder);
}

final _dep = DateTime.utc(2026, 12, 20, 9, 30);
final _arr = DateTime.utc(2026, 12, 21, 1, 30);

FlightLegUtc _blrSfo({int arrShiftH = 0}) => FlightLegUtc(
  originIata: 'BLR',
  destIata: 'SFO',
  depUtcMs: _ms(_dep),
  arrUtcMs: _ms(_arr.add(Duration(hours: arrShiftH))),
  depTzOffsetMin: 330,
  arrTzOffsetMin: -480,
  tzdataVersion: '2026a',
);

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
  'SFO': const AirportLocation(lat: 37.6213, lon: -122.379, elevationM: 4),
  'LHR': const AirportLocation(lat: 51.4706, lon: -0.4619, elevationM: 25),
  'JFK': const AirportLocation(lat: 40.6413, lon: -73.7781, elevationM: 4),
};

ProfileSnapshot _profile({bool usePreTravel = true}) => ProfileSnapshot(
  sleepStartMin: 1380,
  sleepEndMin: 420,
  chronotype: Chronotype.intermediate,
  ageYears: 35,
  sex: Sex.female,
  useMelatonin: true,
  usePreTravel: usePreTravel,
);

SolverInput _input({
  required int nowUtcMs,
  List<FlightLegUtc>? legs,
  bool replanFromNow = false,
  PlanResult? priorPlan,
  bool usePreTravel = true,
  int preTravelDays = 3,
}) => SolverInput(
  profile: _profile(usePreTravel: usePreTravel),
  legs: legs ?? [_blrSfo()],
  nowUtcMs: nowUtcMs,
  replanFromNow: replanFromNow,
  airportLocations: _locations(),
  priorPlan: priorPlan,
  preTravelDays: preTravelDays,
);

List<ActionBlock> _primary(PlanResult r) =>
    r.blocks.where((b) => b.priority == 1).toList()
      ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));

bool _sameBlock(ActionBlock a, ActionBlock b) =>
    a.startUtcMs == b.startUtcMs &&
    a.endUtcMs == b.endUtcMs &&
    a.type == b.type &&
    a.contextEnv == b.contextEnv &&
    a.guidanceCode == b.guidanceCode &&
    a.priority == b.priority &&
    a.targetLuxMin == b.targetLuxMin &&
    a.targetLuxMax == b.targetLuxMax &&
    a.doseMgMin == b.doseMgMin &&
    a.doseMgMax == b.doseMgMax;

void _expectSamePlan(PlanResult a, PlanResult b) {
  expect(a.blocks.length, b.blocks.length);
  for (var i = 0; i < a.blocks.length; i++) {
    expect(_sameBlock(a.blocks[i], b.blocks[i]), isTrue, reason: 'block $i differs');
  }
  expect(a.checkpoints.length, b.checkpoints.length);
  for (var i = 0; i < a.checkpoints.length; i++) {
    expect(a.checkpoints[i].timestampUtcMs, b.checkpoints[i].timestampUtcMs);
    expect(a.checkpoints[i].state.x, b.checkpoints[i].state.x);
    expect(a.checkpoints[i].state.xc, b.checkpoints[i].state.xc);
    expect(a.checkpoints[i].state.s, b.checkpoints[i].state.s);
  }
  expect(a.strategy, b.strategy);
}

void _expectStartsAtHorizon(PlanResult plan, SolverInput input, int nowUtcMs) {
  final prim = _primary(plan);
  expect(prim, isNotEmpty);
  final expectedStart = effectiveHorizonStartMs(input);
  expect(expectedStart, _ceilSlot(nowUtcMs));
  expect(expectedStart, greaterThanOrEqualTo(nowUtcMs));
  expect(prim.first.startUtcMs, expectedStart);
  expect(prim.last.endUtcMs, effectiveHorizonEndMs(input));
  for (final block in prim) {
    expect(
      block.startUtcMs,
      greaterThanOrEqualTo(nowUtcMs),
      reason: 'primary starts before now at ${block.startUtcMs}',
    );
  }
}

void main() {
  const solver = CircadianBeamSolver();

  group('effective horizon helpers', () {
    test('fresh now before desired horizon keeps the floored desired start', () {
      final earlyNow = _ms(_dep.subtract(const Duration(days: 10)));
      final input = _input(nowUtcMs: earlyNow);
      final desired = _floorSlot(_ms(_dep.subtract(const Duration(days: 3))));
      expect(effectiveHorizonStartMs(input), desired);
      expect(effectiveHorizonEndMs(input), _ceilSlot(_ms(_arr.add(const Duration(days: 7)))));
    });

    test('fresh now inside pre-travel clamps start to the ceil slot', () {
      final now = _ms(_dep.subtract(const Duration(hours: 12))) + 7 * 60000;
      final input = _input(nowUtcMs: now);
      expect(effectiveHorizonStartMs(input), _ceilSlot(now));
      expect(effectiveHorizonStartMs(input), greaterThan(now));
    });

    test('fresh now after departure clamps to now and ignores pre-travel', () {
      final now = _ms(_dep.add(const Duration(hours: 2)));
      final input = _input(nowUtcMs: now);
      expect(effectiveHorizonStartMs(input), now);
      expect(effectiveHorizonEndMs(input), _ceilSlot(_ms(_arr.add(const Duration(days: 7)))));
    });

    test('horizon end rounds an off-grid arrival+7d up to the next slot', () {
      final arr = DateTime.utc(2026, 12, 21, 1, 37);
      final leg = _leg('BLR', 'SFO', _dep, arr, 330, -480);
      final input = _input(legs: [leg], nowUtcMs: _ms(_dep.subtract(const Duration(days: 5))));
      final rawEnd = _ms(arr.add(const Duration(days: 7)));
      expect(effectiveHorizonEndMs(input), _ceilSlot(rawEnd));
      expect(effectiveHorizonEndMs(input) % _slotMs, 0);
    });

    test('usePreTravel=false uses departure as desired start', () {
      final input = _input(
        nowUtcMs: _ms(_dep.subtract(const Duration(days: 2))),
        usePreTravel: false,
      );
      expect(effectiveHorizonStartMs(input), _floorSlot(_ms(_dep)));
    });

    test('now past horizon end is rejected as invalid input', () {
      final end = _ceilSlot(_ms(_arr.add(const Duration(days: 7))));
      expect(() => _input(nowUtcMs: end + 1), throwsArgumentError);
    });

    test('now exactly at horizon end is rejected for fresh and replan paths', () {
      final end = _ceilSlot(_ms(_arr.add(const Duration(days: 7))));
      expect(() => solver.solve(_input(nowUtcMs: end)), throwsArgumentError);
      final prior = solver.solve(_input(nowUtcMs: _ms(_dep.subtract(const Duration(days: 3)))));
      expect(
        () => solver.solve(_input(nowUtcMs: end, replanFromNow: true, priorPlan: prior)),
        throwsArgumentError,
      );
    });

    test('off-grid now in the final partial slot is rejected as invalid input', () {
      final end = _ceilSlot(_ms(_arr.add(const Duration(days: 7))));
      final rawNow = end - 10 * 60000; // ceilSlot(rawNow) == end -> zero slots.
      expect(_ceilSlot(rawNow), end);
      expect(() => _input(nowUtcMs: rawNow), throwsArgumentError);
      // On-grid boundary still leaves one complete slot and is accepted.
      expect(() => _input(nowUtcMs: end - _slotMs), returnsNormally);
    });

    test('replan with prior keeps the desired start for freeze semantics', () {
      final prior = solver.solve(_input(nowUtcMs: _ms(_dep.subtract(const Duration(days: 3)))));
      final input = _input(
        nowUtcMs: _ms(_dep.add(const Duration(hours: 2))),
        replanFromNow: true,
        priorPlan: prior,
      );
      expect(
        effectiveHorizonStartMs(input),
        _floorSlot(_ms(_dep.subtract(const Duration(days: 3)))),
      );
    });
  });

  group('short-notice fresh solve', () {
    test('now = dep - 12 h emits no primary before now and starts at ceil slot', () {
      final now = _ms(_dep.subtract(const Duration(hours: 12)));
      final input = _input(nowUtcMs: now);
      final plan = solver.solve(input);
      _expectStartsAtHorizon(plan, input, now);
      expect(plan.blocks.where((b) => b.startUtcMs < now), isEmpty);
      expect(plan.checkpoints.first.timestampUtcMs, greaterThan(now));
    });

    test('now = dep + 2 h omits the past and tiles from the ceil slot', () {
      final now = _ms(_dep.add(const Duration(hours: 2)));
      final input = _input(nowUtcMs: now);
      final plan = solver.solve(input);
      _expectStartsAtHorizon(plan, input, now);
      expect(plan.blocks.where((b) => b.startUtcMs < now), isEmpty);
      var cursor = _primary(plan).first.startUtcMs;
      for (final block in _primary(plan)) {
        expect(block.startUtcMs, cursor);
        cursor = block.endUtcMs;
      }
      expect(cursor, effectiveHorizonEndMs(input));
    });

    test('off-grid now starts at the exact ceil slot, not floor or raw now', () {
      final rawNow = _ms(_dep.subtract(const Duration(hours: 12))) + 7 * 60000;
      final input = _input(nowUtcMs: rawNow);
      final plan = solver.solve(input);
      final expectedStart = _ceilSlot(rawNow);
      expect(_primary(plan).first.startUtcMs, expectedStart);
      expect(expectedStart, greaterThan(rawNow));
      expect(expectedStart, lessThan(rawNow + _slotMs));
    });

    test('target ramp restarts at effective horizon instead of assuming pre-travel done', () {
      final normalInput = _input(nowUtcMs: _ms(_dep.subtract(const Duration(days: 3))));
      final shortNow = _ms(_dep.subtract(const Duration(hours: 12)));
      final shortInput = _input(nowUtcMs: shortNow);
      final normal = solver.solve(normalInput);
      final short = solver.solve(shortInput);
      expect(
        _primary(normal).first.startUtcMs,
        _floorSlot(_ms(_dep.subtract(const Duration(days: 3)))),
      );
      expect(_primary(short).first.startUtcMs, shortNow);
      // The omitted pre-travel ramp must not be treated as already executed:
      // at departure the short-notice plan is less phase-shifted than the
      // plan whose ramp genuinely began three days before departure.
      StateCheckpoint atDep(PlanResult p) =>
          p.checkpoints.lastWhere((c) => c.timestampUtcMs <= _ms(_dep));
      expect(atDep(short).predictedCbtminMs, greaterThan(atDep(normal).predictedCbtminMs));
      expect(
        atDep(short).predictedCbtminMs - atDep(normal).predictedCbtminMs,
        greaterThan(30 * 60000),
      );
    });

    test('normal future now fixture is unchanged by the clamp', () {
      final normalInput = _input(nowUtcMs: _ms(_dep.subtract(const Duration(days: 3))));
      final earlierInput = _input(nowUtcMs: _ms(_dep.subtract(const Duration(days: 10))));
      final normal = solver.solve(normalInput);
      final earlier = solver.solve(earlierInput);
      expect(
        _primary(normal).first.startUtcMs,
        _floorSlot(_ms(_dep.subtract(const Duration(days: 3)))),
      );
      _expectSamePlan(normal, earlier);
    });

    test('replanFromNow without a prior plan clamps the same as a fresh solve', () {
      for (final now in [
        _ms(_dep.subtract(const Duration(hours: 12))),
        _ms(_dep.add(const Duration(hours: 2))),
      ]) {
        final freshInput = _input(nowUtcMs: now);
        final replanInput = _input(nowUtcMs: now, replanFromNow: true);
        final fresh = solver.solve(freshInput);
        final replanned = solver.solve(replanInput);
        _expectStartsAtHorizon(replanned, replanInput, now);
        expect(_primary(replanned).first.startUtcMs, _primary(fresh).first.startUtcMs);
        _expectSamePlan(replanned, fresh);
      }
    });

    test('short-notice fresh plan replans without a horizon gap in both solvers', () {
      final now = _ms(_dep.subtract(const Duration(hours: 12)));
      final freshInput = _input(nowUtcMs: now);
      final replanNow = now + _hourMs;
      const hierarchical = HierarchicalCircadianSolver();
      final beamPrior = solver.solve(freshInput);
      final hierPrior = hierarchical.solve(freshInput);
      expect(effectiveHorizonStartMs(freshInput), greaterThan(requestedHorizonStartMs(freshInput)));
      for (final prior in [beamPrior, hierPrior]) {
        final replanInput = _input(nowUtcMs: replanNow, replanFromNow: true, priorPlan: prior);
        expect(effectiveHorizonStartMs(replanInput), _primary(prior).first.startUtcMs);
        final replanned = prior == beamPrior
            ? solver.solve(replanInput)
            : hierarchical.solve(replanInput);
        expect(_primary(replanned).first.startUtcMs, _primary(prior).first.startUtcMs);
        validatePlanResult(replanned, replanInput);
      }
    });

    test('replanFromNow with prior keeps frozen past and still solves future', () {
      final prior = solver.solve(_input(nowUtcMs: _ms(_dep.subtract(const Duration(days: 3)))));
      final now = _ms(_dep.add(const Duration(hours: 2)));
      final replanInput = _input(
        legs: [_blrSfo(arrShiftH: 3)],
        nowUtcMs: now,
        replanFromNow: true,
        priorPlan: prior,
      );
      final replanned = solver.solve(replanInput);
      final prim = _primary(replanned);
      expect(prim.first.startUtcMs, effectiveHorizonStartMs(replanInput));
      expect(prim.first.startUtcMs, lessThan(now));
      final priorPrim = _primary(prior);
      final boundary = priorPrim.firstWhere((b) => b.startUtcMs >= now).startUtcMs;
      for (final block in priorPrim.where((b) => b.endUtcMs <= boundary)) {
        final match = replanned.blocks.where(
          (b) => b.priority == 1 && b.startUtcMs == block.startUtcMs,
        );
        expect(match, isNotEmpty, reason: 'missing preserved block at ${block.startUtcMs}');
        expect(
          _sameBlock(match.first, block),
          isTrue,
          reason: 'block at ${block.startUtcMs} changed',
        );
      }
    });
  });

  group('quick-turnaround effective timeline', () {
    List<FlightLegUtc> sfoTotal48() => [
      _leg('LHR', 'SFO', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 19), 0, -480),
      _leg('SFO', 'LHR', DateTime.utc(2026, 12, 21, 21), DateTime.utc(2026, 12, 22, 8), -480, 0),
    ];

    test('comparator plans start at effective horizon and ratio matches M values', () {
      final shortNow = _ms(DateTime.utc(2026, 12, 20, 8).subtract(const Duration(hours: 12)));
      final input = _input(legs: sfoTotal48(), nowUtcMs: shortNow);
      final eval = compareQuickTurnaround(input);
      expect(eval.eligible, isTrue);
      expect(eval.shiftPlan, isNotNull);
      expect(eval.anchorPlan, isNotNull);
      for (final plan in [eval.shiftPlan!, eval.anchorPlan!]) {
        final prim = _primary(plan);
        expect(prim.first.startUtcMs, effectiveHorizonStartMs(input));
        expect(prim.last.endUtcMs, effectiveHorizonEndMs(input));
      }
      final shiftM = integratedMisalignmentTotal(eval.shiftPlan!, input);
      final anchorM = integratedMisalignmentTotal(eval.anchorPlan!, input);
      expect(eval.shiftMisalignmentTotal, closeTo(shiftM, 1e-9));
      expect(eval.anchorMisalignmentTotal, closeTo(anchorM, 1e-9));
      expect(eval.anchorToShiftRatio, closeTo(anchorM / shiftM, 1e-12));

      final normalInput = _input(legs: sfoTotal48(), nowUtcMs: _ms(DateTime.utc(2026, 12, 17, 8)));
      final normalEval = compareQuickTurnaround(normalInput);
      expect(
        _primary(normalEval.shiftPlan!).first.startUtcMs,
        effectiveHorizonStartMs(normalInput),
      );
      expect(
        _primary(eval.shiftPlan!).first.startUtcMs,
        isNot(_primary(normalEval.shiftPlan!).first.startUtcMs),
      );
    });

    test('M_total phi0 is prepared at the effective horizon, not the desired one', () {
      final legs = [
        _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
      ];
      final now = _ms(DateTime.utc(2026, 12, 20, 8).subtract(const Duration(hours: 12)));
      final input = _input(legs: legs, nowUtcMs: now);
      final horizonStart = effectiveHorizonStartMs(input);
      expect(horizonStart, _ceilSlot(now));
      final phi0 = baselineInitialState(
        profile: input.profile,
        homeOffsetMin: input.legs.first.depTzOffsetMin,
        horizonStartMs: horizonStart,
      ).state.phaseRad;
      const tsOffsetH = 20;
      final ts = input.legs.first.depUtcMs + tsOffsetH * _hourMs;
      final homePhase = phi0 - 2 * math.pi * (ts - horizonStart) / _dayMs;
      // Pick a state whose oscillator phase equals the effective-horizon home
      // phase at `ts`; the comparator integrand then measures ~0 angular
      // misalignment for this checkpoint (shape is null, sleepiness is 0).
      final state = EngineState(x: math.cos(homePhase), xc: math.sin(homePhase), n: 0);
      final plan = PlanResult(
        blocks: const [],
        checkpoints: [
          StateCheckpoint(timestampUtcMs: ts, state: state, predictedCbtminMs: ts + _hourMs),
        ],
        strategy: Strategy.shiftDelay,
      );
      expect(integratedMisalignmentTotal(plan, input), closeTo(0, 1e-9));
    });
  });
}
