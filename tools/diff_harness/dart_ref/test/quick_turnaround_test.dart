import 'dart:math' as math;

import 'package:circadian_engine_dart_ref/circadian_engine.dart';
import 'package:test/test.dart';

const _slotMs = 900000;
const _hourMs = 3600000;

const _permissiveSleepBudget = SleepBudget(
  targetSleepMin: 480,
  maxContinuousSleepSlots: 38,
  maxRolling24hSleepSlots: 40,
);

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

/// LHR->JFK out 2026-12-20 08:00Z->16:00Z; return departure varies by stay.
List<FlightLegUtc> _roundTrip({required int stayH}) {
  final outArr = DateTime.utc(2026, 12, 20, 16);
  final retDep = outArr.add(Duration(hours: stayH));
  return [
    _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), outArr, 0, -300),
    _leg('JFK', 'LHR', retDep, retDep.add(const Duration(hours: 8)), -300, 0),
  ];
}

Map<String, AirportLocation> _locations() => {
  'BLR': const AirportLocation(lat: 13.1986, lon: 77.7066, elevationM: 915),
  'LHR': const AirportLocation(lat: 51.4706, lon: -0.4619, elevationM: 25),
  'JFK': const AirportLocation(lat: 40.6413, lon: -73.7781, elevationM: 4),
  'SFO': const AirportLocation(lat: 37.6213, lon: -122.379, elevationM: 4),
  'AMS': const AirportLocation(lat: 52.3105, lon: 4.7683, elevationM: -3),
};

/// Canonical 48 h round trip: LHR->SFO (11 h out, 26 h stay, 11 h back;
/// departure -> return arrival = 48 h, destination stay 26 h <= 72 h).
/// Long-haul/short-stay is the regime where §2.5 anchoring legitimately
/// beats shifting by >=15% (measured ratio ~0.70, see task-5-report).
List<FlightLegUtc> _sfoTotal48() => [
  _leg('LHR', 'SFO', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 19), 0, -480),
  _leg('SFO', 'LHR', DateTime.utc(2026, 12, 21, 21), DateTime.utc(2026, 12, 22, 8), -480, 0),
];

ProfileSnapshot _profile() => const ProfileSnapshot(
  sleepStartMin: 1380,
  sleepEndMin: 420,
  chronotype: Chronotype.intermediate,
  ageYears: 35,
  sex: Sex.female,
  useMelatonin: true,
);

SolverInput _input(
  List<FlightLegUtc> legs, {
  QuickTurnaroundOverride override = QuickTurnaroundOverride.auto,
}) => SolverInput(
  profile: _profile(),
  legs: legs,
  nowUtcMs: _ms(DateTime.utc(2026, 12, 17, 8)),
  replanFromNow: false,
  airportLocations: _locations(),
  quickTurnaroundOverride: override,
);

int _localMinute(int utcMs, int offsetMin) {
  final m = ((utcMs + offsetMin * 60000) ~/ 60000) % 1440;
  return m < 0 ? m + 1440 : m;
}

/// Circular minute distance on the 24 h clock.
int _clockDist(int a, int b) {
  var d = (a - b).abs() % 1440;
  if (d > 720) d = 1440 - d;
  return d;
}

ActionType _primaryAt(PlanResult plan, int slotStartMs) {
  for (final b in plan.blocks) {
    if (b.priority == 1 && b.startUtcMs <= slotStartMs && slotStartMs < b.endUtcMs) {
      return b.type;
    }
  }
  fail('no primary block covering slot $slotStartMs');
}

ActionBlock _sleepBlock(
  int startUtcMs,
  int endUtcMs, {
  ActionType type = ActionType.sleep,
  int priority = 1,
}) => ActionBlock(
  startUtcMs: startUtcMs,
  endUtcMs: endUtcMs,
  type: type,
  contextEnv: ContextEnv.groundNight,
  guidanceCode: type == ActionType.sleep ? sleepDarkFallbackGuidance : napGuidance,
  priority: priority,
  targetLuxMin: 0,
  targetLuxMax: 0,
);

