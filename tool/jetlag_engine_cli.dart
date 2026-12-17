// Engine CLI-Anything harness (design §3, Task 13): runs the pure-Dart
// circadian engine from the repo root without Flutter.
//
// Usage:
//   dart run tool/jetlag_engine_cli.dart golden
//   dart run tool/jetlag_engine_cli.dart latency
//   dart run tool/jetlag_engine_cli.dart scenario <name>
//
// Exit codes: 0 = pass, 1 = check failed, 2 = usage error.
// `golden` solves two scenarios mirroring the engine's golden fixtures
// (BLR->SFO advance, LHR->JFK delay — the fixture definitions themselves
// live in packages/circadian_engine/test and are not exported lib API, so
// this harness defines its own inputs with the same legs/times/offsets)
// and asserts strategy, adaptation-direction band, and two-run
// determinism (NFR-07). `latency` mirrors the NFR-02 14-day/4-leg shape.
import 'dart:convert';
import 'dart:io';

import 'package:circadian_engine/circadian_engine.dart';

const _usageText = 'Usage: dart run tool/jetlag_engine_cli.dart golden|latency|scenario <name>';

Future<void> main(List<String> args) async {
  exitCode = await _dispatch(args);
}

Future<int> _dispatch(List<String> args) async {
  if (args.isEmpty) {
    return _usage();
  }
  return switch (args.first) {
    'golden' => _runGolden(),
    'latency' => _runLatency(),
    'scenario' => args.length == 2 ? _runScenario(args[1]) : _usage(),
    _ => _usage(),
  };
}

int _usage() {
  stderr.writeln(_usageText);
  return 2;
}

int _ms(DateTime t) => t.millisecondsSinceEpoch;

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

const _profile = ProfileSnapshot(
  sleepStartMin: 1380,
  sleepEndMin: 420,
  chronotype: Chronotype.intermediate,
  ageYears: 35,
  sex: Sex.female,
  useMelatonin: true,
);

const _locations = <String, AirportLocation>{
  'BLR': AirportLocation(lat: 13.1986, lon: 77.7066, elevationM: 915),
  'SFO': AirportLocation(lat: 37.6213, lon: -122.379, elevationM: 4),
  'LHR': AirportLocation(lat: 51.4706, lon: -0.4619, elevationM: 25),
  'JFK': AirportLocation(lat: 40.6413, lon: -73.7781, elevationM: 4),
  'SYD': AirportLocation(lat: -33.9399, lon: 151.1753, elevationM: 6),
};

SolverInput _input(List<FlightLegUtc> legs, DateTime nowUtc) => SolverInput(
  profile: _profile,
  legs: legs,
  nowUtcMs: _ms(nowUtc),
  replanFromNow: false,
  airportLocations: _locations,
);

/// One named harness scenario. The adaptation band fields are set for the
/// golden scenarios (mirroring the engine test measurement: habitual
/// CBTmin ≈ minute 234 local; the unshifted baseline at the destination
/// is 234 + (destOffset - homeOffset), normalised to a day minute).
class _Scenario {
  const new({
    required this.name,
    required this.buildInput,
    this.expectedStrategy,
    this.destOffsetMin,
    this.unshiftedDestMinute,
    this.minAdaptationH,
    this.maxAdaptationH,
  });

  final String name;
  final SolverInput Function() buildInput;
  final Strategy? expectedStrategy;
  final int? destOffsetMin;
  final int? unshiftedDestMinute;
  final double? minAdaptationH;
  final double? maxAdaptationH;
}

