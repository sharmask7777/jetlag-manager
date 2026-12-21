import 'package:circadian_engine_dart_ref/circadian_engine.dart';
import 'package:test/test.dart';

void main() {
  group('Chronotype', () {
    test('intrinsic period spans the spec 24.2 h +/- 0.15 h band', () {
      expect(Chronotype.extremeMorning.tauXh, closeTo(24.05, 1e-9));
      expect(Chronotype.moderateMorning.tauXh, closeTo(24.125, 1e-9));
      expect(Chronotype.intermediate.tauXh, closeTo(24.2, 1e-9));
      expect(Chronotype.moderateEvening.tauXh, closeTo(24.275, 1e-9));
      expect(Chronotype.extremeEvening.tauXh, closeTo(24.35, 1e-9));
    });

    test('db values match the schema CHECK constraints', () {
      expect(Chronotype.values.map((c) => c.dbValue), [
        'EXTREME_MORNING',
        'MODERATE_MORNING',
        'INTERMEDIATE',
        'MODERATE_EVENING',
        'EXTREME_EVENING',
      ]);
    });
  });

  group('CaffeineMetabolism', () {
    test('half-lives follow v1.0 profile (3.5 / 4.5 / 7.0 / 8.0 / 12.0 h)', () {
      expect(CaffeineMetabolism.fast.halfLifeH, 3.5);
      expect(CaffeineMetabolism.normal.halfLifeH, 4.5);
      expect(CaffeineMetabolism.slow.halfLifeH, 7.0);
      expect(CaffeineMetabolism.cyp1a2Inhibited.halfLifeH, 8.0);
      expect(CaffeineMetabolism.pregnancy.halfLifeH, 12.0);
      expect(CaffeineMetabolism.values.map((m) => m.dbValue), [
        'FAST',
        'NORMAL',
        'SLOW',
        'CYP1A2_INHIBITED',
        'PREGNANCY',
      ]);
    });
  });

  test('Sex exposes schema values', () {
    expect(Sex.values.map((s) => s.dbValue), ['FEMALE', 'MALE', 'OTHER_UNSPECIFIED']);
  });

  group('ProfileSnapshot', () {
    test('carries the engine-relevant profile fields', () {
      const profile = ProfileSnapshot(
        sleepStartMin: 23 * 60,
        sleepEndMin: 7 * 60,
        chronotype: Chronotype.moderateEvening,
        ageYears: 34,
        sex: Sex.female,
        caffeineMetabolism: CaffeineMetabolism.slow,
        useMelatonin: true,
      );
      expect(profile.sleepStartMin, 1380);
      expect(profile.sleepEndMin, 420);
      expect(profile.chronotype, Chronotype.moderateEvening);
      expect(profile.ageYears, 34);
      expect(profile.sex, Sex.female);
      expect(profile.caffeineMetabolism, CaffeineMetabolism.slow);
      expect(profile.useMelatonin, isTrue);
      // Defaults: caffeine/pre-travel/naps on (spec user_profiles defaults),
      // 70 kg reference adult for caffeine Vd.
      expect(profile.useCaffeine, isTrue);
      expect(profile.usePreTravel, isTrue);
      expect(profile.useNaps, isTrue);
      expect(profile.bodyWeightKg, 70.0);
    });
  });

  group('FlightLegUtc', () {
    test('keeps UTC instants and resolves duration', () {
      const leg = FlightLegUtc(
        originIata: 'BLR',
        destIata: 'SFO',
        depUtcMs: 1766000000000,
        arrUtcMs: 1766031200000,
        depTzOffsetMin: 330,
        arrTzOffsetMin: -480,
        tzdataVersion: '2026a',
      );
      expect(leg.durationH, closeTo(8.6667, 1e-3));
      expect(leg.originIata, 'BLR');
      expect(leg.destIata, 'SFO');
      expect(leg.depTzOffsetMin, 330);
      expect(leg.arrTzOffsetMin, -480);
      expect(leg.tzdataVersion, '2026a');
    });
  });

  group('ActionType', () {
    test('point-in-time markers are melatonin and caffeine cutoff', () {
      expect(ActionType.melatonin.isPointInTime, isTrue);
      expect(ActionType.caffeineCutoff.isPointInTime, isTrue);
      expect(ActionType.sleep.isPointInTime, isFalse);
      expect(ActionType.neutral.isPointInTime, isFalse);
      expect(ActionType.values.map((a) => a.dbValue), [
        'SEEK_LIGHT',
        'AVOID_LIGHT',
        'SLEEP',
        'NAP',
        'MELATONIN',
        'CAFFEINE_OK',
        'CAFFEINE_CUTOFF',
        'PEAK_FATIGUE',
        'NEUTRAL',
      ]);
    });
  });

  group('ActionBlock', () {
    test('interval block exposes duration and defaults', () {
      const block = ActionBlock(
        startUtcMs: 1000,
        endUtcMs: 1000 + 2 * 3600 * 1000,
        type: ActionType.seekLight,
        contextEnv: ContextEnv.groundDay,
        guidanceCode: 'seek_light_morning',
        targetLuxMin: 5000,
        targetLuxMax: 10000,
      );
      expect(block.durationH, closeTo(2, 1e-9));
      expect(block.isPointInTime, isFalse);
      expect(block.priority, 1);
      expect(block.targetLuxMin, 5000);
      expect(block.targetLuxMax, 10000);
      expect(block.contextEnv.dbValue, 'GROUND_DAY');
    });

    test('melatonin marker carries a dose and no duration', () {
      const block = ActionBlock(
        startUtcMs: 2000,
        endUtcMs: 2000,
        type: ActionType.melatonin,
        contextEnv: ContextEnv.groundNight,
        guidanceCode: 'melatonin_advance',
        priority: 2,
        doseMgMin: 0.5,
        doseMgMax: 3,
      );
      expect(block.isPointInTime, isTrue);
      expect(block.durationH, 0);
      expect(block.priority, 2);
      expect(block.doseMgMin, 0.5);
      expect(block.doseMgMax, 3);
    });
  });

  test('PlanResult and StateCheckpoint compose the solver output', () {
    const state = EngineState(x: -1, xc: 0, n: 0.2, s: 0.6);
    const checkpoint = StateCheckpoint(timestampUtcMs: 5000, state: state, predictedCbtminMs: 9000);
    const result = PlanResult(
      blocks: [],
      checkpoints: [checkpoint],
      strategy: Strategy.shiftAdvance,
    );
    expect(result.blocks, isEmpty);
    expect(result.checkpoints.single.state.s, 0.6);
    expect(result.strategy, Strategy.shiftAdvance);
    expect(Strategy.quickTurnaroundAnchor.dbValue, 'QUICK_TURNAROUND_ANCHOR');
    expect(Strategy.shiftDelay.dbValue, 'SHIFT_DELAY');
    expect(ContextEnv.takeoffLanding.dbValue, 'TAKEOFF_LANDING');
  });

  group('EngineState', () {
    test('polar radius and phase follow the spec convention', () {
      const state = EngineState(x: -1, xc: 0, n: 0);
      expect(state.r, closeTo(1, 1e-12));
      expect(state.phaseRad, closeTo(3.141592653589793, 1e-12));

      const beforeCbtMin = EngineState(x: 0, xc: 1, n: 0);
      expect(beforeCbtMin.phaseRad, closeTo(1.5707963267948966, 1e-12));
    });

    test('copyWith replaces only the requested fields', () {
      const state = EngineState(
        x: 0.1,
        xc: 0.2,
        n: 0.3,
        s: 0.4,
        caffeineMgL: 0.5,
        melatoninH1: 0.6,
        melatoninH2: 0.7,
        melatoninH3: 0.8,
      );
      final next = state.copyWith(x: 0.9, s: 0.95);
      expect(next.x, 0.9);
      expect(next.xc, 0.2);
      expect(next.n, 0.3);
      expect(next.s, 0.95);
      expect(next.caffeineMgL, 0.5);
      expect(next.melatoninH1, 0.6);
      expect(next.melatoninH2, 0.7);
      expect(next.melatoninH3, 0.8);
    });
  });
}