void _expectNoAnchorBusinessSleep(PlanResult plan, TurnaroundShape shape) {
  var checked = 0;
  for (var t = shape.outboundArrivalMs; t < shape.returnDepartureMs; t += _slotMs) {
    final local = _localMinute(t, shape.destinationOffsetMin);
    if (local < 540 || local >= 1080) {
      continue;
    }
    checked++;
    final action = _primaryAt(plan, t);
    expect(
      action,
      isNot(anyOf(ActionType.sleep, ActionType.nap)),
      reason: 'slot $t local $local action $action',
    );
  }
  expect(checked, greaterThan(0));
}

void main() {
  group('quick-turnaround eligibility (§2.5 / FR-14)', () {
    test('48 h round trip is a candidate with a described turnaround shape', () {
      final legs = _sfoTotal48();
      expect(isQuickTurnaroundCandidate(legs), isTrue);
      final shape = describeTurnaround(legs);
      expect(shape, isNotNull);
      expect(shape!.homeOffsetMin, 0);
      expect(shape.destinationOffsetMin, -480);
      expect(shape.outboundArrivalMs, _ms(DateTime.utc(2026, 12, 20, 19)));
      expect(shape.returnDepartureMs, _ms(DateTime.utc(2026, 12, 21, 21)));
      expect(shape.finalArrivalMs, _ms(DateTime.utc(2026, 12, 22, 8)));
      expect(shape.stayMs, 26 * _hourMs);
      // LHR->SFO is a +8 h delay: deltaPhi = 2pi * 480/1440.
      expect(shape.destinationDeltaPhi, closeTo(2 * math.pi * 480 / 1440, 1e-12));
    });

    test('exactly 72 h stay is eligible; 72h30m is not', () {
      expect(isQuickTurnaroundCandidate(_roundTrip(stayH: 72)), isTrue);
      final over = [
        _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
        _leg(
          'JFK',
          'LHR',
          DateTime.utc(2026, 12, 23, 16, 30),
          DateTime.utc(2026, 12, 24, 0, 30),
          -300,
          0,
        ),
      ];
      expect(isQuickTurnaroundCandidate(over), isFalse);
      // The shape still describes the trip; only comparator eligibility fails.
      expect(describeTurnaround(over), isNotNull);
    });

    test('return within +/-1 h of origin counts; +2 h does not', () {
      final within = [
        _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
        _leg('JFK', 'AMS', DateTime.utc(2026, 12, 22, 16), DateTime.utc(2026, 12, 23, 4), -300, 60),
      ];
      expect(isQuickTurnaroundCandidate(within), isTrue);
      final outside = [
        _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
        _leg(
          'JFK',
          'AMS',
          DateTime.utc(2026, 12, 22, 16),
          DateTime.utc(2026, 12, 23, 4),
          -300,
          120,
        ),
      ];
      expect(isQuickTurnaroundCandidate(outside), isFalse);
      expect(describeTurnaround(outside), isNull);
    });

    test('one-way and near-home round trips have no turnaround shape', () {
      final oneWay = [
        _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
      ];
      expect(describeTurnaround(oneWay), isNull);
      expect(isQuickTurnaroundCandidate(oneWay), isFalse);
      final nearHome = [
        _leg('LHR', 'AMS', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 9), 0, 60),
        _leg('AMS', 'LHR', DateTime.utc(2026, 12, 21, 8), DateTime.utc(2026, 12, 21, 9), 60, 0),
      ];
      expect(describeTurnaround(nearHome), isNull);
      expect(isQuickTurnaroundCandidate(nearHome), isFalse);
    });

    test('multi-leg round trip via hubs describes the far destination', () {
      final legs = [
        _leg(
          'BLR',
          'LHR',
          DateTime.utc(2026, 12, 20, 4),
          DateTime.utc(2026, 12, 20, 9, 30),
          330,
          0,
        ),
        _leg(
          'LHR',
          'JFK',
          DateTime.utc(2026, 12, 20, 12, 30),
          DateTime.utc(2026, 12, 20, 20, 30),
          0,
          -300,
        ),
        _leg(
          'JFK',
          'LHR',
          DateTime.utc(2026, 12, 22, 20, 30),
          DateTime.utc(2026, 12, 23, 4, 30),
          -300,
          0,
        ),
        _leg(
          'LHR',
          'BLR',
          DateTime.utc(2026, 12, 23, 10, 30),
          DateTime.utc(2026, 12, 23, 23, 30),
          0,
          330,
        ),
      ];
      expect(isQuickTurnaroundCandidate(legs), isTrue);
      final shape = describeTurnaround(legs)!;
      expect(shape.destinationOffsetMin, -300);
      expect(shape.stayMs, 48 * _hourMs);
    });

    // Fix round 1 (option b): describeTurnaround is restricted to trips
    // with exactly ONE far destination region and every non-destination
    // ground stay <=36 h. Multi-stop trips outside that class are
    // ineligible (null shape) instead of having their longest/closest
    // stay silently cherry-picked as "the destination".
    group('multi-stop trips are ineligible (fix round 1)', () {
      test('two far regions: JFK 96 h then SFO 10 h is ineligible', () {
        final legs = [
          _leg(
            'LHR',
            'JFK',
            DateTime.utc(2026, 12, 20, 8),
            DateTime.utc(2026, 12, 20, 16),
            0,
            -300,
          ),
          // 96 h at JFK (>72 h), then on to a second far region (SFO).
          _leg(
            'JFK',
            'SFO',
            DateTime.utc(2026, 12, 24, 16),
            DateTime.utc(2026, 12, 25),
            -300,
            -480,
          ),
          _leg(
            'SFO',
            'LHR',
            DateTime.utc(2026, 12, 25, 10),
            DateTime.utc(2026, 12, 25, 21),
            -480,
            0,
          ),
        ];
        expect(describeTurnaround(legs), isNull);
        expect(isQuickTurnaroundCandidate(legs), isFalse);
        final ev = compareQuickTurnaround(_input(legs));
        expect(ev.eligible, isFalse);
        expect(ev.shiftPlan, isNull);
        expect(ev.anchorPlan, isNull);
      });

      test('long near-home stop after destination: JFK 10 h then AMS 80 h', () {
        final legs = [
          _leg(
            'LHR',
            'JFK',
            DateTime.utc(2026, 12, 20, 8),
            DateTime.utc(2026, 12, 20, 16),
            0,
            -300,
          ),
          // 10 h at the far destination, then 80 h at AMS (+60, near home).
          _leg(
            'JFK',
            'AMS',
            DateTime.utc(2026, 12, 21, 2),
            DateTime.utc(2026, 12, 21, 10),
            -300,
            60,
          ),
          _leg('AMS', 'LHR', DateTime.utc(2026, 12, 24, 18), DateTime.utc(2026, 12, 24, 19), 60, 0),
        ];
        expect(describeTurnaround(legs), isNull);
        expect(isQuickTurnaroundCandidate(legs), isFalse);
      });

      test('two far stays at the same offset: JFK 80 h then BOS 5 h', () {
        final legs = [
          _leg(
            'LHR',
            'JFK',
            DateTime.utc(2026, 12, 20, 8),
            DateTime.utc(2026, 12, 20, 16),
            0,
            -300,
          ),
          // 80 h at JFK, then 5 h at BOS (same -300 offset region).
          _leg('JFK', 'BOS', DateTime.utc(2026, 12, 24), DateTime.utc(2026, 12, 24, 2), -300, -300),
          _leg(
            'BOS',
            'LHR',
            DateTime.utc(2026, 12, 24, 7),
            DateTime.utc(2026, 12, 24, 15),
            -300,
            0,
          ),
        ];
        expect(describeTurnaround(legs), isNull);
        expect(isQuickTurnaroundCandidate(legs), isFalse);
      });

      test('short-hub trips stay eligible: 36 h hub exactly allowed, 36h30 not', () {
        List<FlightLegUtc> hubTrip(DateTime hubDep) => [
          _leg(
            'BLR',
            'LHR',
            DateTime.utc(2026, 12, 20, 4),
            DateTime.utc(2026, 12, 20, 9, 30),
            330,
            0,
          ),
          _leg('LHR', 'JFK', hubDep, hubDep.add(const Duration(hours: 8)), 0, -300),
          _leg(
            'JFK',
            'BLR',
            hubDep.add(const Duration(hours: 56)),
            hubDep.add(const Duration(hours: 64)),
            -300,
            330,
          ),
        ];
        // Hub layover exactly 36 h (Dec20 09:30 -> Dec21 21:30): other
        // stay <=36 h, destination stay 48 h at JFK.
        final exact = hubTrip(DateTime.utc(2026, 12, 21, 21, 30));
        expect(isQuickTurnaroundCandidate(exact), isTrue);
        expect(describeTurnaround(exact)!.stayMs, 48 * _hourMs);
        // Hub layover 36h30m: a second long ground stay -> ineligible.
        final over = hubTrip(DateTime.utc(2026, 12, 21, 22));
        expect(describeTurnaround(over), isNull);
        expect(isQuickTurnaroundCandidate(over), isFalse);
      });
    });

    test('lambda calibration constant is the documented 2 h-equivalent weight', () {
      expect(quickTurnaroundLambda, closeTo(math.pi / 6, 1e-15));
      expect(quickTurnaroundAnchorRatioThreshold, 0.85);
    });

    test('sleep-excess weight is the documented 1 h-equivalent weight', () {
      expect(quickTurnaroundSleepExcessWeight, closeTo(math.pi / 12, 1e-15));
    });
  });

  group('dual-simulation comparator', () {
    late QuickTurnaroundEvaluation evaluation;

    setUpAll(() {
      evaluation = compareQuickTurnaround(_input(_sfoTotal48()));
    });

    test('48 h round trip picks Anchor at >=15% advantage', () {
      expect(evaluation.eligible, isTrue);
      expect(evaluation.strategy, Strategy.quickTurnaroundAnchor);
      expect(evaluation.shiftPlan, isNotNull);
      expect(evaluation.anchorPlan, isNotNull);
      expect(evaluation.shiftPlan!.strategy, Strategy.shiftDelay);
      expect(evaluation.anchorPlan!.strategy, Strategy.quickTurnaroundAnchor);
      final mShift = evaluation.shiftMisalignmentTotal!;
      final mAnchor = evaluation.anchorMisalignmentTotal!;
      expect(mShift, greaterThan(0));
      expect(mAnchor, lessThan(0.85 * mShift), reason: 'M_anchor=$mAnchor M_shift=$mShift');
      expect(evaluation.anchorToShiftRatio, closeTo(mAnchor / mShift, 1e-12));
      expect(evaluation.anchorToShiftRatio, lessThan(0.85));
      // The shipped winner is the anchor plan, bit-for-bit on blocks.
      expect(evaluation.plan!.strategy, Strategy.quickTurnaroundAnchor);
      expect(evaluation.plan!.blocks.length, evaluation.anchorPlan!.blocks.length);
    });

    test('anchor plan sleeps never during destination business hours at destination', () {
      final shape = describeTurnaround(_sfoTotal48())!;
      _expectNoAnchorBusinessSleep(evaluation.anchorPlan!, shape);
    });

    test('both Shift and Anchor candidates pass validatePlanResult', () {
      final input = _input(_sfoTotal48());
      final ev = compareQuickTurnaround(input);
      validatePlanResult(
        ev.shiftPlan!,
        solverInputWithTargetMode(input, SolverTargetMode.shiftExcursion),
      );
      validatePlanResult(
        ev.anchorPlan!,
        solverInputWithTargetMode(input, SolverTargetMode.homeAnchor),
      );
      validatePlanResult(ev.plan!, input);
    });

    test('anchor business-hour exclusion is hard under phase-error stress weights', () {
      final base = _input(_sfoTotal48());
      final stress = SolverInput(
        profile: base.profile,
        legs: base.legs,
        nowUtcMs: base.nowUtcMs,
        replanFromNow: false,
        airportLocations: base.airportLocations,
        targetMode: SolverTargetMode.homeAnchor,
        weights: const SolverWeights(
          context: 0,
          sleepDebt: 0,
          switchPenalty: 0,
          wakeInOpportunity: 0,
          oversleep: 0,
        ),
      );
      final plan = const CircadianBeamSolver().solve(stress);
      validatePlanResult(plan, stress);
      _expectNoAnchorBusinessSleep(plan, describeTurnaround(_sfoTotal48())!);
    });

    test('anchor phase stays home-locked while shift plan moves to destination', () {
      final shape = describeTurnaround(_sfoTotal48())!;
      StateCheckpoint atRetDep(PlanResult p) =>
          p.checkpoints.where((c) => c.timestampUtcMs <= shape.returnDepartureMs).last;
      // Habitual CBTmin ~03:54 home (234). At return departure the anchor
      // clock still reads ~03:54 home = 19:54 SFO (1194); the shift clock
      // has moved toward destination-local 03:54.
      final anchorMinute = _localMinute(
        atRetDep(evaluation.anchorPlan!).predictedCbtminMs,
        shape.destinationOffsetMin,
      );
      final shiftMinute = _localMinute(
        atRetDep(evaluation.shiftPlan!).predictedCbtminMs,
        shape.destinationOffsetMin,
      );
      expect(_clockDist(anchorMinute, 1194), lessThanOrEqualTo(150), reason: '$anchorMinute');
      expect(
        _clockDist(shiftMinute, 234),
        lessThan(_clockDist(anchorMinute, 234)),
        reason: 'shift $shiftMinute vs anchor $anchorMinute',
      );
    });

    test('evaluateQuickTurnaround returns the anchor badge strategy', () {
      expect(evaluateQuickTurnaround(_input(_sfoTotal48())), Strategy.quickTurnaroundAnchor);
    });

    test('forceShift override ships the shift plan despite anchor advantage', () {
      final ev = compareQuickTurnaround(
        _input(_sfoTotal48()),
        override: QuickTurnaroundOverride.forceShift,
      );
      expect(ev.strategy, Strategy.shiftDelay);
      expect(ev.plan!.strategy, Strategy.shiftDelay);
      expect(
        evaluateQuickTurnaround(
          _input(_sfoTotal48()),
          override: QuickTurnaroundOverride.forceShift,
        ),
        Strategy.shiftDelay,
      );
      // Still reports both costs for transparency.
      expect(ev.anchorMisalignmentTotal, isNotNull);
      expect(ev.shiftMisalignmentTotal, isNotNull);
    });

    test('forceAnchor override works on eligible turnaround comparison', () {
      final forced = compareQuickTurnaround(
        _input(_roundTrip(stayH: 24)),
        override: QuickTurnaroundOverride.forceAnchor,
      );
      expect(forced.strategy, Strategy.quickTurnaroundAnchor);
      expect(forced.plan!.strategy, Strategy.quickTurnaroundAnchor);
      final forcedShift = compareQuickTurnaround(
        _input(_roundTrip(stayH: 24)),
        override: QuickTurnaroundOverride.forceShift,
      );
      expect(forcedShift.strategy, Strategy.shiftDelay);
    });

    test('SolverInput override flag is honoured when no parameter is given', () {
      final ev = compareQuickTurnaround(
        _input(_sfoTotal48(), override: QuickTurnaroundOverride.forceShift),
      );
      expect(ev.strategy, Strategy.shiftDelay);
    });

    test('48 h stay across 5 h (JFK) is evaluated accurately by dual-simulation comparator', () {
      final ev = compareQuickTurnaround(_input(_roundTrip(stayH: 48)));
      expect(ev.eligible, isTrue);
      expect(ev.anchorToShiftRatio, isNotNull);
      expect(ev.anchorToShiftRatio, lessThan(0.85));
      expect(ev.strategy, Strategy.quickTurnaroundAnchor);
      expect(ev.anchorMisalignmentTotal, lessThan(0.85 * ev.shiftMisalignmentTotal!));
    });
  });

  group('non-eligible trips', () {
    test('5-day stay picks Shift without running the comparator', () {
      final input = _input(_roundTrip(stayH: 120));
      final ev = compareQuickTurnaround(input);
      expect(ev.eligible, isFalse);
      expect(ev.strategy, Strategy.shiftDelay);
      expect(ev.shiftPlan, isNull);
      expect(ev.anchorPlan, isNull);
      expect(ev.shiftMisalignmentTotal, isNull);
      expect(evaluateQuickTurnaround(input), Strategy.shiftDelay);
    });

    test('forceAnchor is ignored on non-eligible trips (documented)', () {
      final input = _input(_roundTrip(stayH: 120), override: QuickTurnaroundOverride.forceAnchor);
      expect(evaluateQuickTurnaround(input), Strategy.shiftDelay);
    });

    test('one-way eastward trip direction is SHIFT_ADVANCE', () {
      final legs = [
        _leg('JFK', 'LHR', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 20), -300, 0),
      ];
      // JFK->LHR: dest offset 0 vs home -300 -> -(0-(-300)) = -300 min -> advance.
      final ev = compareQuickTurnaround(_input(legs));
      expect(ev.eligible, isFalse);
      expect(ev.strategy, Strategy.shiftAdvance);
    });
  });

  group('post-pass anchor wakefulness blocking', () {
    test('smoothing never flips a wake fragment to SLEEP in a blocked slot', () {
      final actions = [
        ActionType.sleep,
        ActionType.sleep,
        ActionType.sleep,
        ActionType.sleep,
        ActionType.seekLight,
        ActionType.avoidLight,
        ActionType.avoidLight,
        ActionType.avoidLight,
        ActionType.avoidLight,
      ];
      final contexts = List.filled(9, ContextEnv.groundNight);
      final unblocked = PostPass.smoothPrimary(
        actions: actions,
        contexts: contexts,
        sleepAllowed: List.filled(9, true),
        inSleepOpportunity: List.filled(9, true),
        sleepBudget: _permissiveSleepBudget,
      );
      expect(unblocked[4], ActionType.sleep);
      final blocked = PostPass.smoothPrimary(
        actions: actions,
        contexts: contexts,
        sleepAllowed: List.filled(9, true),
        inSleepOpportunity: List.filled(9, true),
        sleepBudget: _permissiveSleepBudget,
        sleepBlockedSlots: {4},
      );
      expect(blocked[4], ActionType.avoidLight);
    });

    test('insertNaps skips blocked slots', () {
      const t0 = 0;
      final starts = [for (var i = 0; i < 16; i++) t0 + i * _slotMs];
      final actions = <ActionType>[
        ActionType.seekLight,
        ActionType.seekLight,
        ActionType.seekLight,
        ActionType.seekLight,
        ActionType.neutral,
        ActionType.neutral,
        ActionType.neutral,
        ActionType.neutral,
        ActionType.neutral,
        ActionType.neutral,
        ActionType.neutral,
        ActionType.neutral,
        ActionType.neutral,
        ActionType.seekLight,
        ActionType.seekLight,
        ActionType.seekLight,
      ];
      final s = <double>[
        for (var i = 0; i < 16; i++)
          if (i == 8) 0.9 else 0.1,
      ];
      final contexts = List.filled(16, ContextEnv.groundDay);
      final withNap = PostPass.insertNaps(
        actions: actions,
        contexts: contexts,
        slotStartsMs: starts,
        sleepPressureAtSlotStart: s,
        sleepAllowed: List.filled(16, true),
        inSleepOpportunity: List.filled(16, true),
        sleepBudget: _permissiveSleepBudget,
      );
      expect(withNap[8], ActionType.nap);
      final blocked = PostPass.insertNaps(
        actions: actions,
        contexts: contexts,
        slotStartsMs: starts,
        sleepPressureAtSlotStart: s,
        sleepAllowed: List.filled(16, true),
        inSleepOpportunity: List.filled(16, true),
        sleepBudget: _permissiveSleepBudget,
        sleepBlockedSlots: {8},
      );
      expect(blocked, actions);
    });
  });

  group('integrated misalignment M_total (§2.5)', () {
    test('matches the comparator values and ignores checkpoints past ret+72h', () {
      final input = _input(_roundTrip(stayH: 48));
      final ev = compareQuickTurnaround(input);
      final anchor = ev.anchorPlan!;
      expect(
        integratedMisalignmentTotal(anchor, input),
        closeTo(ev.anchorMisalignmentTotal!, 1e-9),
      );
      // Truncating checkpoints after return+72h cannot change the integral.
      final retPlus72 = input.legs.last.arrUtcMs + 72 * _hourMs;
      final truncated = PlanResult(
        blocks: anchor.blocks,
        checkpoints: anchor.checkpoints.where((c) => c.timestampUtcMs <= retPlus72).toList(),
        strategy: anchor.strategy,
      );
      expect(
        integratedMisalignmentTotal(truncated, input),
        closeTo(ev.anchorMisalignmentTotal!, 1e-9),
      );
    });

    test('is well-defined for a one-way plan (no turnaround shape)', () {
      final input = _input([
        _leg('JFK', 'LHR', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 20), -300, 0),
      ]);
      final plan = const CircadianBeamSolver().solve(input);
      final m = integratedMisalignmentTotal(plan, input);
      expect(m, greaterThanOrEqualTo(0));
      expect(m.isFinite, isTrue);
    });

    test('is zero for a plan with no checkpoints inside the window', () {
      final input = _input(_roundTrip(stayH: 48));
      const empty = PlanResult(blocks: [], checkpoints: [], strategy: Strategy.shiftDelay);
      expect(integratedMisalignmentTotal(empty, input), 0);
    });

    test('shift and anchor integrands differ (plans are not identical)', () {
      final ev = compareQuickTurnaround(_input(_roundTrip(stayH: 48)));
      final a = ev.anchorPlan!.blocks.map((b) => '${b.type.name}:${b.startUtcMs}').join(',');
      final s = ev.shiftPlan!.blocks.map((b) => '${b.type.name}:${b.startUtcMs}').join(',');
      expect(a, isNot(s));
    });

    test('synthetic plan M_total increases with rolling sleep excess beyond target', () {
      final input = _input(_sfoTotal48());
      final ts = DateTime.utc(2026, 12, 20, 16).millisecondsSinceEpoch;
      final cp = StateCheckpoint(
        timestampUtcMs: ts,
        state: const EngineState(x: 0, xc: 0, n: 0, s: 0.2),
        predictedCbtminMs: ts + _hourMs,
      );
      double mFor(List<ActionBlock> blocks) => integratedMisalignmentTotal(
        PlanResult(blocks: blocks, checkpoints: [cp], strategy: Strategy.quickTurnaroundAnchor),
        input,
      );
      final base = mFor(const []);
      final nineH = mFor([_sleepBlock(ts - 9 * _hourMs, ts)]);
      final tenH = mFor([_sleepBlock(ts - 10 * _hourMs, ts)]);
      final elevenH = mFor([_sleepBlock(ts - 11 * _hourMs, ts)]);
      // Default profile targets 8 h/night with a 10 h rolling-24h cap.
      expect(nineH - base, closeTo(quickTurnaroundSleepExcessWeight, 1e-12));
      expect(tenH - base, closeTo(2 * quickTurnaroundSleepExcessWeight, 1e-12));
      expect(elevenH, closeTo(tenH, 1e-12));
      expect(tenH, greaterThan(nineH));
    });

    test('rolling sleep excess counts NAP primaries only inside the trailing 24 h', () {
      final input = _input(_sfoTotal48());
      final ts = DateTime.utc(2026, 12, 20, 16).millisecondsSinceEpoch;
      final cp = StateCheckpoint(
        timestampUtcMs: ts,
        state: const EngineState(x: 0, xc: 0, n: 0, s: 0.2),
        predictedCbtminMs: ts + _hourMs,
      );
      double mFor(List<ActionBlock> blocks) => integratedMisalignmentTotal(
        PlanResult(blocks: blocks, checkpoints: [cp], strategy: Strategy.quickTurnaroundAnchor),
        input,
      );
      final base = mFor(const []);
      final napAndSleep = mFor([
        _sleepBlock(ts - 10 * _hourMs, ts - 9 * _hourMs, type: ActionType.nap),
        _sleepBlock(ts - 9 * _hourMs, ts - _hourMs ~/ 2),
      ]);
      // 1 h NAP + 8.5 h SLEEP = 9.5 h rolling, 1.5 h above the 8 h target.
      expect(napAndSleep - base, closeTo(1.5 * quickTurnaroundSleepExcessWeight, 1e-12));
      // An overlay is not a primary block; sleep older than 24 h is outside
      // the checkpoint's rolling window.
      final ignored = mFor([
        _sleepBlock(ts - 12 * _hourMs, ts, priority: 2),
        _sleepBlock(ts - 48 * _hourMs, ts - 24 * _hourMs),
      ]);
      expect(ignored, closeTo(base, 1e-12));
    });
  });
}