List<_Scenario> _goldenScenarios() => [
  _Scenario(
    name: 'blr_sfo_advance',
    expectedStrategy: Strategy.shiftAdvance,
    destOffsetMin: -480,
    unshiftedDestMinute: 864,
    minAdaptationH: -12,
    maxAdaptationH: -6,
    buildInput: () => _input([
      _leg(
        'BLR',
        'SFO',
        DateTime.utc(2026, 12, 20, 9, 30),
        DateTime.utc(2026, 12, 21, 1, 30),
        330,
        -480,
      ),
    ], DateTime.utc(2026, 12, 17, 9, 30)),
  ),
  _Scenario(
    name: 'lhr_jfk_delay',
    expectedStrategy: Strategy.shiftDelay,
    destOffsetMin: -300,
    unshiftedDestMinute: 1374,
    minAdaptationH: 2.5,
    maxAdaptationH: 6,
    buildInput: () => _input([
      _leg('LHR', 'JFK', DateTime.utc(2026, 12, 20, 8), DateTime.utc(2026, 12, 20, 16), 0, -300),
    ], DateTime.utc(2026, 12, 17, 8)),
  ),
];

_Scenario _latencyScenario() => _Scenario(
  name: 'latency_14d_4leg',
  buildInput: () => _input([
    _leg('BLR', 'LHR', DateTime.utc(2026, 12, 20, 4), DateTime.utc(2026, 12, 20, 9, 30), 330, 0),
    _leg(
      'LHR',
      'JFK',
      DateTime.utc(2026, 12, 20, 12, 30),
      DateTime.utc(2026, 12, 20, 20, 30),
      0,
      -300,
    ),
    _leg('JFK', 'SFO', DateTime.utc(2026, 12, 27, 15), DateTime.utc(2026, 12, 27, 21), -300, -480),
    _leg('SFO', 'SYD', DateTime.utc(2027, 1, 2, 6), DateTime.utc(2027, 1, 3, 20), -480, 660),
  ], DateTime.utc(2026, 12, 17, 4)),
);

/// Local minute-of-day of [utcMs] under [offsetMin] (mirrors the engine
/// test helper).
int _localMinuteOfDay(int utcMs, int offsetMin) {
  final m = ((utcMs + offsetMin * 60000) ~/ 60000) % 1440;
  return m < 0 ? m + 1440 : m;
}

/// Signed shortest shift (hours) vs the habitual minute.
double _clockShiftH(int actualMinute, int habitualMinute) {
  var d = (actualMinute - habitualMinute) % 1440;
  if (d > 720) {
    d -= 1440;
  }
  if (d < -720) {
    d += 1440;
  }
  return d / 60;
}

double _adaptationH(PlanResult plan, _Scenario scenario) {
  final destMinute = _localMinuteOfDay(
    plan.checkpoints.last.predictedCbtminMs,
    scenario.destOffsetMin!,
  );
  return _clockShiftH(destMinute, scenario.unshiftedDestMinute!);
}

bool _sameBlock(ActionBlock a, ActionBlock b) {
  return a.type == b.type &&
      a.startUtcMs == b.startUtcMs &&
      a.endUtcMs == b.endUtcMs &&
      a.priority == b.priority &&
      a.contextEnv == b.contextEnv &&
      a.guidanceCode == b.guidanceCode &&
      a.targetLuxMin == b.targetLuxMin &&
      a.targetLuxMax == b.targetLuxMax &&
      a.doseMgMin == b.doseMgMin &&
      a.doseMgMax == b.doseMgMax;
}

bool _sameCheckpoint(StateCheckpoint a, StateCheckpoint b) {
  return a.timestampUtcMs == b.timestampUtcMs &&
      a.predictedCbtminMs == b.predictedCbtminMs &&
      a.state.x == b.state.x &&
      a.state.xc == b.state.xc &&
      a.state.n == b.state.n &&
      a.state.s == b.state.s &&
      a.state.caffeineMgL == b.state.caffeineMgL &&
      a.state.melatoninH1 == b.state.melatoninH1 &&
      a.state.melatoninH2 == b.state.melatoninH2 &&
      a.state.melatoninH3 == b.state.melatoninH3;
}

