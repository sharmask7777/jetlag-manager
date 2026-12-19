import 'dart:math' as math;

import 'package:circadian_engine/circadian_engine.dart';
import 'package:test/test.dart';

/// Elaborate property-based test suite for `circadian_engine`.
///
/// Uses a deterministic seeded PRNG (`math.Random(20261219)`) so every run is
/// reproducible across machines (NFR-07). Covers structural tiling, sleep
/// policy & nap architecture, clinical safety & multi-contraindication gates,
/// circadian oscillator/PK-PD bounds, caffeine metabolism ordering, multi-leg
/// segmentation, quick-turnaround vs long-stay round trips, short-notice &
/// mid-flight replanning, extreme geographies/DST/fractional offsets, and a
/// randomized stress harness across diverse user profiles.

const int _slotMs = controlSlotMs; // 900,000 ms (15 min)
const int _hourMs = 3600000;

int _ms(DateTime t) => t.millisecondsSinceEpoch;

int _ceilSlot(int ms) {
  final remainder = ms % _slotMs;
  return remainder == 0 ? ms : ms + (_slotMs - remainder);
}

const Map<String, AirportLocation> _airports = {
  'BLR': AirportLocation(lat: 13.1986, lon: 77.7066, elevationM: 915),
  'SFO': AirportLocation(lat: 37.6213, lon: -122.379, elevationM: 4),
  'LHR': AirportLocation(lat: 51.4706, lon: -0.4619, elevationM: 25),
  'JFK': AirportLocation(lat: 40.6413, lon: -73.7781, elevationM: 4),
  'LAX': AirportLocation(lat: 33.9416, lon: -118.4085, elevationM: 38),
  'NRT': AirportLocation(lat: 35.772, lon: 140.3929, elevationM: 43),
  'SYD': AirportLocation(lat: -33.9399, lon: 151.1753, elevationM: 6),
  'AKL': AirportLocation(lat: -37.0082, lon: 174.785, elevationM: 7),
  'EZE': AirportLocation(lat: -34.8222, lon: -58.5358, elevationM: 20),
  'KEF': AirportLocation(lat: 63.985, lon: -22.6056, elevationM: 52),
  'TOS': AirportLocation(lat: 69.6833, lon: 18.9189, elevationM: 10),
  'KTM': AirportLocation(lat: 27.6966, lon: 85.3591, elevationM: 1338),
  'YYT': AirportLocation(lat: 47.6186, lon: -52.7519, elevationM: 141),
  'ADL': AirportLocation(lat: -34.945, lon: 138.5306, elevationM: 6),
  'DXB': AirportLocation(lat: 25.2532, lon: 55.3657, elevationM: 19),
  'SIN': AirportLocation(lat: 1.3644, lon: 103.9915, elevationM: 7),
};

FlightLegUtc _leg(
  String origin,
  String dest,
  DateTime depUtc,
  DateTime arrUtc,
  int depOffsetMin,
  int arrOffsetMin,
) => FlightLegUtc(
  originIata: origin,
  destIata: dest,
  depUtcMs: _ms(depUtc),
  arrUtcMs: _ms(arrUtc),
  depTzOffsetMin: depOffsetMin,
  arrTzOffsetMin: arrOffsetMin,
  tzdataVersion: '2026a',
);

ProfileSnapshot _profile({
  int sleepStartMin = 1380,
  int sleepEndMin = 420,
  Chronotype chronotype = Chronotype.intermediate,
  int ageYears = 35,
  Sex sex = Sex.female,
  CaffeineMetabolism caffeineMetabolism = CaffeineMetabolism.normal,
  bool useMelatonin = true,
  bool useCaffeine = true,
  bool usePreTravel = true,
  bool useNaps = true,
  double bodyWeightKg = 70,
  double habitualCaffeineMg = 0,
  ClinicalScreen clinicalScreen = const ClinicalScreen(),
}) => ProfileSnapshot(
  sleepStartMin: sleepStartMin,
  sleepEndMin: sleepEndMin,
  chronotype: chronotype,
  ageYears: ageYears,
  sex: sex,
  caffeineMetabolism: caffeineMetabolism,
  useMelatonin: useMelatonin,
  useCaffeine: useCaffeine,
  usePreTravel: usePreTravel,
  useNaps: useNaps,
  bodyWeightKg: bodyWeightKg,
  habitualCaffeineMg: habitualCaffeineMg,
  clinicalScreen: clinicalScreen,
);

SolverInput _makeInput({
  required List<FlightLegUtc> legs,
  ProfileSnapshot? profile,
  DateTime? nowUtc,
  bool replanFromNow = false,
  PlanResult? priorPlan,
  int preTravelDays = 3,
  QuickTurnaroundOverride quickTurnaroundOverride = QuickTurnaroundOverride.auto,
  SolverTargetMode targetMode = SolverTargetMode.finalDestination,
}) {
  final firstDep = DateTime.fromMillisecondsSinceEpoch(legs.first.depUtcMs, isUtc: true);
  return SolverInput(
    profile: profile ?? _profile(),
    legs: legs,
    nowUtcMs: _ms(nowUtc ?? firstDep.subtract(const Duration(days: 3))),
    replanFromNow: replanFromNow,
    priorPlan: priorPlan,
    airportLocations: _airports,
    preTravelDays: preTravelDays,
    quickTurnaroundOverride: quickTurnaroundOverride,
    targetMode: targetMode,
  );
}

List<ActionBlock> _primaries(PlanResult plan) =>
    plan.blocks.where((b) => b.priority == 1).toList()
      ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));

List<ActionBlock> _overlays(PlanResult plan) =>
    plan.blocks.where((b) => b.priority == 2).toList()
      ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));

List<ActionType> _slotActions(List<ActionBlock> primaries) {
  final out = <ActionType>[];
  for (final block in primaries) {
    final slots = (block.endUtcMs - block.startUtcMs) ~/ _slotMs;
    out.addAll(List.filled(slots, block.type));
  }
  return out;
}

