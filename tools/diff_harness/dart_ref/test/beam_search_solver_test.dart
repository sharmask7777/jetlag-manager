import 'package:circadian_engine_dart_ref/circadian_engine.dart';
import 'package:test/test.dart';

const _slotMs = 900000;
const _hourMs = 3600000;

const _permissiveSleepBudget = SleepBudget(
  targetSleepMin: 480,
  maxContinuousSleepSlots: 38,
  maxRolling24hSleepSlots: 40,
);

List<bool> _allAllowed(int length) => List<bool>.filled(length, true);

int _ms(DateTime t) => t.millisecondsSinceEpoch;

final _dep = DateTime.utc(2026, 12, 20, 9, 30);
final _arr = DateTime.utc(2026, 12, 21, 1, 30);

FlightLegUtc _blrSfo({int arrShiftH = 0, int depShiftMin = 0}) => FlightLegUtc(
  originIata: 'BLR',
  destIata: 'SFO',
  depUtcMs: _ms(_dep.add(Duration(minutes: depShiftMin))),
  arrUtcMs: _ms(_arr.add(Duration(hours: arrShiftH, minutes: depShiftMin))),
  depTzOffsetMin: 330,
  arrTzOffsetMin: -480,
  tzdataVersion: '2026a',
);

FlightLegUtc _lhrJfk() => FlightLegUtc(
  originIata: 'LHR',
  destIata: 'JFK',
  depUtcMs: _ms(DateTime.utc(2026, 12, 20, 8)),
  arrUtcMs: _ms(DateTime.utc(2026, 12, 20, 16)),
  depTzOffsetMin: 0,
  arrTzOffsetMin: -300,
  tzdataVersion: '2026a',
);

Map<String, AirportLocation> _locations() => {
  'BLR': const AirportLocation(lat: 13.1986, lon: 77.7066, elevationM: 915),
  'SFO': const AirportLocation(lat: 37.6213, lon: -122.379, elevationM: 4),
  'LHR': const AirportLocation(lat: 51.4706, lon: -0.4619, elevationM: 25),
  'JFK': const AirportLocation(lat: 40.6413, lon: -73.7781, elevationM: 4),
};

ProfileSnapshot _profile({
  bool useMelatonin = true,
  bool useCaffeine = true,
  bool usePreTravel = true,
  bool useNaps = true,
  int sleepStartMin = 1380,
  int sleepEndMin = 420,
  CaffeineMetabolism caffeineMetabolism = CaffeineMetabolism.normal,
}) => ProfileSnapshot(
  sleepStartMin: sleepStartMin,
  sleepEndMin: sleepEndMin,
  chronotype: Chronotype.intermediate,
  ageYears: 35,
  sex: Sex.female,
  caffeineMetabolism: caffeineMetabolism,
  useMelatonin: useMelatonin,
  useCaffeine: useCaffeine,
  usePreTravel: usePreTravel,
  useNaps: useNaps,
);

SolverInput _input({
  ProfileSnapshot? profile,
  List<FlightLegUtc>? legs,
  int? nowUtcMs,
  bool replanFromNow = false,
  PlanResult? priorPlan,
  SolverWeights weights = const SolverWeights(),
  int preTravelDays = 3,
}) => SolverInput(
  profile: profile ?? _profile(),
  legs: legs ?? [_blrSfo()],
  nowUtcMs: nowUtcMs ?? _ms(DateTime.utc(2026, 12, 17, 9, 30)),
  replanFromNow: replanFromNow,
  airportLocations: _locations(),
  priorPlan: priorPlan,
  weights: weights,
  preTravelDays: preTravelDays,
);

T? _firstOrNull<T>(Iterable<T> items) => items.isEmpty ? null : items.first;

/// Fragment invariant (I2): no priority-1 action run shorter than 60 min
/// except NAP (15 or 75 min). Context-uniform block emission splits a run at
/// a context boundary (e.g. the 30-min TAKEOFF_LANDING window) without changing the
/// underlying per-slot action run, so adjacent same-action primary blocks are
/// coalesced before checking the run duration. Applied to every solver e2e
/// fixture below.
void _expectNoShortPrimaryFragments(PlanResult r) {
  final prim = _primary(r);
  if (prim.isEmpty) return;
  void checkRun(ActionType type, int startMs, int endMs) {
    final durMs = endMs - startMs;
    if (type == ActionType.nap) {
      expect(durMs, anyOf(15 * 60000, 75 * 60000), reason: 'NAP duration $durMs');
    } else {
      expect(
        durMs,
        greaterThanOrEqualTo(60 * 60000),
        reason: '$type fragment ${durMs ~/ 60000}min at $startMs',
      );
    }
  }

  var runType = prim.first.type;
  var runStart = prim.first.startUtcMs;
  var runEnd = prim.first.endUtcMs;
  for (var i = 1; i < prim.length; i++) {
    final block = prim[i];
    if (block.type == runType && block.startUtcMs == runEnd) {
      runEnd = block.endUtcMs;
      continue;
    }
    checkRun(runType, runStart, runEnd);
    runType = block.type;
    runStart = block.startUtcMs;
    runEnd = block.endUtcMs;
  }
  checkRun(runType, runStart, runEnd);
}

List<ActionBlock> _coreSleeps(PlanResult r) {
  final merged = <ActionBlock>[];
  final sorted = _ofType(r, ActionType.sleep)..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
  for (final block in sorted) {
    if (merged.isNotEmpty && merged.last.endUtcMs == block.startUtcMs) {
      final prev = merged.removeLast();
      merged.add(
        ActionBlock(
          startUtcMs: prev.startUtcMs,
          endUtcMs: block.endUtcMs,
          type: ActionType.sleep,
          contextEnv: prev.contextEnv,
          guidanceCode: prev.guidanceCode,
          priority: prev.priority,
        ),
      );
    } else {
      merged.add(block);
    }
  }
  return [
    for (final s in merged)
      if (s.endUtcMs - s.startUtcMs >= 3 * _hourMs) s,
  ];
}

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

List<ActionBlock> _primary(PlanResult r) =>
    r.blocks.where((b) => b.priority == 1).toList()
      ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));

List<ActionBlock> _ofType(PlanResult r, ActionType t) =>
    r.blocks.where((b) => b.type == t).toList();

/// Local minute-of-day of [utcMs] under [offsetMin].
int _localMinuteOfDay(int utcMs, int offsetMin) {
  final m = ((utcMs + offsetMin * 60000) ~/ 60000) % 1440;
  return m < 0 ? m + 1440 : m;
}

