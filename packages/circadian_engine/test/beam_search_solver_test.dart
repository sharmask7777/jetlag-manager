import 'package:circadian_engine/circadian_engine.dart';
import 'package:test/test.dart';

const _slotMs = 1800000;
const _hourMs = 3600000;

int _ms(DateTime t) => t.millisecondsSinceEpoch;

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
}) => ProfileSnapshot(
  sleepStartMin: 1380,
  sleepEndMin: 420,
  chronotype: Chronotype.intermediate,
  ageYears: 35,
  sex: Sex.female,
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

    test('every 30-min slot has exactly one priority-1 primary block (FR-09)', () {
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
      for (final block in _primary(blrSfo)) {
        if (block.type == ActionType.nap) {
          continue;
        }
        expect(
          block.endUtcMs - block.startUtcMs,
          greaterThanOrEqualTo(2 * _slotMs),
          reason: '${block.type} at ${block.startUtcMs} too short',
        );
      }
    });

    test('optimizer is not degenerate NEUTRAL and shifts phase toward target', () {
      final prim = _primary(blrSfo);
      final counts = <ActionType, int>{};
      for (final b in prim) {
        counts[b.type] = (counts[b.type] ?? 0) + (b.endUtcMs - b.startUtcMs);
      }
      expect(
        counts[ActionType.neutral],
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
      expect(minR, greaterThanOrEqualTo(0.7), reason: 'amplitude guard r>=0.75 target');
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
    test('CAFFEINE_CUTOFF markers are >=6h before next core SLEEP with <=15% residual', () {
      final cutoffs = _ofType(blrSfo, ActionType.caffeineCutoff);
      // FR-13 timing is defined against the next *core* SLEEP (>=3 h).
      final sleeps =
          _ofType(
              blrSfo,
              ActionType.sleep,
            ).where((s) => s.endUtcMs - s.startUtcMs >= 3 * _hourMs).toList()
            ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
      final peak = SleepCaffeine.singleDosePeakMgL(
        doseMg: 80,
        metabolism: CaffeineMetabolism.normal,
      );
      for (final c in cutoffs) {
        final nextSleep = _firstOrNull(sleeps.where((s) => s.startUtcMs > c.startUtcMs));
        expect(nextSleep, isNotNull, reason: 'cutoff without a following sleep');
        final hoursToSleep = (nextSleep!.startUtcMs - c.startUtcMs) / _hourMs;
        expect(hoursToSleep, greaterThanOrEqualTo(6));
        // An 80 mg reference dose taken at the cutoff must decay to <=15%
        // of peak by sleep onset (FR-13 semantics via fr13CutoffH).
        final residual = SleepCaffeine.concentrationAt(
          doses: [const CaffeineDose(atH: 0, mg: 80)],
          atH: hoursToSleep,
          metabolism: CaffeineMetabolism.normal,
        );
        expect(
          residual / peak,
          lessThanOrEqualTo(0.15 + 1e-9),
          reason: 'cutoff at ${c.startUtcMs}',
        );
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
  });

  group('nap rules (FR-11)', () {
    test('NAP blocks are 30 or 90 min and end >=4h before next core SLEEP', () {
      final naps = _ofType(blrSfo, ActionType.nap);
      final sleeps = _ofType(blrSfo, ActionType.sleep)
        ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
      for (final n in naps) {
        final durMin = (n.endUtcMs - n.startUtcMs) ~/ 60000;
        expect([30, 90], contains(durMin), reason: 'nap duration $durMin');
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
    });

    test('replan without a prior plan still preserves the causal prefix', () {
      final now = _ms(_dep.add(const Duration(hours: 2)));
      final replanned = solver.solve(_input(nowUtcMs: now, replanFromNow: true));
      final origPrim = _primary(blrSfo);
      final boundary = origPrim.firstWhere((b) => b.startUtcMs >= now).startUtcMs;
      for (final ob in origPrim.where((b) => b.endUtcMs <= boundary)) {
        final match = _firstOrNull(_primary(replanned).where((b) => b.startUtcMs == ob.startUtcMs));
        expect(match, isNotNull);
        expect(_sameBlock(match!, ob), isTrue, reason: 'prefix block at ${ob.startUtcMs} changed');
      }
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
        lockedPrefixSlots: 3,
      );
      expect(actions.sublist(0, 3), orig.sublist(0, 3));
    });

    test('insertNaps only into NEUTRAL slots with S>0.65 ending >=4h before core SLEEP', () {
      const t0 = 0;
      final starts = [for (var i = 0; i < 40; i++) t0 + i * _slotMs];
      final actions = <ActionType>[
        for (var i = 0; i < 40; i++)
          if (i < 32) ActionType.neutral,
        for (var i = 32; i < 40; i++) ActionType.sleep,
      ];
      final contexts = List.filled(40, ContextEnv.groundNight);
      final low = List.filled(40, 0.5);
      expect(
        PostPass.insertNaps(
          actions: actions,
          contexts: contexts,
          slotStartsMs: starts,
          sleepPressureAtSlotStart: low,
        ),
        actions,
      );
      final high = List.filled(40, 0.8);
      final withNap = PostPass.insertNaps(
        actions: actions,
        contexts: contexts,
        slotStartsMs: starts,
        sleepPressureAtSlotStart: high,
      );
      final napIdx = [
        for (var i = 0; i < 40; i++)
          if (withNap[i] == ActionType.nap) i,
      ];
      expect(napIdx, isNotEmpty);
      for (final i in napIdx) {
        final coreStart = starts[32];
        expect(coreStart - (starts[i] + _slotMs), greaterThanOrEqualTo(4 * _hourMs));
      }
      // Same high S but slots inside the 4h guard get no nap.
      final late = PostPass.insertNaps(
        actions: actions,
        contexts: contexts,
        slotStartsMs: starts,
        sleepPressureAtSlotStart: [
          for (var i = 0; i < 30; i++) 0.1,
          for (var i = 30; i < 40; i++) 0.9,
        ],
      );
      expect(late.sublist(24), actions.sublist(24));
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
      expect(residual / peak, lessThanOrEqualTo(0.15 + 1e-9));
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