/// Core structural + clinical + biological property oracle applied to every
/// generated plan across the suite.
void _assertAllUniversalProperties(
  PlanResult plan,
  SolverInput input, {
  required String label,
  bool checkLockedFragments = true,
}) {
  validatePlanResult(plan, input);
  final gates = evaluateClinicalGates(input.profile);
  final budget = sleepBudgetForWindow(
    sleepStartMin: input.profile.sleepStartMin,
    sleepEndMin: input.profile.sleepEndMin,
  );
  final primaries = _primaries(plan);
  final overlays = _overlays(plan);

  _assertPrimaryTilingAndBounds(primaries, input, label);
  if (checkLockedFragments) {
    _assertNoShortNonNapRuns(primaries, input, label);
  }
  _assertSleepCaps(primaries, budget, label);
  _assertNapSpacing(primaries, label);
  _assertOverlayInvariants(overlays, primaries, label);
  _assertRollingCaffeineCap(overlays, input, gates, label);
  _assertMelatoninRules(overlays, label);
  _assertClinicalGateOutputs(plan, primaries, overlays, input, gates, label);
  _assertCheckpoints(plan.checkpoints, label);
}

void _assertPrimaryTilingAndBounds(List<ActionBlock> primaries, SolverInput input, String label) {
  expect(primaries, isNotEmpty, reason: '$label: empty primaries');
  expect(primaries.first.startUtcMs, effectiveHorizonStartMs(input), reason: '$label: start');
  expect(primaries.last.endUtcMs, effectiveHorizonEndMs(input), reason: '$label: end');
  for (var i = 0; i < primaries.length; i++) {
    final b = primaries[i];
    expect(b.startUtcMs % _slotMs, 0, reason: '$label: primary[$i] start not slot-aligned');
    expect(b.endUtcMs % _slotMs, 0, reason: '$label: primary[$i] end not slot-aligned');
    expect(b.endUtcMs, greaterThan(b.startUtcMs), reason: '$label: primary[$i] zero duration');
    if (i > 0) {
      expect(b.startUtcMs, primaries[i - 1].endUtcMs, reason: '$label: gap/overlap at $i');
    }
    _assertPrimaryBlockRules(b, label);
  }
}

void _assertPrimaryBlockRules(ActionBlock b, String label) {
  if (b.type == ActionType.sleep) {
    expect(b.guidanceCode, sleepDarkFallbackGuidance, reason: '$label: SLEEP missing FR-10');
    expect(b.contextEnv, isNot(ContextEnv.takeoffLanding), reason: '$label: SLEEP at T/O');
  }
  if (b.type == ActionType.nap) {
    _assertNapBlockRules(b, label);
  }
  if (b.targetLuxMin != null && b.targetLuxMax != null) {
    expect(b.targetLuxMin, lessThanOrEqualTo(b.targetLuxMax!), reason: '$label: lux inverted');
  }
  if (b.doseMgMin != null && b.doseMgMax != null) {
    expect(b.doseMgMin, lessThanOrEqualTo(b.doseMgMax!), reason: '$label: dose inverted');
  }
}

void _assertNapBlockRules(ActionBlock b, String label) {
  final durMin = (b.endUtcMs - b.startUtcMs) ~/ 60000;
  expect(durMin == 15 || durMin == 75, isTrue, reason: '$label: NAP duration $durMin min');
  if (b.napTier != null) {
    final expectedTier = durMin == 15 ? NapTier.power15Min : NapTier.recovery75Min;
    expect(b.napTier, expectedTier, reason: '$label: NAP tier mismatch');
  }
  expect(b.contextEnv, isNot(ContextEnv.takeoffLanding), reason: '$label: NAP at T/O');
}

typedef _ActionRun = ({ActionType type, int startMs, int endMs});

List<_ActionRun> _coalescePrimaryRuns(List<ActionBlock> primaries) {
  final runs = <_ActionRun>[];
  for (final b in primaries) {
    if (runs.isNotEmpty && runs.last.type == b.type) {
      final prev = runs.removeLast();
      runs.add((type: prev.type, startMs: prev.startMs, endMs: b.endUtcMs));
    } else {
      runs.add((type: b.type, startMs: b.startUtcMs, endMs: b.endUtcMs));
    }
  }
  return runs;
}

bool _isExemptBoundaryStub(List<_ActionRun> runs, int ri) {
  if (runs.length < 2) return false;
  final r = runs[ri];
  final deficit = _hourMs - (r.endMs - r.startMs);
  final neighbor = ri == 0 ? runs[1] : (ri == runs.length - 1 ? runs[ri - 1] : null);
  if (neighbor == null || neighbor.type != ActionType.sleep) return false;
  return (neighbor.endMs - neighbor.startMs) - deficit < 3 * _hourMs;
}

String _runDesc(_ActionRun r) => '${r.type.dbValue}(${(r.endMs - r.startMs) ~/ 60000}m)';

void _assertNoShortNonNapRuns(List<ActionBlock> primaries, SolverInput input, String label) {
  final runs = _coalescePrimaryRuns(primaries);
  for (var ri = 0; ri < runs.length; ri++) {
    final r = runs[ri];
    if (r.type == ActionType.nap || _isExemptBoundaryStub(runs, ri)) continue;
    final prev = ri > 0 ? _runDesc(runs[ri - 1]) : 'START';
    final next = ri + 1 < runs.length ? _runDesc(runs[ri + 1]) : 'END';
    expect(
      r.endMs - r.startMs,
      greaterThanOrEqualTo(_hourMs),
      reason:
          '$label: short fragment ${_runDesc(r)} '
          '[prev=$prev, next=$next, bipolar=${input.profile.clinicalScreen.bipolarHistory}, '
          'blind=${!input.profile.clinicalScreen.lightPerception}]',
    );
  }
}

