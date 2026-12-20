import 'dart:math' as math;

import 'package:circadian_engine_dart_ref/circadian_engine.dart';
import 'package:test/test.dart';

import 'golden_fixtures.dart';

const _slotMs = 900000;
const _hourMs = 3600000;
const _dayMs = 86400000;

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
  'SFO': const AirportLocation(lat: 37.6213, lon: -122.379, elevationM: 4),
  'LHR': const AirportLocation(lat: 51.4706, lon: -0.4619, elevationM: 25),
  'JFK': const AirportLocation(lat: 40.6413, lon: -73.7781, elevationM: 4),
  'TOS': const AirportLocation(lat: 69.6492, lon: 18.9553, elevationM: 10),
  'LYR': const AirportLocation(lat: 78.2232, lon: 15.6267, elevationM: 28),
};

ProfileSnapshot _profile({
  int sleepStartMin = 1380,
  int sleepEndMin = 420,
  Chronotype chronotype = Chronotype.intermediate,
  bool useMelatonin = true,
  bool useCaffeine = true,
  bool usePreTravel = true,
  bool useNaps = true,
}) => ProfileSnapshot(
  sleepStartMin: sleepStartMin,
  sleepEndMin: sleepEndMin,
  chronotype: chronotype,
  ageYears: 35,
  sex: Sex.female,
  useMelatonin: useMelatonin,
  useCaffeine: useCaffeine,
  usePreTravel: usePreTravel,
  useNaps: useNaps,
);

SolverInput _input({
  required List<FlightLegUtc> legs,
  required int nowUtcMs,
  ProfileSnapshot? profile,
  int preTravelDays = 3,
  SolverWeights weights = const SolverWeights(),
  bool replanFromNow = false,
  PlanResult? priorPlan,
  SolverTargetMode targetMode = SolverTargetMode.finalDestination,
}) => SolverInput(
  profile: profile ?? _profile(),
  legs: legs,
  nowUtcMs: nowUtcMs,
  replanFromNow: replanFromNow,
  priorPlan: priorPlan,
  airportLocations: _locations(),
  weights: weights,
  preTravelDays: preTravelDays,
  targetMode: targetMode,
);

/// Independent test-side replication of the Module 5 rate-limited target-shift
/// ramp (hours): <=1 h/day pre-departure and <=1.5 h/day post-departure.
double _targetDeltaHAt(
  SolverInput input,
  int tMs, {
  SolverTargetMode? modeOverride,
  double? solvedDeltaPhiRad,
}) {
  final mode = modeOverride ?? input.targetMode;
  final legs = input.legs;
  final homeOffset = legs.first.depTzOffsetMin;
  final turnaround = describeTurnaround(legs);
  final preDays = input.profile.usePreTravel ? input.preTravelDays : 0;
  final horizonStart = effectiveHorizonStartMs(input);
  final shiftStart = math.max(legs.first.depUtcMs - preDays * _dayMs, horizonStart);
  final departureMs = legs.first.depUtcMs;
  final double deltaPhi;
  if (mode == SolverTargetMode.finalDestination) {
    deltaPhi = solvedDeltaPhiRad ?? shortestShiftDeltaPhi(homeOffset, legs.last.arrTzOffsetMin);
  } else if (mode == SolverTargetMode.homeAnchor) {
    return 0;
  } else {
    if (turnaround == null) {
      throw ArgumentError('shiftExcursion requires a turnaround');
    }
    deltaPhi = turnaround.destinationDeltaPhi;
  }
  final deltaH = deltaPhi.abs() * 12 / math.pi;
  if (deltaH < 1e-9) {
    return 0;
  }
  final signH = deltaPhi * 12 / math.pi / deltaH;
  if (mode == SolverTargetMode.finalDestination) {
    final allowed = cumulativeAllowedShiftH(
      tMs: tMs,
      startMs: shiftStart,
      departureMs: departureMs,
    );
    return signH * math.min(deltaH, allowed);
  }
  final returnDep = turnaround!.returnDepartureMs;
  if (tMs <= returnDep) {
    final up = cumulativeAllowedShiftH(tMs: tMs, startMs: shiftStart, departureMs: departureMs);
    return signH * math.min(deltaH, up);
  }
  final peak = cumulativeAllowedShiftH(
    tMs: returnDep,
    startMs: shiftStart,
    departureMs: departureMs,
  );
  final upPeak = math.min(deltaH, peak);
  final down = cumulativeAllowedShiftH(tMs: tMs, startMs: returnDep, departureMs: returnDep);
  return signH * math.max(0, upPeak - math.min(upPeak, down));
}

bool _slotInOpportunity(
  SolverInput input,
  int slotStartMs, {
  SolverTargetMode? mode,
  double? solvedDeltaPhiRad,
}) {
  final profile = input.profile;
  final budget = sleepBudgetForWindow(
    sleepStartMin: profile.sleepStartMin,
    sleepEndMin: profile.sleepEndMin,
  );
  final deltaH = _targetDeltaHAt(
    input,
    slotStartMs,
    modeOverride: mode,
    solvedDeltaPhiRad: solvedDeltaPhiRad,
  );
  return isInSleepOpportunity(
    slotMidMs: slotStartMs + _slotMs ~/ 2,
    homeOffsetMin: input.legs.first.depTzOffsetMin,
    sleepStartMin: profile.sleepStartMin,
    targetSleepMin: budget.targetSleepMin,
    targetDeltaH: deltaH,
  );
}

(double, double) _groundCoords(SolverInput input, int startMs) {
  final legs = input.legs;
  AirportLocation locOf(String iata) => input.airportLocations[iata]!;
  if (startMs < legs.first.depUtcMs) {
    final origin = locOf(legs.first.originIata);
    return (origin.lat, origin.lon);
  }
  for (var i = 0; i < legs.length; i++) {
    final leg = legs[i];
    if (startMs < leg.depUtcMs && i > 0) {
      final dest = locOf(legs[i - 1].destIata);
      return (dest.lat, dest.lon);
    }
    if (startMs < leg.arrUtcMs) {
      final origin = locOf(leg.originIata);
      final dest = locOf(leg.destIata);
      final frac = (startMs - leg.depUtcMs) / (leg.arrUtcMs - leg.depUtcMs);
      return (
        origin.lat + (dest.lat - origin.lat) * frac,
        origin.lon + (dest.lon - origin.lon) * frac,
      );
    }
  }
  final dest = locOf(legs.last.destIata);
  return (dest.lat, dest.lon);
}

ContextEnv _slotEnv(SolverInput input, int startMs) {
  final (lat, lon) = _groundCoords(input, startMs);
  return ContextMask.forSlot(
    slotUtc: DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true),
    legs: input.legs,
    lat: lat,
    lon: lon,
  );
}

List<ActionBlock> _primary(PlanResult plan) =>
    plan.blocks.where((b) => b.priority == 1).toList()
      ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));

typedef _SlotInfo = ({int startMs, ActionType type, ContextEnv env});

List<_SlotInfo> _primarySlots(PlanResult plan) {
  final slots = <_SlotInfo>[];
  for (final block in _primary(plan)) {
    for (var t = block.startUtcMs; t < block.endUtcMs; t += _slotMs) {
      slots.add((startMs: t, type: block.type, env: block.contextEnv));
    }
  }
  return slots;
}