/// Bit-identical two-run equality (NFR-07): exact int/double equality.
bool _samePlan(PlanResult a, PlanResult b) {
  if (a.strategy != b.strategy || a.blocks.length != b.blocks.length) {
    return false;
  }
  if (a.checkpoints.length != b.checkpoints.length) {
    return false;
  }
  for (var i = 0; i < a.blocks.length; i++) {
    if (!_sameBlock(a.blocks[i], b.blocks[i])) {
      return false;
    }
  }
  for (var i = 0; i < a.checkpoints.length; i++) {
    if (!_sameCheckpoint(a.checkpoints[i], b.checkpoints[i])) {
      return false;
    }
  }
  return true;
}

double _round2(double value) => (value * 100).round() / 100;

int _primaryCount(PlanResult plan) => plan.blocks.where((block) => block.priority == 1).length;

/// Longest contiguous core SLEEP run (adjacent primary SLEEP blocks are
/// coalesced across context/frozen splits so the reported max is the real
/// sleep opportunity length, not one emitted fragment).
int _maxContinuousSleepMs(PlanResult plan) {
  final sleepBlocks = [
    for (final block in plan.blocks)
      if (block.priority == 1 &&
          block.type == ActionType.sleep &&
          block.endUtcMs > block.startUtcMs)
        block,
  ]..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
  var maxMs = 0;
  int? runStart;
  int? runEnd;
  for (final block in sleepBlocks) {
    if (runEnd != null && block.startUtcMs <= runEnd) {
      if (block.endUtcMs > runEnd) {
        runEnd = block.endUtcMs;
      }
    } else {
      runStart = block.startUtcMs;
      runEnd = block.endUtcMs;
    }
    final duration = runEnd - runStart!;
    if (duration > maxMs) {
      maxMs = duration;
    }
  }
  return maxMs;
}

/// Runs the shared plan invariant validator (design §5.6/§5.11) and captures
/// the failure message so the harness reports it instead of crashing.
({bool ok, String? error}) _validateGoldenPlan(PlanResult plan, SolverInput input) {
  try {
    validatePlanResult(plan, input);
    return (ok: true, error: null);
    // PlanInvariantError extends StateError; catching it is the validator's
    // documented fail-closed contract for this harness.
    // ignore: avoid_catching_errors
  } on PlanInvariantError catch (error) {
    return (ok: false, error: error.toString());
  }
}

int _runGolden() {
  final summaries = <Map<String, Object?>>[];
  final budget = sleepBudgetForWindow(
    sleepStartMin: _profile.sleepStartMin,
    sleepEndMin: _profile.sleepEndMin,
  );
  final capHours = budget.maxContinuousSleepMs / Duration.millisecondsPerHour;
  var allOk = true;
  var allSleepOk = true;
  var allValidatorOk = true;
  var overallMaxSleepMs = 0;
  for (final scenario in _goldenScenarios()) {
    final input = scenario.buildInput();
    final first = solveTrip(input).stitchedPlan;
    final second = solveTrip(scenario.buildInput()).stitchedPlan;
    final deterministic = _samePlan(first, second);
    final adaptationH = _adaptationH(first, scenario);
    final inBand =
        adaptationH >= scenario.minAdaptationH! && adaptationH <= scenario.maxAdaptationH!;
    final maxSleepMs = _maxContinuousSleepMs(first);
    final maxSleepH = maxSleepMs / Duration.millisecondsPerHour;
    final sleepOk = maxSleepMs <= budget.maxContinuousSleepMs;
    final validation = _validateGoldenPlan(first, input);
    final validatorOk = validation.ok;
    final ok =
        deterministic &&
        inBand &&
        first.strategy == scenario.expectedStrategy &&
        sleepOk &&
        validatorOk;
    allOk = allOk && ok;
    allSleepOk = allSleepOk && sleepOk;
    allValidatorOk = allValidatorOk && validatorOk;
    if (maxSleepMs > overallMaxSleepMs) {
      overallMaxSleepMs = maxSleepMs;
    }
    final validatorDetail = validation.error == null ? '' : ' validator_error=${validation.error}';
    stdout.writeln(
      '${ok ? 'PASS' : 'FAIL'} ${scenario.name} '
      'strategy=${first.strategy.dbValue} '
      'adaptation=${adaptationH.toStringAsFixed(2)}h '
      '(band [${scenario.minAdaptationH}, ${scenario.maxAdaptationH}]) '
      'blocks=${first.blocks.length} deterministic=$deterministic '
      'max_sleep_hours=${_round2(maxSleepH)} '
      'sleep_ok=$sleepOk validator_ok=$validatorOk$validatorDetail',
    );
    summaries.add(<String, Object?>{
      'name': scenario.name,
      'ok': ok,
      'strategy': first.strategy.dbValue,
      'adaptation_hours': _round2(adaptationH),
      'blocks': first.blocks.length,
      'checkpoints': first.checkpoints.length,
      'deterministic': deterministic,
      'max_sleep_hours': _round2(maxSleepH),
      'max_sleep_cap_hours': _round2(capHours),
      'sleep_ok': sleepOk,
      'validator_ok': validatorOk,
      if (validation.error != null) 'validator_error': validation.error,
    });
  }
  stdout.writeln(
    jsonEncode(<String, Object?>{
      'command': 'golden',
      'ok': allOk,
      'max_sleep_hours': _round2(overallMaxSleepMs / Duration.millisecondsPerHour),
      'max_sleep_cap_hours': _round2(capHours),
      'sleep_ok': allSleepOk,
      'validator_ok': allValidatorOk,
      'scenarios': summaries,
    }),
  );
  return allOk ? 0 : 1;
}