void _assertSleepCaps(List<ActionBlock> primaries, SleepBudget budget, String label) {
  final slots = _slotActions(primaries);
  var run = 0;
  var rolling = 0;
  bool isAsleep(ActionType t) => t == ActionType.sleep || t == ActionType.nap;
  for (var i = 0; i < slots.length; i++) {
    run = slots[i] == ActionType.sleep ? run + 1 : 0;
    expect(run, lessThanOrEqualTo(budget.maxContinuousSleepSlots), reason: '$label: cont cap');
    rolling += isAsleep(slots[i]) ? 1 : 0;
    if (i >= rollingSleepWindowSlots) {
      rolling -= isAsleep(slots[i - rollingSleepWindowSlots]) ? 1 : 0;
    }
    expect(rolling, lessThanOrEqualTo(budget.maxRolling24hSleepSlots), reason: '$label: roll cap');
  }
}

void _assertNapSpacing(List<ActionBlock> primaries, String label) {
  final naps = primaries.where((b) => b.type == ActionType.nap).toList();
  final coreSleeps = primaries
      .where((b) => b.type == ActionType.sleep && (b.endUtcMs - b.startUtcMs) >= 3 * _hourMs)
      .toList();
  for (var i = 1; i < naps.length; i++) {
    expect(
      naps[i].startUtcMs - naps[i - 1].startUtcMs,
      greaterThanOrEqualTo(4 * _hourMs),
      reason: '$label: consecutive naps closer than 4 h',
    );
  }
  for (final nap in naps) {
    _assertNapClearsCoreSleep(nap, coreSleeps, label);
  }
}

void _assertNapClearsCoreSleep(ActionBlock nap, List<ActionBlock> coreSleeps, String label) {
  for (final core in coreSleeps) {
    if (core.startUtcMs > nap.startUtcMs) {
      expect(
        core.startUtcMs - nap.endUtcMs,
        greaterThanOrEqualTo(4 * _hourMs),
        reason: '$label: nap ends <4 h before next core sleep',
      );
      return;
    }
  }
}

void _assertOverlayInvariants(
  List<ActionBlock> overlays,
  List<ActionBlock> primaries,
  String label,
) {
  for (final o in overlays) {
    if (o.type.isPointInTime) {
      expect(o.endUtcMs, o.startUtcMs, reason: '$label: point-in-time ${o.type.dbValue} has span');
    }
    if (o.doseMgMin != null && o.doseMgMax != null) {
      expect(o.doseMgMin, lessThanOrEqualTo(o.doseMgMax!), reason: '$label: overlay dose inverted');
      expect(o.doseMgMin, greaterThanOrEqualTo(0), reason: '$label: negative dose');
    }
    if (o.type == ActionType.caffeineOk) {
      _assertNoCaffeineDuringSleep(o, primaries, label);
    }
  }
}

void _assertNoCaffeineDuringSleep(ActionBlock o, List<ActionBlock> primaries, String label) {
  for (final p in primaries) {
    if (p.type == ActionType.sleep || p.type == ActionType.nap) {
      final overlaps = o.startUtcMs < p.endUtcMs && o.endUtcMs > p.startUtcMs;
      expect(overlaps, isFalse, reason: '$label: CAFFEINE_OK overlaps ${p.type.dbValue}');
    }
  }
}

List<({int ms, double mg})> _expandCaffeineDoses(List<ActionBlock> overlays, double fallbackMg) {
  final doses = <({int ms, double mg})>[];
  for (final o in overlays.where((b) => b.type == ActionType.caffeineOk)) {
    final mg = o.doseMgMax ?? o.doseMgMin ?? fallbackMg;
    if (o.endUtcMs <= o.startUtcMs) {
      doses.add((ms: o.startUtcMs, mg: mg));
      continue;
    }
    for (var t = o.startUtcMs; t < o.endUtcMs; t += 2 * _hourMs) {
      doses.add((ms: t, mg: mg));
    }
  }
  doses.sort((a, b) => a.ms.compareTo(b.ms));
  return doses;
}

void _assertRollingCaffeineCap(
  List<ActionBlock> overlays,
  SolverInput input,
  ClinicalGateResult gates,
  String label,
) {
  final doses = _expandCaffeineDoses(
    overlays,
    SleepCaffeine.recommendedDoseMg(input.profile.bodyWeightKg),
  );
  final active = <({int ms, double mg})>[];
  for (final d in doses) {
    active
      ..removeWhere((p) => d.ms - p.ms >= 24 * _hourMs)
      ..add(d);
    final total = active.fold<double>(0, (sum, e) => sum + e.mg);
    expect(
      total,
      lessThanOrEqualTo(gates.dailyCaffeineCapMg + 1e-6),
      reason: '$label: rolling 24h caffeine $total mg exceeds cap ${gates.dailyCaffeineCapMg} mg',
    );
  }
}

void _assertMelatoninRules(List<ActionBlock> overlays, String label) {
  final melMarkers = overlays.where((b) => b.type == ActionType.melatonin).toList();
  for (var i = 1; i < melMarkers.length; i++) {
    expect(
      melMarkers[i].startUtcMs - melMarkers[i - 1].startUtcMs,
      greaterThanOrEqualTo(24 * _hourMs - _slotMs),
      reason: '$label: consecutive MELATONIN markers too close',
    );
  }
  for (final m in melMarkers) {
    if (m.doseMgMax != null) {
      expect(
        m.doseMgMax,
        inInclusiveRange(0.5 - 1e-6, 3.0 + 1e-6),
        reason: '$label: MELATONIN dose ${m.doseMgMax} mg out of [0.5, 3.0] range',
      );
    }
  }
}