/// Asserts every primary block is single-context over its own 15-minute slots
/// and its `contextEnv` matches the `ContextMask` value at every slot.
void _expectContextUniformPrimaries(PlanResult plan, SolverInput input) {
  for (final block in plan.blocks.where((b) => b.priority == 1)) {
    expect(
      (block.endUtcMs - block.startUtcMs) % _slotMs,
      0,
      reason: '${block.type.dbValue} block at ${block.startUtcMs} off slot grid',
    );
    for (var t = block.startUtcMs; t < block.endUtcMs; t += _slotMs) {
      final expected = _slotEnv(input, t);
      expect(
        block.contextEnv,
        expected,
        reason:
            '${block.type.dbValue} block at ${block.startUtcMs} slot $t is '
            '${expected.dbValue}, block context is ${block.contextEnv.dbValue}',
      );
    }
  }
}

int _sameActionContextSplits(PlanResult plan) {
  final prim = _primary(plan);
  var splits = 0;
  for (var i = 1; i < prim.length; i++) {
    final prev = prim[i - 1];
    final cur = prim[i];
    if (prev.type == cur.type &&
        prev.endUtcMs == cur.startUtcMs &&
        prev.contextEnv != cur.contextEnv) {
      splits++;
    }
  }
  return splits;
}

/// Fragment invariant (I2): no priority-1 action run shorter than 60 min
/// except NAP (15-min power or 75-min recovery), coalescing adjacent same-action blocks split
/// only by a context change.
void _expectNoShortPrimaryFragments(PlanResult plan) {
  final prim = _primary(plan);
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

bool _isSleeping(ActionType type) => type == ActionType.sleep || type == ActionType.nap;

int _maxContinuousSleepSlots(List<_SlotInfo> slots) {
  var best = 0;
  var run = 0;
  for (final slot in slots) {
    if (slot.type == ActionType.sleep) {
      run++;
      if (run > best) best = run;
    } else {
      run = 0;
    }
  }
  return best;
}

int _maxRollingSleepSlots(List<_SlotInfo> slots) {
  var best = 0;
  var count = 0;
  for (var i = 0; i < slots.length; i++) {
    if (_isSleeping(slots[i].type)) count++;
    if (i >= rollingSleepWindowSlots && _isSleeping(slots[i - rollingSleepWindowSlots].type)) {
      count--;
    }
    if (count > best) best = count;
  }
  return best;
}

double _minStableWindowSleepH(List<_SlotInfo> slots, int startMs, int endMs) {
  if (slots.isEmpty) return 0;
  final horizonStart = slots.first.startMs;
  final sleeping = [
    for (final s in slots)
      if (_isSleeping(s.type)) 1 else 0,
  ];
  final prefix = <int>[0];
  for (final value in sleeping) {
    prefix.add(prefix.last + value);
  }
  var minSlots = 1 << 30;
  for (var windowStart = startMs; windowStart + _dayMs <= endMs; windowStart += _slotMs) {
    final firstIdx = (windowStart - horizonStart) ~/ _slotMs;
    final lastIdx = firstIdx + rollingSleepWindowSlots;
    if (firstIdx < 0 || lastIdx > slots.length) continue;
    final count = prefix[lastIdx] - prefix[firstIdx];
    if (count < minSlots) minSlots = count;
  }
  return minSlots == 1 << 30 ? 0 : minSlots * 0.25;
}

void _expectSleepSanity(PlanResult plan, SolverInput input, {SolverTargetMode? modeOverride}) {
  validatePlanResult(plan, input);
  final budget = sleepBudgetForWindow(
    sleepStartMin: input.profile.sleepStartMin,
    sleepEndMin: input.profile.sleepEndMin,
  );
  final slots = _primarySlots(plan);
  final mode = modeOverride ?? input.targetMode;
  for (final slot in slots) {
    if (slot.type == ActionType.sleep || slot.type == ActionType.nap) {
      expect(
        ContextMask.sleepForbidden(slot.env),
        isFalse,
        reason: '${slot.type} in forbidden context ${slot.env} at ${slot.startMs}',
      );
    }
    if (slot.type == ActionType.sleep) {
      final allowed =
          _slotInOpportunity(
            input,
            slot.startMs,
            mode: mode,
            solvedDeltaPhiRad: plan.solvedDeltaPhiRad,
          ) ||
          slot.env == ContextEnv.inFlight;
      expect(allowed, isTrue, reason: 'SLEEP outside opportunity/in-flight at ${slot.startMs}');
    }
  }
  expect(
    _maxContinuousSleepSlots(slots),
    lessThanOrEqualTo(budget.maxContinuousSleepSlots),
    reason: 'continuous sleep cap exceeded',
  );
  expect(
    _maxRollingSleepSlots(slots),
    lessThanOrEqualTo(budget.maxRolling24hSleepSlots),
    reason: 'rolling 24h sleep cap exceeded',
  );
  for (final block in plan.blocks.where((b) => b.type == ActionType.sleep)) {
    expect(block.guidanceCode, sleepDarkFallbackGuidance);
    expect(block.targetLuxMin, 0);
    expect(block.targetLuxMax, 0);
  }
}

const _validLux = 100;

ActionBlock _blockOf(
  ActionBlock base,
  ActionType type, {
  required int startUtcMs,
  required int endUtcMs,
  required ContextEnv contextEnv,
}) => ActionBlock(
  startUtcMs: startUtcMs,
  endUtcMs: endUtcMs,
  type: type,
  contextEnv: contextEnv,
  guidanceCode: switch (type) {
    ActionType.sleep => sleepDarkFallbackGuidance,
    ActionType.nap => napGuidance,
    ActionType.neutral => 'neutral',
    _ => 'seek_light',
  },
  targetLuxMin: type == ActionType.sleep || type == ActionType.nap ? 0 : base.targetLuxMin,
  targetLuxMax: type == ActionType.sleep || type == ActionType.nap ? 0 : base.targetLuxMax,
);

PlanResult _syntheticNeutralPlan(SolverInput input) {
  final start = effectiveHorizonStartMs(input);
  final end = effectiveHorizonEndMs(input);
  final blocks = <ActionBlock>[];
  for (var t = start; t < end; t += _slotMs) {
    blocks.add(
      ActionBlock(
        startUtcMs: t,
        endUtcMs: t + _slotMs,
        type: ActionType.neutral,
        contextEnv: _slotEnv(input, t),
        guidanceCode: 'neutral',
        targetLuxMin: _validLux,
        targetLuxMax: _validLux,
      ),
    );
  }
  return PlanResult(blocks: blocks, checkpoints: const [], strategy: Strategy.shiftDelay);
}

int _slotIndexAt(SolverInput input, int startMs) =>
    (startMs - effectiveHorizonStartMs(input)) ~/ _slotMs;

PlanResult _replaceSlots(
  SolverInput input,
  PlanResult base,
  Iterable<int> indices,
  ActionType type,
) {
  final blocks = List<ActionBlock>.of(base.blocks);
  for (final index in indices) {
    final baseBlock = blocks[index];
    blocks[index] = _blockOf(
      baseBlock,
      type,
      startUtcMs: baseBlock.startUtcMs,
      endUtcMs: baseBlock.endUtcMs,
      contextEnv: baseBlock.contextEnv,
    );
  }
  return PlanResult(blocks: blocks, checkpoints: const [], strategy: base.strategy);
}

SolverInput _dayInput() => _input(
  profile: _profile(sleepStartMin: 0, sleepEndMin: 480, usePreTravel: false),
  legs: [_leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 9), 0, 0)],
  nowUtcMs: _ms(DateTime.utc(2026, 12, 19, 8)),
);

