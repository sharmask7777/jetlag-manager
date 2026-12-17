import 'package:circadian_engine/circadian_engine.dart';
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

void main() {
  const solver = HierarchicalCircadianSolver();

  group('Module 1 phase estimator remediation', () {
    test('DLMO is continuous across midnight and 02:00 (no 4.8 h jump)', () {
      ProfileSnapshot atWakeEnd(int endMin) => ProfileSnapshot(
        sleepStartMin: (endMin - 8 * 60) % 1440,
        sleepEndMin: endMin,
        chronotype: Chronotype.intermediate,
        ageYears: 35,
        sex: Sex.female,
      );
      final before = estimateBaselinePhase(atWakeEnd(119)).dlmo0H;
      final after = estimateBaselinePhase(atWakeEnd(120)).dlmo0H;
      var diff = (after - before) % 24.0;
      if (diff > 12) diff -= 24;
      if (diff < -12) diff += 24;
      expect(diff.abs(), lessThan(0.05));

      final late = estimateBaselinePhase(atWakeEnd(121)).dlmo0H;
      var diff2 = (late - after) % 24.0;
      if (diff2 > 12) diff2 -= 24;
      if (diff2 < -12) diff2 += 24;
      expect(diff2.abs(), lessThan(0.05));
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

    test(
      'solver-emitted NAP blocks carry a matching NapTier and never exceed their tier duration',
      () {
        final plan = solver.solve(_blrSfo());
        final naps = plan.blocks.where((b) => b.type == ActionType.nap).toList();
        for (final nap in naps) {
          final durMin = (nap.endUtcMs - nap.startUtcMs) ~/ 60000;
          expect(nap.napTier, isNotNull);
          if (durMin <= 20) {
            expect(nap.napTier, NapTier.power15Min);
            expect(durMin, 15);
          } else {
            expect(nap.napTier, NapTier.recovery75Min);
            expect(durMin, inInclusiveRange(60, 90));
          }
        }
      },
    );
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
    test('solver checkpoints carry modeled plasma caffeine when CAFFEINE_OK is emitted', () {
      final input = _blrSfo(
        profile: const ProfileSnapshot(
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: Chronotype.extremeMorning,
          ageYears: 35,
          sex: Sex.female,
          useMelatonin: true,
        ),
      );
      final plan = solver.solve(input);
      final hasDose = plan.blocks.any((b) => b.type == ActionType.caffeineOk);
      if (hasDose) {
        expect(plan.checkpoints.any((cp) => cp.state.caffeineMgL > 0), isTrue);
      }
    });

    test('CYP1A2/pregnancy cutoff is at least 12 h before the core sleep', () {
      final input = _lhrJfk(
        profile: const ProfileSnapshot(
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: Chronotype.intermediate,
          ageYears: 35,
          sex: Sex.female,
          caffeineMetabolism: CaffeineMetabolism.cyp1a2Inhibited,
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
      final lastCutoff = relevant.last;
      expect((lastCore - lastCutoff) / _hourMs, greaterThanOrEqualTo(12.0 - 1e-9));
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