int _runLatency() {
  final scenario = _latencyScenario();
  final input = scenario.buildInput();
  // Warm-ups absorb JIT compilation; the same input object is reused so
  // measurement isolates solver work (mirrors the engine latency test).
  solveTrip(input);
  solveTrip(input);
  final runsMs = <double>[];
  for (var i = 0; i < 11; i++) {
    final stopwatch = Stopwatch()..start();
    solveTrip(input);
    stopwatch.stop();
    runsMs.add(stopwatch.elapsedMicroseconds / 1000);
  }
  final sorted = [...runsMs]..sort();
  final median = sorted[sorted.length ~/ 2];
  final rank = (0.95 * sorted.length).ceil().clamp(1, sorted.length);
  final p95 = sorted[rank - 1];
  final ok = median < 250;
  stdout
    ..writeln(
      '${ok ? 'PASS' : 'FAIL'} latency_14d_4leg median=${median.toStringAsFixed(1)}ms '
      'p95=${p95.toStringAsFixed(1)}ms (NFR-02 host budget: median < 250ms)',
    )
    ..writeln(
      jsonEncode(<String, Object?>{
        'command': 'latency',
        'ok': ok,
        'median_ms': _round2(median),
        'p95_ms': _round2(p95),
        'runs_ms': [for (final run in runsMs) _round2(run)],
      }),
    );
  return ok ? 0 : 1;
}

int _runScenario(String name) {
  final scenarios = [..._goldenScenarios(), _latencyScenario()];
  _Scenario? found;
  for (final scenario in scenarios) {
    if (scenario.name == name) {
      found = scenario;
    }
  }
  if (found == null) {
    stderr.writeln('ERROR: unknown scenario "$name"');
    return _usage();
  }
  final plan = solveTrip(found.buildInput()).stitchedPlan;
  stdout
    ..writeln(
      'SCENARIO ${found.name} strategy=${plan.strategy.dbValue} '
      'blocks=${plan.blocks.length} primary=${_primaryCount(plan)} '
      'checkpoints=${plan.checkpoints.length}',
    )
    ..writeln(
      jsonEncode(<String, Object?>{
        'command': 'scenario',
        'name': found.name,
        'ok': true,
        'strategy': plan.strategy.dbValue,
        'blocks': plan.blocks.length,
        'primary_blocks': _primaryCount(plan),
        'checkpoints': plan.checkpoints.length,
      }),
    );
  return 0;
}
