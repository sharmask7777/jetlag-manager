import 'dart:convert';
import 'dart:io';

import 'package:circadian_engine/circadian_engine.dart';
import 'package:test/test.dart';

import 'golden_fixtures.dart';

/// Golden regression tests (design §9a, NFR-07): the exact emitted schedule
/// (action type + UTC ms) and checkpoint floats within 1e-9 must match the
/// frozen files in `test/fixtures/` byte-for-byte in value. Any solver
/// behaviour change — even a single block boundary — fails here on purpose.
///
/// Regenerate deliberately (and review the diff) with:
///   dart tool/generate_goldens.dart
/// from `packages/circadian_engine/`.

Map<String, dynamic> _readGolden(String name) {
  final file = File('test/fixtures/$name.json');
  expect(
    file.existsSync(),
    isTrue,
    reason: 'missing golden ${file.path}; run tool/generate_goldens.dart',
  );
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

void _expectBlock(Map<String, dynamic> golden, ActionBlock actual, int index) {
  final where = 'block $index (${actual.type.dbValue} @ ${actual.startUtcMs})';
  expect(golden['type'], actual.type.dbValue, reason: where);
  expect(golden['startUtcMs'], actual.startUtcMs, reason: where);
  expect(golden['endUtcMs'], actual.endUtcMs, reason: where);
  expect(golden['priority'], actual.priority, reason: where);
  expect(golden['contextEnv'], actual.contextEnv.dbValue, reason: where);
  expect(golden['guidanceCode'], actual.guidanceCode, reason: where);
  expect(golden['targetLuxMin'], actual.targetLuxMin, reason: where);
  expect(golden['targetLuxMax'], actual.targetLuxMax, reason: where);
  _expectOptionalDouble(golden['doseMgMin'], actual.doseMgMin, '$where doseMgMin');
  _expectOptionalDouble(golden['doseMgMax'], actual.doseMgMax, '$where doseMgMax');
  expect(golden['eyewearMode'], actual.eyewearMode?.dbValue, reason: '$where eyewearMode');
  expect(golden['melatoninMode'], actual.melatoninMode?.dbValue, reason: '$where melatoninMode');
  expect(golden['napTier'], actual.napTier?.dbValue, reason: '$where napTier');
}

void _expectOptionalDouble(Object? golden, double? actual, String where) {
  if (actual == null) {
    expect(golden, isNull, reason: where);
  } else {
    final goldenNum = golden as num?;
    expect(goldenNum, isNotNull, reason: where);
    expect(goldenNum!.toDouble(), closeTo(actual, 1e-9), reason: where);
  }
}

void _expectCheckpoint(Map<String, dynamic> golden, StateCheckpoint actual, int index) {
  final where = 'checkpoint $index @ ${actual.timestampUtcMs}';
  expect(golden['timestampUtcMs'], actual.timestampUtcMs, reason: where);
  expect(golden['predictedCbtminMs'], actual.predictedCbtminMs, reason: where);
  expect((golden['x'] as num).toDouble(), closeTo(actual.state.x, 1e-9), reason: where);
  expect((golden['xc'] as num).toDouble(), closeTo(actual.state.xc, 1e-9), reason: where);
  expect((golden['n'] as num).toDouble(), closeTo(actual.state.n, 1e-9), reason: where);
  expect((golden['s'] as num).toDouble(), closeTo(actual.state.s, 1e-9), reason: where);
  expect(
    (golden['caffeineMgL'] as num).toDouble(),
    closeTo(actual.state.caffeineMgL, 1e-9),
    reason: where,
  );
  expect(
    (golden['melatoninH1'] as num).toDouble(),
    closeTo(actual.state.melatoninH1, 1e-9),
    reason: where,
  );
  expect(
    (golden['melatoninH2'] as num).toDouble(),
    closeTo(actual.state.melatoninH2, 1e-9),
    reason: where,
  );
  expect(
    (golden['melatoninH3'] as num).toDouble(),
    closeTo(actual.state.melatoninH3, 1e-9),
    reason: where,
  );
}

void _expectGolden(GoldenFixture fixture, PlanResult actual) {
  final golden = _readGolden(fixture.name);
  expect(golden['fixture'], fixture.name);
  expect(golden['strategy'], actual.strategy.dbValue, reason: fixture.name);
  expect(
    golden['clinicalWarnings'],
    actual.clinicalWarnings,
    reason: '${fixture.name} clinicalWarnings',
  );
  final goldenBlocks = golden['blocks'] as List<dynamic>;
  expect(goldenBlocks.length, actual.blocks.length, reason: '${fixture.name} block count');
  for (var i = 0; i < actual.blocks.length; i++) {
    _expectBlock(goldenBlocks[i] as Map<String, dynamic>, actual.blocks[i], i);
  }
  final goldenCps = golden['checkpoints'] as List<dynamic>;
  expect(goldenCps.length, actual.checkpoints.length, reason: '${fixture.name} checkpoint count');
  for (var i = 0; i < actual.checkpoints.length; i++) {
    _expectCheckpoint(goldenCps[i] as Map<String, dynamic>, actual.checkpoints[i], i);
  }
}

/// Sleep-sanity guard (design §5.11): every golden plan passes the exported
/// invariant validator and satisfies the hard continuous/rolling sleep caps,
/// so a regenerated fixture can never silently freeze a 14-16 h sleep again.
void _expectGoldenSleepSanity(PlanResult plan, SolverInput input) {
  validatePlanResult(plan, input);
  final budget = sleepBudgetForWindow(
    sleepStartMin: input.profile.sleepStartMin,
    sleepEndMin: input.profile.sleepEndMin,
  );
  final types = _goldenSlotTypes(plan, budget);
  _expectGoldenContinuousCap(types, budget);
  _expectGoldenRollingCap(types, budget);
}

List<ActionType> _goldenSlotTypes(PlanResult plan, SleepBudget budget) {
  final primaries = plan.blocks.where((b) => b.priority == 1).toList()
    ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
  final types = <ActionType>[];
  for (final block in primaries) {
    final durMs = block.endUtcMs - block.startUtcMs;
    if (block.type == ActionType.sleep) {
      expect(
        durMs,
        lessThanOrEqualTo(budget.maxContinuousSleepMs),
        reason: 'SLEEP block ${durMs ~/ 60000}min exceeds continuous cap at ${block.startUtcMs}',
      );
    }
    types.addAll(List.filled(durMs ~/ 900000, block.type));
  }
  return types;
}

void _expectGoldenContinuousCap(List<ActionType> types, SleepBudget budget) {
  var run = 0;
  for (final type in types) {
    run = type == ActionType.sleep ? run + 1 : 0;
    expect(run, lessThanOrEqualTo(budget.maxContinuousSleepSlots), reason: 'continuous sleep cap');
  }
}

void _expectGoldenRollingCap(List<ActionType> types, SleepBudget budget) {
  bool asleep(ActionType type) => type == ActionType.sleep || type == ActionType.nap;
  var rolling = 0;
  for (var i = 0; i < types.length; i++) {
    rolling += asleep(types[i]) ? 1 : 0;
    final exiting = i >= 96 && asleep(types[i - 96]);
    rolling -= exiting ? 1 : 0;
    expect(
      rolling,
      lessThanOrEqualTo(budget.maxRolling24hSleepSlots),
      reason: 'rolling 24 h sleep cap at slot $i',
    );
  }
}

void _expectBitIdentical(PlanResult a, PlanResult b, String name) {
  expect(a.strategy, b.strategy, reason: name);
  expect(a.blocks.length, b.blocks.length, reason: name);
  for (var i = 0; i < a.blocks.length; i++) {
    final x = a.blocks[i];
    final y = b.blocks[i];
    expect(x.type, y.type, reason: '$name block $i');
    expect(x.startUtcMs, y.startUtcMs, reason: '$name block $i');
    expect(x.endUtcMs, y.endUtcMs, reason: '$name block $i');
    expect(x.doseMgMin, y.doseMgMin, reason: '$name block $i');
  }
  expect(a.checkpoints.length, b.checkpoints.length, reason: name);
  for (var i = 0; i < a.checkpoints.length; i++) {
    expect(a.checkpoints[i].state.x, b.checkpoints[i].state.x, reason: '$name cp $i');
    expect(a.checkpoints[i].state.xc, b.checkpoints[i].state.xc, reason: '$name cp $i');
    expect(a.checkpoints[i].state.s, b.checkpoints[i].state.s, reason: '$name cp $i');
  }
}

void main() {
  for (final fixture in goldenFixtures) {
    test('golden ${fixture.name} matches frozen schedule exactly', () {
      final input = fixture.buildInput();
      final actual = solveTrip(input).stitchedPlan;
      _expectGolden(fixture, actual);
      _expectGoldenSleepSanity(actual, input);
    });

    test('golden ${fixture.name} is bit-identical across two runs (NFR-07)', () {
      final first = solveTrip(fixture.buildInput()).stitchedPlan;
      final second = solveTrip(fixture.buildInput()).stitchedPlan;
      _expectBitIdentical(first, second, fixture.name);
    });
  }
}