void _assertClinicalGateOutputs(
  PlanResult plan,
  List<ActionBlock> primaries,
  List<ActionBlock> overlays,
  SolverInput input,
  ClinicalGateResult gates,
  String label,
) {
  if (!gates.photicEntrainmentEnabled) {
    expect(primaries.any((b) => b.type == ActionType.seekLight), isFalse, reason: label);
    expect(plan.clinicalWarnings, contains('NON_24_SPECIALIST_REFERRAL'), reason: label);
  }
  if (!gates.effectiveUseMelatonin) {
    expect(overlays.any((b) => b.type == ActionType.melatonin), isFalse, reason: label);
  }
  _assertClinicalWarnings(plan, input.profile, primaries, label);
  if (!input.profile.useNaps) {
    expect(primaries.any((b) => b.type == ActionType.nap), isFalse, reason: label);
  }
  if (!input.profile.useCaffeine) {
    final hasCaf = overlays.any(
      (b) => b.type == ActionType.caffeineOk || b.type == ActionType.caffeineCutoff,
    );
    expect(hasCaf, isFalse, reason: label);
  }
}

void _assertClinicalWarnings(
  PlanResult plan,
  ProfileSnapshot profile,
  List<ActionBlock> primaries,
  String label,
) {
  final s = profile.clinicalScreen;
  final melBlocked =
      s.melatoninContraindications ||
      s.pregnantOrNursing ||
      profile.caffeineMetabolism == CaffeineMetabolism.pregnancy;
  if (profile.useMelatonin && melBlocked) {
    expect(plan.clinicalWarnings, contains('MELATONIN_CONTRAINDICATED'), reason: label);
  }
  if (s.retinalDisease || s.photosensitizingMeds) {
    _assertPhotosensitiveLuxCap(primaries, label);
    expect(plan.clinicalWarnings, contains('OCULAR_PHOTOSENSITIVITY_LUX_CAP'), reason: label);
  }
  if (s.bipolarHistory) {
    expect(plan.clinicalWarnings, contains('BIPOLAR_PHASE_ADVANCE_CAUTION'), reason: label);
  }
  if (profile.ageYears >= 60) {
    expect(plan.clinicalWarnings, contains('AGE_60_PLUS_CAUTION'), reason: label);
  }
}

void _assertPhotosensitiveLuxCap(List<ActionBlock> primaries, String label) {
  for (final b in primaries.where((b) => b.type == ActionType.seekLight)) {
    if (b.targetLuxMax != null) {
      expect(b.targetLuxMax, lessThanOrEqualTo(500), reason: '$label: lux exceeds 500');
    }
  }
}

void _assertCheckpoints(List<StateCheckpoint> checkpoints, String label) {
  expect(checkpoints, isNotEmpty, reason: '$label: empty checkpoints');
  for (var i = 0; i < checkpoints.length; i++) {
    final cp = checkpoints[i];
    _assertCheckpointState(cp.state, '$label cp[$i]');
    if (i > 0) {
      expect(
        cp.timestampUtcMs,
        greaterThan(checkpoints[i - 1].timestampUtcMs),
        reason: '$label: checkpoints not strictly monotonic at $i',
      );
    }
  }
}

void _assertCheckpointState(EngineState st, String where) {
  expect(st.x.isFinite && st.xc.isFinite && st.n.isFinite && st.s.isFinite, isTrue, reason: where);
  expect(st.caffeineMgL.isFinite && st.phaseSigmaH.isFinite, isTrue, reason: where);
  expect(
    st.melatoninH1.isFinite && st.melatoninH2.isFinite && st.melatoninH3.isFinite,
    isTrue,
    reason: where,
  );
  expect(st.r, greaterThanOrEqualTo(0.45), reason: '$where: r below 0.45');
  expect(st.n, inInclusiveRange(0.0, 1.0001), reason: '$where: n out of [0,1]');
  expect(st.s, inInclusiveRange(0.0, 1.0001), reason: '$where: s out of [0,1]');
  expect(st.caffeineMgL, greaterThanOrEqualTo(-1e-9), reason: '$where: caffeine < 0');
  expect(st.melatoninH1, greaterThanOrEqualTo(-1e-9), reason: '$where: melH1 < 0');
  expect(st.melatoninH2, greaterThanOrEqualTo(-1e-9), reason: '$where: melH2 < 0');
  expect(st.melatoninH3, greaterThanOrEqualTo(-1e-9), reason: '$where: melH3 < 0');
  expect(st.phaseSigmaH, greaterThan(0), reason: '$where: phaseSigmaH <= 0');
}

const List<int> _randomOffsets = [-600, -480, -300, -210, 0, 60, 120, 330, 345, 540, 570, 660, 780];

void _runRandomTrial(math.Random rng, int trial, List<String> failures) {
  final codes = _airports.keys.toList();
  final origin = codes[rng.nextInt(codes.length)];
  final rawDest = codes[rng.nextInt(codes.length)];
  final dest = rawDest == origin ? codes[(codes.indexOf(origin) + 1) % codes.length] : rawDest;
  final legs = _randomLegs(rng, codes, origin, dest);
  final dep = DateTime.fromMillisecondsSinceEpoch(legs.first.depUtcMs, isUtc: true);
  final leadHours = rng.nextBool() ? (72 + rng.nextInt(48)) : (2 + rng.nextInt(70));
  final now = dep.subtract(Duration(hours: leadHours));
  final input = _makeInput(legs: legs, profile: _randomProfile(rng), nowUtc: now);
  final label = 'random trial #$trial ($origin->$dest, legs=${legs.length})';
  try {
    _assertAllUniversalProperties(solveTrip(input).stitchedPlan, input, label: label);
  } on TestFailure catch (e) {
    failures.add('$label: ${e.message}');
  } on Object catch (e) {
    failures.add('$label: ERROR $e');
  }
}