/// Signed shortest shift (hours) of a clock minute vs the habitual minute.
double _clockShiftH(int actualMinute, int habitualMinute) {
  var d = (actualMinute - habitualMinute) % 1440;
  if (d > 720) d -= 1440;
  if (d < -720) d += 1440;
  return d / 60;
}

void main() {
  late CircadianBeamSolver solver;
  late PlanResult blrSfo;
  late int horizonStart;
  late int horizonEnd;

  setUpAll(() {
    solver = const CircadianBeamSolver();
    blrSfo = solver.solve(_input());
    final prim = _primary(blrSfo);
    horizonStart = prim.first.startUtcMs;
    horizonEnd = prim.last.endUtcMs;
  });

  group('BLR->SFO fixture (FR-08 horizon, FR-09 coverage)', () {
    test('horizon is 3 pre-travel days before departure through 7 days after arrival', () {
      expect(horizonStart, _ms(_dep.subtract(const Duration(days: 3))));
      expect(horizonEnd, _ms(_arr.add(const Duration(days: 7))));
    });

    test('every 15-min slot has exactly one priority-1 primary block (FR-09)', () {
      final prim = _primary(blrSfo);
      var cursor = horizonStart;
      for (final block in prim) {
        expect(block.startUtcMs, cursor, reason: 'gap/overlap before $block');
        expect((block.endUtcMs - block.startUtcMs) % _slotMs, 0);
        cursor = block.endUtcMs;
      }
      expect(cursor, horizonEnd);
    });

    test('no primary fragment shorter than 60 min except NAP', () {
      _expectNoShortPrimaryFragments(blrSfo);
    });

    test('optimizer is not degenerate NEUTRAL and shifts phase toward target', () {
      final prim = _primary(blrSfo);
      final counts = <ActionType, int>{};
      for (final b in prim) {
        counts[b.type] = (counts[b.type] ?? 0) + (b.endUtcMs - b.startUtcMs);
      }
      expect(
        counts[ActionType.neutral] ?? 0,
        lessThan(horizonEnd - horizonStart),
        reason: 'plan must do more than NEUTRAL everywhere: $counts',
      );
      expect(counts[ActionType.seekLight] ?? 0, greaterThan(0));
      expect(counts[ActionType.sleep] ?? 0, greaterThan(0));

      // Habitual CBTmin sits ~3.1 h before the 07:00 wake (Task 2 anchor):
      // 03:54 local == minute 234. An *unshifted* clock would read, in
      // destination-local time, 234 + (destOffset-homeOffset) = 234-810 ->
      // 864 (14:24 SFO). Full adaptation reads 234 again. Adaptation below
      // is measured against the unshifted baseline; the BLR->SFO target is
      // a 10.5 h advance (shortest angular path, see solver docs). Band
      // [-12, -6] h requires substantial movement toward target without
      // overshoot/wrong-way outcomes.
      const unshiftedDestMinute = 864;
      final last = blrSfo.checkpoints.last;
      final destMinute = _localMinuteOfDay(last.predictedCbtminMs, -480);
      final adaptation = _clockShiftH(destMinute, unshiftedDestMinute);
      expect(adaptation, lessThanOrEqualTo(-6.0), reason: 'expected advance >=6h, got $adaptation');
      expect(adaptation, greaterThanOrEqualTo(-12.0));
      expect(blrSfo.strategy, Strategy.shiftAdvance);
    });

    test('checkpoints are hourly, finite, and predict a CBTmin within a day', () {
      final cps = blrSfo.checkpoints;
      expect(cps.length, greaterThan(100));
      for (var i = 1; i < cps.length; i++) {
        expect(cps[i].timestampUtcMs - cps[i - 1].timestampUtcMs, _hourMs);
      }
      for (final cp in cps) {
        expect(cp.state.x.isFinite, isTrue);
        expect(cp.state.xc.isFinite, isTrue);
        expect(cp.state.s, inInclusiveRange(0, 1));
        expect(cp.predictedCbtminMs, greaterThan(cp.timestampUtcMs));
        expect(cp.predictedCbtminMs - cp.timestampUtcMs, lessThanOrEqualTo(25 * _hourMs));
      }
      final minR = cps.map((c) => c.state.r).reduce((a, b) => a < b ? a : b);
      // I4: v1 amplitude barrier r_safe = 0.6 (soft) with hard abort floor 0.45.
      expect(minR, greaterThanOrEqualTo(0.6), reason: 'amplitude guard min r=$minR');
    });

    test('SLEEP blocks carry the FR-10 dark-fallback guidance', () {
      expect(fr10SleepFallbackText, 'If unable to sleep, remain in darkness / keep eye mask on');
      final sleeps = _ofType(blrSfo, ActionType.sleep);
      expect(sleeps, isNotEmpty);
      for (final b in sleeps) {
        expect(b.guidanceCode, 'sleep_dark_fallback');
      }
    });

    test('no SLEEP or MELATONIN in transit/takeoff contexts', () {
      final legs = [_blrSfo()];
      for (final block in blrSfo.blocks) {
        if (block.type != ActionType.sleep && block.type != ActionType.melatonin) {
          continue;
        }
        final start = block.startUtcMs;
        final end = block.type == ActionType.melatonin ? start : block.endUtcMs - 1;
        for (var t = start; t <= end; t += _slotMs) {
          final env = ContextMask.forSlot(
            slotUtc: DateTime.fromMillisecondsSinceEpoch(t, isUtc: true),
            legs: legs,
            lat: 13.1986,
            lon: 77.7066,
          );
          expect(
            ContextMask.melatoninForbidden(env),
            isFalse,
            reason: '${block.type} at $t in $env',
          );
        }
      }
    });
  });

  group('multi-leg itinerary', () {
    test('two-leg trip with a layover solves and tiles the full horizon', () {
      final leg1 = FlightLegUtc(
        originIata: 'BLR',
        destIata: 'LHR',
        depUtcMs: _ms(DateTime.utc(2026, 12, 20, 4)),
        arrUtcMs: _ms(DateTime.utc(2026, 12, 20, 9, 30)),
        depTzOffsetMin: 330,
        arrTzOffsetMin: 0,
        tzdataVersion: '2026a',
      );
      final leg2 = FlightLegUtc(
        originIata: 'LHR',
        destIata: 'JFK',
        depUtcMs: _ms(DateTime.utc(2026, 12, 20, 12, 30)),
        arrUtcMs: _ms(DateTime.utc(2026, 12, 20, 20, 30)),
        depTzOffsetMin: 0,
        arrTzOffsetMin: -300,
        tzdataVersion: '2026a',
      );
      final r = solver.solve(
        _input(legs: [leg1, leg2], nowUtcMs: _ms(DateTime.utc(2026, 12, 17, 4))),
      );
      final prim = _primary(r);
      expect(prim.first.startUtcMs, _ms(DateTime.utc(2026, 12, 17, 4)));
      expect(prim.last.endUtcMs, _ms(DateTime.utc(2026, 12, 27, 20, 30)));
      var cursor = prim.first.startUtcMs;
      for (final b in prim) {
        expect(b.startUtcMs, cursor);
        cursor = b.endUtcMs;
      }
      // Final target is JFK: unshifted baseline 234 + (-300-330) = -396 ->
      // 1044 (17:24 JFK); adaptation must be a substantial delay toward it.
      final destMinute = _localMinuteOfDay(r.checkpoints.last.predictedCbtminMs, -300);
      final adaptation = _clockShiftH(destMinute, 1044);
      expect(adaptation, greaterThanOrEqualTo(4.0), reason: 'adaptation $adaptation h');
      _expectNoShortPrimaryFragments(r);
    });
  });

  group('melatonin rules (FR-12)', () {
    test('doses are 0.5-3.0 mg, at most one per 24 h, <=0.5 mg when >2h before SLEEP', () {
      final doses = _ofType(blrSfo, ActionType.melatonin)
        ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
      final sleeps = _ofType(blrSfo, ActionType.sleep)
        ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
      int? prev;
      for (final d in doses) {
        expect(d.startUtcMs, d.endUtcMs, reason: 'melatonin is a point marker');
        expect(d.doseMgMin, isNotNull);
        expect(d.doseMgMin, d.doseMgMax);
        final mg = d.doseMgMin!;
        expect(mg, inInclusiveRange(0.5, 3.0));
        if (prev != null) {
          expect(d.startUtcMs - prev, greaterThanOrEqualTo(24 * _hourMs));
        }
        prev = d.startUtcMs;
        final nextSleep = _firstOrNull(sleeps.where((s) => s.startUtcMs > d.startUtcMs));
        if (nextSleep != null && nextSleep.startUtcMs - d.startUtcMs > 2 * _hourMs) {
          expect(mg, lessThanOrEqualTo(0.5), reason: 'dose $mg at ${d.startUtcMs} too big');
        }
      }
    });

    test('useMelatonin=false emits zero melatonin blocks', () {
      final r = solver.solve(_input(profile: _profile(useMelatonin: false)));
      expect(_ofType(r, ActionType.melatonin), isEmpty);
    });
  });

  group('caffeine rules (FR-13)', () {
    test('exactly one CAFFEINE_CUTOFF per core SLEEP, >=6h/<=15% semantics (I1)', () {
      final cutoffs = _ofType(blrSfo, ActionType.caffeineCutoff)
        ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
      final sleeps = _coreSleeps(blrSfo);
      expect(sleeps, isNotEmpty);
      expect(
        cutoffs.length,
        sleeps.length,
        reason: 'one cutoff marker per core sleep (cores=${sleeps.length})',
      );
      final cutoffH = SleepCaffeine.fr13CutoffH(
        doseMg: SleepCaffeine.recommendedDoseMg(70),
        metabolism: CaffeineMetabolism.normal,
        bodyWeightKg: 70,
      );
      final peak = SleepCaffeine.singleDosePeakMgL(
        doseMg: SleepCaffeine.recommendedDoseMg(70),
        metabolism: CaffeineMetabolism.normal,
      );
      final prim = _primary(blrSfo);
      final horizonStart = prim.first.startUtcMs;
      for (var i = 0; i < sleeps.length; i++) {
        final core = sleeps[i];
        final marker = cutoffs[i];
        final rawMs = core.startUtcMs - (cutoffH * _hourMs).round();
        final rawFloored = (rawMs ~/ _slotMs) * _slotMs;
        if (rawFloored >= horizonStart) {
          // True cutoff instant (may fall inside the previous sleep block):
          // marker == raw instant, >=6h before onset, <=15% residual.
          expect(marker.startUtcMs, rawFloored, reason: 'marker for core $i');
          final hoursToSleep = (core.startUtcMs - marker.startUtcMs) / _hourMs;
          expect(hoursToSleep, greaterThanOrEqualTo(6), reason: 'core $i');
          final residual = SleepCaffeine.concentrationAt(
            doses: [CaffeineDose(atH: 0, mg: SleepCaffeine.recommendedDoseMg(70))],
            atH: hoursToSleep,
            metabolism: CaffeineMetabolism.normal,
          );
          expect(
            residual / peak,
            lessThanOrEqualTo(SleepCaffeine.residualFractionTarget + 1e-9),
            reason: 'core $i',
          );
        } else {
          // Clamped-first-core case (documented): raw cutoff precedes the
          // horizon, so the marker sits at the first wake slot start.
          expect(i, 0, reason: 'only the first core sleep can clamp');
          final firstWake = prim.firstWhere(
            (b) =>
                b.type == ActionType.seekLight ||
                b.type == ActionType.avoidLight ||
                b.type == ActionType.neutral,
          );
          expect(marker.startUtcMs, firstWake.startUtcMs, reason: 'clamped marker');
        }
      }
      // Monotonicity (I1 round 2): sorted pairing marker_k -> core_k must
      // hold — every marker precedes its core (clamp fallback excepted,
      // which by construction sits at/before the first core's start).
      for (var i = 0; i < sleeps.length; i++) {
        expect(
          cutoffs[i].startUtcMs <= sleeps[i].startUtcMs,
          isTrue,
          reason: 'marker $i must not follow core $i',
        );
        if (i > 0) {
          expect(
            cutoffs[i].startUtcMs >= cutoffs[i - 1].startUtcMs,
            isTrue,
            reason: 'markers must be non-decreasing in core order',
          );
        }
      }
      // FR-13 advisory acceptance gap (deferred with the FR-13
      // cutoff-arithmetic follow-up, design §7): bounded sleep keeps this
      // flagship below the sustained awake S > 0.65 threshold, so it
      // legitimately emits zero CAFFEINE_OK blocks. The targeted
      // short-sleeper scenario below exercises solver-emitted CAFFEINE_OK so
      // FR-13 advisory emission stays regression protected.
    });

    test('short-sleeper extreme-morning solve emits CAFFEINE_OK advisory (FR-13)', () {
      const shortMorning = ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 180,
        chronotype: Chronotype.extremeMorning,
        ageYears: 35,
        sex: Sex.female,
        useMelatonin: true,
        usePreTravel: false,
      );
      final plan = solver.solve(_input(profile: shortMorning));
      final oks = _ofType(plan, ActionType.caffeineOk);
      expect(oks, isNotEmpty, reason: 'solver must emit CAFFEINE_OK on high-pressure wake');
      expect(_ofType(plan, ActionType.caffeineCutoff), isNotEmpty);
      final prim = _primary(plan);
      for (final ok in oks) {
        expect(ok.priority, 2);
        for (final p in prim) {
          final overlaps = p.startUtcMs < ok.endUtcMs && ok.startUtcMs < p.endUtcMs;
          if (overlaps) {
            expect(
              [ActionType.seekLight, ActionType.avoidLight, ActionType.neutral],
              contains(p.type),
              reason: 'CAFFEINE_OK over ${p.type}',
            );
          }
        }
      }
    });

    test('CAFFEINE_OK blocks overlay wake primaries only', () {
      final prim = _primary(blrSfo);
      for (final ok in _ofType(blrSfo, ActionType.caffeineOk)) {
        expect(ok.priority, 2);
        for (final p in prim) {
          final overlaps = p.startUtcMs < ok.endUtcMs && ok.startUtcMs < p.endUtcMs;
          if (overlaps) {
            expect(
              [ActionType.seekLight, ActionType.avoidLight, ActionType.neutral],
              contains(p.type),
              reason: 'CAFFEINE_OK over ${p.type}',
            );
          }
        }
      }
    });

    test('useCaffeine=false emits no caffeine blocks or markers', () {
      final r = solver.solve(_input(profile: _profile(useCaffeine: false)));
      expect(_ofType(r, ActionType.caffeineOk), isEmpty);
      expect(_ofType(r, ActionType.caffeineCutoff), isEmpty);
    });

    test('CAFFEINE_OK emits multi-hour intake ranges with min/max dose bounds', () {
      final oks = _ofType(blrSfo, ActionType.caffeineOk);
      expect(oks, isNotEmpty);
      final maxDurMin = oks
          .map((b) => (b.endUtcMs - b.startUtcMs) ~/ 60000)
          .reduce((a, b) => a > b ? a : b);
      expect(
        maxDurMin,
        greaterThanOrEqualTo(120),
        reason: 'CAFFEINE_OK should be a multi-hour intake window, not 15-min spikes',
      );
      for (final ok in oks) {
        expect(ok.doseMgMin, isNotNull);
        expect(ok.doseMgMax, isNotNull);
        expect(ok.doseMgMin, lessThan(ok.doseMgMax!));
      }
    });

    test(
      'SLOW metabolism still receives a multi-hour CAFFEINE_OK window on standard wake days',
      () {
        final slowPlan = solver.solve(
          _input(profile: _profile(caffeineMetabolism: CaffeineMetabolism.slow)),
        );
        final oks = _ofType(slowPlan, ActionType.caffeineOk);
        expect(oks, isNotEmpty);
        final maxDurMin = oks
            .map((b) => (b.endUtcMs - b.startUtcMs) ~/ 60000)
            .reduce((a, b) => a > b ? a : b);
        expect(maxDurMin, greaterThanOrEqualTo(60));
      },
    );
  });

  group('nap rules (FR-11)', () {
    test('NAP blocks use 15 or 75 min tiers and end >=4h before next core SLEEP', () {
      final naps = _ofType(blrSfo, ActionType.nap);
      final sleeps = _ofType(blrSfo, ActionType.sleep)
        ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
      for (final n in naps) {
        final durMin = (n.endUtcMs - n.startUtcMs) ~/ 60000;
        expect([15, 75], contains(durMin), reason: 'nap duration $durMin');
        final nextCore = _firstOrNull(sleeps.where((s) => s.startUtcMs >= n.endUtcMs));
        if (nextCore != null) {
          expect(nextCore.startUtcMs - n.endUtcMs, greaterThanOrEqualTo(4 * _hourMs));
        }
      }
    });

    test('useNaps=false emits zero NAP blocks', () {
      final r = solver.solve(_input(profile: _profile(useNaps: false)));
      expect(_ofType(r, ActionType.nap), isEmpty);
    });
  });

  group('westward delay direction (LHR->JFK)', () {
    test('simple 5h westward trip selects SHIFT_DELAY and delays CBTmin', () {
      final r = solver.solve(
        _input(legs: [_lhrJfk()], nowUtcMs: _ms(DateTime.utc(2026, 12, 17, 8))),
      );
      expect(r.strategy, Strategy.shiftDelay);
      // Unshifted baseline in JFK clock: 234 + (-300-0) -> 1374 (22:54).
      // Full adaptation (target: +5 h delay) reads 234 again.
      const unshiftedDestMinute = 1374;
      final destMinute = _localMinuteOfDay(r.checkpoints.last.predictedCbtminMs, -300);
      final adaptation = _clockShiftH(destMinute, unshiftedDestMinute);
      expect(
        adaptation,
        greaterThanOrEqualTo(2.5),
        reason: 'expected delay >=2.5h, got $adaptation',
      );
      expect(adaptation, lessThanOrEqualTo(6.0));
      _expectNoShortPrimaryFragments(r);
    });
  });

  group('pre-travel shift (FR-02/F8)', () {
    test('usePreTravel=false starts at departure with no pre-shifted horizon', () {
      final r = solver.solve(_input(profile: _profile(usePreTravel: false), nowUtcMs: _ms(_dep)));
      final prim = _primary(r);
      expect(prim.first.startUtcMs, _ms(_dep));
    });

    test('pre-travel days move phase toward destination before departure', () {
      final withPre = blrSfo;
      final without = solver.solve(
        _input(profile: _profile(usePreTravel: false), nowUtcMs: _ms(_dep)),
      );
      int cbtAtDep(PlanResult r) {
        final uptoDep = r.checkpoints.where((c) => c.timestampUtcMs <= _ms(_dep)).toList();
        final cp = uptoDep.isEmpty ? r.checkpoints.first : uptoDep.last;
        return cp.predictedCbtminMs;
      }

      // BLR->SFO shortest-path target is an advance: CBTmin (UTC) at
      // departure should be earlier (more advanced) with pre-travel shift.
      final advanceH = (cbtAtDep(without) - cbtAtDep(withPre)) / _hourMs;
      expect(advanceH, greaterThan(0.5), reason: 'pre-travel advance $advanceH h');
    });
  });

  group('replan from now (FR-07)', () {
    test('prior blocks before now are preserved bit-identically', () {
      final now = _ms(_dep.add(const Duration(hours: 2)));
      final replanned = solver.solve(
        _input(
          legs: [_blrSfo(arrShiftH: 3)],
          nowUtcMs: now,
          replanFromNow: true,
          priorPlan: blrSfo,
        ),
      );
      final origPrim = _primary(blrSfo);
      final newPrim = _primary(replanned);
      // Every original primary block ending at or before the first slot
      // boundary >= now must appear unchanged.
      final boundary = origPrim.firstWhere((b) => b.startUtcMs >= now).startUtcMs;
      for (final ob in origPrim.where((b) => b.endUtcMs <= boundary)) {
        final match = _firstOrNull(newPrim.where((b) => b.startUtcMs == ob.startUtcMs));
        expect(match, isNotNull, reason: 'missing preserved block at ${ob.startUtcMs}');
        expect(_sameBlock(match!, ob), isTrue, reason: 'block at ${ob.startUtcMs} changed');
      }
      // And the future must actually have been recomputed.
      final origFuture = origPrim.where((b) => b.startUtcMs >= boundary).toList();
      final newFuture = newPrim.where((b) => b.startUtcMs >= boundary).toList();
      var differs = origFuture.length != newFuture.length;
      if (!differs) {
        for (var i = 0; i < origFuture.length; i++) {
          if (!_sameBlock(origFuture[i], newFuture[i])) {
            differs = true;
            break;
          }
        }
      }
      expect(differs, isTrue, reason: 'delayed arrival did not change the future plan');
      _expectNoShortPrimaryFragments(replanned);
    });

    test('replan without a prior plan clamps the fresh horizon to now', () {
      final now = _ms(_dep.add(const Duration(hours: 2)));
      final replanned = solver.solve(_input(nowUtcMs: now, replanFromNow: true));
      // With no prior plan there is nothing to preserve: the horizon is a
      // fresh generation and must not emit primaries in the past.
      expect(_primary(replanned).first.startUtcMs, now);
      expect(_primary(replanned).where((b) => b.startUtcMs < now), isEmpty);
      expect(_primary(replanned).last.endUtcMs, _ms(_arr.add(const Duration(days: 7))));
      _expectNoShortPrimaryFragments(replanned);
    });

    test('earlier-departure reroute with prior plan throws typed mismatch (I3)', () {
      // Whole leg shifted one day earlier: the new horizon starts before
      // the prior plan's coverage, so the covered-overlap freeze contract
      // cannot hold — the solver must fail loudly, never silently resolve.
      final earlier = FlightLegUtc(
        originIata: 'BLR',
        destIata: 'SFO',
        depUtcMs: _ms(_dep.subtract(const Duration(days: 1))),
        arrUtcMs: _ms(_arr.subtract(const Duration(days: 1))),
        depTzOffsetMin: 330,
        arrTzOffsetMin: -480,
        tzdataVersion: '2026a',
      );
      final now = _ms(_dep.add(const Duration(hours: 2)));
      expect(
        () => solver.solve(
          _input(legs: [earlier], nowUtcMs: now, replanFromNow: true, priorPlan: blrSfo),
        ),
        throwsA(isA<PriorPlanMismatchError>()),
      );
    });

    test('delaying first leg drops prior caffeine overlay outside new horizon', () {
      // A prior replan marker at the old horizon start (the clamped
      // CAFFEINE_CUTOFF) is before the delayed horizon start. It must be
      // clipped out, not copied into the new plan and rejected by validation.
      final now = _ms(_dep.add(const Duration(hours: 2)));
      final input = _input(
        legs: [_blrSfo(depShiftMin: 60)],
        nowUtcMs: now,
        replanFromNow: true,
        priorPlan: blrSfo,
      );
      final replanned = solver.solve(input);
      final newHorizonStart = effectiveHorizonStartMs(input);
      expect(newHorizonStart, greaterThan(_primary(blrSfo).first.startUtcMs));
      expect(
        replanned.blocks.where((b) => b.priority == 2 && b.startUtcMs < newHorizonStart),
        isEmpty,
      );
      validatePlanResult(replanned, input);
      _expectNoShortPrimaryFragments(replanned);
    });

    test('prior overlay interval spanning horizon and freeze edges is clipped', () {
      final prim = _primary(blrSfo);
      final baseStart = prim.first.startUtcMs;
      // Pick an actual prior primary-block boundary strictly past newHorizonStart
      // (which shifts +60 min due to depShiftMin: 60).
      final boundaryBlock = prim.firstWhere((b) => b.endUtcMs > baseStart + 60 * 60000);
      final now = boundaryBlock.endUtcMs;
      final interval = ActionBlock(
        startUtcMs: baseStart,
        endUtcMs: now + 6 * _slotMs,
        type: ActionType.caffeineOk,
        contextEnv: ContextEnv.groundDay,
        guidanceCode: caffeineOkGuidance,
        priority: 2,
      );
      final prior = PlanResult(
        blocks: [...blrSfo.blocks, interval],
        checkpoints: blrSfo.checkpoints,
        strategy: blrSfo.strategy,
      );
      final input = _input(
        legs: [_blrSfo(depShiftMin: 60)],
        nowUtcMs: now,
        replanFromNow: true,
        priorPlan: prior,
      );
      final replanned = solver.solve(input);
      final newHorizonStart = effectiveHorizonStartMs(input);
      final clipped = replanned.blocks
          .where((b) => b.type == ActionType.caffeineOk && b.endUtcMs <= now)
          .toList();
      expect(clipped, hasLength(1));
      expect(clipped.single.startUtcMs, newHorizonStart);
      expect(clipped.single.endUtcMs, now);
      validatePlanResult(replanned, input);
    });

    test('prior overlay with stale context throws typed mismatch', () {
      final prim = _primary(blrSfo);
      final baseStart = prim.first.startUtcMs;
      // With depShiftMin: 60, horizon shifts forward by 4 slots (+60 min).
      // Pick slot 5 inside the preserved freeze window [newHorizonStart, now)
      // whose shifted airport-transit/flight context no longer matches groundNight.
      final markerTime = baseStart + 5 * _slotMs;
      final now = baseStart + 10 * _slotMs;
      final staleMarker = ActionBlock(
        startUtcMs: markerTime,
        endUtcMs: markerTime,
        type: ActionType.melatonin,
        contextEnv: ContextEnv.groundNight,
        guidanceCode: melatoninGuidance,
        priority: 2,
        doseMgMin: 0.5,
        doseMgMax: 0.5,
      );
      final prior = PlanResult(
        blocks: [...blrSfo.blocks, staleMarker],
        checkpoints: blrSfo.checkpoints,
        strategy: blrSfo.strategy,
      );
      final input = _input(
        legs: [_blrSfo(depShiftMin: 60)],
        nowUtcMs: now,
        replanFromNow: true,
        priorPlan: prior,
      );
      expect(() => solver.solve(input), throwsA(isA<PriorPlanMismatchError>()));
    });

    test('solve is deterministic: identical input gives identical blocks', () {
      final again = solver.solve(_input());
      expect(again.blocks.length, blrSfo.blocks.length);
      for (var i = 0; i < again.blocks.length; i++) {
        expect(_sameBlock(again.blocks[i], blrSfo.blocks[i]), isTrue, reason: 'block $i differs');
      }
      expect(again.strategy, blrSfo.strategy);
    });
  });

  group('SolverInput validation (hardening)', () {
    test('rejects NaN coordinates at the SolverInput boundary', () {
      for (final bad in [
        const AirportLocation(lat: double.nan, lon: 0, elevationM: 0),
        const AirportLocation(lat: 0, lon: double.infinity, elevationM: 0),
        const AirportLocation(lat: 91, lon: 0, elevationM: 0),
      ]) {
        final badMap = _locations()..['SFO'] = bad;
        expect(
          () => SolverInput(
            profile: _profile(),
            legs: [_blrSfo()],
            nowUtcMs: 0,
            replanFromNow: false,
            airportLocations: badMap,
          ),
          throwsArgumentError,
        );
      }
    });

    test('rejects a leg airport missing from locations', () {
      final missing = _locations()..remove('SFO');
      expect(
        () => SolverInput(
          profile: _profile(),
          legs: [_blrSfo()],
          nowUtcMs: 0,
          replanFromNow: false,
          airportLocations: missing,
        ),
        throwsArgumentError,
      );
    });

    test('rejects unknown (null) elevation at the boundary', () {
      final bad = _locations()..['SFO'] = const AirportLocation(lat: 37.6, lon: -122.3);
      expect(
        () => SolverInput(
          profile: _profile(),
          legs: [_blrSfo()],
          nowUtcMs: 0,
          replanFromNow: false,
          airportLocations: bad,
        ),
        throwsArgumentError,
      );
    });

    test('rejects empty legs, unsorted legs, bad weights, bad pre-travel days', () {
      expect(
        () => SolverInput(
          profile: _profile(),
          legs: const [],
          nowUtcMs: 0,
          replanFromNow: false,
          airportLocations: _locations(),
        ),
        throwsArgumentError,
      );
      expect(() => _input(legs: [_lhrJfk(), _blrSfo()]), throwsArgumentError);
      expect(() => _input(weights: const SolverWeights(phase: double.nan)), throwsArgumentError);
      expect(() => _input(weights: const SolverWeights(switchPenalty: -1)), throwsArgumentError);
      expect(() => _input(preTravelDays: 4), throwsArgumentError);
    });

    test('rejects profile sleep windows outside the 4-12 h habitual range', () {
      final tooLong = _profile(sleepStartMin: 0, sleepEndMin: 23 * 60 + 59);
      expect(() => _input(profile: tooLong), throwsArgumentError);
      final tooShort = _profile(sleepStartMin: 0, sleepEndMin: 239);
      expect(() => _input(profile: tooShort), throwsArgumentError);
    });
  });

  group('post-pass unit rules', () {
    test('smoothing flips <60min fragments to a neighbour', () {
      final actions = PostPass.smoothPrimary(
        actions: [
          ActionType.seekLight,
          ActionType.seekLight,
          ActionType.sleep,
          ActionType.seekLight,
          ActionType.seekLight,
          ActionType.seekLight,
          ActionType.seekLight,
          ActionType.seekLight,
        ],
        contexts: List.filled(8, ContextEnv.groundDay),
        sleepAllowed: _allAllowed(8),
        inSleepOpportunity: _allAllowed(8),
        sleepBudget: _permissiveSleepBudget,
      );
      expect(actions, isNot(contains(ActionType.sleep)));
      expect(actions.every((a) => a == ActionType.seekLight), isTrue);
    });

    test('smoothing never flips a slot to SLEEP in a sleep-forbidden context', () {
      // A lone SEEK fragment in transit sits between SLEEP and SEEK runs;
      // the previous-run candidate (SLEEP) is forbidden at that slot, so
      // smoothing must keep/use a wake action there instead.
      final actions = PostPass.smoothPrimary(
        actions: [
          ActionType.sleep,
          ActionType.sleep,
          ActionType.seekLight,
          ActionType.avoidLight,
          ActionType.avoidLight,
        ],
        contexts: [
          ContextEnv.groundNight,
          ContextEnv.groundNight,
          ContextEnv.airportTransit,
          ContextEnv.groundDay,
          ContextEnv.groundDay,
        ],
        sleepAllowed: _allAllowed(5),
        inSleepOpportunity: _allAllowed(5),
        sleepBudget: _permissiveSleepBudget,
      );
      expect(actions[2], ActionType.avoidLight);
    });

    test('smoothing preserves the locked prefix (replan)', () {
      final orig = [
        ActionType.seekLight,
        ActionType.sleep,
        ActionType.sleep,
        ActionType.neutral,
        ActionType.avoidLight,
        ActionType.avoidLight,
        ActionType.avoidLight,
      ];
      final actions = PostPass.smoothPrimary(
        actions: orig,
        contexts: List.filled(7, ContextEnv.groundNight),
        sleepAllowed: _allAllowed(7),
        inSleepOpportunity: _allAllowed(7),
        sleepBudget: _permissiveSleepBudget,
        lockedPrefixSlots: 3,
      );
      expect(actions.sublist(0, 3), orig.sublist(0, 3));
    });

    test('insertNaps only into NEUTRAL slots with S>0.65 ending >=4h before core SLEEP', () {
      const t0 = 0;
      // 15-min slots: neutral 0..63 (16h), core sleep 64..79 (4h >= 3h min).
      final starts = [for (var i = 0; i < 80; i++) t0 + i * _slotMs];
      final actions = <ActionType>[
        for (var i = 0; i < 64; i++) ActionType.neutral,
        for (var i = 64; i < 80; i++) ActionType.sleep,
      ];
      final contexts = List.filled(80, ContextEnv.groundNight);
      final low = List.filled(80, 0.5);
      expect(
        PostPass.insertNaps(
          actions: actions,
          contexts: contexts,
          slotStartsMs: starts,
          sleepPressureAtSlotStart: low,
          sleepAllowed: _allAllowed(80),
          inSleepOpportunity: _allAllowed(80),
          sleepBudget: _permissiveSleepBudget,
        ),
        actions,
      );
      final high = List.filled(80, 0.8);
      final withNap = PostPass.insertNaps(
        actions: actions,
        contexts: contexts,
        slotStartsMs: starts,
        sleepPressureAtSlotStart: high,
        sleepAllowed: _allAllowed(80),
        inSleepOpportunity: _allAllowed(80),
        sleepBudget: _permissiveSleepBudget,
      );
      final napIdx = [
        for (var i = 0; i < 80; i++)
          if (withNap[i] == ActionType.nap) i,
      ];
      expect(napIdx, isNotEmpty);
      for (final i in napIdx) {
        final coreStart = starts[64];
        expect(coreStart - (starts[i] + _slotMs), greaterThanOrEqualTo(4 * _hourMs));
      }
      // Same high S but slots inside the 4h guard get no nap.
      final late = PostPass.insertNaps(
        actions: actions,
        contexts: contexts,
        slotStartsMs: starts,
        sleepPressureAtSlotStart: [
          for (var i = 0; i < 60; i++) 0.1,
          for (var i = 60; i < 80; i++) 0.9,
        ],
        sleepAllowed: _allAllowed(80),
        inSleepOpportunity: _allAllowed(80),
        sleepBudget: _permissiveSleepBudget,
      );
      expect(late.sublist(48), actions.sublist(48));
    });

    test('caffeineBlocks places CUTOFF >=6h before core SLEEP at <=15% residual', () {
      const t0 = 0;
      final starts = [for (var i = 0; i < 96; i++) t0 + i * _slotMs];
      final actions = <ActionType>[
        for (var i = 0; i < 72; i++) ActionType.neutral,
        for (var i = 72; i < 96; i++) ActionType.sleep,
      ];
      final blocks = PostPass.caffeineBlocks(
        actions: actions,
        contexts: List.filled(96, ContextEnv.groundDay),
        slotStartsMs: starts,
        sleepPressureAtSlotStart: List.filled(96, 0.9),
        metabolism: CaffeineMetabolism.normal,
        bodyWeightKg: 70,
      );
      final cutoffs = blocks.where((b) => b.type == ActionType.caffeineCutoff).toList();
      expect(cutoffs, hasLength(1));
      final coreStart = starts[72];
      final hoursBefore = (coreStart - cutoffs.single.startUtcMs) / _hourMs;
      expect(hoursBefore, greaterThanOrEqualTo(6));
      final peak = SleepCaffeine.singleDosePeakMgL(
        doseMg: 80,
        metabolism: CaffeineMetabolism.normal,
      );
      final residual = SleepCaffeine.concentrationAt(
        doses: [const CaffeineDose(atH: 0, mg: 80)],
        atH: hoursBefore,
        metabolism: CaffeineMetabolism.normal,
      );
      expect(residual / peak, lessThanOrEqualTo(SleepCaffeine.residualFractionTarget + 1e-9));
      final oks = blocks.where((b) => b.type == ActionType.caffeineOk).toList();
      expect(oks, isNotEmpty);
      for (final ok in oks) {
        expect(
          ok.endUtcMs <= cutoffs.single.startUtcMs,
          isTrue,
          reason: 'CAFFEINE_OK must end by the cutoff',
        );
      }
    });

    test('insertNaps leaves no stubs: middle-only high S in neutral x3 (I2 probe)', () {
      const t0 = 0;
      final starts = [for (var i = 0; i < 7; i++) t0 + i * _slotMs];
      final actions = <ActionType>[
        ActionType.seekLight,
        ActionType.seekLight,
        ActionType.neutral,
        ActionType.neutral,
        ActionType.neutral,
        ActionType.seekLight,
        ActionType.seekLight,
      ];
      final s = [0.1, 0.1, 0.1, 0.9, 0.1, 0.1, 0.1];
      final result = PostPass.insertNaps(
        actions: actions,
        contexts: List.filled(7, ContextEnv.groundDay),
        slotStartsMs: starts,
        sleepPressureAtSlotStart: s,
        sleepAllowed: _allAllowed(7),
        inSleepOpportunity: _allAllowed(7),
        sleepBudget: _permissiveSleepBudget,
      );
      expect(result, actions, reason: 'a nap here would stub both neighbours');
    });

    test('insertNaps requires >=4 neutral slots on each side (I2)', () {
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
      final s = <double>[for (var i = 0; i < 8; i++) 0.1, 0.9, for (var i = 9; i < 16; i++) 0.1];
      final result = PostPass.insertNaps(
        actions: actions,
        contexts: List.filled(16, ContextEnv.groundDay),
        slotStartsMs: starts,
        sleepPressureAtSlotStart: s,
        sleepAllowed: _allAllowed(16),
        inSleepOpportunity: _allAllowed(16),
        sleepBudget: _permissiveSleepBudget,
      );
      expect(result[8], ActionType.nap);
      expect(result.sublist(4, 8), everyElement(ActionType.neutral));
      expect(result.sublist(9, 13), everyElement(ActionType.neutral));
    });

    test('caffeineBlocks emits cutoff inside previous sleep + clamped first core (I1)', () {
      const t0 = 0;
      // 15-min slots: neutral 0..11, sleep core1 12..59 (12h = 3h..15h),
      // neutral 60..107, sleep core2 108..155 (27h..39h), neutral 156..191.
      // Core2's raw cutoff (~15.6h before slot 108 = ~11.4h) lands inside
      // core1; core1's raw cutoff precedes horizon.
      final starts = [for (var i = 0; i < 192; i++) t0 + i * _slotMs];
      final actions = <ActionType>[
        for (var i = 0; i < 12; i++) ActionType.neutral,
        for (var i = 12; i < 60; i++) ActionType.sleep,
        for (var i = 60; i < 108; i++) ActionType.neutral,
        for (var i = 108; i < 156; i++) ActionType.sleep,
        for (var i = 156; i < 192; i++) ActionType.neutral,
      ];
      final blocks = PostPass.caffeineBlocks(
        actions: actions,
        contexts: List.filled(192, ContextEnv.groundNight),
        slotStartsMs: starts,
        sleepPressureAtSlotStart: List.filled(192, 0.9),
        metabolism: CaffeineMetabolism.normal,
        bodyWeightKg: 70,
      );
      final cutoffs = blocks.where((b) => b.type == ActionType.caffeineCutoff).toList()
        ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
      expect(cutoffs.map((b) => b.startUtcMs), hasLength(2), reason: 'one per core sleep');
      // Core1 clamped to the first wake slot at/after horizon start (slot 0).
      expect(cutoffs[0].startUtcMs, starts[0]);
      // Core2 at its true raw cutoff instant, inside core1's sleep window.
      final cutoffH = SleepCaffeine.fr13CutoffH(
        doseMg: 80,
        metabolism: CaffeineMetabolism.normal,
        bodyWeightKg: 70,
      );
      final expected2 = ((starts[108] - (cutoffH * _hourMs).round()) ~/ _slotMs) * _slotMs;
      expect(cutoffs[1].startUtcMs, expected2);
      expect(cutoffs[1].startUtcMs, greaterThanOrEqualTo(starts[12]));
      expect(cutoffs[1].startUtcMs, lessThan(starts[108]), reason: 'before core2 sleep');
      final hoursBefore = (starts[108] - cutoffs[1].startUtcMs) / _hourMs;
      expect(hoursBefore, greaterThanOrEqualTo(6));
      final peak = SleepCaffeine.singleDosePeakMgL(
        doseMg: 80,
        metabolism: CaffeineMetabolism.normal,
      );
      final residual = SleepCaffeine.concentrationAt(
        doses: [const CaffeineDose(atH: 0, mg: 80)],
        atH: hoursBefore,
        metabolism: CaffeineMetabolism.normal,
      );
      expect(residual / peak, lessThanOrEqualTo(SleepCaffeine.residualFractionTarget + 1e-9));
    });

    test('caffeineBlocks clamp stays before its core when horizon opens in sleep (I1)', () {
      const t0 = 0;
      final starts = [for (var i = 0; i < 120; i++) t0 + i * _slotMs];
      final actions = <ActionType>[
        for (var i = 0; i < 24; i++) ActionType.sleep,
        for (var i = 24; i < 72; i++) ActionType.neutral,
        for (var i = 72; i < 96; i++) ActionType.sleep,
        for (var i = 96; i < 120; i++) ActionType.neutral,
      ];
      final blocks = PostPass.caffeineBlocks(
        actions: actions,
        contexts: List.filled(120, ContextEnv.groundNight),
        slotStartsMs: starts,
        sleepPressureAtSlotStart: List.filled(120, 0.9),
        metabolism: CaffeineMetabolism.normal,
        bodyWeightKg: 70,
      );
      final cutoffs = blocks.where((b) => b.type == ActionType.caffeineCutoff).toList()
        ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
      expect(cutoffs, hasLength(2), reason: 'one marker per core sleep');
      final cutoffH = SleepCaffeine.fr13CutoffH(
        doseMg: 80,
        metabolism: CaffeineMetabolism.normal,
        bodyWeightKg: 70,
      );
      final raw2 = ((starts[72] - (cutoffH * _hourMs).round()) ~/ _slotMs) * _slotMs;
      expect(cutoffs[0].startUtcMs, starts[0], reason: 'fallback = horizon-start slot');
      expect(cutoffs[1].startUtcMs, raw2, reason: 'core2 raw cutoff instant');
      expect(cutoffs[0].startUtcMs, lessThanOrEqualTo(starts[0]));
      expect(cutoffs[1].startUtcMs, lessThan(starts[72]));
      expect(cutoffs[1].startUtcMs, greaterThan(cutoffs[0].startUtcMs), reason: 'monotonic');
    });

    test('insertNaps treats locked prefix as run break (I2 probe)', () {
      const t0 = 0;
      final starts = [for (var i = 0; i < 16; i++) t0 + i * _slotMs];
      final actions = List.filled(16, ActionType.neutral);
      final s9 = <double>[for (var i = 0; i < 9; i++) 0.1, 0.9, for (var i = 10; i < 16; i++) 0.1];
      final result9 = PostPass.insertNaps(
        actions: actions,
        contexts: List.filled(16, ContextEnv.groundDay),
        slotStartsMs: starts,
        sleepPressureAtSlotStart: s9,
        sleepAllowed: _allAllowed(16),
        inSleepOpportunity: _allAllowed(16),
        sleepBudget: _permissiveSleepBudget,
        lockedPrefixSlots: 6,
      );
      expect(result9, actions, reason: 'slot 9 nap would stub [6,9)');
      final s10 = <double>[
        for (var i = 0; i < 10; i++) 0.1,
        0.9,
        for (var i = 11; i < 16; i++) 0.1,
      ];
      final result10 = PostPass.insertNaps(
        actions: actions,
        contexts: List.filled(16, ContextEnv.groundDay),
        slotStartsMs: starts,
        sleepPressureAtSlotStart: s10,
        sleepAllowed: _allAllowed(16),
        inSleepOpportunity: _allAllowed(16),
        sleepBudget: _permissiveSleepBudget,
        lockedPrefixSlots: 6,
      );
      expect(result10[10], ActionType.nap);
    });

    test('melatoninBlocks drops transit doses, enforces 24h spacing, caps dose', () {
      const t0 = 0;
      final starts = [for (var i = 0; i < 96; i++) t0 + i * _slotMs];
      final actions = <ActionType>[
        for (var i = 0; i < 80; i++) ActionType.neutral,
        for (var i = 80; i < 96; i++) ActionType.sleep,
      ];
      final contexts = List.filled(96, ContextEnv.groundDay)..[4] = ContextEnv.airportTransit;
      final blocks = PostPass.melatoninBlocks(
        doses: [
          const MelatoninDosePlacement(slotIndex: 4, doseMg: 3),
          const MelatoninDosePlacement(slotIndex: 8, doseMg: 3),
          const MelatoninDosePlacement(slotIndex: 20, doseMg: 3),
        ],
        actions: actions,
        contexts: contexts,
        slotStartsMs: starts,
      );
      // Slot 4 is transit (dropped); slot 20 is within 24h of slot 8 (dropped).
      expect(blocks.map((b) => b.startUtcMs), [starts[8]]);
      // Slot 8 is >2h before the 40h sleep: dose capped to 0.5 mg.
      expect(blocks.single.doseMgMin, 0.5);
    });
  });
}
