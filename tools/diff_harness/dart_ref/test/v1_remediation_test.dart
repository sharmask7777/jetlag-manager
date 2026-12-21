import 'package:circadian_engine_dart_ref/circadian_engine.dart';
import 'package:test/test.dart';

const _slotMs = 900000;
const _hourMs = 3600000;

int _ms(DateTime t) => t.millisecondsSinceEpoch;

final _dep = DateTime.utc(2026, 12, 20, 9, 30);
final _arr = DateTime.utc(2026, 12, 21, 1, 30);

const _locs = {
  'BLR': AirportLocation(lat: 13.1986, lon: 77.7066, elevationM: 915),
  'SFO': AirportLocation(lat: 37.6213, lon: -122.379, elevationM: 4),
  'LHR': AirportLocation(lat: 51.4706, lon: -0.4619, elevationM: 25),
  'JFK': AirportLocation(lat: 40.6413, lon: -73.7781, elevationM: 4),
};

FlightLegUtc _leg(
  String origin,
  String dest,
  DateTime dep,
  DateTime arr,
  int depOffsetMin,
  int arrOffsetMin,
) => FlightLegUtc(
  originIata: origin,
  destIata: dest,
  depUtcMs: _ms(dep),
  arrUtcMs: _ms(arr),
  depTzOffsetMin: depOffsetMin,
  arrTzOffsetMin: arrOffsetMin,
  tzdataVersion: '2026a',
);

SolverInput _blrSfo({
  ProfileSnapshot? profile,
  bool replanFromNow = false,
  PlanResult? priorPlan,
  int? nowUtcMs,
}) => SolverInput(
  profile:
      profile ??
      const ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 35,
        sex: Sex.female,
        useMelatonin: true,
      ),
  legs: [_leg('BLR', 'SFO', _dep, _arr, 330, -480)],
  nowUtcMs: nowUtcMs ?? _ms(DateTime.utc(2026, 12, 17, 9, 30)),
  replanFromNow: replanFromNow,
  priorPlan: priorPlan,
  airportLocations: _locs,
);

SolverInput _lhrJfk({ProfileSnapshot? profile}) => SolverInput(
  profile:
      profile ??
      const ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 35,
        sex: Sex.female,
        useMelatonin: true,
      ),
  legs: [
    _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
  ],
  nowUtcMs: _ms(DateTime.utc(2026, 12, 17, 8)),
  replanFromNow: false,
  airportLocations: _locs,
);

void _checkBipolarNoMelatoninCell(Chronotype chrono, int route, List<String> failures) {
  const solver = HierarchicalCircadianSolver();
  const beam = CircadianBeamSolver();
  final profile = ProfileSnapshot(
    sleepStartMin: 0,
    sleepEndMin: 420,
    chronotype: chrono,
    ageYears: 35,
    sex: Sex.female,
    clinicalScreen: const ClinicalScreen(bipolarHistory: true),
  );
  final input = route == 0 ? _blrSfo(profile: profile) : _lhrJfk(profile: profile);
  for (final (name, solve) in <(String, PlanResult Function())>[
    ('hierarchical', () => solver.solve(input)),
    ('beam', () => beam.solve(input)),
  ]) {
    try {
      validatePlanResult(solve(), input);
    } on Object catch (error) {
      failures.add('$name route=$route ${chrono.dbValue}: $error');
    }
  }
}

List<String> _runClinicalFreshMatrix({required bool bipolar, required bool blind}) {
  final failures = <String>[];
  for (final chrono in Chronotype.values) {
    for (final sleep in const [(0, 420), (120, 540), (1380, 420)]) {
      for (final route in const [0, 1]) {
        for (final pre in const [true, false]) {
          _checkClinicalFreshCell(
            chrono: chrono,
            sleep: sleep,
            route: route,
            pre: pre,
            bipolar: bipolar,
            blind: blind,
            failures: failures,
          );
        }
      }
    }
  }
  return failures;
}

void _checkClinicalFreshCell({
  required Chronotype chrono,
  required (int, int) sleep,
  required int route,
  required bool pre,
  required bool bipolar,
  required bool blind,
  required List<String> failures,
}) {
  const solver = HierarchicalCircadianSolver();
  const beam = CircadianBeamSolver();
  final profile = ProfileSnapshot(
    sleepStartMin: sleep.$1,
    sleepEndMin: sleep.$2,
    chronotype: chrono,
    ageYears: 35,
    sex: Sex.female,
    useMelatonin: true,
    usePreTravel: pre,
    clinicalScreen: ClinicalScreen(bipolarHistory: bipolar, lightPerception: !blind),
  );
  final input = route == 0 ? _blrSfo(profile: profile) : _lhrJfk(profile: profile);
  for (final (name, solve) in <(String, PlanResult Function())>[
    ('hierarchical', () => solver.solve(input)),
    ('beam', () => beam.solve(input)),
  ]) {
    try {
      final plan = solve();
      validatePlanResult(plan, input);
    } on Object catch (error) {
      failures.add('$name route=$route ${chrono.dbValue} ${sleep.$1}-${sleep.$2} pre=$pre: $error');
    }
  }
}

({List<String> failures, int chronobioticCount}) _runFreshSolveMatrix() {
  final failures = <String>[];
  var chronobioticCount = 0;
  for (final chrono in Chronotype.values) {
    for (final sleep in const [(0, 420), (120, 540), (1380, 420)]) {
      for (final sex in const [Sex.female, Sex.male]) {
        for (final pre in const [true, false]) {
          final count = _checkFreshSolveCell(chrono, sleep, sex, pre, failures);
          chronobioticCount += count;
        }
      }
    }
  }
  return (failures: failures, chronobioticCount: chronobioticCount);
}

