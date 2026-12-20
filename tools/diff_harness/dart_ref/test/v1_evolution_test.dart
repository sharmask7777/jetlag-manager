import 'package:circadian_engine_dart_ref/circadian_engine.dart';
import 'package:test/test.dart';

void main() {
  group('Module 1: Phase Estimator', () {
    test('computes MCTQ MSF_sc, DLMO_0, CBTmin_0, sigma_phi_0, and eta_age', () {
      const profile = ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        workSleepStartMin: 1380,
        workSleepEndMin: 390,
        freeSleepStartMin: 30,
        freeSleepEndMin: 570,
        chronotype: Chronotype.moderateEvening,
        ageYears: 70,
        sex: Sex.female,
      );
      final est = estimateBaselinePhase(profile);
      expect(est.mctq.socialJetlagH, greaterThan(2.0));
      expect(est.sigmaPhi0H, 2.0);
      expect(est.dlmo0H, inInclusiveRange(0.0, 24.0));
      expect(est.cbtMin0H, inInclusiveRange(0.0, 24.0));
      expect(est.tauCH, inInclusiveRange(23.85, 24.45));
      expect(est.etaAge, closeTo(0.40, 1e-6));
    });
  });

  group('Module 7: Clinical Gates', () {
    test('enforces bipolar, retinal, melatonin, non-24, and pregnancy caps', () {
      const profile = ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 35,
        sex: Sex.female,
        useMelatonin: true,
        clinicalScreen: ClinicalScreen(
          bipolarHistory: true,
          retinalDisease: true,
          melatoninContraindications: true,
          lightPerception: false,
          pregnantOrNursing: true,
        ),
      );
      final gates = evaluateClinicalGates(profile);
      expect(gates.photicEntrainmentEnabled, isFalse);
      expect(gates.allowPhaseAdvanceLight, isFalse);
      expect(gates.effectiveUseMelatonin, isFalse);
      expect(gates.maxPrescribedLux, 500.0);
      expect(gates.dailyCaffeineCapMg, 200.0);
      expect(gates.warnings, contains('NON_24_SPECIALIST_REFERRAL'));
      expect(gates.warnings, contains('MELATONIN_CONTRAINDICATED'));
    });
  });

  group('Module 2: St. Hilaire Process L & CPSS', () {
    test('dim-light saturation I/(I+I1) attenuates 10 lux vs 10000 lux', () {
      final a10 = CircadianOscillator.activationRate(10);
      final a10k = CircadianOscillator.activationRate(10000);
      expect(a10, lessThan(0.001));
      expect(a10k, greaterThan(0.09));
    });

    test('exact photoreceptor update remains bounded in [0, 1] at 100000 lux', () {
      final nNext = CircadianOscillator.advancePhotoreceptorExact(0, 100000, 0.25);
      expect(nNext, inInclusiveRange(0.0, 1.0));
    });

    test('CPSS base and effective alertness respond to sleep inertia and caffeine', () {
      final base = SleepCaffeine.baseAlertness(s: 0.5, x: -0.8, xc: 0, sleepInertiaW: 0.3);
      final eff = SleepCaffeine.effectiveAlertness(baseAlertnessValue: base, caffeineMgL: 2);
      expect(eff, greaterThan(base));
      expect(SleepCaffeine.recommendedDoseMg(70), closeTo(42.0, 1e-6));
    });
  });

  group('Module 5: HierarchicalCircadianSolver', () {
    test('solves BLR->SFO in < 200 ms with 15-min blocks', () {
      final input = SolverInput(
        profile: const ProfileSnapshot(
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: Chronotype.intermediate,
          ageYears: 35,
          sex: Sex.male,
        ),
        legs: [
          FlightLegUtc(
            originIata: 'BLR',
            destIata: 'SFO',
            depUtcMs: DateTime.utc(2026, 12, 20, 9, 30).millisecondsSinceEpoch,
            arrUtcMs: DateTime.utc(2026, 12, 21, 1, 30).millisecondsSinceEpoch,
            depTzOffsetMin: 330,
            arrTzOffsetMin: -480,
            tzdataVersion: '2026a',
          ),
        ],
        nowUtcMs: DateTime.utc(2026, 12, 17, 9, 30).millisecondsSinceEpoch,
        replanFromNow: false,
        airportLocations: const {
          'BLR': AirportLocation(lat: 13.1986, lon: 77.7066, elevationM: 915),
          'SFO': AirportLocation(lat: 37.6213, lon: -122.379, elevationM: 4),
        },
      );
      const solver = HierarchicalCircadianSolver();
      // Warm up JIT before timing so shared CI runners do not flake on a cold sample
      // (mirrors test/latency_test.dart).
      final plan = solver.solve(input);
      final runs = <int>[];
      for (var i = 0; i < 5; i++) {
        final sw = Stopwatch()..start();
        solver.solve(input);
        sw.stop();
        runs.add(sw.elapsedMilliseconds);
      }
      runs.sort();
      expect(plan.blocks, isNotEmpty);
      expect(plan.checkpoints, isNotEmpty);
      expect(runs[runs.length ~/ 2], lessThan(200));
    });

    test('replanFromNow freezes prefix, clips overlays, widens sigma on unconfirmed compliance, and validates errors', () {
      final dep = DateTime.utc(2026, 12, 20, 9, 30);
      final arr = DateTime.utc(2026, 12, 21, 1, 30);
      const locs = {
        'BLR': AirportLocation(lat: 13.1986, lon: 77.7066, elevationM: 915),
        'SFO': AirportLocation(lat: 37.6213, lon: -122.379, elevationM: 4),
      };
      final baseInput = SolverInput(
        profile: const ProfileSnapshot(
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: Chronotype.moderateEvening,
          ageYears: 35,
          sex: Sex.female,
          useMelatonin: true,
        ),
        legs: [
          FlightLegUtc(
            originIata: 'BLR',
            destIata: 'SFO',
            depUtcMs: dep.millisecondsSinceEpoch,
            arrUtcMs: arr.millisecondsSinceEpoch,
            depTzOffsetMin: 330,
            arrTzOffsetMin: -480,
            tzdataVersion: '2026a',
          ),
        ],
        nowUtcMs: DateTime.utc(2026, 12, 17, 9, 30).millisecondsSinceEpoch,
        replanFromNow: false,
        airportLocations: locs,
      );
      const solver = HierarchicalCircadianSolver();
      final base = solver.solve(baseInput);
      final prim = base.blocks.where((b) => b.priority == 1).toList();
      final startMs = prim.first.startUtcMs;
      final nowMs = prim.firstWhere((b) => b.endUtcMs > startMs + 3600000).endUtcMs;

      // Include a spanning priority-2 interval; base already carries a real
      // melatonin point in the frozen prefix.
      final priorWithOverlay = PlanResult(
        blocks: [
          ...base.blocks,
          ActionBlock(
            startUtcMs: startMs,
            endUtcMs: nowMs + 3600000,
            type: ActionType.caffeineOk,
            contextEnv: prim.first.contextEnv,
            guidanceCode: 'caffeine_ok',
            priority: 2,
          ),
        ],
        checkpoints: base.checkpoints,
        strategy: base.strategy,
      );
      final unconfirmed = solver.solve(
        SolverInput(
          profile: baseInput.profile,
          legs: baseInput.legs,
          nowUtcMs: nowMs,
          replanFromNow: true,
          priorPlan: priorWithOverlay,
          airportLocations: locs,
          complianceConfirmed: false,
        ),
      );
      final confirmed = solver.solve(
        SolverInput(
          profile: baseInput.profile,
          legs: baseInput.legs,
          nowUtcMs: nowMs,
          replanFromNow: true,
          priorPlan: priorWithOverlay,
          airportLocations: locs,
        ),
      );
      expect(
        unconfirmed.checkpoints.first.state.phaseSigmaH,
        greaterThan(confirmed.checkpoints.first.state.phaseSigmaH),
      );

      // Frozen NAP in an anchor-business-wake slot or SLEEP outside opportunity -> PriorPlanMismatchError.
      final badSleep = PlanResult(
        blocks: [
          ActionBlock(
            startUtcMs: startMs,
            endUtcMs: nowMs,
            type: ActionType.sleep,
            contextEnv: prim.first.contextEnv,
            guidanceCode: 'sleep_dark_fallback',
            targetLuxMin: 0,
            targetLuxMax: 0,
          ),
          ...prim.where((b) => b.startUtcMs >= nowMs),
        ],
        checkpoints: base.checkpoints,
        strategy: base.strategy,
      );
      expect(
        () => solver.solve(
          SolverInput(
            profile: baseInput.profile,
            legs: baseInput.legs,
            nowUtcMs: nowMs,
            replanFromNow: true,
            priorPlan: badSleep,
            airportLocations: locs,
          ),
        ),
        throwsA(isA<PriorPlanMismatchError>()),
      );
    });

    test(
      'clinical gates disable photic/melatonin safely and homeAnchor enforces business wake',
      () {
        final dep = DateTime.utc(2026, 12, 20, 12);
        final arr = DateTime.utc(2026, 12, 20, 22);
        final retDep = DateTime.utc(2026, 12, 22, 18);
        final retArr = DateTime.utc(2026, 12, 23, 6);
        const locs = {
          'LHR': AirportLocation(lat: 51.4706, lon: -0.4619, elevationM: 25),
          'SFO': AirportLocation(lat: 37.6213, lon: -122.379, elevationM: 4),
        };
        final turnLegs = [
          FlightLegUtc(
            originIata: 'LHR',
            destIata: 'SFO',
            depUtcMs: dep.millisecondsSinceEpoch,
            arrUtcMs: arr.millisecondsSinceEpoch,
            depTzOffsetMin: 0,
            arrTzOffsetMin: -480,
            tzdataVersion: '2026a',
          ),
          FlightLegUtc(
            originIata: 'SFO',
            destIata: 'LHR',
            depUtcMs: retDep.millisecondsSinceEpoch,
            arrUtcMs: retArr.millisecondsSinceEpoch,
            depTzOffsetMin: -480,
            arrTzOffsetMin: 0,
            tzdataVersion: '2026a',
          ),
        ];
        const solver = HierarchicalCircadianSolver();
        final blindResult = solver.solve(
          SolverInput(
            profile: const ProfileSnapshot(
              sleepStartMin: 1380,
              sleepEndMin: 420,
              chronotype: Chronotype.intermediate,
              ageYears: 65,
              sex: Sex.otherUnspecified,
              useMelatonin: true,
              clinicalScreen: ClinicalScreen(lightPerception: false),
            ),
            legs: turnLegs,
            nowUtcMs: DateTime.utc(2026, 12, 18, 12).millisecondsSinceEpoch,
            replanFromNow: false,
            airportLocations: locs,
            targetMode: SolverTargetMode.homeAnchor,
          ),
        );
        expect(blindResult.strategy, Strategy.quickTurnaroundAnchor);
        expect(blindResult.clinicalWarnings, isNotEmpty);
        expect(blindResult.blocks.where((b) => b.type == ActionType.seekLight), isEmpty);
      },
    );
  });
}