List<FlightLegUtc> _randomLegs(math.Random rng, List<String> codes, String origin, String dest) {
  final depOff = _randomOffsets[rng.nextInt(_randomOffsets.length)];
  final arrOff = _randomOffsets[rng.nextInt(_randomOffsets.length)];
  final dep = DateTime.utc(2026, 1 + rng.nextInt(12), 1 + rng.nextInt(28), rng.nextInt(24));
  final arr = dep.add(Duration(hours: 2 + rng.nextInt(18)));
  final legs = <FlightLegUtc>[_leg(origin, dest, dep, arr, depOff, arrOff)];
  if (rng.nextInt(10) < 3) {
    legs.add(_randomSecondLeg(rng, codes, origin, dest, depOff, arrOff, arr));
  }
  return legs;
}

FlightLegUtc _randomSecondLeg(
  math.Random rng,
  List<String> codes,
  String origin,
  String dest,
  int depOff,
  int arrOff,
  DateTime firstArr,
) {
  final isRoundTrip = rng.nextBool();
  final layoverH = isRoundTrip ? (20 + rng.nextInt(80)) : (2 + rng.nextInt(54));
  final leg2Dep = firstArr.add(Duration(hours: layoverH));
  final leg2Arr = leg2Dep.add(Duration(hours: 2 + rng.nextInt(14)));
  final leg2Dest = isRoundTrip ? origin : codes[rng.nextInt(codes.length)];
  final leg2ArrOff = isRoundTrip ? depOff : _randomOffsets[rng.nextInt(_randomOffsets.length)];
  return _leg(dest, leg2Dest, leg2Dep, leg2Arr, arrOff, leg2ArrOff);
}

ProfileSnapshot _randomProfile(math.Random rng) {
  final sleepStartMin = rng.nextInt(1440);
  final sleepEndMin = (sleepStartMin + 240 + rng.nextInt(481)) % 1440;
  return _profile(
    sleepStartMin: sleepStartMin,
    sleepEndMin: sleepEndMin,
    chronotype: Chronotype.values[rng.nextInt(Chronotype.values.length)],
    ageYears: 18 + rng.nextInt(68),
    sex: Sex.values[rng.nextInt(Sex.values.length)],
    caffeineMetabolism: CaffeineMetabolism.values[rng.nextInt(CaffeineMetabolism.values.length)],
    useMelatonin: rng.nextBool(),
    useCaffeine: rng.nextBool(),
    usePreTravel: rng.nextBool(),
    useNaps: rng.nextBool(),
    bodyWeightKg: 42 + rng.nextDouble() * 88,
    clinicalScreen: _randomClinicalScreen(rng),
  );
}

ClinicalScreen _randomClinicalScreen(math.Random rng) => ClinicalScreen(
  bipolarHistory: rng.nextInt(8) == 0,
  retinalDisease: rng.nextInt(10) == 0,
  photosensitizingMeds: rng.nextInt(12) == 0,
  melatoninContraindications: rng.nextInt(10) == 0,
  lightPerception: rng.nextInt(12) != 0,
  caffeineSensitive: rng.nextInt(8) == 0,
  pregnantOrNursing: rng.nextInt(10) == 0,
);