SolverInput _longFlightInput() => _input(
  profile: _profile(sleepStartMin: 0, sleepEndMin: 480, usePreTravel: false),
  legs: [_leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 20), DateTime.utc(2026, 12, 21, 8), 0, 0)],
  nowUtcMs: _ms(DateTime.utc(2026, 12, 20, 18)),
);

SolverInput _transitInput() => _input(
  profile: _profile(sleepStartMin: 0, sleepEndMin: 480),
  legs: [_leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 9), 0, 0)],
  nowUtcMs: _ms(DateTime.utc(2026, 12, 18, 8)),
  preTravelDays: 1,
);

void main() {
  const solver = CircadianBeamSolver();

  group('validatePlanResult synthetic checks', () {
    test('accepts a valid neutral tiling plan', () {
      final input = _dayInput();
      validatePlanResult(_syntheticNeutralPlan(input), input);
    });

    test('rejects SLEEP outside the shifted opportunity', () {
      final input = _dayInput();
      final base = _syntheticNeutralPlan(input);
      final noon = _ms(DateTime.utc(2026, 12, 20, 12));
      final bad = _replaceSlots(input, base, [_slotIndexAt(input, noon)], ActionType.sleep);
      expect(() => validatePlanResult(bad, input), throwsA(isA<PlanInvariantError>()));
    });

    test('rejects continuous SLEEP over the max-continuous cap', () {
      final input = _longFlightInput();
      final base = _syntheticNeutralPlan(input);
      // Slots 2..40 lie inside pure IN_FLIGHT [20:30, 06:15) = 39 continuous
      // 15-min slots (> maxContinuousSleepSlots = 38).
      final indices = [for (var i = 2; i <= 40; i++) i];
      final bad = _replaceSlots(input, base, indices, ActionType.sleep);
      expect(
        () => validatePlanResult(bad, input),
        throwsA(
          isA<PlanInvariantError>().having((e) => e.message, 'message', contains('continuous')),
        ),
      );
    });

    test('rejects rolling 24 h sleep over the cap', () {
      final input = _longFlightInput();
      final base = _syntheticNeutralPlan(input);
      // Two IN_FLIGHT runs (21 + 20 = 41 > maxRolling24hSleepSlots = 40),
      // each under maxContinuousSleepSlots (38).
      final indices = [for (var i = 2; i <= 22; i++) i, for (var i = 24; i <= 43; i++) i];
      final bad = _replaceSlots(input, base, indices, ActionType.sleep);
      expect(
        () => validatePlanResult(bad, input),
        throwsA(isA<PlanInvariantError>().having((e) => e.message, 'message', contains('rolling'))),
      );
    });

    test('rejects SLEEP in transit/takeoff context', () {
      final input = _transitInput();
      final base = _syntheticNeutralPlan(input);
      final transitSlot = _ms(DateTime.utc(2026, 12, 20, 6));
      final bad = _replaceSlots(input, base, [_slotIndexAt(input, transitSlot)], ActionType.sleep);
      expect(
        () => validatePlanResult(bad, input),
        throwsA(
          isA<PlanInvariantError>().having((e) => e.message, 'message', contains('forbidden')),
        ),
      );
    });

    test('rejects tiling gaps and overlaps', () {
      final input = _dayInput();
      final base = _syntheticNeutralPlan(input);
      final gapBlocks = List<ActionBlock>.of(base.blocks)..removeAt(5);
      expect(
        () => validatePlanResult(
          PlanResult(blocks: gapBlocks, checkpoints: const [], strategy: base.strategy),
          input,
        ),
        throwsA(isA<PlanInvariantError>()),
      );
      final overlapBlocks = List<ActionBlock>.of(base.blocks);
      final b = overlapBlocks[5];
      overlapBlocks[5] = _blockOf(
        b,
        b.type,
        startUtcMs: b.startUtcMs,
        endUtcMs: b.endUtcMs + _slotMs,
        contextEnv: b.contextEnv,
      );
      expect(
        () => validatePlanResult(
          PlanResult(blocks: overlapBlocks, checkpoints: const [], strategy: base.strategy),
          input,
        ),
        throwsA(isA<PlanInvariantError>()),
      );
    });

    test('rejects SLEEP and NAP in Home-Anchor destination business hours', () {
      final fixture = goldenFixtures.firstWhere((f) => f.name == 'lhr_sfo_quick_turnaround_anchor');
      final anchorInput = solverInputWithTargetMode(
        fixture.buildInput(),
        SolverTargetMode.homeAnchor,
      );
      final base = _syntheticNeutralPlan(anchorInput);
      // 01:00 UTC on 2026-12-21 is 17:00 at SFO (business hours) and 01:00
      // home, i.e. inside both the destination business window and the
      // home-locked sleep opportunity; the hard exclusion must win.
      final t = _ms(DateTime.utc(2026, 12, 21, 1));
      expect(_slotInOpportunity(anchorInput, t, mode: SolverTargetMode.homeAnchor), isTrue);
      final index = _slotIndexAt(anchorInput, t);
      for (final type in [ActionType.sleep, ActionType.nap]) {
        final bad = _replaceSlots(anchorInput, base, [index], type);
        expect(
          () => validatePlanResult(bad, anchorInput),
          throwsA(
            isA<PlanInvariantError>().having((e) => e.message, 'message', contains('business')),
          ),
        );
      }
    });

    test('rejects a primary block spanning a context change', () {
      final input = _longFlightInput();
      final base = _syntheticNeutralPlan(input);
      // Slot 1 is TAKEOFF_LANDING [20:15, 20:30) and slot 2 is IN_FLIGHT [20:30, 20:45).
      final first = base.blocks[1];
      final second = base.blocks[2];
      final blocks = List<ActionBlock>.of(base.blocks);
      blocks[1] = ActionBlock(
        startUtcMs: first.startUtcMs,
        endUtcMs: second.endUtcMs,
        type: ActionType.neutral,
        contextEnv: first.contextEnv,
        guidanceCode: 'neutral',
        targetLuxMin: _validLux,
        targetLuxMax: _validLux,
      );
      blocks.removeAt(2);
      expect(
        () => validatePlanResult(
          PlanResult(blocks: blocks, checkpoints: const [], strategy: base.strategy),
          input,
        ),
        throwsA(isA<PlanInvariantError>().having((e) => e.message, 'message', contains('context'))),
      );
    });
  });

  group('validatePlanResult target-mode inference', () {
    test('rejects mislabelled quickTurnaroundAnchor on a non-turnaround input', () {
      final input = _input(
        legs: [
          _leg(
            'LHR',
            'JFK',
            DateTime.utc(2026, 12, 20, 8),
            DateTime.utc(2026, 12, 20, 16),
            0,
            -300,
          ),
        ],
        nowUtcMs: _ms(DateTime.utc(2026, 12, 17, 8)),
      );
      final base = _syntheticNeutralPlan(input);
      // After the ramp completes, home 23:00-07:00 UTC lies outside the
      // shifted +5 h destination opportunity (04:00-12:00 UTC).
      final homeWindowSlot = _ms(DateTime.utc(2026, 12, 23, 2));
      final bad = _replaceSlots(input, base, [
        _slotIndexAt(input, homeWindowSlot),
      ], ActionType.sleep);
      final mislabelled = PlanResult(
        blocks: bad.blocks,
        checkpoints: const [],
        strategy: Strategy.quickTurnaroundAnchor,
      );
      expect(() => validatePlanResult(mislabelled, input), throwsA(isA<PlanInvariantError>()));
      // Explicit homeAnchor mode is allowed for the same plan.
      validatePlanResult(
        mislabelled,
        solverInputWithTargetMode(input, SolverTargetMode.homeAnchor),
      );
    });
  });

  group('PostPass sleep policy enforcement', () {
    const budget = SleepBudget(
      targetSleepMin: 480,
      maxContinuousSleepSlots: 38,
      maxRolling24hSleepSlots: 40,
    );

    test('smoothing never flips to SLEEP where sleepAllowed or opportunity is false', () {
      final actions = [
        ActionType.sleep,
        ActionType.sleep,
        ActionType.seekLight,
        ActionType.avoidLight,
        ActionType.avoidLight,
      ];
      final contexts = List.filled(5, ContextEnv.groundNight);
      final allowed = List.filled(5, true);
      final opp = List.filled(5, true);

      final blockedAllowed = PostPass.smoothPrimary(
        actions: actions,
        contexts: contexts,
        sleepAllowed: List<bool>.of(allowed)..[2] = false,
        inSleepOpportunity: opp,
        sleepBudget: budget,
      );
      expect(blockedAllowed[2], isNot(ActionType.sleep));

      final blockedOpp = PostPass.smoothPrimary(
        actions: actions,
        contexts: contexts,
        sleepAllowed: allowed,
        inSleepOpportunity: List<bool>.of(opp)..[2] = false,
        sleepBudget: budget,
      );
      expect(blockedOpp[2], isNot(ActionType.sleep));
    });

    test('smoothing never extends SLEEP past the continuous cap', () {
      final actions = <ActionType>[
        for (var i = 0; i < 38; i++) ActionType.sleep,
        ActionType.seekLight,
        for (var i = 0; i < 3; i++) ActionType.avoidLight,
      ];
      final result = PostPass.smoothPrimary(
        actions: actions,
        contexts: List.filled(actions.length, ContextEnv.groundNight),
        sleepAllowed: List.filled(actions.length, true),
        inSleepOpportunity: List.filled(actions.length, true),
        sleepBudget: budget,
      );
      expect(result[38], isNot(ActionType.sleep));
    });

    test('smoothing never extends rolling 24 h SLEEP past the cap', () {
      const capBudget = SleepBudget(
        targetSleepMin: 480,
        maxContinuousSleepSlots: 38,
        maxRolling24hSleepSlots: 40,
      );
      final actions = <ActionType>[
        for (var i = 0; i < 4; i++) ActionType.sleep,
        for (var i = 0; i < 20; i++) ActionType.avoidLight,
        for (var i = 0; i < 36; i++) ActionType.sleep,
        ActionType.seekLight,
        for (var i = 0; i < 4; i++) ActionType.avoidLight,
      ];
      final result = PostPass.smoothPrimary(
        actions: actions,
        contexts: List.filled(actions.length, ContextEnv.groundNight),
        sleepAllowed: List.filled(actions.length, true),
        inSleepOpportunity: List.filled(actions.length, true),
        sleepBudget: capBudget,
      );
      expect(result[60], isNot(ActionType.sleep));
    });

    test('insertNaps counts existing SLEEP/NAP toward rolling 24 h cap', () {
      const t0 = 0;
      final starts = [for (var i = 0; i < 48; i++) t0 + i * _slotMs];
      final actions = <ActionType>[
        for (var i = 0; i < 48; i++)
          if (i < 10 || (i >= 13 && i < 23))
            ActionType.sleep
          else if (i >= 31)
            ActionType.avoidLight
          else
            ActionType.neutral,
      ];
      final s = [
        for (var i = 0; i < 48; i++)
          if (i == 25) 0.9 else 0.1,
      ];
      final result = PostPass.insertNaps(
        actions: actions,
        contexts: List.filled(48, ContextEnv.groundNight),
        slotStartsMs: starts,
        sleepPressureAtSlotStart: s,
        sleepAllowed: List.filled(48, true),
        inSleepOpportunity: List.filled(48, true),
        sleepBudget: budget,
      );
      expect(result, actions, reason: 'rolling 24 h cap would be exceeded by a nap');
    });
  });

  group('SolverWeights sleep weights', () {
    test('defaults and validation', () {
      const defaults = SolverWeights();
      expect(defaults.wakeInOpportunity, 0.5);
      expect(defaults.oversleep, 4.0);
      final baseInput = _dayInput();
      expect(
        () => SolverInput(
          profile: baseInput.profile,
          legs: baseInput.legs,
          nowUtcMs: baseInput.nowUtcMs,
          replanFromNow: false,
          airportLocations: baseInput.airportLocations,
          weights: const SolverWeights(wakeInOpportunity: -0.1),
        ),
        throwsArgumentError,
      );
      expect(
        () => SolverInput(
          profile: baseInput.profile,
          legs: baseInput.legs,
          nowUtcMs: baseInput.nowUtcMs,
          replanFromNow: false,
          airportLocations: baseInput.airportLocations,
          weights: const SolverWeights(oversleep: double.infinity),
        ),
        throwsArgumentError,
      );
    });
  });

  group('canonical fixtures sleep sanitation', () {
    late SolverInput blrInput;
    late PlanResult blrPlan;
    late SolverInput anchorInput;
    late PlanResult anchorPlan;

    setUpAll(() {
      final blrFixture = goldenFixtures.firstWhere((f) => f.name == 'blr_sfo_advance');
      blrInput = blrFixture.buildInput();
      blrPlan = solveTrip(blrInput).stitchedPlan;
      final anchorFixture = goldenFixtures.firstWhere(
        (f) => f.name == 'lhr_sfo_quick_turnaround_anchor',
      );
      anchorInput = anchorFixture.buildInput();
      anchorPlan = solveTrip(anchorInput).stitchedPlan;
    });

    test('BLR->SFO has bounded SLEEP within opportunity and passes validator', () {
      _expectSleepSanity(blrPlan, blrInput);
      final budget = sleepBudgetForWindow(
        sleepStartMin: blrInput.profile.sleepStartMin,
        sleepEndMin: blrInput.profile.sleepEndMin,
      );
      final slots = _primarySlots(blrPlan);
      final maxMs = _maxContinuousSleepSlots(slots) * _slotMs;
      expect(maxMs, lessThanOrEqualTo(budget.maxContinuousSleepMs));
      expect(_maxRollingSleepSlots(slots), lessThanOrEqualTo(budget.maxRolling24hSleepSlots));
      expect(
        slots.where((s) => s.type == ActionType.sleep && s.env == ContextEnv.inFlight),
        isNotEmpty,
      );
    });

    test('LHR->SFO quick-turnaround anchor has no oversized sleep and passes validator', () {
      expect(anchorPlan.strategy, Strategy.quickTurnaroundAnchor);
      final exactAnchorInput = solverInputWithTargetMode(anchorInput, SolverTargetMode.homeAnchor);
      validatePlanResult(anchorPlan, exactAnchorInput);
      _expectSleepSanity(anchorPlan, exactAnchorInput);
      final budget = sleepBudgetForWindow(
        sleepStartMin: anchorInput.profile.sleepStartMin,
        sleepEndMin: anchorInput.profile.sleepEndMin,
      );
      final slots = _primarySlots(anchorPlan);
      final maxMs = _maxContinuousSleepSlots(slots) * _slotMs;
      expect(maxMs, lessThanOrEqualTo(budget.maxContinuousSleepMs));
      expect(_maxRollingSleepSlots(slots), lessThanOrEqualTo(budget.maxRolling24hSleepSlots));
    });

    test('facade outputs validate exact-mode and via inferred facade mode', () {
      final exactAnchorInput = solverInputWithTargetMode(anchorInput, SolverTargetMode.homeAnchor);
      final shiftInput = solverInputWithTargetMode(anchorInput, SolverTargetMode.shiftExcursion);
      validatePlanResult(anchorPlan, exactAnchorInput);
      validatePlanResult(anchorPlan, anchorInput);
      expect(() => validatePlanResult(anchorPlan, shiftInput), throwsA(isA<PlanInvariantError>()));
      final evaluation = compareQuickTurnaround(anchorInput);
      validatePlanResult(evaluation.shiftPlan!, shiftInput);
      validatePlanResult(evaluation.shiftPlan!, anchorInput);
      expect(
        () => validatePlanResult(evaluation.shiftPlan!, exactAnchorInput),
        throwsA(isA<PlanInvariantError>()),
      );
      validatePlanResult(evaluation.anchorPlan!, exactAnchorInput);
      validatePlanResult(evaluation.anchorPlan!, anchorInput);
    });

    test('both QT candidates validate and anchor has no destination business sleep', () {
      final evaluation = compareQuickTurnaround(anchorInput);
      final shiftInput = solverInputWithTargetMode(anchorInput, SolverTargetMode.shiftExcursion);
      final anchorModeInput = solverInputWithTargetMode(anchorInput, SolverTargetMode.homeAnchor);
      validatePlanResult(evaluation.shiftPlan!, shiftInput);
      validatePlanResult(evaluation.anchorPlan!, anchorModeInput);
      final shape = describeTurnaround(anchorInput.legs)!;
      final slotsByStart = {for (final s in _primarySlots(evaluation.anchorPlan!)) s.startMs: s};
      var checked = 0;
      for (var t = shape.outboundArrivalMs; t < shape.returnDepartureMs; t += _slotMs) {
        final local = ((t + shape.destinationOffsetMin * 60000) ~/ 60000) % 1440;
        final minute = local < 0 ? local + 1440 : local;
        if (minute < 540 || minute >= 1080) {
          continue;
        }
        checked++;
        expect(
          slotsByStart[t]!.type,
          isNot(anyOf(ActionType.sleep, ActionType.nap)),
          reason: 'slot $t local $minute',
        );
      }
      expect(checked, greaterThan(0));
    });
  });

  group('context-uniform primary block emission', () {
    test('every golden fixture has uniform blocks matching ContextMask', () {
      for (final fixture in goldenFixtures) {
        final input = fixture.buildInput();
        final plan = solveTrip(input).stitchedPlan;
        _expectContextUniformPrimaries(plan, input);
        _expectNoShortPrimaryFragments(plan);
      }
    });

    test('same-action runs crossing a context boundary emit separate uniform blocks', () {
      final fixture = goldenFixtures.firstWhere((f) => f.name == 'lhr_sfo_quick_turnaround_anchor');
      final input = fixture.buildInput();
      final plan = solveTrip(input).stitchedPlan;
      _expectContextUniformPrimaries(plan, input);
      expect(
        _sameActionContextSplits(plan),
        greaterThan(0),
        reason: 'expected same-action primary blocks split at context boundaries',
      );
      _expectNoShortPrimaryFragments(plan);
    });
  });

  group('polar night and midnight sun scenarios', () {
    test('LHR->TOS December polar night has bounded daily sleep within opportunity', () {
      final input = _input(
        legs: [
          _leg('LHR', 'TOS', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 12), 0, 60),
        ],
        nowUtcMs: _ms(DateTime.utc(2026, 12, 17, 8)),
      );
      final plan = solver.solve(input);
      _expectSleepSanity(plan, input);
      final budget = sleepBudgetForWindow(
        sleepStartMin: input.profile.sleepStartMin,
        sleepEndMin: input.profile.sleepEndMin,
      );
      final slots = _primarySlots(plan);
      expect(
        _maxContinuousSleepSlots(slots) * _slotMs,
        lessThanOrEqualTo(budget.maxContinuousSleepMs),
      );
      final arrival = input.legs.last.arrUtcMs;
      final minH = _minStableWindowSleepH(
        slots,
        arrival + 2 * _dayMs,
        effectiveHorizonEndMs(input),
      );
      expect(minH, greaterThanOrEqualTo(4.0), reason: 'polar night sleep collapse $minH h/day');
      expect(minH, lessThanOrEqualTo(budget.maxRolling24hSleepMs / _hourMs));
    });

    test('LHR->LYR June midnight sun has bounded daily sleep within opportunity', () {
      final input = _input(
        legs: [
          _leg('LHR', 'LYR', DateTime.utc(2026, 6, 18, 8), DateTime.utc(2026, 6, 18, 12), 0, 120),
        ],
        nowUtcMs: _ms(DateTime.utc(2026, 6, 15, 8)),
      );
      final plan = solver.solve(input);
      _expectSleepSanity(plan, input);
      final budget = sleepBudgetForWindow(
        sleepStartMin: input.profile.sleepStartMin,
        sleepEndMin: input.profile.sleepEndMin,
      );
      final slots = _primarySlots(plan);
      expect(
        _maxContinuousSleepSlots(slots) * _slotMs,
        lessThanOrEqualTo(budget.maxContinuousSleepMs),
      );
      final arrival = input.legs.last.arrUtcMs;
      final minH = _minStableWindowSleepH(
        slots,
        arrival + 2 * _dayMs,
        effectiveHorizonEndMs(input),
      );
      expect(minH, greaterThanOrEqualTo(4.0), reason: 'midnight sun sleep starvation $minH h/day');
      expect(minH, lessThanOrEqualTo(budget.maxRolling24hSleepMs / _hourMs));
    });
  });

  group('profile variants', () {
    final cases = <String, ProfileSnapshot>{
      '4 h sleeper': _profile(sleepEndMin: 180),
      '12 h sleeper': _profile(sleepStartMin: 1320, sleepEndMin: 600),
      'night-shift 09:00-17:00 sleeper': _profile(sleepStartMin: 540, sleepEndMin: 1020),
      'extreme morning': _profile(chronotype: Chronotype.extremeMorning),
      'extreme evening': _profile(chronotype: Chronotype.extremeEvening),
    };

    for (final entry in cases.entries) {
      test('${entry.key} follows shifted opportunity and caps', () {
        final input = _input(
          profile: entry.value,
          legs: [
            _leg(
              'LHR',
              'JFK',
              DateTime.utc(2026, 12, 20, 8),
              DateTime.utc(2026, 12, 20, 16),
              0,
              -300,
            ),
          ],
          nowUtcMs: _ms(DateTime.utc(2026, 12, 17, 8)),
        );
        final plan = solver.solve(input);
        validatePlanResult(plan, input);
        _expectSleepSanity(plan, input);
        final budget = sleepBudgetForWindow(
          sleepStartMin: entry.value.sleepStartMin,
          sleepEndMin: entry.value.sleepEndMin,
        );
        final slots = _primarySlots(plan);
        expect(slots.where((s) => s.type == ActionType.sleep), isNotEmpty);
        expect(_maxContinuousSleepSlots(slots), lessThanOrEqualTo(budget.maxContinuousSleepSlots));
        expect(_maxRollingSleepSlots(slots), lessThanOrEqualTo(budget.maxRolling24hSleepSlots));
        if (entry.key.startsWith('night-shift')) {
          expect(
            slots.any((s) => s.type == ActionType.sleep && s.env == ContextEnv.groundDay),
            isTrue,
            reason: 'daytime sleeper should sleep during ground day',
          );
        }
      });
    }

    test('invalid windows throw ArgumentError', () {
      for (final bad in [
        _profile(sleepStartMin: 0, sleepEndMin: 239),
        _profile(sleepStartMin: 0, sleepEndMin: 1439),
        _profile(sleepStartMin: 420),
      ]) {
        expect(
          () => _input(
            profile: bad,
            legs: [
              _leg(
                'LHR',
                'JFK',
                DateTime.utc(2026, 12, 20, 8),
                DateTime.utc(2026, 12, 20, 16),
                0,
                -300,
              ),
            ],
            nowUtcMs: _ms(DateTime.utc(2026, 12, 17, 8)),
          ),
          throwsArgumentError,
        );
      }
    });
  });

  group('red-eye and overnight in-flight rest', () {
    test('JFK->LHR red-eye allows bounded in-flight SLEEP and no transit sleep', () {
      final dep = DateTime.utc(2026, 12, 21, 4);
      final input = _input(
        legs: [_leg('JFK', 'LHR', dep, DateTime.utc(2026, 12, 21, 10, 30), -300, 0)],
        nowUtcMs: _ms(dep.subtract(const Duration(days: 3))),
      );
      final plan = solver.solve(input);
      _expectSleepSanity(plan, input);
      final slots = _primarySlots(plan);
      for (final slot in slots.where((s) => s.type == ActionType.sleep)) {
        final env = _slotEnv(input, slot.startMs);
        expect(ContextMask.sleepForbidden(env), isFalse, reason: 'SLEEP in $env');
      }
      expect(
        slots.where((s) => s.type == ActionType.sleep && s.env == ContextEnv.inFlight),
        isNotEmpty,
        reason: 'expected in-flight rest on an overnight red-eye',
      );
    });

    test('BLR->SFO overnight long-haul has bounded in-flight rest', () {
      final input = _input(
        legs: [
          _leg(
            'BLR',
            'SFO',
            DateTime.utc(2026, 12, 20, 9, 30),
            DateTime.utc(2026, 12, 21, 1, 30),
            330,
            -480,
          ),
        ],
        nowUtcMs: _ms(DateTime.utc(2026, 12, 17, 9, 30)),
      );
      final plan = solver.solve(input);
      _expectSleepSanity(plan, input);
      final slots = _primarySlots(plan);
      for (final slot in slots.where((s) => s.type == ActionType.sleep)) {
        final env = _slotEnv(input, slot.startMs);
        expect(ContextMask.sleepForbidden(env), isFalse, reason: 'SLEEP in $env');
      }
      expect(
        slots.where((s) => s.type == ActionType.sleep && s.env == ContextEnv.inFlight),
        isNotEmpty,
        reason: 'expected in-flight rest on an overnight long-haul',
      );
    });
  });

  group('validatePlanResult structural and overlay rejections', () {
    ActionBlock overlayBlock({
      required ActionType type,
      required int startMs,
      required ContextEnv env,
      int? endMs,
      int priority = 2,
      double? doseMgMin,
      double? doseMgMax,
      MelatoninMode? mode,
    }) => ActionBlock(
      startUtcMs: startMs,
      endUtcMs: endMs ?? startMs,
      type: type,
      contextEnv: env,
      guidanceCode: 'overlay',
      priority: priority,
      doseMgMin: doseMgMin,
      doseMgMax: doseMgMax,
      melatoninMode: mode,
    );

    PlanResult withBlocks(PlanResult base, List<ActionBlock> changes, {int? dropIndex}) {
      final blocks = List<ActionBlock>.of(base.blocks);
      if (dropIndex != null) {
        blocks.removeAt(dropIndex);
      }
      for (final entry in changes.indexed) {
        final index = entry.$1;
        if (index < blocks.length) {
          blocks[index] = entry.$2;
        }
      }
      return PlanResult(blocks: blocks, checkpoints: const [], strategy: base.strategy);
    }

    PlanResult withOverlays(PlanResult base, List<ActionBlock> overlays) => PlanResult(
      blocks: [...base.blocks, ...overlays],
      checkpoints: const [],
      strategy: base.strategy,
    );

    test('rejects invalid priority, empty plan, malformed primary and lux fields', () {
      final input = _dayInput();
      final base = _syntheticNeutralPlan(input);
      final start = effectiveHorizonStartMs(input);
      final env0 = base.blocks.first.contextEnv;

      expect(
        () => validatePlanResult(
          PlanResult(
            blocks: [
              ActionBlock(
                startUtcMs: start,
                endUtcMs: start + _slotMs,
                type: ActionType.neutral,
                contextEnv: env0,
                guidanceCode: 'neutral',
                priority: 3,
                targetLuxMin: _validLux,
                targetLuxMax: _validLux,
              ),
            ],
            checkpoints: const [],
            strategy: base.strategy,
          ),
          input,
        ),
        throwsA(isA<PlanInvariantError>()),
      );
      expect(
        () => validatePlanResult(
          PlanResult(blocks: const [], checkpoints: const [], strategy: base.strategy),
          input,
        ),
        throwsA(isA<PlanInvariantError>()),
      );

      final last = base.blocks.last;
      final longLast = _blockOf(
        last,
        last.type,
        startUtcMs: last.startUtcMs,
        endUtcMs: last.endUtcMs + 1,
        contextEnv: last.contextEnv,
      );
      final mutatedLast = PlanResult(
        blocks: [...base.blocks.sublist(0, base.blocks.length - 1), longLast],
        checkpoints: const [],
        strategy: base.strategy,
      );
      expect(() => validatePlanResult(mutatedLast, input), throwsA(isA<PlanInvariantError>()));
      expect(
        () => validatePlanResult(
          PlanResult(
            blocks: base.blocks.sublist(0, base.blocks.length - 1),
            checkpoints: const [],
            strategy: base.strategy,
          ),
          input,
        ),
        throwsA(isA<PlanInvariantError>()),
      );

      final nonPrimaryType = ActionBlock(
        startUtcMs: start,
        endUtcMs: start + _slotMs,
        type: ActionType.melatonin,
        contextEnv: env0,
        guidanceCode: 'x',
      );
      expect(
        () => validatePlanResult(withBlocks(base, [nonPrimaryType]), input),
        throwsA(isA<PlanInvariantError>()),
      );

      final missingLux = ActionBlock(
        startUtcMs: start,
        endUtcMs: start + _slotMs,
        type: ActionType.neutral,
        contextEnv: env0,
        guidanceCode: 'neutral',
      );
      expect(
        () => validatePlanResult(withBlocks(base, [missingLux]), input),
        throwsA(isA<PlanInvariantError>()),
      );

      final invalidLux = ActionBlock(
        startUtcMs: start,
        endUtcMs: start + _slotMs,
        type: ActionType.neutral,
        contextEnv: env0,
        guidanceCode: 'neutral',
        targetLuxMin: 10,
        targetLuxMax: 5,
      );
      expect(
        () => validatePlanResult(withBlocks(base, [invalidLux]), input),
        throwsA(isA<PlanInvariantError>()),
      );

      final incompleteLux = ActionBlock(
        startUtcMs: start,
        endUtcMs: start + _slotMs,
        type: ActionType.sleep,
        contextEnv: env0,
        guidanceCode: sleepDarkFallbackGuidance,
        targetLuxMin: 0,
      );
      expect(
        () => validatePlanResult(withBlocks(base, [incompleteLux]), input),
        throwsA(isA<PlanInvariantError>()),
      );

      final doseOnPrimary = ActionBlock(
        startUtcMs: start,
        endUtcMs: start + _slotMs,
        type: ActionType.neutral,
        contextEnv: env0,
        guidanceCode: 'neutral',
        targetLuxMin: _validLux,
        targetLuxMax: _validLux,
        doseMgMin: 0.5,
        doseMgMax: 0.5,
      );
      expect(
        () => validatePlanResult(withBlocks(base, [doseOnPrimary]), input),
        throwsA(isA<PlanInvariantError>()),
      );
    });

    test('rejects overlay type, placement, span, context, caffeine, and melatonin violations', () {
      final input = _dayInput();
      final base = _syntheticNeutralPlan(input);
      final start = effectiveHorizonStartMs(input);
      ContextEnv envAt(int t) => _slotEnv(input, t);

      final nonOverlay = overlayBlock(
        type: ActionType.sleep,
        startMs: start,
        endMs: start + _slotMs,
        env: envAt(start),
      );
      expect(
        () => validatePlanResult(withOverlays(base, [nonOverlay]), input),
        throwsA(isA<PlanInvariantError>()),
      );

      final outside = overlayBlock(
        type: ActionType.melatonin,
        startMs: start - _slotMs,
        env: envAt(start),
        doseMgMin: 0.5,
        doseMgMax: 0.5,
      );
      expect(
        () => validatePlanResult(withOverlays(base, [outside]), input),
        throwsA(isA<PlanInvariantError>()),
      );

      final misaligned = overlayBlock(
        type: ActionType.melatonin,
        startMs: start + 1,
        env: envAt(start),
        doseMgMin: 0.5,
        doseMgMax: 0.5,
      );
      expect(
        () => validatePlanResult(withOverlays(base, [misaligned]), input),
        throwsA(isA<PlanInvariantError>()),
      );

      final slot4 = start + 4 * _slotMs;
      final env4 = envAt(slot4);
      final wrongContext = overlayBlock(
        type: ActionType.melatonin,
        startMs: slot4,
        env: env4 == ContextEnv.groundDay ? ContextEnv.groundNight : ContextEnv.groundDay,
        doseMgMin: 0.5,
        doseMgMax: 0.5,
      );
      expect(
        () => validatePlanResult(withOverlays(base, [wrongContext]), input),
        throwsA(isA<PlanInvariantError>()),
      );

      final pointSpan = overlayBlock(
        type: ActionType.melatonin,
        startMs: slot4,
        endMs: slot4 + _slotMs,
        env: env4,
        doseMgMin: 0.5,
        doseMgMax: 0.5,
      );
      expect(
        () => validatePlanResult(withOverlays(base, [pointSpan]), input),
        throwsA(isA<PlanInvariantError>()),
      );

      final intervalSpan = overlayBlock(
        type: ActionType.caffeineOk,
        startMs: slot4,
        endMs: slot4 + _slotMs ~/ 2,
        env: env4,
      );
      expect(
        () => validatePlanResult(withOverlays(base, [intervalSpan]), input),
        throwsA(isA<PlanInvariantError>()),
      );

      final transitSlot = start + 2 * _slotMs;
      final transitMelatonin = overlayBlock(
        type: ActionType.melatonin,
        startMs: transitSlot,
        env: envAt(transitSlot),
        doseMgMin: 0.5,
        doseMgMax: 0.5,
      );
      expect(
        () => validatePlanResult(withOverlays(base, [transitMelatonin]), input),
        throwsA(isA<PlanInvariantError>()),
      );

      final lowDose = overlayBlock(
        type: ActionType.melatonin,
        startMs: slot4,
        env: env4,
        doseMgMin: 0.4,
        doseMgMax: 0.4,
      );
      expect(
        () => validatePlanResult(withOverlays(base, [lowDose]), input),
        throwsA(isA<PlanInvariantError>()),
      );
    });

    test('rejects melatonin spacing/cap and CAFFEINE_OK over non-wake primaries', () {
      final input = _longFlightInput();
      final start = effectiveHorizonStartMs(input);
      ContextEnv envAt(int t) => _slotEnv(input, t);

      final base = _syntheticNeutralPlan(input);
      const sleepStartSlot = 16;
      final sleeping = _replaceSlots(input, base, [
        for (var i = sleepStartSlot; i < sleepStartSlot + 12; i++) i,
      ], ActionType.sleep);
      // Slots 2 and 3 lie in IN_FLIGHT (>2h before sleep at slot 16).
      final slot1 = start + 2 * _slotMs;
      final slot2 = start + 3 * _slotMs;
      final capDose = overlayBlock(
        type: ActionType.melatonin,
        startMs: slot1,
        env: envAt(slot1),
        doseMgMin: 3,
        doseMgMax: 3,
      );
      expect(
        () => validatePlanResult(withOverlays(sleeping, [capDose]), input),
        throwsA(isA<PlanInvariantError>().having((e) => e.message, 'message', contains('0.5 mg'))),
      );

      final spaced1 = overlayBlock(
        type: ActionType.melatonin,
        startMs: slot1,
        env: envAt(slot1),
        doseMgMin: 0.5,
        doseMgMax: 0.5,
      );
      final spaced2 = overlayBlock(
        type: ActionType.melatonin,
        startMs: slot2,
        env: envAt(slot2),
        doseMgMin: 0.5,
        doseMgMax: 0.5,
      );
      expect(
        () => validatePlanResult(withOverlays(base, [spaced1, spaced2]), input),
        throwsA(isA<PlanInvariantError>()),
      );

      final caffeineStart = start + sleepStartSlot * _slotMs;
      final caffeineOverSleep = overlayBlock(
        type: ActionType.caffeineOk,
        startMs: caffeineStart,
        endMs: caffeineStart + _slotMs,
        env: envAt(caffeineStart),
      );
      expect(
        () => validatePlanResult(withOverlays(sleeping, [caffeineOverSleep]), input),
        throwsA(isA<PlanInvariantError>()),
      );
    });

    test('rejects melatonin mode windows, NAP tier/duration, and rolling caffeine cap', () {
      final input = _dayInput();
      final base = _syntheticNeutralPlan(input);
      final start = effectiveHorizonStartMs(input);
      ContextEnv envAt(int t) => _slotEnv(input, t);
      PlanResult withStrategy(Strategy strategy, List<ActionBlock> overlays) => PlanResult(
        blocks: [...base.blocks, ...overlays],
        checkpoints: const [],
        strategy: strategy,
      );

      final missingMode = overlayBlock(
        type: ActionType.melatonin,
        startMs: start + 16 * _slotMs,
        env: envAt(start + 16 * _slotMs),
        doseMgMin: 0.5,
        doseMgMax: 0.5,
      );
      expect(
        () => validatePlanResult(withStrategy(Strategy.shiftAdvance, [missingMode]), input),
        throwsA(isA<PlanInvariantError>().having((e) => e.message, 'message', contains('mode'))),
      );

      final soporificAdvance = overlayBlock(
        type: ActionType.melatonin,
        startMs: start + 16 * _slotMs,
        env: envAt(start + 16 * _slotMs),
        doseMgMin: 0.5,
        doseMgMax: 0.5,
        mode: MelatoninMode.soporific,
      );
      expect(
        () => validatePlanResult(withStrategy(Strategy.shiftAdvance, [soporificAdvance]), input),
        throwsA(
          isA<PlanInvariantError>().having((e) => e.message, 'message', contains('soporific')),
        ),
      );

      final combinedNoCore = overlayBlock(
        type: ActionType.melatonin,
        startMs: start + 16 * _slotMs,
        env: envAt(start + 16 * _slotMs),
        doseMgMin: 0.5,
        doseMgMax: 0.5,
        mode: MelatoninMode.combined,
      );
      expect(
        () => validatePlanResult(withStrategy(Strategy.shiftAdvance, [combinedNoCore]), input),
        throwsA(
          isA<PlanInvariantError>().having((e) => e.message, 'message', contains('core SLEEP')),
        ),
      );

      final spaced1 = overlayBlock(
        type: ActionType.melatonin,
        startMs: start + 16 * _slotMs,
        env: envAt(start + 16 * _slotMs),
        doseMgMin: 0.5,
        doseMgMax: 0.5,
        mode: MelatoninMode.chronobiotic,
      );
      final spaced2 = overlayBlock(
        type: ActionType.melatonin,
        startMs: start + 17 * _slotMs,
        env: envAt(start + 17 * _slotMs),
        doseMgMin: 0.5,
        doseMgMax: 0.5,
        mode: MelatoninMode.chronobiotic,
      );
      expect(
        () => validatePlanResult(withStrategy(Strategy.shiftAdvance, [spaced1, spaced2]), input),
        throwsA(isA<PlanInvariantError>().having((e) => e.message, 'message', contains('24 h'))),
      );

      // 45-minute NAP run is invalid; 5-slot run must carry recovery tier and
      // a missing napTier is rejected.
      final shortNap = _replaceSlots(input, base, [16, 17, 18], ActionType.nap);
      expect(() => validatePlanResult(shortNap, input), throwsA(isA<PlanInvariantError>()));
      final recovery = _replaceSlots(input, base, [16, 17, 18, 19, 20], ActionType.nap);
      expect(() => validatePlanResult(recovery, input), throwsA(isA<PlanInvariantError>()));
      final tieredBlocks = [
        for (final b in recovery.blocks)
          if (b.type == ActionType.nap)
            ActionBlock(
              startUtcMs: b.startUtcMs,
              endUtcMs: b.endUtcMs,
              type: b.type,
              contextEnv: b.contextEnv,
              guidanceCode: b.guidanceCode,
              priority: b.priority,
              targetLuxMin: b.targetLuxMin,
              targetLuxMax: b.targetLuxMax,
              napTier: NapTier.recovery75Min,
            )
          else
            b,
      ];
      final recoveryTiered = PlanResult(
        blocks: tieredBlocks,
        checkpoints: const [],
        strategy: recovery.strategy,
      );
      validatePlanResult(recoveryTiered, input);
      final misTieredBlocks = List<ActionBlock>.of(recoveryTiered.blocks);
      final firstNap = misTieredBlocks.firstWhere((b) => b.type == ActionType.nap);
      final index = misTieredBlocks.indexOf(firstNap);
      misTieredBlocks[index] = ActionBlock(
        startUtcMs: firstNap.startUtcMs,
        endUtcMs: firstNap.endUtcMs,
        type: ActionType.nap,
        contextEnv: firstNap.contextEnv,
        guidanceCode: firstNap.guidanceCode,
        targetLuxMin: firstNap.targetLuxMin,
        targetLuxMax: firstNap.targetLuxMax,
        napTier: NapTier.power15Min,
      );
      expect(
        () => validatePlanResult(
          PlanResult(blocks: misTieredBlocks, checkpoints: const [], strategy: recovery.strategy),
          input,
        ),
        throwsA(isA<PlanInvariantError>()),
      );

      // Five 100 mg CAFFEINE_OK markers exceed the 400 mg rolling cap.
      final caffeineOverlays = [
        for (var i = 0; i < 5; i++)
          overlayBlock(
            type: ActionType.caffeineOk,
            startMs: start + (16 + i) * _slotMs,
            endMs: start + (17 + i) * _slotMs,
            env: envAt(start + (16 + i) * _slotMs),
            doseMgMin: 100,
            doseMgMax: 100,
          ),
      ];
      expect(
        () => validatePlanResult(withOverlays(base, caffeineOverlays), input),
        throwsA(
          isA<PlanInvariantError>().having((e) => e.message, 'message', contains('rolling 24h')),
        ),
      );
    });

    test('rejects NAP in a sleep-forbidden context', () {
      final input = _transitInput();
      final base = _syntheticNeutralPlan(input);
      final transitSlot = _ms(DateTime.utc(2026, 12, 20, 6));
      final bad = _replaceSlots(input, base, [_slotIndexAt(input, transitSlot)], ActionType.nap);
      expect(() => validatePlanResult(bad, input), throwsA(isA<PlanInvariantError>()));
    });
  });

  group('replan frozen-prefix hard sleep violations', () {
    test('out-of-opportunity or forbidden SLEEP in prior prefix throws mismatch', () {
      final priorInput = _dayInput();
      final base = _syntheticNeutralPlan(priorInput);
      final start = effectiveHorizonStartMs(priorInput);
      final slotAt10 = _slotIndexAt(priorInput, start + 4 * _slotMs);
      final outOfOpportunitySleep = _replaceSlots(priorInput, base, [slotAt10], ActionType.sleep);
      final replanInput = _input(
        profile: priorInput.profile,
        legs: priorInput.legs,
        nowUtcMs: _ms(DateTime.utc(2026, 12, 20, 12)),
        replanFromNow: true,
        priorPlan: outOfOpportunitySleep,
      );
      expect(() => solver.solve(replanInput), throwsA(isA<PriorPlanMismatchError>()));

      final startExact = start;
      final transitSlot = _ms(DateTime.utc(2026, 12, 20, 9));
      expect(startExact, lessThanOrEqualTo(transitSlot));
      final transitSleep = _replaceSlots(priorInput, base, [
        _slotIndexAt(priorInput, transitSlot),
      ], ActionType.sleep);
      final replanTransit = _input(
        profile: priorInput.profile,
        legs: priorInput.legs,
        nowUtcMs: _ms(DateTime.utc(2026, 12, 20, 12)),
        replanFromNow: true,
        priorPlan: transitSleep,
      );
      expect(() => solver.solve(replanTransit), throwsA(isA<PriorPlanMismatchError>()));
    });

    test('continuous and rolling cap overflow in prior prefix throws mismatch', () {
      final priorInput = _longFlightInput();
      final base = _syntheticNeutralPlan(priorInput);
      // 39 continuous IN_FLIGHT slots (> maxContinuousSleepSlots = 38).
      final continuous = _replaceSlots(priorInput, base, [
        for (var i = 2; i <= 40; i++) i,
      ], ActionType.sleep);
      final replanContinuous = _input(
        profile: priorInput.profile,
        legs: priorInput.legs,
        nowUtcMs: _ms(DateTime.utc(2026, 12, 21, 8)),
        replanFromNow: true,
        priorPlan: continuous,
      );
      expect(() => solver.solve(replanContinuous), throwsA(isA<PriorPlanMismatchError>()));

      // Two IN_FLIGHT runs (21 + 20 = 41 > maxRolling24hSleepSlots = 40),
      // each under the continuous cap.
      final rolling = _replaceSlots(priorInput, base, [
        for (var i = 2; i <= 22; i++) i,
        for (var i = 24; i <= 43; i++) i,
      ], ActionType.sleep);
      final replanRolling = _input(
        profile: priorInput.profile,
        legs: priorInput.legs,
        nowUtcMs: _ms(DateTime.utc(2026, 12, 21, 8)),
        replanFromNow: true,
        priorPlan: rolling,
      );
      expect(() => solver.solve(replanRolling), throwsA(isA<PriorPlanMismatchError>()));
    });
  });
}