int _checkFreshSolveCell(
  Chronotype chrono,
  (int, int) sleep,
  Sex sex,
  bool pre,
  List<String> failures,
) {
  const solver = HierarchicalCircadianSolver();
  const beam = CircadianBeamSolver();
  final input = _blrSfo(
    profile: ProfileSnapshot(
      sleepStartMin: sleep.$1,
      sleepEndMin: sleep.$2,
      chronotype: chrono,
      ageYears: 35,
      sex: sex,
      useMelatonin: true,
      usePreTravel: pre,
    ),
  );
  var chronobioticCount = 0;
  for (final (name, solve) in <(String, PlanResult Function())>[
    ('hierarchical', () => solver.solve(input)),
    ('beam', () => beam.solve(input)),
  ]) {
    try {
      final plan = solve();
      validatePlanResult(plan, input);
      chronobioticCount += plan.blocks
          .where((b) => b.melatoninMode == MelatoninMode.chronobiotic)
          .length;
    } on Object catch (error) {
      failures.add(
        '$name ${chrono.dbValue} ${sleep.$1}-${sleep.$2} ${sex.dbValue} pre=$pre: $error',
      );
    }
  }
  return chronobioticCount;
}

void main() {
  const solver = HierarchicalCircadianSolver();

  group('Module 1 phase estimator remediation', () {
    test('DLMO is circularly continuous across midnight and 02:00', () {
      ProfileSnapshot atWakeEnd(int endMin) => ProfileSnapshot(
        sleepStartMin: (endMin - 8 * 60) % 1440,
        sleepEndMin: endMin,
        chronotype: Chronotype.intermediate,
        ageYears: 35,
        sex: Sex.female,
      );
      double circularDiff(double a, double b) {
        var d = (a - b) % 24.0;
        if (d > 12) d -= 24;
        if (d < -12) d += 24;
        return d.abs();
      }

      // Midnight wrap 23:59 -> 00:01 must be continuous.
      final beforeMidnight = estimateBaselinePhase(atWakeEnd(1439)).dlmo0H;
      final afterMidnight = estimateBaselinePhase(atWakeEnd(1)).dlmo0H;
      expect(circularDiff(afterMidnight, beforeMidnight), lessThan(0.05));

      // 02:00 wrap 01:59 -> 02:01 must be continuous.
      final beforeTwo = estimateBaselinePhase(atWakeEnd(119)).dlmo0H;
      final afterTwo = estimateBaselinePhase(atWakeEnd(120)).dlmo0H;
      final afterTwoPlus = estimateBaselinePhase(atWakeEnd(121)).dlmo0H;
      expect(circularDiff(afterTwo, beforeTwo), lessThan(0.05));
      expect(circularDiff(afterTwoPlus, afterTwo), lessThan(0.05));
    });

    test('DLMO matches the explicit mod-24 regression formula for a free wake time', () {
      const profile = ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        workSleepStartMin: 1380,
        workSleepEndMin: 420,
        freeSleepStartMin: 1380,
        freeSleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 35,
        sex: Sex.female,
      );
      final est = estimateBaselinePhase(profile);
      const rawWakeFree = 420 / 60.0; // 07:00, SD_free == SD_work (8 h)
      const expected = (0.80 * rawWakeFree + 15.17) % 24.0;
      expect(est.dlmo0H, closeTo(expected, 1e-9));
      expect(est.cbtMin0H, closeTo((expected + 7.0) % 24.0, 1e-9));
    });

    test('age >= 60 exposes the 1.35x photic duration multiplier and attenuates spin-up', () {
      const young = ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 30,
        sex: Sex.female,
      );
      const older = ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 70,
        sex: Sex.female,
      );
      expect(evaluateClinicalGates(young).photicDurationMultiplier, 1.0);
      expect(evaluateClinicalGates(older).photicDurationMultiplier, 1.35);

      final horizon = _ms(DateTime.utc(2026, 12, 20, 9, 30));
      final youngSpin = spinUpCircadian(
        profile: young,
        homeOffsetMin: 330,
        horizonStartMs: horizon,
      ).state;
      final olderSpin = spinUpCircadian(
        profile: older,
        homeOffsetMin: 330,
        horizonStartMs: horizon,
      ).state;
      expect(olderSpin.x, isNot(closeTo(youngSpin.x, 1e-6)));
    });
  });

  group('Module 4 nap tiering remediation', () {
    test('insertNaps emits a 75-minute recovery tier only when pressure is high enough and space allows', () {
      const t0 = 0;
      const count = 48;
      final starts = [for (var i = 0; i < count; i++) t0 + i * _slotMs];
      final actions = List.filled(count, ActionType.neutral);
      final contexts = List.filled(count, ContextEnv.groundDay);
      final s = [
        for (var i = 0; i < count; i++)
          if (i == 20) 0.9 else 0.1,
      ];
      const budget = SleepBudget(
        targetSleepMin: 480,
        maxContinuousSleepSlots: 38,
        maxRolling24hSleepSlots: 40,
      );
      final recovery = PostPass.insertNaps(
        actions: actions,
        contexts: contexts,
        slotStartsMs: starts,
        sleepPressureAtSlotStart: s,
        sleepAllowed: List.filled(count, true),
        inSleepOpportunity: List.filled(count, true),
        sleepBudget: budget,
      );
      final napSlots = [
        for (var i = 0; i < count; i++)
          if (recovery[i] == ActionType.nap) i,
      ];
      expect(napSlots, hasLength(PostPass.recoveryNapSlots));
      expect(napSlots, List.generate(5, (k) => 20 + k));

      final sPower = List<double>.filled(count, 0.1);
      sPower[20] = 0.75;
      final power = PostPass.insertNaps(
        actions: actions,
        contexts: contexts,
        slotStartsMs: starts,
        sleepPressureAtSlotStart: sPower,
        sleepAllowed: List.filled(count, true),
        inSleepOpportunity: List.filled(count, true),
        sleepBudget: budget,
      );
      final powerSlots = [
        for (var i = 0; i < count; i++)
          if (power[i] == ActionType.nap) i,
      ];
      expect(powerSlots, hasLength(PostPass.powerNapSlots));
      expect(powerSlots, [20]);
    });

    test('insertNaps counts previously inserted naps toward the rolling 24 h cap', () {
      const t0 = 0;
      const count = 140;
      final starts = [for (var i = 0; i < count; i++) t0 + i * _slotMs];
      final actions = <ActionType>[
        for (var i = 0; i < count; i++)
          if (i < 39) ActionType.sleep else ActionType.neutral,
      ];
      const budget = SleepBudget(
        targetSleepMin: 480,
        maxContinuousSleepSlots: 38,
        maxRolling24hSleepSlots: 40,
      );
      final result = PostPass.insertNaps(
        actions: actions,
        contexts: List.filled(count, ContextEnv.groundDay),
        slotStartsMs: starts,
        sleepPressureAtSlotStart: List.filled(count, 0.7),
        sleepAllowed: List.filled(count, true),
        inSleepOpportunity: List.filled(count, true),
        sleepBudget: budget,
      );
      for (var start = 0; start < count; start++) {
        final end = (start + 96).clamp(0, count);
        final sleeping = result
            .sublist(start, end)
            .where((a) => a == ActionType.sleep || a == ActionType.nap)
            .length;
        expect(sleeping, lessThanOrEqualTo(budget.maxRolling24hSleepSlots));
      }
      expect(result.where((a) => a == ActionType.nap), isNotEmpty);
    });

    test('validator rejects invalid NAP durations and mismatched tier metadata', () {
      final input = _blrSfo();
      final base = solver.solve(input);
      final prim = base.blocks.where((b) => b.priority == 1).toList()
        ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
      final target = prim.firstWhere((b) => (b.endUtcMs - b.startUtcMs) ~/ _slotMs >= 8);
      PlanResult replaceSlice(int slotCount, NapTier? tier) {
        final blocks = <ActionBlock>[...base.blocks.where((b) => b.priority != 1)];
        final sliceStart = target.startUtcMs;
        final sliceEnd = sliceStart + slotCount * _slotMs;
        for (final block in prim) {
          if (block != target) {
            blocks.add(block);
            continue;
          }
          if (sliceStart > block.startUtcMs) {
            blocks.add(
              ActionBlock(
                startUtcMs: block.startUtcMs,
                endUtcMs: sliceStart,
                type: block.type,
                contextEnv: block.contextEnv,
                guidanceCode: block.guidanceCode,
                targetLuxMin: block.targetLuxMin,
                targetLuxMax: block.targetLuxMax,
                eyewearMode: block.eyewearMode,
              ),
            );
          }
          blocks.add(
            ActionBlock(
              startUtcMs: sliceStart,
              endUtcMs: sliceEnd,
              type: ActionType.nap,
              contextEnv: block.contextEnv,
              guidanceCode: napGuidance,
              napTier: tier,
            ),
          );
          if (sliceEnd < block.endUtcMs) {
            blocks.add(
              ActionBlock(
                startUtcMs: sliceEnd,
                endUtcMs: block.endUtcMs,
                type: block.type,
                contextEnv: block.contextEnv,
                guidanceCode: block.guidanceCode,
                targetLuxMin: block.targetLuxMin,
                targetLuxMax: block.targetLuxMax,
                eyewearMode: block.eyewearMode,
              ),
            );
          }
        }
        return PlanResult(
          blocks: blocks,
          checkpoints: base.checkpoints,
          strategy: base.strategy,
          solvedDeltaPhiRad: base.solvedDeltaPhiRad,
        );
      }

      // 3 slots = 45 min is neither power (<=20 min) nor recovery (60-90 min).
      expect(
        () => validatePlanResult(replaceSlice(3, NapTier.recovery75Min), input),
        throwsA(isA<PlanInvariantError>()),
      );
      // 5 slots = 75 min is a recovery run; power-tier metadata is rejected
      // and the matching recovery tier validates.
      expect(
        () => validatePlanResult(replaceSlice(5, NapTier.power15Min), input),
        throwsA(isA<PlanInvariantError>()),
      );
      expect(
        () => validatePlanResult(replaceSlice(5, null), input),
        throwsA(isA<PlanInvariantError>()),
      );
      validatePlanResult(replaceSlice(5, NapTier.recovery75Min), input);
    });
  });

  group('Module 4/5 shift-rate and anti-phase remediation', () {
    test('cumulativeAllowedShiftH caps pre-travel slew at 1 h/day and post at 1.5 h/day', () {
      final dep = _dep.millisecondsSinceEpoch;
      final start = dep - 3 * 86400000;
      expect(
        cumulativeAllowedShiftH(tMs: dep, startMs: start, departureMs: dep),
        closeTo(3.0, 1e-9),
      );
      expect(
        cumulativeAllowedShiftH(tMs: dep + 86400000, startMs: start, departureMs: dep),
        closeTo(4.5, 1e-9),
      );
    });

    test('solver never emits an anti-phase >12 h long-way shift branch', () {
      final plan = solver.solve(
        _blrSfo(
          profile: const ProfileSnapshot(
            sleepStartMin: 1380,
            sleepEndMin: 420,
            chronotype: Chronotype.extremeEvening,
            ageYears: 35,
            sex: Sex.female,
            useMelatonin: true,
          ),
        ),
      );
      final solvedShiftH = plan.solvedDeltaPhiRad!.abs() * 12.0 / 3.141592653589793;
      expect(solvedShiftH, lessThanOrEqualTo(12.0 + 1e-6));
      expect(plan.strategy, Strategy.shiftAdvance);
    });
  });

  group('Module 5 amplitude barrier remediation', () {
    test('validator rejects checkpoints with amplitude below the hard floor 0.45', () {
      final input = _blrSfo();
      final base = solver.solve(input);
      final poisoned = PlanResult(
        blocks: base.blocks,
        checkpoints: [
          for (final cp in base.checkpoints)
            StateCheckpoint(
              timestampUtcMs: cp.timestampUtcMs,
              state: cp.state.copyWith(x: 0.4, xc: 0),
              predictedCbtminMs: cp.predictedCbtminMs,
            ),
        ],
        strategy: base.strategy,
        solvedDeltaPhiRad: base.solvedDeltaPhiRad,
        clinicalWarnings: base.clinicalWarnings,
      );
      expect(
        () => validatePlanResult(poisoned, input),
        throwsA(isA<PlanInvariantError>().having((e) => e.message, 'message', contains('0.45'))),
      );
    });
  });

  group('Module 4 melatonin mode and timing invariants', () {
    test('westward/delay plans only emit soporific bedtime melatonin, never during sleep', () {
      final plan = solver.solve(_lhrJfk());
      final melatonins = plan.blocks.where((b) => b.type == ActionType.melatonin).toList();
      for (final block in melatonins) {
        expect(block.melatoninMode, MelatoninMode.soporific);
        final insideSleep = plan.blocks.any(
          (b) =>
              (b.type == ActionType.sleep || b.type == ActionType.nap) &&
              block.startUtcMs >= b.startUtcMs &&
              block.startUtcMs < b.endUtcMs,
        );
        expect(insideSleep, isFalse, reason: 'melatonin at ${block.startUtcMs} in sleep');
      }
    });

    test(
      'eastward/advance plans use chronobiotic/combined modes with 0.5 mg chronobiotic doses',
      () {
        final plan = solver.solve(_blrSfo());
        for (final block in plan.blocks.where((b) => b.type == ActionType.melatonin)) {
          expect(block.melatoninMode, isNot(MelatoninMode.soporific));
          expect(block.melatoninMode, isNotNull);
          if (block.melatoninMode == MelatoninMode.chronobiotic) {
            expect(block.doseMgMax, closeTo(0.5, 1e-9));
          }
        }
      },
    );

    test('validator rejects melatonin placed inside a SLEEP slot', () {
      final input = _blrSfo();
      final base = solver.solve(input);
      final sleep = base.blocks.firstWhere(
        (b) => b.type == ActionType.sleep && (b.endUtcMs - b.startUtcMs) >= 3 * _hourMs,
      );
      final bad = PlanResult(
        blocks: [
          ...base.blocks.where((b) => b.type != ActionType.melatonin),
          ActionBlock(
            startUtcMs: sleep.startUtcMs + _slotMs,
            endUtcMs: sleep.startUtcMs + _slotMs,
            type: ActionType.melatonin,
            contextEnv: sleep.contextEnv,
            guidanceCode: melatoninGuidance,
            priority: 2,
            doseMgMin: 0.5,
            doseMgMax: 0.5,
          ),
        ],
        checkpoints: base.checkpoints,
        strategy: base.strategy,
        solvedDeltaPhiRad: base.solvedDeltaPhiRad,
        clinicalWarnings: base.clinicalWarnings,
      );
      expect(
        () => validatePlanResult(bad, input),
        throwsA(isA<PlanInvariantError>().having((e) => e.message, 'message', contains('SLEEP'))),
      );
    });

    test('validator rejects non-soporific melatonin on a westward/delay plan', () {
      final input = _lhrJfk();
      final base = solver.solve(input);
      final existing = base.blocks.where((b) => b.type == ActionType.melatonin).toList();
      final first = existing.isNotEmpty
          ? existing.first
          : ActionBlock(
              startUtcMs: base.blocks.first.startUtcMs,
              endUtcMs: base.blocks.first.startUtcMs,
              type: ActionType.melatonin,
              contextEnv: base.blocks.first.contextEnv,
              guidanceCode: melatoninGuidance,
              priority: 2,
              doseMgMin: 0.5,
              doseMgMax: 0.5,
            );
      final mutated = ActionBlock(
        startUtcMs: first.startUtcMs,
        endUtcMs: first.endUtcMs,
        type: ActionType.melatonin,
        contextEnv: first.contextEnv,
        guidanceCode: melatoninGuidance,
        priority: 2,
        doseMgMin: 0.5,
        doseMgMax: 0.5,
        melatoninMode: MelatoninMode.chronobiotic,
      );
      final blocks = [
        for (final b in base.blocks)
          if (b.startUtcMs == first.startUtcMs && b.type == ActionType.melatonin) mutated else b,
        if (existing.isEmpty) mutated,
      ];
      final bad = PlanResult(
        blocks: blocks,
        checkpoints: base.checkpoints,
        strategy: Strategy.shiftDelay,
        solvedDeltaPhiRad: base.solvedDeltaPhiRad,
        clinicalWarnings: base.clinicalWarnings,
      );
      expect(
        () => validatePlanResult(bad, input),
        throwsA(
          isA<PlanInvariantError>().having((e) => e.message, 'message', contains('soporific-only')),
        ),
      );
    });
  });

  group('Module 2/4 caffeine PK and cutoff remediation', () {
    test('solver checkpoints carry modeled plasma caffeine matching emitted doses', () {
      final input = _blrSfo(
        profile: const ProfileSnapshot(
          sleepStartMin: 1380,
          sleepEndMin: 180,
          chronotype: Chronotype.extremeMorning,
          ageYears: 35,
          sex: Sex.female,
          useMelatonin: true,
          usePreTravel: false,
        ),
      );
      final plan = solver.solve(input);
      final caffeineBlocks = plan.blocks.where((b) => b.type == ActionType.caffeineOk).toList();
      expect(caffeineBlocks, isNotEmpty);
      expect(plan.checkpoints.any((cp) => cp.state.caffeineMgL > 0), isTrue);
      final primaries = plan.blocks.where((b) => b.priority == 1).toList()
        ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
      final originMs = primaries.first.startUtcMs;
      final doses = [
        for (final block in caffeineBlocks)
          CaffeineDose(
            atH: (block.startUtcMs - originMs) / _hourMs,
            mg: block.doseMgMax ?? block.doseMgMin ?? 0,
          ),
      ];
      final cp = plan.checkpoints.firstWhere((c) => c.state.caffeineMgL > 0);
      final expected = SleepCaffeine.concentrationAt(
        doses: doses,
        atH: (cp.timestampUtcMs - originMs) / _hourMs,
        metabolism: CaffeineMetabolism.normal,
        bodyWeightKg: 70,
      );
      expect(cp.state.caffeineMgL, closeTo(expected, 1e-6));
    });

    test('fast-metabolism pregnancy profile enforces the 12 h cutoff floor', () {
      final input = _lhrJfk(
        profile: const ProfileSnapshot(
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: Chronotype.intermediate,
          ageYears: 35,
          sex: Sex.female,
          caffeineMetabolism: CaffeineMetabolism.fast,
          clinicalScreen: ClinicalScreen(pregnantOrNursing: true),
        ),
      );
      final plan = solver.solve(input);
      final cores = <int>[];
      for (final block in plan.blocks.where((b) => b.priority == 1 && b.type == ActionType.sleep)) {
        if (block.endUtcMs - block.startUtcMs >= 3 * _hourMs) {
          if (cores.isEmpty || block.startUtcMs > cores.last) cores.add(block.startUtcMs);
        }
      }
      final cutoffs =
          plan.blocks
              .where((b) => b.type == ActionType.caffeineCutoff)
              .map((b) => b.startUtcMs)
              .toList()
            ..sort();
      expect(cutoffs, isNotEmpty);
      expect(cores, isNotEmpty);
      final lastCore = cores.last;
      final relevant = cutoffs.where((t) => t < lastCore).toList();
      expect(relevant, isNotEmpty);
      expect((lastCore - relevant.last) / _hourMs, greaterThanOrEqualTo(12.0 - 1e-9));
      const pregnantPhenotype = ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 35,
        sex: Sex.female,
        useMelatonin: true,
        caffeineMetabolism: CaffeineMetabolism.pregnancy,
      );
      final gates = evaluateClinicalGates(pregnantPhenotype);
      expect(gates.effectiveUseMelatonin, isFalse);
      expect(gates.dailyCaffeineCapMg, 200.0);
    });
  });

  group('replanning & validation remediation', () {
    test(
      'frozen prior caffeine overlay conflicting with useCaffeine=false is a typed mismatch',
      () {
        final baseInput = _lhrJfk();
        final base = solver.solve(baseInput);
        final prim = base.blocks.where((b) => b.priority == 1).toList()
          ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
        final start = prim.first.startUtcMs;
        final nowMs = start + 2 * _hourMs;
        final prior = PlanResult(
          blocks: [
            ...base.blocks,
            ActionBlock(
              startUtcMs: start,
              endUtcMs: start + _hourMs,
              type: ActionType.caffeineOk,
              contextEnv: prim.first.contextEnv,
              guidanceCode: caffeineOkGuidance,
              priority: 2,
              doseMgMin: 40,
              doseMgMax: 40,
            ),
          ],
          checkpoints: base.checkpoints,
          strategy: base.strategy,
          solvedDeltaPhiRad: base.solvedDeltaPhiRad,
        );
        final replan = SolverInput(
          profile: const ProfileSnapshot(
            sleepStartMin: 1380,
            sleepEndMin: 420,
            chronotype: Chronotype.intermediate,
            ageYears: 35,
            sex: Sex.female,
            useCaffeine: false,
          ),
          legs: baseInput.legs,
          nowUtcMs: nowMs,
          replanFromNow: true,
          priorPlan: prior,
          airportLocations: _locs,
        );
        expect(() => solver.solve(replan), throwsA(isA<PriorPlanMismatchError>()));
        expect(
          () => const CircadianBeamSolver().solve(replan),
          throwsA(isA<PriorPlanMismatchError>()),
        );
      },
    );

    test('malformed work/free MCTQ sleep windows are rejected at the solver boundary', () {
      expect(
        () => SolverInput(
          profile: const ProfileSnapshot(
            sleepStartMin: 1380,
            sleepEndMin: 420,
            workSleepStartMin: 1380,
            workSleepEndMin: 1439,
            freeSleepStartMin: 1380,
            freeSleepEndMin: 420,
            chronotype: Chronotype.intermediate,
            ageYears: 35,
            sex: Sex.female,
          ),
          legs: [_leg('BLR', 'SFO', _dep, _arr, 330, -480)],
          nowUtcMs: _ms(DateTime.utc(2026, 12, 17, 9, 30)),
          replanFromNow: false,
          airportLocations: _locs,
        ),
        throwsArgumentError,
      );
      expect(
        () => SolverInput(
          profile: const ProfileSnapshot(
            sleepStartMin: 1380,
            sleepEndMin: 420,
            workSleepStartMin: 1380,
            workSleepEndMin: 420,
            freeSleepStartMin: 1380,
            freeSleepEndMin: 1439,
            chronotype: Chronotype.intermediate,
            ageYears: 35,
            sex: Sex.female,
          ),
          legs: [_leg('BLR', 'SFO', _dep, _arr, 330, -480)],
          nowUtcMs: _ms(DateTime.utc(2026, 12, 17, 9, 30)),
          replanFromNow: false,
          airportLocations: _locs,
        ),
        throwsArgumentError,
      );
    });

    test('invalid weights and leg timezone offsets are rejected at the solver boundary', () {
      expect(
        () => SolverInput(
          profile: _lhrJfk().profile,
          legs: _lhrJfk().legs,
          nowUtcMs: _lhrJfk().nowUtcMs,
          replanFromNow: false,
          airportLocations: _locs,
          weights: const SolverWeights(phase: 0),
        ),
        throwsArgumentError,
      );
      expect(
        () => SolverInput(
          profile: _lhrJfk().profile,
          legs: [
            _leg(
              'LHR',
              'JFK',
              DateTime.utc(2026, 12, 20, 8),
              DateTime.utc(2026, 12, 20, 16),
              999,
              -300,
            ),
          ],
          nowUtcMs: _lhrJfk().nowUtcMs,
          replanFromNow: false,
          airportLocations: _locs,
        ),
        throwsArgumentError,
      );
      expect(
        () => SolverInput(
          profile: _lhrJfk().profile,
          legs: [
            _leg(
              'LHR',
              'JFK',
              DateTime.utc(2026, 12, 20, 8),
              DateTime.utc(2026, 12, 20, 16),
              0,
              999,
            ),
          ],
          nowUtcMs: _lhrJfk().nowUtcMs,
          replanFromNow: false,
          airportLocations: _locs,
        ),
        throwsArgumentError,
      );
    });

    test('frozen prior caffeine state is replayed across replan prefix checkpoints', () {
      final baseInput = _blrSfo(
        profile: const ProfileSnapshot(
          sleepStartMin: 1380,
          sleepEndMin: 180,
          chronotype: Chronotype.extremeMorning,
          ageYears: 35,
          sex: Sex.female,
          useMelatonin: true,
          usePreTravel: false,
        ),
      );
      final base = solver.solve(baseInput);
      final caffeinated = base.checkpoints.firstWhere((cp) => cp.state.caffeineMgL > 0);
      final nowMs = caffeinated.timestampUtcMs + _hourMs;
      final replan = SolverInput(
        profile: baseInput.profile,
        legs: baseInput.legs,
        nowUtcMs: nowMs,
        replanFromNow: true,
        priorPlan: PlanResult(
          blocks: base.blocks,
          checkpoints: base.checkpoints,
          strategy: base.strategy,
          solvedDeltaPhiRad: base.solvedDeltaPhiRad,
        ),
        airportLocations: _locs,
      );
      final next = solver.solve(replan);
      final priorCp = base.checkpoints.firstWhere(
        (cp) => cp.timestampUtcMs == caffeinated.timestampUtcMs,
      );
      final nextCp = next.checkpoints.firstWhere(
        (cp) => cp.timestampUtcMs == caffeinated.timestampUtcMs,
      );
      expect(nextCp.state.caffeineMgL, closeTo(priorCp.state.caffeineMgL, 1e-6));
      expect(nextCp.state.s, closeTo(priorCp.state.s, 1e-6));
      expect(priorCp.state.melatoninH2, greaterThan(0));
      expect(nextCp.state.melatoninH1, closeTo(priorCp.state.melatoninH1, 1e-6));
      expect(nextCp.state.melatoninH2, closeTo(priorCp.state.melatoninH2, 1e-6));
      expect(nextCp.state.melatoninH3, closeTo(priorCp.state.melatoninH3, 1e-6));
    });

    test('frozen bipolar/retinal and melatonin-direction conflicts map to typed mismatch', () {
      final baseInput = _blrSfo();
      final base = solver.solve(baseInput);
      final prim = base.blocks.where((b) => b.priority == 1).toList()
        ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
      final start = prim.first.startUtcMs;
      final nowMs = start + 2 * _hourMs;

      PlanResult withFirstSeek(int? luxMax) => PlanResult(
        blocks: [
          ActionBlock(
            startUtcMs: prim.first.startUtcMs,
            endUtcMs: prim.first.endUtcMs,
            type: ActionType.seekLight,
            contextEnv: prim.first.contextEnv,
            guidanceCode: 'seek_light',
            targetLuxMin: 250,
            targetLuxMax: luxMax,
          ),
          ...base.blocks.where((b) => b != prim.first),
        ],
        checkpoints: base.checkpoints,
        strategy: base.strategy,
        solvedDeltaPhiRad: base.solvedDeltaPhiRad,
      );
      SolverInput replan(ProfileSnapshot profile, PlanResult prior) => SolverInput(
        profile: profile,
        legs: baseInput.legs,
        nowUtcMs: nowMs,
        replanFromNow: true,
        priorPlan: prior,
        airportLocations: _locs,
      );
      const bipolar = ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 35,
        sex: Sex.female,
        clinicalScreen: ClinicalScreen(bipolarHistory: true),
      );
      expect(
        () => solver.solve(replan(bipolar, withFirstSeek(500))),
        throwsA(isA<PriorPlanMismatchError>()),
      );
      expect(
        () => const CircadianBeamSolver().solve(replan(bipolar, withFirstSeek(500))),
        throwsA(isA<PriorPlanMismatchError>()),
      );
      const retinal = ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 35,
        sex: Sex.female,
        clinicalScreen: ClinicalScreen(retinalDisease: true),
      );
      expect(
        () => solver.solve(replan(retinal, withFirstSeek(1000))),
        throwsA(isA<PriorPlanMismatchError>()),
      );
      expect(
        () => const CircadianBeamSolver().solve(replan(retinal, withFirstSeek(1000))),
        throwsA(isA<PriorPlanMismatchError>()),
      );

      // Westward prior soporific melatonin replayed into eastward trip -> typed mismatch.
      final westInput = _lhrJfk();
      final west = solver.solve(westInput);
      final mel = west.blocks.where((b) => b.type == ActionType.melatonin).toList();
      expect(mel, isNotEmpty);
      final melMs = mel.first.startUtcMs;
      final westNow = melMs + _hourMs;
      final priorWest = PlanResult(
        blocks: west.blocks,
        checkpoints: west.checkpoints,
        strategy: west.strategy,
        solvedDeltaPhiRad: west.solvedDeltaPhiRad,
      );
      final eastReplan = SolverInput(
        profile: const ProfileSnapshot(
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: Chronotype.intermediate,
          ageYears: 35,
          sex: Sex.female,
          useMelatonin: true,
        ),
        legs: [
          _leg(
            'JFK',
            'LHR',
            DateTime.utc(2026, 12, 20, 8),
            DateTime.utc(2026, 12, 20, 20),
            -300,
            0,
          ),
        ],
        nowUtcMs: westNow,
        replanFromNow: true,
        priorPlan: priorWest,
        airportLocations: _locs,
      );
      expect(() => solver.solve(eastReplan), throwsA(isA<PriorPlanMismatchError>()));
    });

    test('fresh solves across chronotype/sleep-window/sex/pre-travel matrix all validate', () {
      final result = _runFreshSolveMatrix();
      expect(result.failures, isEmpty, reason: result.failures.take(5).join('\n'));
      expect(result.chronobioticCount, greaterThan(0));
    });

    test('bipolar fresh solves validate across chronotypes/sleep windows/routes', () {
      final failures = _runClinicalFreshMatrix(bipolar: true, blind: false);
      expect(failures, isEmpty, reason: failures.take(5).join('\n'));
    });

    test('bipolar fresh solves without melatonin validate across chronotypes/routes', () {
      final failures = <String>[];
      for (final chrono in Chronotype.values) {
        for (final route in const [0, 1]) {
          _checkBipolarNoMelatoninCell(chrono, route, failures);
        }
      }
      expect(failures, isEmpty, reason: failures.take(5).join('\n'));
    });

    test('blind (lightPerception=false) fresh solves validate across both solvers', () {
      final failures = _runClinicalFreshMatrix(bipolar: false, blind: true);
      expect(failures, isEmpty, reason: failures.take(5).join('\n'));
    });

    test('frozen legacy null-mode melatonin maps to typed mismatch in both solvers', () {
      final baseInput = _blrSfo();
      final base = solver.solve(baseInput);
      final prim = base.blocks.where((b) => b.priority == 1).toList()
        ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
      final start = prim.first.startUtcMs;
      final prior = PlanResult(
        blocks: [
          ...base.blocks,
          ActionBlock(
            startUtcMs: start,
            endUtcMs: start,
            type: ActionType.melatonin,
            contextEnv: prim.first.contextEnv,
            guidanceCode: melatoninGuidance,
            priority: 2,
            doseMgMin: 0.5,
            doseMgMax: 0.5,
          ),
        ],
        checkpoints: base.checkpoints,
        strategy: base.strategy,
        solvedDeltaPhiRad: base.solvedDeltaPhiRad,
      );
      final replan = SolverInput(
        profile: baseInput.profile,
        legs: baseInput.legs,
        nowUtcMs: start + 2 * _hourMs,
        replanFromNow: true,
        priorPlan: prior,
        airportLocations: _locs,
      );
      expect(() => solver.solve(replan), throwsA(isA<PriorPlanMismatchError>()));
      expect(
        () => const CircadianBeamSolver().solve(replan),
        throwsA(isA<PriorPlanMismatchError>()),
      );
    });

    test('clipped prior interval overlay spanning contexts is a typed mismatch', () {
      final baseInput = _blrSfo();
      final base = solver.solve(baseInput);
      final prim = base.blocks.where((b) => b.priority == 1).toList()
        ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
      final start = prim.first.startUtcMs;
      final prior = PlanResult(
        blocks: [
          ...base.blocks,
          ActionBlock(
            startUtcMs: start - 4 * _slotMs,
            endUtcMs: start + 12 * _hourMs,
            type: ActionType.caffeineOk,
            contextEnv: prim.first.contextEnv,
            guidanceCode: caffeineOkGuidance,
            priority: 2,
            doseMgMin: 40,
            doseMgMax: 40,
          ),
        ],
        checkpoints: base.checkpoints,
        strategy: base.strategy,
        solvedDeltaPhiRad: base.solvedDeltaPhiRad,
      );
      final replan = SolverInput(
        profile: baseInput.profile,
        legs: baseInput.legs,
        nowUtcMs: start + 12 * _hourMs,
        replanFromNow: true,
        priorPlan: prior,
        airportLocations: _locs,
      );
      expect(() => solver.solve(replan), throwsA(isA<PriorPlanMismatchError>()));
      expect(
        () => const CircadianBeamSolver().solve(replan),
        throwsA(isA<PriorPlanMismatchError>()),
      );
    });

    test(
      'frozen over-cap caffeine prefix with pregnancy/caffeine-sensitivity is typed mismatch',
      () {
        const baseProfile = ProfileSnapshot(
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: Chronotype.intermediate,
          ageYears: 35,
          sex: Sex.female,
          usePreTravel: false,
        );
        final baseInput = _lhrJfk(profile: baseProfile);
        final base = solver.solve(baseInput);
        final prim = base.blocks.where((b) => b.priority == 1).toList()
          ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
        final start = prim.first.startUtcMs;
        final prior = PlanResult(
          blocks: [
            ...base.blocks,
            ActionBlock(
              startUtcMs: start,
              endUtcMs: start + 12 * _hourMs,
              type: ActionType.caffeineOk,
              contextEnv: prim.first.contextEnv,
              guidanceCode: caffeineOkGuidance,
              priority: 2,
              doseMgMin: 42,
              doseMgMax: 42,
            ),
          ],
          checkpoints: base.checkpoints,
          strategy: base.strategy,
          solvedDeltaPhiRad: base.solvedDeltaPhiRad,
        );
        const restrictedProfile = ProfileSnapshot(
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: Chronotype.intermediate,
          ageYears: 35,
          sex: Sex.female,
          usePreTravel: false,
          clinicalScreen: ClinicalScreen(pregnantOrNursing: true, caffeineSensitive: true),
        );
        final replan = SolverInput(
          profile: restrictedProfile,
          legs: baseInput.legs,
          nowUtcMs: start + 12 * _hourMs,
          replanFromNow: true,
          priorPlan: prior,
          airportLocations: _locs,
        );
        expect(() => solver.solve(replan), throwsA(isA<PriorPlanMismatchError>()));
        expect(
          () => const CircadianBeamSolver().solve(replan),
          throwsA(isA<PriorPlanMismatchError>()),
        );
      },
    );

    test('age >= 60 non-bipolar plan extends its seek-light runs and validates', () {
      final input = _blrSfo(
        profile: const ProfileSnapshot(
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: Chronotype.intermediate,
          ageYears: 65,
          sex: Sex.female,
          useMelatonin: true,
        ),
      );
      final plan = solver.solve(input);
      expect(plan.blocks.where((b) => b.type == ActionType.seekLight), isNotEmpty);
      validatePlanResult(plan, input);
    });

    test('age >= 60 with bipolar history still produces a validated safe plan', () {
      final plan = solver.solve(
        _blrSfo(
          profile: const ProfileSnapshot(
            sleepStartMin: 1380,
            sleepEndMin: 420,
            chronotype: Chronotype.intermediate,
            ageYears: 65,
            sex: Sex.female,
            useMelatonin: true,
            clinicalScreen: ClinicalScreen(bipolarHistory: true),
          ),
        ),
      );
      expect(plan.blocks, isNotEmpty);
      validatePlanResult(
        plan,
        _blrSfo(
          profile: const ProfileSnapshot(
            sleepStartMin: 1380,
            sleepEndMin: 420,
            chronotype: Chronotype.intermediate,
            ageYears: 65,
            sex: Sex.female,
            useMelatonin: true,
            clinicalScreen: ClinicalScreen(bipolarHistory: true),
          ),
        ),
      );
    });

    test('frozen prior nap/seek/context conflicts route to typed mismatch in both solvers', () {
      final baseInput = _lhrJfk();
      final base = solver.solve(baseInput);
      final prim = base.blocks.where((b) => b.priority == 1).toList()
        ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
      final start = prim.first.startUtcMs;
      final nowMs = start + 2 * _hourMs;
      final first = prim.first;

      PlanResult mutateFirst(ActionType type) => PlanResult(
        blocks: [
          ActionBlock(
            startUtcMs: first.startUtcMs,
            endUtcMs: first.endUtcMs,
            type: type,
            contextEnv: first.contextEnv,
            guidanceCode: first.guidanceCode,
            targetLuxMin: first.targetLuxMin,
            targetLuxMax: first.targetLuxMax,
          ),
          ...base.blocks.where((b) => b != first),
        ],
        checkpoints: base.checkpoints,
        strategy: base.strategy,
        solvedDeltaPhiRad: base.solvedDeltaPhiRad,
      );

      SolverInput replan(ProfileSnapshot profile, PlanResult prior) => SolverInput(
        profile: profile,
        legs: baseInput.legs,
        nowUtcMs: nowMs,
        replanFromNow: true,
        priorPlan: prior,
        airportLocations: _locs,
      );

      const noNaps = ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 35,
        sex: Sex.female,
        useNaps: false,
      );
      expect(
        () => solver.solve(replan(noNaps, mutateFirst(ActionType.nap))),
        throwsA(isA<PriorPlanMismatchError>()),
      );
      expect(
        () => const CircadianBeamSolver().solve(replan(noNaps, mutateFirst(ActionType.nap))),
        throwsA(isA<PriorPlanMismatchError>()),
      );

      const noLight = ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 35,
        sex: Sex.female,
        clinicalScreen: ClinicalScreen(lightPerception: false),
      );
      expect(
        () => solver.solve(replan(noLight, mutateFirst(ActionType.seekLight))),
        throwsA(isA<PriorPlanMismatchError>()),
      );
      expect(
        () => const CircadianBeamSolver().solve(replan(noLight, mutateFirst(ActionType.seekLight))),
        throwsA(isA<PriorPlanMismatchError>()),
      );

      // Wrong-context point overlay in the prefix is a typed mismatch.
      final wrongCtx = PlanResult(
        blocks: [
          ...base.blocks,
          ActionBlock(
            startUtcMs: start,
            endUtcMs: start,
            type: ActionType.melatonin,
            contextEnv: prim.first.contextEnv == ContextEnv.groundDay
                ? ContextEnv.groundNight
                : ContextEnv.groundDay,
            guidanceCode: melatoninGuidance,
            priority: 2,
            doseMgMin: 0.5,
            doseMgMax: 0.5,
          ),
        ],
        checkpoints: base.checkpoints,
        strategy: base.strategy,
        solvedDeltaPhiRad: base.solvedDeltaPhiRad,
      );
      expect(
        () => solver.solve(replan(baseInput.profile, wrongCtx)),
        throwsA(isA<PriorPlanMismatchError>()),
      );
      expect(
        () => const CircadianBeamSolver().solve(replan(baseInput.profile, wrongCtx)),
        throwsA(isA<PriorPlanMismatchError>()),
      );

      // Interval overlay with wrong original context and unchanged start also mismatches.
      final wrongInterval = PlanResult(
        blocks: [
          ...base.blocks,
          ActionBlock(
            startUtcMs: start,
            endUtcMs: start + _hourMs,
            type: ActionType.caffeineOk,
            contextEnv: prim.first.contextEnv == ContextEnv.groundDay
                ? ContextEnv.groundNight
                : ContextEnv.groundDay,
            guidanceCode: caffeineOkGuidance,
            priority: 2,
            doseMgMin: 40,
            doseMgMax: 40,
          ),
        ],
        checkpoints: base.checkpoints,
        strategy: base.strategy,
        solvedDeltaPhiRad: base.solvedDeltaPhiRad,
      );
      expect(
        () => solver.solve(replan(baseInput.profile, wrongInterval)),
        throwsA(isA<PriorPlanMismatchError>()),
      );
    });

    test('estimateTauC uses the MEQ prior when supplied', () {
      const withMeq = ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 35,
        sex: Sex.female,
        meqScore: 80,
      );
      final tau = estimateTauC(withMeq);
      expect(tau, closeTo(24.18 - 0.09 + ((50 - 80) / 35.0) * 0.25, 1e-9));
    });
  });

  group('PK zero-step remediation', () {
    test('MelatoninPk.step with dtH=0 is idempotent even with an oral dose', () {
      const state = EngineState(x: 1, xc: 0, n: 0);
      const pk = MelatoninPk();
      final stepped = pk.step(state, dtH: 0, lightDrive: 0, oralDoseMg: 3);
      expect(stepped.melatoninH3, state.melatoninH3);
      expect(stepped.melatoninH1, state.melatoninH1);
      expect(stepped.melatoninH2, state.melatoninH2);
    });
  });
}