void main() {
  group('Property A: extreme geographies, dateline, polar, DST, fractional offsets', () {
    final routeCases = <({String name, List<FlightLegUtc> legs})>[
      (
        name: 'zero_shift_domestic_LHR_LHR_style',
        legs: [
          _leg('LHR', 'DXB', DateTime.utc(2026, 12, 20, 9), DateTime.utc(2026, 12, 20, 12), 0, 0),
        ],
      ),
      (
        name: 'fractional_offset_KTM_to_YYT',
        legs: [
          _leg(
            'KTM',
            'YYT',
            DateTime.utc(2026, 12, 20, 4),
            DateTime.utc(2026, 12, 20, 22),
            345,
            -210,
          ),
        ],
      ),
      (
        name: 'fractional_offset_BLR_to_ADL',
        legs: [
          _leg(
            'BLR',
            'ADL',
            DateTime.utc(2026, 12, 20, 15),
            DateTime.utc(2026, 12, 21, 1),
            330,
            570,
          ),
        ],
      ),
      (
        name: 'polar_summer_solstice_TOS_to_SFO',
        legs: [
          _leg(
            'TOS',
            'SFO',
            DateTime.utc(2026, 6, 21, 10),
            DateTime.utc(2026, 6, 21, 22),
            120,
            -420,
          ),
        ],
      ),
      (
        name: 'polar_winter_solstice_KEF_to_SYD',
        legs: [
          _leg('KEF', 'SYD', DateTime.utc(2026, 12, 21, 8), DateTime.utc(2026, 12, 22, 10), 0, 660),
        ],
      ),
      (
        name: 'dateline_westbound_SFO_to_AKL',
        legs: [
          _leg(
            'SFO',
            'AKL',
            DateTime.utc(2026, 12, 20, 6),
            DateTime.utc(2026, 12, 20, 19),
            -480,
            780,
          ),
        ],
      ),
      (
        name: 'dateline_eastbound_NRT_to_LAX',
        legs: [
          _leg(
            'NRT',
            'LAX',
            DateTime.utc(2026, 12, 20, 9),
            DateTime.utc(2026, 12, 20, 19),
            540,
            -480,
          ),
        ],
      ),
      (
        name: 'south_hemisphere_EZE_to_SYD_exact_14h',
        legs: [
          _leg(
            'EZE',
            'SYD',
            DateTime.utc(2026, 12, 20, 10),
            DateTime.utc(2026, 12, 21, 3),
            -180,
            660,
          ),
        ],
      ),
      (
        name: 'dst_fall_back_JFK_to_LHR',
        legs: [
          _leg('JFK', 'LHR', DateTime.utc(2026, 11, 1, 2), DateTime.utc(2026, 11, 1, 9), -300, 0),
        ],
      ),
      (
        name: 'exact_12h_shift_LHR_to_AKL_winter',
        legs: [
          _leg('LHR', 'AKL', DateTime.utc(2026, 6, 20, 10), DateTime.utc(2026, 6, 21, 10), 60, 720),
        ],
      ),
    ];

    for (final rc in routeCases) {
      test('universal invariants hold for ${rc.name}', () {
        final input = _makeInput(legs: rc.legs);
        final res = solveTrip(input);
        _assertAllUniversalProperties(res.stitchedPlan, input, label: rc.name);
      });
    }
  });

  group('Property B: sleep window boundaries & shift-worker schedules', () {
    const windows = <(String, int, int)>[
      ('min_4h_midnight', 0, 240),
      ('min_4h_wrap', 1380, 180),
      ('target_6h_wrap', 1380, 300),
      ('standard_8h', 1380, 420),
      ('long_9h30', 1320, 450),
      ('max_12h_wrap', 1320, 600),
      ('day_sleeper_09_17', 540, 1020),
      ('early_bird_20_04', 1200, 240),
      ('late_owl_04_12', 240, 720),
    ];

    for (final (name, start, end) in windows) {
      test('eastbound & westbound invariants hold for sleep window $name', () {
        final profile = _profile(sleepStartMin: start, sleepEndMin: end);
        final east = _makeInput(
          profile: profile,
          legs: [
            _leg(
              'JFK',
              'LHR',
              DateTime.utc(2026, 12, 20, 23),
              DateTime.utc(2026, 12, 21, 6),
              -300,
              0,
            ),
          ],
        );
        final west = _makeInput(
          profile: profile,
          legs: [
            _leg(
              'LHR',
              'SFO',
              DateTime.utc(2026, 12, 20, 8),
              DateTime.utc(2026, 12, 20, 19),
              0,
              -480,
            ),
          ],
        );
        _assertAllUniversalProperties(solveTrip(east).stitchedPlan, east, label: '$name east');
        _assertAllUniversalProperties(solveTrip(west).stitchedPlan, west, label: '$name west');
      });
    }
  });

  group('Property C: clinical safety gates & multi-contraindication matrices', () {
    final screenCases = <({String name, ProfileSnapshot profile})>[
      (
        name: 'blind_with_melatonin',
        profile: _profile(clinicalScreen: const ClinicalScreen(lightPerception: false)),
      ),
      (
        name: 'blind_without_melatonin',
        profile: _profile(
          useMelatonin: false,
          clinicalScreen: const ClinicalScreen(lightPerception: false),
        ),
      ),
      (
        name: 'bipolar_with_melatonin',
        profile: _profile(clinicalScreen: const ClinicalScreen(bipolarHistory: true)),
      ),
      (
        name: 'retinal_and_photosensitizing',
        profile: _profile(
          clinicalScreen: const ClinicalScreen(retinalDisease: true, photosensitizingMeds: true),
        ),
      ),
      (
        name: 'pregnancy_flag_only',
        profile: _profile(clinicalScreen: const ClinicalScreen(pregnantOrNursing: true)),
      ),
      (
        name: 'pregnancy_metabolism_only',
        profile: _profile(caffeineMetabolism: CaffeineMetabolism.pregnancy),
      ),
      (
        name: 'melatonin_contraindicated_caffeine_sensitive',
        profile: _profile(
          clinicalScreen: const ClinicalScreen(
            melatoninContraindications: true,
            caffeineSensitive: true,
          ),
        ),
      ),
      (
        name: 'all_contraindications_combined_elderly',
        profile: _profile(
          ageYears: 78,
          bodyWeightKg: 48,
          caffeineMetabolism: CaffeineMetabolism.pregnancy,
          clinicalScreen: const ClinicalScreen(
            bipolarHistory: true,
            retinalDisease: true,
            photosensitizingMeds: true,
            melatoninContraindications: true,
            lightPerception: false,
            caffeineSensitive: true,
            pregnantOrNursing: true,
          ),
        ),
      ),
      (
        name: 'no_melatonin_no_caffeine_no_naps',
        profile: _profile(useMelatonin: false, useCaffeine: false, useNaps: false),
      ),
      (name: 'age_60_exact_boundary', profile: _profile(ageYears: 60)),
      (name: 'age_59_no_elderly_warning', profile: _profile(ageYears: 59)),
    ];

    for (final sc in screenCases) {
      test('clinical gate holds across BLR->SFO and LHR->JFK for ${sc.name}', () {
        final blrSfo = _makeInput(
          profile: sc.profile,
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
        );
        final lhrJfk = _makeInput(
          profile: sc.profile,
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
        );
        final p1 = solveTrip(blrSfo).stitchedPlan;
        final p2 = solveTrip(lhrJfk).stitchedPlan;
        _assertAllUniversalProperties(p1, blrSfo, label: '${sc.name} BLR->SFO');
        _assertAllUniversalProperties(p2, lhrJfk, label: '${sc.name} LHR->JFK');
        if (sc.name == 'age_59_no_elderly_warning') {
          expect(p1.clinicalWarnings, isNot(contains('AGE_60_PLUS_CAUTION')));
          expect(p2.clinicalWarnings, isNot(contains('AGE_60_PLUS_CAUTION')));
        }
      });
    }
  });

  group('Property D: caffeine metabolism & body-weight scaling properties', () {
    test('all five caffeine phenotypes pass invariants with valid dose ranges', () {
      for (final met in CaffeineMetabolism.values) {
        for (final weight in const [45.0, 70.0, 110.0]) {
          final input = _makeInput(
            profile: _profile(caffeineMetabolism: met, bodyWeightKg: weight),
            legs: [
              _leg(
                'LHR',
                'SFO',
                DateTime.utc(2026, 12, 20, 8),
                DateTime.utc(2026, 12, 20, 19),
                0,
                -480,
              ),
            ],
          );
          final plan = solveTrip(input).stitchedPlan;
          _assertAllUniversalProperties(plan, input, label: 'caffeine ${met.dbValue} ${weight}kg');
          final gates = evaluateClinicalGates(input.profile);
          for (final b in _overlays(plan).where((b) => b.type == ActionType.caffeineOk)) {
            if (b.doseMgMax != null) {
              expect(
                b.doseMgMax,
                lessThanOrEqualTo(gates.dailyCaffeineCapMg + 1e-6),
                reason: '${met.dbValue} ${weight}kg single dose exceeds daily cap',
              );
            }
          }
        }
      }
    });

    test('FR-13 caffeine cutoff hours are strictly monotonic with half-life phenotype', () {
      const weight = 70.0;
      final doseMg = SleepCaffeine.recommendedDoseMg(weight);
      final ordered = [
        CaffeineMetabolism.fast,
        CaffeineMetabolism.normal,
        CaffeineMetabolism.slow,
        CaffeineMetabolism.cyp1a2Inhibited,
        CaffeineMetabolism.pregnancy,
      ];
      for (var i = 1; i < ordered.length; i++) {
        final prevH = SleepCaffeine.fr13CutoffH(doseMg: doseMg, metabolism: ordered[i - 1]);
        final currH = SleepCaffeine.fr13CutoffH(doseMg: doseMg, metabolism: ordered[i]);
        expect(
          currH,
          greaterThan(prevH),
          reason:
              '${ordered[i].dbValue} cutoff ($currH h) should exceed ${ordered[i - 1].dbValue} ($prevH h)',
        );
      }
    });
  });

  group('Property E: multi-leg segmentation & round-trip turnaround properties', () {
    test('layover <36h stays 1 segment; layover >36h splits and tiles stitched plan', () {
      final shortLayover = _makeInput(
        legs: [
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
            DateTime.utc(2026, 12, 20, 14),
            DateTime.utc(2026, 12, 20, 22),
            0,
            -300,
          ),
        ],
      );
      final longLayover = _makeInput(
        legs: [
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
            DateTime.utc(2026, 12, 22, 9, 30),
            DateTime.utc(2026, 12, 22, 17, 30),
            0,
            -300,
          ),
        ],
      );
      final rShort = solveTrip(shortLayover);
      expect(rShort.segments.length, 1);
      _assertAllUniversalProperties(rShort.stitchedPlan, shortLayover, label: 'short layover');

      final rLong = solveTrip(longLayover);
      expect(rLong.segments.length, 2);
      _assertAllUniversalProperties(rLong.stitchedPlan, longLayover, label: 'long layover');

      // Segment blocks must partition the stitched plan exactly.
      final combinedBlocks = [for (final s in rLong.segments) ...s.plan.blocks];
      expect(combinedBlocks.length, rLong.stitchedPlan.blocks.length);
      expect(rLong.segments.first.startMs, _primaries(rLong.stitchedPlan).first.startUtcMs);
      expect(rLong.segments.last.endMs, _primaries(rLong.stitchedPlan).last.endUtcMs);
      expect(rLong.segments.first.endMs, rLong.segments.last.startMs);
    });

    test('exact 36h layover stays 1 segment; exact 72h round-trip stay stays eligible', () {
      final layover36 = _makeInput(
        legs: [
          _leg('BLR', 'LHR', DateTime.utc(2026, 12, 20, 4), DateTime.utc(2026, 12, 20, 10), 330, 0),
          _leg(
            'LHR',
            'JFK',
            DateTime.utc(2026, 12, 21, 22),
            DateTime.utc(2026, 12, 22, 6),
            0,
            -300,
          ),
        ],
      );
      expect(solveTrip(layover36).segments.length, 1);

      final stay72 = _makeInput(
        legs: [
          _leg(
            'LHR',
            'SFO',
            DateTime.utc(2026, 12, 20, 8),
            DateTime.utc(2026, 12, 20, 19),
            0,
            -480,
          ),
          _leg(
            'SFO',
            'LHR',
            DateTime.utc(2026, 12, 23, 19),
            DateTime.utc(2026, 12, 24, 6),
            -480,
            0,
          ),
        ],
      );
      expect(solveTrip(stay72).quickTurnaroundEvaluation?.eligible, isTrue);
    });

    test('quick-turnaround overrides respect eligibility and anchor business-hour wakefulness', () {
      final legs = [
        _leg('LHR', 'SFO', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 19), 0, -480),
        _leg('SFO', 'LHR', DateTime.utc(2026, 12, 21, 21), DateTime.utc(2026, 12, 22, 8), -480, 0),
      ];
      final autoRes = solveTrip(_makeInput(legs: legs));
      final shiftRes = solveTrip(
        _makeInput(legs: legs, quickTurnaroundOverride: QuickTurnaroundOverride.forceShift),
      );
      final anchorRes = solveTrip(
        _makeInput(legs: legs, quickTurnaroundOverride: QuickTurnaroundOverride.forceAnchor),
      );

      expect(autoRes.quickTurnaroundEvaluation?.eligible, isTrue);
      expect(shiftRes.strategy, isNot(Strategy.quickTurnaroundAnchor));
      expect(anchorRes.strategy, Strategy.quickTurnaroundAnchor);

      _assertAllUniversalProperties(autoRes.stitchedPlan, _makeInput(legs: legs), label: 'qt auto');
      _assertAllUniversalProperties(
        shiftRes.stitchedPlan,
        _makeInput(legs: legs),
        label: 'qt shift',
      );
      _assertAllUniversalProperties(
        anchorRes.stitchedPlan,
        _makeInput(legs: legs),
        label: 'qt anchor',
      );

      // Anchor plan must not schedule SLEEP/NAP during 09:00-18:00 SFO local during stay.
      final stayStart = _ms(DateTime.utc(2026, 12, 20, 19));
      final stayEnd = _ms(DateTime.utc(2026, 12, 21, 21));
      for (final b in _primaries(anchorRes.stitchedPlan)) {
        if (b.type != ActionType.sleep && b.type != ActionType.nap) continue;
        for (
          var t = math.max(b.startUtcMs, stayStart);
          t < math.min(b.endUtcMs, stayEnd);
          t += _slotMs
        ) {
          final localMin = ((t + (-480) * 60000) ~/ 60000) % 1440;
          final norm = localMin < 0 ? localMin + 1440 : localMin;
          expect(
            norm < 540 || norm >= 1080,
            isTrue,
            reason: 'anchor sleep/nap at local minute $norm during destination business hours',
          );
        }
      }
    });

    test('long-stay round trip (>72h) ignores forceAnchor override', () {
      final legs = [
        _leg('LHR', 'SFO', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 19), 0, -480),
        _leg('SFO', 'LHR', DateTime.utc(2026, 12, 25, 21), DateTime.utc(2026, 12, 26, 8), -480, 0),
      ];
      final input = _makeInput(
        legs: legs,
        quickTurnaroundOverride: QuickTurnaroundOverride.forceAnchor,
      );
      final res = solveTrip(input);
      expect(res.quickTurnaroundEvaluation, isNull);
      expect(res.strategy, isNot(Strategy.quickTurnaroundAnchor));
      _assertAllUniversalProperties(res.stitchedPlan, input, label: 'long-stay round trip');
    });
  });

  group('Property F: short-notice, pre-travel off, mid-trip replan & determinism', () {
    test('short-notice lead times start at ceilSlot(now) and stay valid', () {
      final dep = DateTime.utc(2026, 12, 20, 9, 30);
      final arr = DateTime.utc(2026, 12, 21, 1, 30);
      final leg = _leg('BLR', 'SFO', dep, arr, 330, -480);
      for (final hoursBefore in const [48, 24, 12, 3, 1, 0]) {
        final now = dep.subtract(Duration(hours: hoursBefore, minutes: hoursBefore == 0 ? 0 : 7));
        final input = _makeInput(legs: [leg], nowUtc: now);
        final res = solveTrip(input);
        expect(effectiveHorizonStartMs(input), _ceilSlot(_ms(now)));
        _assertAllUniversalProperties(
          res.stitchedPlan,
          input,
          label: 'short-notice -${hoursBefore}h',
        );
      }
    });

    test('usePreTravel=false starts at departure floor and passes invariants', () {
      final input = _makeInput(
        profile: _profile(usePreTravel: false),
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
      );
      final plan = solveTrip(input).stitchedPlan;
      _assertAllUniversalProperties(plan, input, label: 'usePreTravel=false');
    });

    test('mid-flight replan preserves valid continuation and is deterministic', () {
      final leg = _leg(
        'BLR',
        'SFO',
        DateTime.utc(2026, 12, 20, 9, 30),
        DateTime.utc(2026, 12, 21, 1, 30),
        330,
        -480,
      );
      final baseInput = _makeInput(legs: [leg], nowUtc: DateTime.utc(2026, 12, 17, 9, 30));
      final basePlan = solveTrip(baseInput).stitchedPlan;
      final replanNow = DateTime.utc(2026, 12, 20, 16, 15);
      final replanInput = _makeInput(
        legs: [leg],
        nowUtc: replanNow,
        replanFromNow: true,
        priorPlan: basePlan,
      );
      final r1 = solveTrip(replanInput).stitchedPlan;
      final r2 = solveTrip(replanInput).stitchedPlan;
      _assertAllUniversalProperties(
        r1,
        replanInput,
        label: 'mid-flight replan',
        checkLockedFragments: false,
      );
      // Verify locked prefix strictly before replanNow preserves basePlan primary types.
      final replanMs = _ms(replanNow);
      for (final base in _primaries(basePlan)) {
        if (base.endUtcMs <= replanMs) {
          final covering = _primaries(r1)
              .where((b) => b.startUtcMs <= base.startUtcMs && b.endUtcMs >= base.endUtcMs);
          expect(
            covering.isNotEmpty && covering.first.type == base.type,
            isTrue,
            reason: 'locked prefix mismatch for ${base.type.dbValue} at ${base.startUtcMs}',
          );
        }
      }
      expect(r1.blocks.length, r2.blocks.length);
      for (var i = 0; i < r1.blocks.length; i++) {
        expect(r1.blocks[i].type, r2.blocks[i].type);
        expect(r1.blocks[i].startUtcMs, r2.blocks[i].startUtcMs);
        expect(r1.blocks[i].endUtcMs, r2.blocks[i].endUtcMs);
      }
    });
  });

  group('Property G: deterministic randomized stress harness (60 diverse trips)', () {
    test('60 seeded random trips satisfy every universal invariant', () {
      final rng = math.Random(20261219);
      final failures = <String>[];
      for (var trial = 0; trial < 60; trial++) {
        _runRandomTrial(rng, trial, failures);
      }
      expect(
        failures,
        isEmpty,
        reason: '${failures.length} randomized trials failed:\n${failures.join('\n')}',
      );
    });
  });

  group('Property H: quick-turnaround & strategy consistency with async isolate API', () {
    test('computeTripPlanOffline matches synchronous solveTrip', () async {
      final input = _makeInput(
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
      );
      final syncRes = solveTrip(input);
      final asyncRes = await computeTripPlanOffline(input);
      expect(asyncRes.strategy, syncRes.strategy);
      expect(asyncRes.blocks.length, syncRes.blocks.length);
      expect(asyncRes.checkpoints.length, syncRes.checkpoints.length);
      for (var i = 0; i < syncRes.blocks.length; i++) {
        expect(asyncRes.blocks[i].type, syncRes.blocks[i].type);
        expect(asyncRes.blocks[i].startUtcMs, syncRes.blocks[i].startUtcMs);
        expect(asyncRes.blocks[i].endUtcMs, syncRes.blocks[i].endUtcMs);
      }
    });
  });
}
